import AppKit
import CGlideCore
import ScreenCaptureKit

/// Bridge to the Rust core. Commands go in as JSON; events come back on the main thread.
final class Core: @unchecked Sendable { // a process-wide bridge; state it mutates is touched on the main actor
    static let shared = Core()
    var onEvent: (([String: Any]) -> Void)?
    /// Screen of the last capture, so the overlay can follow it.
    private(set) var captureScreen: NSScreen?

    func start() {
        let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("Glide").path
        let ctx = Unmanaged.passUnretained(self).toOpaque()
        glide_init(dir, { json, ctx in
            guard let json, let ctx else { return }
            let core = Unmanaged<Core>.fromOpaque(ctx).takeUnretainedValue()
            let data = Data(String(cString: json).utf8)
            guard let event = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else { return }
            DispatchQueue.main.async { core.onEvent?(event) }
        }, { ctx, full in
            guard let ctx else { return nil } // the core reports a null capture as an error
            let core = Unmanaged<Core>.fromOpaque(ctx).takeUnretainedValue()
            return strdup(core.captureJSON(full: full != 0))
        }, ctx)
    }

    /// Synchronous call. Use `callAsync` for commands that touch the network.
    @discardableResult
    func call(_ cmd: String, _ args: [String: Any] = [:]) -> Any? {
        var req = args
        req["cmd"] = cmd
        guard let data = try? JSONSerialization.data(withJSONObject: req), let s = String(data: data, encoding: .utf8) else { return nil }
        guard let out = glide_call(s) else { return nil }
        defer { glide_free(out) }
        return try? JSONSerialization.jsonObject(with: Data(String(cString: out).utf8), options: .fragmentsAllowed)
    }

    func callAsync(_ cmd: String, _ args: [String: Any] = [:]) async -> Result<Any, CoreError> {
        await withCheckedContinuation { cont in
            DispatchQueue.global(qos: .userInitiated).async {
                let r = self.call(cmd, args)
                if let d = r as? [String: Any], let e = d["error"] as? String { cont.resume(returning: .failure(CoreError(message: e))) }
                else { cont.resume(returning: .success(r ?? NSNull())) }
            }
        }
    }

    // MARK: Screen capture (ScreenCaptureKit, Glide's own windows excluded)

    /// Called on the core's worker thread. Blocks until the capture finishes.
    private func captureJSON(full: Bool) -> String {
        let sem = DispatchSemaphore(value: 0)
        var result = #"{"error":"capture failed"}"#
        Task.detached {
            result = await self.capture(full: full)
            sem.signal()
        }
        sem.wait()
        return result
    }

    /// The active window (or the whole display when `full`), its elements and a frame hash.
    private func capture(full: Bool) async -> String {
        guard Permissions.screen == .granted else {
            return #"{"error":"Glide can’t see your screen. Allow Screen Recording in Settings → Permissions."}"#
        }
        let ax = AXReader.read()
        let id: CGDirectDisplayID? = await MainActor.run {
            // The display under the active window, else the one under the mouse.
            var target: CGDirectDisplayID = 0
            var count: UInt32 = 0
            if let w = ax?.window { CGGetDisplaysWithPoint(CGPoint(x: w.midX, y: w.midY), 1, &target, &count) }
            let screens = NSScreen.screens
            let number = { (s: NSScreen) in s.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? CGDirectDisplayID }
            let mouse = NSEvent.mouseLocation
            guard let screen = (count > 0 ? screens.first { number($0) == target } : nil)
                ?? screens.first(where: { $0.frame.contains(mouse) }) ?? NSScreen.main else { return nil }
            self.captureScreen = screen
            return number(screen)
        }
        guard let id else { return Self.json(["error": "No display to capture."]) }
        do {
            let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
            guard let display = content.displays.first(where: { $0.displayID == id }) else { return #"{"error":"display not found"}"# }
            let mine = content.applications.filter { $0.processID == getpid() }
            let filter = SCContentFilter(display: display, excludingApplications: mine, exceptingWindows: [])
            let bounds = CGDisplayBounds(id) // global points, top-left origin
            // Crop to the active window: fewer pixels, fewer tokens. Tiny or off-screen windows get the whole display.
            var region = bounds
            if !full, let w = ax?.window?.intersection(bounds), w.width >= 200, w.height >= 120 { region = w.integral }
            let scale = min(1, 960 / region.width) // at most 960 px wide: keeps screenshot tokens under free-tier TPM limits
            let config = SCStreamConfiguration()
            config.sourceRect = region.offsetBy(dx: -bounds.minX, dy: -bounds.minY) // display-local points
            config.width = Int(region.width * scale)
            config.height = Int(region.height * scale)
            config.showsCursor = false
            let image = try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: config)
            let rep = NSBitmapImageRep(cgImage: image)
            guard let jpeg = rep.representation(using: .jpeg, properties: [.compressionFactor: 0.55]) else { return #"{"error":"encode failed"}"# }
            var out: [String: Any] = [
                "data": jpeg.base64EncodedString(), "w": image.width, "h": image.height,
                "x": region.minX, "y": region.minY, "width": region.width, "height": region.height,
                "sx": bounds.minX, "sy": bounds.minY, "hash": frameHash(image),
            ]
            if let ax { out["ui"] = ["app": ax.app, "title": ax.title, "elements": ax.elements] }
            return Self.json(out)
        } catch {
            return Self.json(["error": "Screen capture failed: \(error.localizedDescription)"])
        }
    }

    /// JSON text for the core, never crashing: falls back to a fixed error.
    private static func json(_ object: [String: Any]) -> String {
        guard let data = try? JSONSerialization.data(withJSONObject: object), let s = String(data: data, encoding: .utf8) else {
            return #"{"error":"capture could not be encoded"}"#
        }
        return s
    }
}

struct CoreError: Error { let message: String }
