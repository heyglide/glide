import AppKit
// usage: dmg-background.swift out.png scale
// The 660x420 pt picture behind the icons in the installer window. Icon positions are in scripts/dmg-settings.py.
let out = CommandLine.arguments[1], scale = Int(CommandLine.arguments[2])!
let w = 660, h = 420
let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: w * scale, pixelsHigh: h * scale, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
rep.size = NSSize(width: w, height: h)
NSGraphicsContext.saveGraphicsState()
NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)

func color(_ hex: Int, _ alpha: CGFloat = 1) -> NSColor {
    NSColor(srgbRed: CGFloat(hex >> 16 & 255) / 255, green: CGFloat(hex >> 8 & 255) / 255, blue: CGFloat(hex & 255) / 255, alpha: alpha)
}
func text(_ s: String, _ font: NSFont, _ c: NSColor, top: CGFloat) {
    let a = NSAttributedString(string: s, attributes: [.font: font, .foregroundColor: c])
    a.draw(at: NSPoint(x: (CGFloat(w) - a.size().width) / 2, y: CGFloat(h) - top - a.size().height))
}

// The icon's own tile and glass colors.
let all = NSRect(x: 0, y: 0, width: w, height: h)
NSGradient(starting: color(0xF7F9FD), ending: color(0xDDE6F5))!.draw(in: all, angle: -90)
NSGradient(colors: [color(0x7FD0FF, 0.45), color(0x7FD0FF, 0)])!.draw(fromCenter: NSPoint(x: 180, y: 215), radius: 0, toCenter: NSPoint(x: 180, y: 215), radius: 210, options: [])

text("Drag Glide into Applications", .systemFont(ofSize: 24, weight: .semibold), color(0x0E1B3D), top: 44)

// Arrow between the two icons.
let arrow = NSBezierPath()
arrow.move(to: NSPoint(x: 288, y: 215)); arrow.line(to: NSPoint(x: 368, y: 215))
arrow.move(to: NSPoint(x: 350, y: 233)); arrow.line(to: NSPoint(x: 369, y: 215)); arrow.line(to: NSPoint(x: 350, y: 197))
arrow.lineWidth = 6; arrow.lineCapStyle = .round; arrow.lineJoinStyle = .round
color(0x3D8BFF).setStroke(); arrow.stroke()

let small = NSFont.systemFont(ofSize: 12.5), gray = color(0x4A5878)
text("If macOS blocks the first launch, open System Settings → Privacy & Security", small, gray, top: 346)
text("and click Open Anyway. Updates install inside Glide after that.", small, gray, top: 364)

NSGraphicsContext.restoreGraphicsState()
try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: out))
