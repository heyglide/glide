import AppKit
import SwiftUI

final class KeyPanel: NSPanel {
    override var canBecomeKey: Bool { true }
}

/// The floating Glide bar at the top of the screen.
@MainActor
final class PanelController {
    static let shared = PanelController()
    static let size = NSSize(width: 720, height: 500)
    let panel: KeyPanel

    private init() {
        panel = KeyPanel(contentRect: NSRect(origin: .zero, size: Self.size), styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.level = .statusBar
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        panel.isMovableByWindowBackground = false
        panel.hidesOnDeactivate = false
        panel.becomesKeyOnlyIfNeeded = false
        panel.contentView = NSHostingView(rootView: PanelView().environment(AppModel.shared))
        NotificationCenter.default.addObserver(forName: NSWindow.didMoveNotification, object: panel, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.scheduleSnap() }
        }
    }

    private var snapWork: DispatchWorkItem?
    private var snapping = false

    func frame(for position: String, on screen: NSScreen) -> NSRect {
        let v = screen.visibleFrame, w = Self.size.width, h = Self.size.height
        let x: CGFloat = switch position {
        case "left": v.minX + 4
        case "right": v.maxX - w - 4
        default: v.midX - w / 2
        }
        return NSRect(x: x, y: v.maxY - h + 4, width: w, height: h)
    }

    /// After a drag, snap to the nearest of the three top positions.
    private func scheduleSnap() {
        guard !snapping else { return }
        snapWork?.cancel()
        let work = DispatchWorkItem { [weak self] in
            guard let self, let screen = panel.screen else { return }
            let v = screen.visibleFrame, cx = panel.frame.midX - v.minX
            let pos = cx < v.width / 3 ? "left" : cx > v.width * 2 / 3 ? "right" : "center"
            AppModel.shared.set(["panel_position": pos])
            snapping = true
            let target = self.frame(for: pos, on: screen)
            NSAnimationContext.runAnimationGroup({ ctx in
                ctx.duration = 0.32
                ctx.timingFunction = CAMediaTimingFunction(controlPoints: 0.2, 0.9, 0.3, 1)
                self.panel.animator().setFrame(target, display: true)
            }, completionHandler: { MainActor.assumeIsolated { self.snapping = false } })
        }
        snapWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15, execute: work)
    }

    var isShown: Bool { panel.isVisible && panel.alphaValue > 0 }

    func show() {
        let mouse = NSEvent.mouseLocation
        let screen = NSScreen.screens.first { $0.frame.contains(mouse) } ?? NSScreen.main!
        snapping = true
        panel.setFrame(frame(for: AppModel.shared.settings.panelPosition, on: screen), display: false)
        snapping = false
        panel.alphaValue = 0
        panel.makeKeyAndOrderFront(nil)
        NSAnimationContext.runAnimationGroup { $0.duration = 0.18; panel.animator().alphaValue = 1 }
        NotificationCenter.default.post(name: .glideFocusInput, object: nil)
    }

    func hide() {
        NSAnimationContext.runAnimationGroup({ $0.duration = 0.16; panel.animator().alphaValue = 0 },
                                             completionHandler: { MainActor.assumeIsolated { self.panel.orderOut(nil) } })
    }

    func toggle() { panel.isKeyWindow && isShown ? hide() : show() }

    /// Give the keyboard back to the app the user was in, so Glide's typing lands there.
    func yieldFocus() {
        panel.makeFirstResponder(nil)
        panel.orderOut(nil)
        panel.orderFrontRegardless()
    }
}

extension Notification.Name { static let glideFocusInput = Notification.Name("glideFocusInput") }

// MARK: - View

struct PanelView: View {
    @Environment(AppModel.self) private var model
    @FocusState private var focused: Bool
    @State private var hovering = false
    @Namespace private var glass

    var body: some View {
        @Bindable var model = model
        VStack(spacing: 0) {
            GlassEffectContainer(spacing: 12) {
                VStack(spacing: 12) {
                    bar
                    if !model.feed.isEmpty || model.isRunning {
                        activity
                            .transition(.asymmetric(insertion: .move(edge: .top).combined(with: .opacity), removal: .opacity))
                    }
                }
            }
            .overlay(alignment: .topLeading) { closeButton }
            .shadow(color: .black.opacity(0.16), radius: 22, y: 10)
            .padding(.horizontal, 22)
            .padding(.top, 16)
            Spacer(minLength: 0)
        }
        .frame(width: PanelController.size.width, height: PanelController.size.height, alignment: .top)
        .onHover { hovering = $0 }
        .onReceive(NotificationCenter.default.publisher(for: .glideFocusInput)) { _ in focused = true }
        .onKeyPress(.escape) {
            Speaker.shared.stop()
            if model.isAsking { model.answer(false) }
            else if !model.draft.isEmpty { model.draft = "" }
            else { PanelController.shared.hide() }
            return .handled
        }
        .onKeyPress(keys: ["d"]) { press in
            guard press.modifiers.contains(.command) else { return .ignored }
            if model.status == "usage" { model.answer(true) }
            Voice.shared.toggle()
            return .handled
        }
        .animation(.smooth(duration: 0.35), value: model.feed)
        .animation(.smooth(duration: 0.35), value: model.status)
    }

    /// Spotlight-style: a tall glass capsule for the query, with round glass buttons beside it.
    private var bar: some View {
        @Bindable var model = model
        return HStack(spacing: 10) {
            HStack(spacing: 12) {
                if model.listening { VoiceLevel(level: model.voiceLevel).transition(.scale.combined(with: .opacity)) }
                else { BrandGlyph(size: 22, active: model.isRunning) }
                TextField(model.listening ? "Listening…" : "Ask Glide to do anything", text: $model.draft, axis: .vertical)
                    .textFieldStyle(.plain)
                    .font(.system(size: 22))
                    .lineLimit(1...4)
                    .focused($focused)
                    .onSubmit { model.isAsking && model.draft.isEmpty ? model.answer(true) : model.submit() }
                if !model.draft.isEmpty {
                    Text("↩").font(.system(size: 15, weight: .medium)).foregroundStyle(.tertiary)
                        .transition(.opacity)
                }
            }
            .padding(.leading, 20)
            .padding(.trailing, 18)
            .padding(.vertical, 14)
            .frame(minHeight: 58)
            .glassEffect(.regular.interactive(), in: .capsule)
            .glassEffectID("bar", in: glass)

            circleButton(model.listening ? "waveform" : "mic", help: "Voice (⌘D)", active: model.listening) { Voice.shared.toggle() }
                .glassEffectID("mic", in: glass)
            if model.isRunning {
                circleButton("stop.fill", help: "Stop (Esc twice)", tint: .red) { model.stop() }
                    .glassEffectID("stop", in: glass)
                    .transition(.scale(scale: 0.6).combined(with: .opacity))
            }
        }
    }

    private func circleButton(_ symbol: String, help: String, active: Bool = false, tint: Color? = nil, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 18, weight: .medium))
                .symbolEffect(.variableColor.iterative, isActive: active)
                .contentTransition(.symbolEffect(.replace))
                .foregroundStyle(tint ?? (active ? Color.accentColor : Color.secondary))
                .frame(width: 58, height: 58)
                .contentShape(.circle)
        }
        .buttonStyle(.plain)
        .glassEffect(.regular.interactive(), in: .circle)
        .help(help)
    }

    private var activity: some View {
        VStack(alignment: .leading, spacing: 10) {
            if !model.feed.isEmpty {
                ScrollViewReader { proxy in
                    ScrollView {
                        VStack(alignment: .leading, spacing: 8) {
                            ForEach(model.feed) { item in
                                FeedRow(item: item).id(item.id)
                                    .transition(.opacity.combined(with: .offset(y: 4)))
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .scrollIndicators(.never)
                    .frame(maxHeight: 220)
                    .fixedSize(horizontal: false, vertical: true)
                    .onChange(of: model.feed.count) { if let last = model.feed.last { withAnimation { proxy.scrollTo(last.id, anchor: .bottom) } } }
                }
            }
            if model.isAsking { askCard }
            if model.isRunning { statusRow }
            if !model.isRunning && !model.feed.isEmpty {
                HStack {
                    if model.settings.provider == "chatgpt" {
                        Text("Using ChatGPT plan").font(.caption).foregroundStyle(.secondary)
                        Link("Manage usage", destination: chatGPTUsage).font(.caption)
                    }
                    Spacer()
                    Button { model.clearSession() } label: { Label("New Session", systemImage: "arrow.counterclockwise") }
                        .buttonStyle(.plain).font(.caption).foregroundStyle(.secondary)
                        .help("Forget earlier tasks so the next one starts fresh")
                }
            }
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .glassEffect(.regular, in: .rect(cornerRadius: 26))
        .glassEffectID("activity", in: glass)
    }

    private var askCard: some View {
        HStack(spacing: 10) {
            Image(systemName: model.status == "usage" ? "gauge.with.dots.needle.50percent" : "hand.raised.fill")
                .foregroundStyle(.orange)
            Text(model.label).font(.callout).fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 8)
            Button("Cancel") { model.answer(false) }.buttonStyle(.glass).keyboardShortcut(.cancelAction)
            Button(model.status == "usage" ? "Continue" : "Allow") { model.answer(true) }
                .buttonStyle(.glassProminent).tint(.orange).keyboardShortcut(.defaultAction)
        }
    }

    private var statusRow: some View {
        HStack(spacing: 8) {
            if model.status == "error" {
                Image(systemName: "exclamationmark.circle.fill").foregroundStyle(.red)
            } else if model.status == "paused" {
                Image(systemName: "pause.circle.fill").foregroundStyle(.secondary)
            } else if model.isAsking {
                Image(systemName: "clock.fill").foregroundStyle(.orange)
            } else {
                ProgressView().controlSize(.small)
            }
            Text(model.isAsking ? (model.status == "usage" ? "Paused" : "Waiting for your review") : model.label)
                .font(.callout)
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .contentTransition(.opacity)
            Spacer()
            if let start = model.startedAt, model.isRunning {
                TimelineView(.periodic(from: start, by: 1)) { ctx in
                    Text(meta(now: ctx.date, start: start)).font(.caption.monospacedDigit()).foregroundStyle(.tertiary)
                }
            }
        }
    }

    private func meta(now: Date, start: Date) -> String {
        let s = Int(now.timeIntervalSince(start))
        var parts = [String(format: "%d:%02d", s / 60, s % 60)]
        if model.tokens > 0 { parts.append(model.tokens >= 1000 ? String(format: "%.1fk tokens", Double(model.tokens) / 1000) : "\(model.tokens) tokens") }
        return parts.joined(separator: " · ")
    }

    @ViewBuilder private var closeButton: some View {
        if hovering {
            Button { PanelController.shared.hide() } label: {
                Image(systemName: "xmark").font(.system(size: 9, weight: .bold)).frame(width: 20, height: 20)
            }
            .buttonStyle(.plain)
            .glassEffect(.regular.interactive(), in: .circle)
            .offset(x: -3, y: -3)
            .transition(.scale(scale: 0.6).combined(with: .opacity))
            .help("Minimize")
        }
    }
}

struct FeedRow: View {
    let item: FeedItem
    var body: some View {
        switch item.from {
        case "user":
            Text(item.text).font(.callout).foregroundStyle(.secondary)
        case "error":
            VStack(alignment: .leading, spacing: 8) {
                Label(item.text, systemImage: "exclamationmark.triangle.fill").font(.callout).foregroundStyle(.red).symbolRenderingMode(.multicolor)
                // The core names the pane that fixes the problem: offer it as a button.
                if item.text.contains("Settings → AI") { Button("Open AI Settings") { SettingsController.shared.show(.ai) }.buttonStyle(.glass) }
                else if item.text.contains("Settings → Permissions") { Button("Open Permissions") { SettingsController.shared.show(.permissions) }.buttonStyle(.glass) }
                else if item.text.contains("Select Manage usage") { Button("Manage Usage") { NSWorkspace.shared.open(chatGPTUsage) }.buttonStyle(.glassProminent) }
            }
        default:
            Text(item.text).font(.body).textSelection(.enabled)
        }
    }
}

/// The Glide pointer mark, drawn natively so it stays crisp at any size.
struct GlideMark: View {
    var size: CGFloat
    var animating = false
    @State private var phase = false
    var body: some View {
        PointerShape()
            .fill(.tint)
            .frame(width: size * 0.68, height: size)
            .rotationEffect(.degrees(animating && phase ? -6 : 0))
            .offset(x: animating && phase ? -1.5 : 0, y: animating && phase ? -1.5 : 0)
            .animation(animating ? .easeInOut(duration: 0.8).repeatForever(autoreverses: true) : .default, value: phase)
            .onChange(of: animating, initial: true) { phase = animating }
    }
}

/// Classic arrow pointer, unit box 28x41.
struct PointerShape: Shape {
    func path(in r: CGRect) -> Path {
        let sx = r.width / 28, sy = r.height / 41
        func p(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: r.minX + x * sx, y: r.minY + y * sy) }
        var path = Path()
        path.move(to: p(1, 1))
        path.addLine(to: p(1, 33))
        path.addQuadCurve(to: p(2.6, 33.8), control: p(1, 35))
        path.addLine(to: p(10, 27.5))
        path.addLine(to: p(15.6, 39.6))
        path.addQuadCurve(to: p(17.7, 40.4), control: p(16.3, 41))
        path.addLine(to: p(21.6, 38.7))
        path.addQuadCurve(to: p(22.4, 36.6), control: p(23, 38))
        path.addLine(to: p(16.9, 24.6))
        path.addLine(to: p(26.5, 24.6))
        path.addQuadCurve(to: p(27.1, 23), control: p(28.4, 24.4))
        path.addLine(to: p(2.9, 0.3))
        path.addQuadCurve(to: p(1, 1), control: p(1, -1.2))
        path.closeSubpath()
        return path
    }
}

/// The Pebble mark as a template image, tinted like a system glyph.
struct BrandGlyph: View {
    var size: CGFloat
    var active = false
    private static let image: NSImage? = {
        guard let url = Bundle.main.url(forResource: "glyph", withExtension: "svg"), let img = NSImage(contentsOf: url) else { return nil }
        img.isTemplate = true
        return img
    }()
    var body: some View {
        Group {
            if let img = Self.image { Image(nsImage: img).resizable() } else { Circle() }
        }
        .frame(width: size, height: size)
        .foregroundStyle(active ? Color.accentColor : Color.secondary)
        .phaseAnimator(active ? [1.0, 0.55] : [1.0]) { v, p in v.opacity(p) } animation: { _ in .easeInOut(duration: 0.9) }
    }
}

/// Live microphone level as five bars, shown in place of the glyph while listening.
struct VoiceLevel: View {
    let level: Float
    private let weights: [CGFloat] = [0.45, 0.8, 1, 0.7, 0.4]
    var body: some View {
        TimelineView(.animation) { t in
            let phase = t.date.timeIntervalSinceReferenceDate * 9
            HStack(spacing: 2.5) {
                ForEach(0..<5, id: \.self) { i in
                    let wobble = 0.75 + 0.25 * sin(phase + Double(i) * 1.3)
                    let h = 4 + min(1, CGFloat(level) * 14) * 18 * weights[i] * wobble
                    Capsule().fill(Color.accentColor).frame(width: 3, height: h)
                }
            }
            .frame(width: 22, height: 24)
        }
        .accessibilityLabel("Listening")
    }
}
