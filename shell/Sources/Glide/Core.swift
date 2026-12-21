import AppKit
import CGlideCore
import ScreenCaptureKit

/// Bridge to the Rust core. Commands go in as JSON; events come back on the main thread.
final class Core {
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
        }, { ctx in
            guard let ctx else { return nil } // the core reports a null capture as an error
            let core = Unmanaged<Core>.fromOpaque(ctx).takeUnretainedValue()
            return strdup(core.captureJSON())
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
    private func captureJSON() -> String {
        let sem = DispatchSemaphore(value: 0)
        var result = #"{"error":"capture failed"}"#
        Task.detached {
            result = await self.capture()
            sem.signal()
        }
        sem.wait()
        return result
    }

    private func capture() async -> String {
        guard CGPreflightScreenCaptureAccess() else {
            return #"{"error":"Glide can’t see your screen. Allow Screen Recording in Settings → Permissions."}"#
        }
        let id: CGDirectDisplayID? = await MainActor.run {
            let mouse = NSEvent.mouseLocation
            guard let screen = NSScreen.screens.first(where: { $0.frame.contains(mouse) }) ?? NSScreen.main else { return nil }
            self.captureScreen = screen
            return screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? CGDirectDisplayID
        }
        guard let id else { return Self.json(["error": "No display to capture."]) }
        do {
            let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
            guard let display = content.displays.first(where: { $0.displayID == id }) else { return #"{"error":"display not found"}"# }
            let mine = content.applications.filter { $0.processID == getpid() }
            let filter = SCContentFilter(display: display, excludingApplications: mine, exceptingWindows: [])
            let bounds = CGDisplayBounds(id) // global points, top-left origin
            let scale = min(1, 960 / bounds.width) // at most 960 px wide: keeps screenshot tokens under free-tier TPM limits
            let config = SCStreamConfiguration()
            config.width = Int(bounds.width * scale)
            config.height = Int(bounds.height * scale)
            config.showsCursor = false
            let image = try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: config)
            let rep = NSBitmapImageRep(cgImage: image)
            guard let jpeg = rep.representation(using: .jpeg, properties: [.compressionFactor: 0.55]) else { return #"{"error":"encode failed"}"# }
            let out: [String: Any] = [
                "data": jpeg.base64EncodedString(), "w": image.width, "h": image.height,
                "x": bounds.origin.x, "y": bounds.origin.y, "width": bounds.width, "height": bounds.height,
            ]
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
