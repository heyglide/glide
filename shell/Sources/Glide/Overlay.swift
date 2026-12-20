import AppKit
import SwiftUI

/// Full-screen, click-through layer for Glide's cursor and drawings.
@MainActor
final class OverlayController {
    static let shared = OverlayController()
    let window: NSPanel
    private var monitors: [Any] = []

    private init() {
        window = NSPanel(contentRect: NSScreen.main!.frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        window.isOpaque = false
        window.backgroundColor = .clear
        window.hasShadow = false
        window.level = .screenSaver
        window.ignoresMouseEvents = true
        window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        window.contentView = NSHostingView(rootView: OverlayView().environment(AppModel.shared))
        // Let clicks through except over a drawing, so its remove button works.
        let track: (NSEvent) -> Void = { [weak self] _ in MainActor.assumeIsolated { self?.updateHitTesting() } }
        monitors.append(NSEvent.addGlobalMonitorForEvents(matching: .mouseMoved, handler: track) as Any)
        monitors.append(NSEvent.addLocalMonitorForEvents(matching: .mouseMoved) { track($0); return $0 } as Any)
    }

    func show() {
        follow(Core.shared.captureScreen ?? NSScreen.main!)
        window.orderFrontRegardless()
    }

    func follow(_ screen: NSScreen) {
        if window.frame != screen.frame { window.setFrame(screen.frame, display: true) }
    }

    private func updateHitTesting() {
        let m = NSEvent.mouseLocation, f = window.frame
        let p = CGPoint(x: m.x - f.minX, y: f.maxY - m.y) // top-left origin
        let model = AppModel.shared
        let hit = model.annotations.first { $0.bounds.contains(p) }?.id
        if model.hoveredAnnotation != hit { withAnimation(.snappy) { model.hoveredAnnotation = hit } }
        window.ignoresMouseEvents = hit == nil
    }
}

struct OverlayView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        ZStack(alignment: .topLeading) {
            Color.clear
            ForEach(model.annotations) { a in
                AnnotationView(a: a, hovered: model.hoveredAnnotation == a.id) {
                    withAnimation(.easeOut(duration: 0.2)) { model.annotations.removeAll { $0.id == a.id } }
                }
                .transition(.opacity.combined(with: .scale(scale: 0.92)))
            }
            ForEach(Array(model.ripples.keys), id: \.self) { id in
                if let p = model.ripples[id] { Ripple().position(p) }
            }
            if let c = model.cursor {
                AgentCursor()
                    .position(x: c.x + 44, y: c.y + 24) // frame is 90x50, pointer tip at its top-left
                    .opacity(model.cursorVisible ? 1 : 0)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .ignoresSafeArea()
    }
}

struct AgentCursor: View {
    var body: some View {
        ZStack(alignment: .topLeading) {
            PointerShape()
                .fill(Color.accentColor)
                .overlay(PointerShape().stroke(.white, style: StrokeStyle(lineWidth: 1.6, lineJoin: .round)))
                .frame(width: 18, height: 26)
                .shadow(color: .black.opacity(0.3), radius: 3, y: 1.5)
            Text("Glide")
                .font(.system(size: 11, weight: .semibold))
                .padding(.horizontal, 8).padding(.vertical, 3)
                .glassEffect(.regular.tint(.accentColor), in: .capsule)
                .offset(x: 16, y: 22)
        }
        .frame(width: 90, height: 50, alignment: .topLeading)
    }
}

struct Ripple: View {
    @State private var on = false
    var body: some View {
        Circle()
            .stroke(Color.accentColor, lineWidth: 2)
            .frame(width: 44, height: 44)
            .scaleEffect(on ? 1.4 : 0.3)
            .opacity(on ? 0 : 1)
            .onAppear { withAnimation(.easeOut(duration: 0.6)) { on = true } }
    }
}

struct AnnotationView: View {
    let a: Annotation
    let hovered: Bool
    let remove: () -> Void
    @State private var drawn: CGFloat = 0

    private var ink: Color { a.color ?? .skyCyan }

    var body: some View {
        ZStack(alignment: .topLeading) {
            shape
            if hovered {
                Button(action: remove) {
                    Image(systemName: "xmark").font(.system(size: 9, weight: .bold)).frame(width: 20, height: 20)
                }
                .buttonStyle(.plain)
                .glassEffect(.regular.interactive(), in: .circle)
                .position(x: a.bounds.minX, y: a.bounds.minY)
                .transition(.scale(scale: 0.5).combined(with: .opacity))
            }
        }
        .onAppear { withAnimation(.easeOut(duration: 0.55)) { drawn = 1 } }
    }

    @ViewBuilder private var shape: some View {
        switch a.shape {
        case "note":
            Text(a.text ?? "")
                .font(.system(size: 14))
                .foregroundStyle(a.color ?? .primary)
                .frame(maxWidth: 300, alignment: .leading)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, 14).padding(.vertical, 10)
                .glassEffect(a.background.map { .regular.tint($0) } ?? .regular, in: .rect(cornerRadius: 16))
                .offset(x: a.x, y: a.y)
        case "pointer":
            ZStack {
                Circle().fill(ink).frame(width: 14, height: 14).overlay(Circle().stroke(.white, lineWidth: 2.5))
                Circle().stroke(ink, lineWidth: 2).frame(width: 34, height: 34).scaleEffect(drawn).opacity(1 - drawn * 0.6)
            }
            .position(x: a.x, y: a.y)
            label(at: CGPoint(x: a.x + 18, y: a.y + 10))
        case "freehand":
            Path { p in p.addLines(a.points) }
                .trim(from: 0, to: drawn)
                .stroke(ink, style: StrokeStyle(lineWidth: 4, lineCap: .round, lineJoin: .round))
                .shadow(color: .black.opacity(0.18), radius: 2, y: 1)
            if let last = a.points.last { label(at: CGPoint(x: last.x + 8, y: last.y + 6)) }
        case "arrow":
            Arrow(from: CGPoint(x: a.x, y: a.y), to: CGPoint(x: a.toX ?? a.x + 140, y: a.toY ?? a.y))
                .trim(from: 0, to: drawn)
                .stroke(ink, style: StrokeStyle(lineWidth: 4, lineCap: .round, lineJoin: .round))
                .shadow(color: .black.opacity(0.18), radius: 2, y: 1)
            label(at: CGPoint(x: a.x - 10, y: a.y + 10))
        default: // circle, box
            let r = a.bounds
            Group {
                if a.shape == "box" { RoundedRectangle(cornerRadius: 10).trim(from: 0, to: drawn).stroke(ink, lineWidth: 4) }
                else { HandEllipse().trim(from: 0, to: drawn).stroke(ink, style: StrokeStyle(lineWidth: 4, lineCap: .round)) }
            }
            .shadow(color: .black.opacity(0.18), radius: 2, y: 1)
            .frame(width: r.width, height: r.height)
            .position(x: r.midX, y: r.midY)
            label(at: CGPoint(x: r.maxX - 12, y: r.maxY + 6))
        }
    }

    @ViewBuilder private func label(at p: CGPoint) -> some View {
        if let t = a.text, !t.isEmpty {
            Text(t)
                .font(.system(size: 12.5, weight: .semibold))
                .foregroundStyle(.white)
                .padding(.horizontal, 10).padding(.vertical, 4)
                .background(Color.midnightNavy, in: .capsule)
                .overlay(Capsule().strokeBorder(ink.opacity(0.55), lineWidth: 1))
                .shadow(color: .black.opacity(0.25), radius: 4, y: 2)
                .fixedSize()
                .offset(x: p.x, y: p.y)
                .opacity(drawn)
        }
    }
}

extension Color {
    static let skyCyan = Color(red: 0x4C / 255, green: 0xC3 / 255, blue: 0xFF / 255)
    static let midnightNavy = Color(red: 0x05 / 255, green: 0x26 / 255, blue: 0x42 / 255)
}

/// A loose, slightly overshooting ellipse that reads as drawn by hand.
struct HandEllipse: Shape {
    func path(in r: CGRect) -> Path {
        var p = Path()
        let steps = 64, turns = 1.07, start = -2.2
        for i in 0...steps {
            let t = start + Double(i) / Double(steps) * turns * .pi * 2
            let wobble = 1 + 0.02 * sin(t * 3 + 1) + Double(i) / Double(steps) * 0.045
            let pt = CGPoint(x: r.midX + cos(t) * r.width / 2 * wobble, y: r.midY + sin(t) * r.height / 2 * wobble)
            i == 0 ? p.move(to: pt) : p.addLine(to: pt)
        }
        return p
    }
}

struct Arrow: Shape {
    let from: CGPoint, to: CGPoint
    func path(in _: CGRect) -> Path {
        var p = Path()
        let dx = to.x - from.x, dy = to.y - from.y, len = max(1, hypot(dx, dy))
        let c = CGPoint(x: (from.x + to.x) / 2 - dy / len * len * 0.18, y: (from.y + to.y) / 2 + dx / len * len * 0.18)
        p.move(to: from)
        p.addQuadCurve(to: to, control: c)
        let ang = atan2(to.y - c.y, to.x - c.x), head: CGFloat = 15
        p.move(to: CGPoint(x: to.x - head * cos(ang - 0.5), y: to.y - head * sin(ang - 0.5)))
        p.addLine(to: to)
        p.addLine(to: CGPoint(x: to.x - head * cos(ang + 0.5), y: to.y - head * sin(ang + 0.5)))
        return p
    }
}
