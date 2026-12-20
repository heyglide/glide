import AppKit
import SceneKit
import SwiftUI

/// Floating, draggable card that shows a 3D model the agent builds with `explain_3d`.
/// It is its own window, so it takes the mouse while the overlay stays click-through.
@MainActor
final class ExplainerController {
    static let shared = ExplainerController()
    private var panel: NSPanel?

    func show(_ e: [String: Any]) {
        let spec = ExplainerSpec(e)
        let root = ExplainerCard(spec: spec, scene: ExplainerScene.build(spec.objects)) { [weak self] in self?.close() }
        if let panel {
            (panel.contentView as? NSHostingView<ExplainerCard>)?.rootView = root
            panel.orderFrontRegardless()
            return
        }
        let p = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 440, height: 440), styleMask: [.borderless, .nonactivatingPanel, .resizable], backing: .buffered, defer: false)
        p.isOpaque = false
        p.backgroundColor = .clear
        p.hasShadow = true
        p.level = .statusBar
        p.isMovableByWindowBackground = true // drag the header; drags on the model rotate it
        p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        p.contentView = NSHostingView(rootView: root)
        let screen = Core.shared.captureScreen ?? NSScreen.main!
        p.setFrameOrigin(NSPoint(x: screen.visibleFrame.maxX - 440 - 24, y: screen.visibleFrame.midY - 220))
        panel = p
        p.alphaValue = 0
        p.orderFrontRegardless()
        NSAnimationContext.runAnimationGroup { $0.duration = 0.25; p.animator().alphaValue = 1 }
    }

    func close() {
        guard let p = panel else { return }
        panel = nil
        NSAnimationContext.runAnimationGroup({ $0.duration = 0.2; p.animator().alphaValue = 0 }, completionHandler: { p.orderOut(nil) })
    }
}

struct ExplainerSpec {
    struct Object {
        var shape: String, position: SCNVector3, scale: SCNVector3, color: NSColor, label: String?, spin: Double, axis: String
    }
    var title: String, caption: String?, objects: [Object]

    init(_ e: [String: Any]) {
        let palette: [NSColor] = [NSColor(Color.skyCyan), NSColor(Color.midnightNavy), .systemOrange, .systemPink, .systemGreen, .systemPurple]
        func vec(_ v: Any?, _ d: CGFloat) -> SCNVector3 {
            let a = (v as? [NSNumber])?.map { CGFloat($0.doubleValue) } ?? []
            return SCNVector3(a.count > 0 ? a[0] : d, a.count > 1 ? a[1] : d, a.count > 2 ? a[2] : d)
        }
        title = e["title"] as? String ?? "Explainer"
        caption = e["caption"] as? String
        objects = (e["objects"] as? [[String: Any]] ?? []).prefix(40).enumerated().map { i, o in
            Object(shape: o["shape"] as? String ?? "box", position: vec(o["position"], 0), scale: vec(o["scale"], 1),
                   color: (o["color"] as? String).flatMap(Color.init(hex:)).map { NSColor($0) } ?? palette[i % palette.count],
                   label: o["label"] as? String, spin: (o["spin"] as? NSNumber)?.doubleValue ?? 0, axis: o["spin_axis"] as? String ?? "y")
        }
    }
}

@MainActor
enum ExplainerScene {
    static func build(_ objects: [ExplainerSpec.Object]) -> SCNScene {
        let scene = SCNScene()
        scene.background.contents = NSColor.clear
        for o in objects {
            let node = SCNNode(geometry: geometry(o.shape))
            let m = SCNMaterial()
            m.lightingModel = .physicallyBased
            m.diffuse.contents = o.color
            m.roughness.contents = 0.35
            m.metalness.contents = 0.05
            node.geometry?.materials = [m]
            node.position = o.position
            node.scale = o.scale
            if o.spin != 0 {
                let r = CGFloat(o.spin * .pi / 180)
                let by = o.axis == "x" ? SCNVector3(r, 0, 0) : o.axis == "z" ? SCNVector3(0, 0, r) : SCNVector3(0, r, 0)
                node.runAction(.repeatForever(.rotateBy(x: by.x, y: by.y, z: by.z, duration: 1)))
            }
            scene.rootNode.addChildNode(node)
            if let l = o.label, !l.isEmpty { scene.rootNode.addChildNode(label(l, above: o)) }
        }
        // Frame everything: camera back far enough for the bounding sphere.
        let (center, radius) = scene.rootNode.boundingSphere
        let r = max(Float(radius), 1)
        let cam = SCNNode()
        cam.camera = SCNCamera()
        cam.camera?.fieldOfView = 40
        cam.position = SCNVector3(CGFloat(center.x), CGFloat(center.y) + CGFloat(r) * 0.8, CGFloat(center.z) + CGFloat(r) * 2.3)
        cam.look(at: center)
        scene.rootNode.addChildNode(cam)
        let key = SCNNode(); key.light = SCNLight(); key.light?.type = .directional; key.light?.intensity = 900
        key.eulerAngles = SCNVector3(-0.9, 0.6, 0)
        let fill = SCNNode(); fill.light = SCNLight(); fill.light?.type = .ambient; fill.light?.intensity = 450
        scene.rootNode.addChildNode(key); scene.rootNode.addChildNode(fill)
        return scene
    }

    static func geometry(_ shape: String) -> SCNGeometry {
        switch shape {
        case "sphere": return SCNSphere(radius: 0.5)
        case "cylinder": return SCNCylinder(radius: 0.5, height: 1)
        case "cone": return SCNCone(topRadius: 0, bottomRadius: 0.5, height: 1)
        case "torus": return SCNTorus(ringRadius: 0.5, pipeRadius: 0.15)
        case "pyramid": return SCNPyramid(width: 1, height: 1, length: 1)
        case "capsule": return SCNCapsule(capRadius: 0.3, height: 1.2)
        default: return SCNBox(width: 1, height: 1, length: 1, chamferRadius: 0.06)
        }
    }

    /// Brand label pill (navy, white text) on a plane that always faces the camera.
    static func label(_ text: String, above o: ExplainerSpec.Object) -> SCNNode {
        let r = ImageRenderer(content: Text(text)
            .font(.system(size: 13, weight: .semibold)).foregroundStyle(.white)
            .padding(.horizontal, 10).padding(.vertical, 5)
            .background(Color.midnightNavy, in: .capsule)
            .overlay(Capsule().strokeBorder(Color.skyCyan.opacity(0.6), lineWidth: 1)))
        r.scale = 3
        let size = r.nsImage?.size ?? CGSize(width: 80, height: 24)
        let plane = SCNPlane(width: size.width / 110, height: size.height / 110)
        plane.firstMaterial?.diffuse.contents = r.nsImage
        plane.firstMaterial?.lightingModel = .constant
        plane.firstMaterial?.readsFromDepthBuffer = false // stay readable even behind other shapes
        let n = SCNNode(geometry: plane)
        n.renderingOrder = 10
        n.position = SCNVector3(o.position.x, o.position.y + o.scale.y * 0.5 + 0.28, o.position.z)
        n.constraints = [SCNBillboardConstraint()]
        return n
    }
}

/// SCNView with a clear background, so the card's glass shows through.
struct SceneCanvas: NSViewRepresentable {
    let scene: SCNScene
    func makeNSView(context _: Context) -> SCNView {
        let v = SCNView()
        v.backgroundColor = .clear
        v.allowsCameraControl = true
        v.antialiasingMode = .multisampling4X
        v.scene = scene
        return v
    }
    func updateNSView(_ v: SCNView, context _: Context) { if v.scene !== scene { v.scene = scene } }
}

struct ExplainerCard: View {
    let spec: ExplainerSpec
    let scene: SCNScene
    let close: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text(spec.title).font(.headline)
                Spacer()
                Button(action: close) { Image(systemName: "xmark").font(.system(size: 10, weight: .bold)).frame(width: 22, height: 22) }
                    .buttonStyle(.plain).glassEffect(.regular.interactive(), in: .circle)
            }
            SceneCanvas(scene: scene)
                .frame(minHeight: 260)
                .background(.background.opacity(0.25), in: .rect(cornerRadius: 16))
            if let c = spec.caption, !c.isEmpty {
                Text(c).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            Text("Drag to rotate · scroll to zoom").font(.caption2).foregroundStyle(.tertiary)
        }
        .padding(16)
        .glassEffect(.regular, in: .rect(cornerRadius: 26))
        .padding(8)
    }
}
