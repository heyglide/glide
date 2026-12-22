import AppKit
import Observation
import SwiftUI

struct Shortcut: Codable, Equatable { var keyCode: UInt32; var modifiers: UInt32; var display: String }
struct Override: Codable, Equatable { var model: String?; var baseUrl: String?; var format: String?; var thinking: String? }
struct Usage: Codable, Equatable { var input: Int; var output: Int; var sessions: Int; var seconds: Int }

struct Settings: Codable, Equatable {
    var onboarded = false
    var shortcut = Shortcut(keyCode: 49, modifiers: 0x1000, display: "⌃Space")
    var provider = "openrouter"
    var providers: [String: Override] = [:]
    var customInstructions = ""
    var actionSpeed = "balanced"
    var mouseSpeed = 1.0
    var confirmSensitive = true
    var maxSteps = 25
    var sessionTokenLimit = 0
    var panelPosition = "center"
    var voiceLocale = ""
    var speak = true
    var voice = ""
    var usage: [String: Usage] = [:]
    var agentHostId = ""
    var chatgptClientId = ""
}

struct ProviderInfo: Codable, Identifiable, Hashable {
    var id: String; var name: String; var baseUrl: String; var format: String; var model: String; var keyUrl: String; var hint: String; var needsKey: Bool
}

struct FeedItem: Identifiable, Equatable { let id = UUID(); var from: String; var text: String }

struct Annotation: Identifiable {
    let id = UUID()
    var shape: String, x: CGFloat, y: CGFloat, w: CGFloat, h: CGFloat
    var toX: CGFloat?, toY: CGFloat?
    var text: String?, color: Color?, background: Color?
    var points: [CGPoint] = []
    /// Hit area for the remove button, in overlay coordinates.
    var bounds: CGRect {
        switch shape {
        case "arrow": return CGRect(x: min(x, toX ?? x), y: min(y, toY ?? y), width: abs((toX ?? x) - x), height: abs((toY ?? y) - y)).insetBy(dx: -16, dy: -16)
        case "note": return CGRect(x: x, y: y, width: 300, height: 64)
        case "pointer": return CGRect(x: x - 16, y: y - 16, width: 32, height: 32)
        case "freehand":
            let xs = points.map(\.x), ys = points.map(\.y)
            return CGRect(x: xs.min() ?? x, y: ys.min() ?? y, width: (xs.max() ?? x) - (xs.min() ?? x), height: (ys.max() ?? y) - (ys.min() ?? y)).insetBy(dx: -14, dy: -14)
        default: let rw = max(w, 56) / 2 + 14, rh = max(h, 36) / 2 + 12; return CGRect(x: x - rw, y: y - rh, width: rw * 2, height: rh * 2)
        }
    }
}

private let decoder: JSONDecoder = { let d = JSONDecoder(); d.keyDecodingStrategy = .convertFromSnakeCase; return d }()

@MainActor @Observable
final class AppModel {
    static let shared = AppModel()

    // Agent
    var status = "idle"
    var label = ""
    var feed: [FeedItem] = []
    var tokens = 0
    var startedAt: Date?
    var isRunning: Bool { ["looking", "thinking", "acting", "paused", "confirm", "usage"].contains(status) }
    var isAsking: Bool { status == "confirm" || status == "usage" }

    // Panel
    var draft = ""
    var listening = false
    var voiceLevel: Float = 0

    // Overlay
    var annotations: [Annotation] = []
    var cursor: CGPoint?
    var cursorMs = 0.0
    var cursorVisible = false
    var ripples: [UUID: CGPoint] = [:]
    var hoveredAnnotation: UUID?

    // Settings
    var settingsPane: SettingsPane = .general
    var settings = Settings()
    var keys: [String: String] = [:]
    var catalog: [ProviderInfo] = []

    func load() {
        guard let d = Core.shared.call("settings") as? [String: Any], let data = try? JSONSerialization.data(withJSONObject: d) else { return }
        struct Payload: Decodable { var settings: Settings; var keys: [String: String]; var catalog: [ProviderInfo] }
        if let p = try? decoder.decode(Payload.self, from: data) { settings = p.settings; keys = p.keys; catalog = p.catalog }
    }

    /// Patch settings with snake_case keys, e.g. ["action_speed": "fast"].
    func set(_ patch: [String: Any]) {
        guard let d = Core.shared.call("set_settings", ["patch": patch]), let data = try? JSONSerialization.data(withJSONObject: d) else { return }
        if let s = try? decoder.decode(Settings.self, from: data) { settings = s }
    }

    func setOverride(_ id: String, _ patch: [String: String]) {
        var all: [String: Any] = [:]
        for (k, o) in settings.providers { all[k] = ["model": o.model as Any, "base_url": o.baseUrl as Any, "format": o.format as Any, "thinking": o.thinking as Any].compactMapValues { $0 is NSNull ? nil : $0 } }
        var mine = (all[id] as? [String: Any]) ?? [:]
        for (k, v) in patch { mine[k] = v }
        all[id] = mine
        set(["providers": all])
    }

    func setKey(_ id: String, _ key: String) {
        if let k = Core.shared.call("set_key", ["provider": id, "key": key]) as? [String: String] { keys = k }
    }

    func info(_ id: String) -> ProviderInfo? { catalog.first { $0.id == id } }

    // MARK: Events from the core

    func handle(_ e: [String: Any]) {
        switch e["type"] as? String {
        case "state":
            let s = e["status"] as? String ?? "idle"
            if !isRunning && ["looking", "thinking", "acting"].contains(s) { startedAt = .now; tokens = 0 }
            withAnimation(.smooth) { status = s; label = e["label"] as? String ?? "" }
            if s == "confirm" { Speaker.shared.speak(label) }
        case "say":
            if e["from"] as? String == "glide" { Speaker.shared.speak(e["text"] as? String ?? "") }
            withAnimation(.smooth) { feed.append(FeedItem(from: e["from"] as? String ?? "glide", text: e["text"] as? String ?? "")) }
            if feed.count > 30 { feed.removeFirst(feed.count - 30) }
        case "usage": tokens = e["tokens"] as? Int ?? tokens
        case "end":
            withAnimation(.smooth) {
                if let err = e["error"] as? String { feed.append(FeedItem(from: "error", text: err)) }
                else if let s = e["summary"] as? String, !s.isEmpty { feed.append(FeedItem(from: "final", text: s)) }
            }
            load() // refresh usage
        case "cursor":
            cursorMs = Double(e["ms"] as? Int ?? 300)
            let p = CGPoint(x: num(e["x"]), y: num(e["y"]))
            if !cursorVisible { cursor = p; cursorMs = 0 }
            withAnimation(.timingCurve(0.22, 0.8, 0.2, 1, duration: cursorMs / 1000)) { cursor = p; cursorVisible = true }
        case "cursor_hide":
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.4) { if !self.isRunning { withAnimation(.easeOut(duration: 0.3)) { self.cursorVisible = false } } }
        case "ripple":
            let id = UUID()
            ripples[id] = CGPoint(x: num(e["x"]), y: num(e["y"]))
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.7) { self.ripples[id] = nil }
        case "annotate":
            let a = Annotation(shape: e["shape"] as? String ?? "circle", x: num(e["x"]), y: num(e["y"]), w: num(e["w"]), h: num(e["h"]),
                               toX: (e["to_x"] as? NSNumber).map { CGFloat($0.doubleValue) }, toY: (e["to_y"] as? NSNumber).map { CGFloat($0.doubleValue) },
                               text: e["text"] as? String, color: (e["color"] as? String).flatMap(Color.init(hex:)), background: (e["background"] as? String).flatMap(Color.init(hex:)))
            var drawn = a
            drawn.points = (e["points"] as? [[NSNumber]] ?? []).compactMap { $0.count == 2 ? CGPoint(x: $0[0].doubleValue, y: $0[1].doubleValue) : nil }
            withAnimation(.bouncy) { annotations.append(drawn) }
            if let s = (e["seconds"] as? NSNumber)?.doubleValue, s > 0 {
                DispatchQueue.main.asyncAfter(deadline: .now() + s) { withAnimation(.easeOut(duration: 0.4)) { self.annotations.removeAll { $0.id == drawn.id } } }
            }
        case "clear": withAnimation(.easeOut(duration: 0.2)) { annotations.removeAll() }
        default: break
        }
    }

    private func num(_ v: Any?) -> CGFloat { CGFloat((v as? NSNumber)?.doubleValue ?? 0) }

    // MARK: Actions

    func submit(_ text: String? = nil) {
        let t = (text ?? draft).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty else { return }
        Speaker.shared.stop()
        if !isRunning { feed.removeAll(); status = "idle" }
        draft = ""
        Core.shared.call("run", ["text": t])
        PanelController.shared.yieldFocus()
    }
    func stop() { Core.shared.call("stop"); Speaker.shared.stop() }

    /// Forget earlier tasks so the next one starts fresh.
    func clearSession() {
        Core.shared.call("clear_session")
        withAnimation(.smooth) { feed.removeAll() }
    }
    func answer(_ yes: Bool) {
        if status == "usage" { Core.shared.call(yes ? "continue" : "stop") } else { Core.shared.call("confirm", ["ok": yes]) }
        withAnimation(.smooth) { status = "acting" }
    }
}

extension Color {
    init?(hex: String) {
        var s = hex.trimmingCharacters(in: .whitespaces)
        if s.hasPrefix("#") { s.removeFirst() }
        guard s.count == 6, let v = UInt32(s, radix: 16) else { return nil }
        self.init(red: Double((v >> 16) & 0xFF) / 255, green: Double((v >> 8) & 0xFF) / 255, blue: Double(v & 0xFF) / 255)
    }
}
