import AppKit
import ApplicationServices

/// Reads the frontmost window's interactive elements over the Accessibility API, so the
/// model can act from a short text list instead of a screenshot.
enum AXReader {
    struct Snapshot {
        var app: String
        var title: String
        /// Window frame in global points, top-left origin.
        var window: CGRect?
        /// `{r, l, x, y, w, h}` per element, frames in global points.
        var elements: [[String: Any]]
    }

    /// Short role names keep the map small. Roles not listed are walked but not reported.
    private static let roles: [String: String] = [
        kAXButtonRole: "btn", "AXLink": "link", kAXTextFieldRole: "field", kAXTextAreaRole: "textarea",
        kAXCheckBoxRole: "check", kAXRadioButtonRole: "radio", kAXPopUpButtonRole: "popup", kAXComboBoxRole: "combo",
        kAXMenuButtonRole: "menu", kAXMenuItemRole: "menuitem", kAXSliderRole: "slider", kAXIncrementorRole: "stepper",
        kAXDisclosureTriangleRole: "toggle", "AXSwitch": "switch", "AXSearchField": "search",
    ]
    private static let attributes = [
        kAXRoleAttribute, kAXTitleAttribute, kAXDescriptionAttribute, "AXPlaceholderValue", kAXValueAttribute,
        kAXPositionAttribute, kAXSizeAttribute, kAXChildrenAttribute, kAXHelpAttribute,
    ] as CFArray

    /// At most `limit` elements, and at most `budget` seconds: a huge web page must not stall the turn.
    static func read(limit: Int = 40, budget: TimeInterval = 0.15) -> Snapshot? {
        guard AXIsProcessTrusted(), let pid = frontWindowOwner() else { return nil }
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, 0.25)
        // Electron apps build their accessibility tree only when asked.
        AXUIElementSetAttributeValue(app, "AXManualAccessibility" as CFString, kCFBooleanTrue)
        guard let window = element(app, kAXFocusedWindowAttribute) ?? elements(app, kAXWindowsAttribute).first else { return nil }
        let frame = rect(window)
        // Walk breadth-first, collecting more candidates than we keep. Long runs of same-role
        // siblings (a browser's tab strip, a long list) keep only their first few, so they
        // can't crowd out the rest of the window; the others only fill slots left over.
        var first: [[String: Any]] = []
        var extra: [[String: Any]] = []
        var siblings: [String: Int] = [:] // "parent#role" -> candidates seen so far
        var queue: [(node: AXUIElement, depth: Int, parent: Int)] = [(window, 0, -1)]
        var head = 0
        let deadline = Date().addingTimeInterval(budget)
        while head < queue.count, first.count < limit, first.count + extra.count < 300, head < 3000, Date() < deadline {
            let (node, depth, parent) = queue[head]
            let index = head
            head += 1
            var values: CFArray?
            guard AXUIElementCopyMultipleAttributeValues(node, attributes, AXCopyMultipleAttributeOptions(rawValue: 0), &values) == .success,
                  let v = values as? [AnyObject], v.count == 9 else { continue }
            if let role = string(v[0]), let short = roles[role], let f = rect(v[5], v[6]), f.width >= 4, f.height >= 4,
               frame.map({ $0.intersects(f) }) ?? true {
                let label = [v[1], v[2], v[3], v[4], v[8]].lazy.compactMap(string).first { !$0.isEmpty } ?? ""
                let item: [String: Any] = ["r": short, "l": String(label.prefix(60)), "x": f.minX, "y": f.minY, "w": f.width, "h": f.height]
                let key = "\(parent)#\(short)"
                siblings[key, default: 0] += 1
                if siblings[key]! <= 6 { first.append(item) } else { extra.append(item) }
            }
            // The batched read sometimes returns children as an error value: ask for them directly.
            let kids = CFGetTypeID(v[7]) == CFArrayGetTypeID() ? (v[7] as? [AXUIElement]) ?? [] : elements(node, kAXChildrenAttribute)
            if depth < 30 { queue.append(contentsOf: kids.map { ($0, depth + 1, index) }) }
        }
        let out = first + extra.prefix(max(0, limit - first.count))
        let name = NSRunningApplication(processIdentifier: pid)?.localizedName ?? ""
        return Snapshot(app: name, title: string(element: window, kAXTitleAttribute) ?? "", window: frame, elements: out)
    }

    /// Owner of the topmost normal window that isn't Glide's own panel or overlay.
    private static func frontWindowOwner() -> pid_t? {
        guard let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] else {
            return nil
        }
        let me = getpid()
        for w in list where (w[kCGWindowLayer as String] as? Int) == 0 {
            if let pid = w[kCGWindowOwnerPID as String] as? pid_t, pid != me { return pid }
        }
        return nil
    }

    // MARK: CF helpers. Accessibility values arrive as untyped CF objects; check the type first.

    private static func copy(_ e: AXUIElement, _ name: String) -> CFTypeRef? {
        var v: CFTypeRef?
        return AXUIElementCopyAttributeValue(e, name as CFString, &v) == .success ? v : nil
    }

    private static func element(_ e: AXUIElement, _ name: String) -> AXUIElement? {
        guard let v = copy(e, name), CFGetTypeID(v) == AXUIElementGetTypeID() else { return nil }
        return (v as! AXUIElement)
    }

    private static func elements(_ e: AXUIElement, _ name: String) -> [AXUIElement] {
        guard let v = copy(e, name), CFGetTypeID(v) == CFArrayGetTypeID() else { return [] }
        return (v as? [AXUIElement]) ?? []
    }

    private static func string(element e: AXUIElement, _ name: String) -> String? {
        copy(e, name).flatMap(string)
    }

    private static func string(_ v: AnyObject) -> String? {
        CFGetTypeID(v) == CFStringGetTypeID() ? (v as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) : nil
    }

    private static func rect(_ e: AXUIElement) -> CGRect? {
        guard let p = copy(e, kAXPositionAttribute), let s = copy(e, kAXSizeAttribute) else { return nil }
        return rect(p, s)
    }

    private static func rect(_ p: AnyObject, _ s: AnyObject) -> CGRect? {
        guard CFGetTypeID(p) == AXValueGetTypeID(), CFGetTypeID(s) == AXValueGetTypeID() else { return nil }
        var origin = CGPoint.zero
        var size = CGSize.zero
        guard AXValueGetValue(p as! AXValue, .cgPoint, &origin), AXValueGetValue(s as! AXValue, .cgSize, &size) else { return nil }
        return CGRect(origin: origin, size: size)
    }
}

/// Hash of a 32x20 grayscale thumbnail, quantized to 16 levels: identical for frames that
/// look the same (a blinking caret doesn't count), different when anything visible moves.
func frameHash(_ image: CGImage) -> String {
    let (w, h) = (32, 20)
    var pixels = [UInt8](repeating: 0, count: w * h)
    let drawn = pixels.withUnsafeMutableBytes { buf -> Bool in
        guard let ctx = CGContext(data: buf.baseAddress, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w,
                                  space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return false }
        ctx.interpolationQuality = .medium
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
        return true
    }
    guard drawn else { return "" }
    var hash: UInt64 = 0xcbf2_9ce4_8422_2325 // FNV-1a
    for p in pixels {
        hash = (hash ^ UInt64(p >> 4)) &* 0x100_0000_01b3
    }
    return String(hash, radix: 16)
}
