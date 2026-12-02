// Renders the Inset app icon and writes an .iconset folder.
// usage: swift scripts/make-icon.swift <output.iconset>
import AppKit

let out = URL(fileURLWithPath: CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "AppIcon.iconset")
try? FileManager.default.removeItem(at: out)
try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)

func color(_ hex: UInt32, _ a: CGFloat = 1) -> NSColor {
    NSColor(srgbRed: CGFloat((hex >> 16) & 0xff) / 255, green: CGFloat((hex >> 8) & 0xff) / 255,
            blue: CGFloat(hex & 0xff) / 255, alpha: a)
}

func render(_ px: Int) -> NSBitmapImageRep {
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: px, pixelsHigh: px, bitsPerSample: 8,
                               samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                               colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    let ctx = NSGraphicsContext.current!.cgContext
    let s = CGFloat(px) / 1024
    ctx.scaleBy(x: s, y: s)

    // Squircle-ish tile on the standard macOS icon grid (824pt inside 1024).
    let tile = NSRect(x: 100, y: 100, width: 824, height: 824)
    let tilePath = NSBezierPath(roundedRect: tile, xRadius: 186, yRadius: 186)
    NSGraphicsContext.saveGraphicsState()
    let shadow = NSShadow()
    shadow.shadowColor = NSColor.black.withAlphaComponent(0.35)
    shadow.shadowOffset = NSSize(width: 0, height: -12)
    shadow.shadowBlurRadius = 28
    shadow.set()
    color(0x1a1b44).setFill()
    tilePath.fill()
    NSGraphicsContext.restoreGraphicsState()
    NSGradient(starting: color(0x34379a), ending: color(0x101130))!.draw(in: tilePath, angle: -90)

    // The "editor" screen with a few code lines.
    let screen = NSRect(x: 196, y: 262, width: 632, height: 500)
    let screenPath = NSBezierPath(roundedRect: screen, xRadius: 44, yRadius: 44)
    color(0xffffff, 0.10).setFill()
    screenPath.fill()
    color(0xffffff, 0.28).setStroke()
    screenPath.lineWidth = 10
    screenPath.stroke()

    let lines: [(CGFloat, CGFloat, CGFloat)] = [(250, 676, 220), (290, 620, 300), (290, 564, 170), (250, 508, 260)]
    for (x, y, w) in lines {
        color(0xffffff, 0.38).setFill()
        NSBezierPath(roundedRect: NSRect(x: x, y: y, width: w, height: 22), xRadius: 11, yRadius: 11).fill()
    }

    // The floating PiP window, overlapping the corner of the screen.
    let pip = NSRect(x: 486, y: 196, width: 384, height: 216)
    let pipPath = NSBezierPath(roundedRect: pip, xRadius: 34, yRadius: 34)
    NSGraphicsContext.saveGraphicsState()
    let ps = NSShadow()
    ps.shadowColor = NSColor.black.withAlphaComponent(0.45)
    ps.shadowOffset = NSSize(width: 0, height: -10)
    ps.shadowBlurRadius = 30
    ps.set()
    color(0xff5a4a).setFill()
    pipPath.fill()
    NSGraphicsContext.restoreGraphicsState()
    NSGradient(starting: color(0xffa24a), ending: color(0xff3d6e))!.draw(in: pipPath, angle: -45)

    // Play glyph.
    let cx = pip.midX + 8, cy = pip.midY, r: CGFloat = 58
    let tri = NSBezierPath()
    tri.move(to: NSPoint(x: cx - r * 0.55, y: cy + r * 0.8))
    tri.line(to: NSPoint(x: cx + r * 0.85, y: cy))
    tri.line(to: NSPoint(x: cx - r * 0.55, y: cy - r * 0.8))
    tri.close()
    tri.lineJoinStyle = .round
    tri.lineWidth = 16
    NSColor.white.setFill()
    NSColor.white.setStroke()
    tri.fill()
    tri.stroke()

    NSGraphicsContext.restoreGraphicsState()
    return rep
}

let sizes: [(String, Int)] = [
    ("icon_16x16", 16), ("icon_16x16@2x", 32), ("icon_32x32", 32), ("icon_32x32@2x", 64),
    ("icon_128x128", 128), ("icon_128x128@2x", 256), ("icon_256x256", 256), ("icon_256x256@2x", 512),
    ("icon_512x512", 512), ("icon_512x512@2x", 1024),
]
for (name, px) in sizes {
    let data = render(px).representation(using: .png, properties: [:])!
    try data.write(to: out.appendingPathComponent("\(name).png"))
}
print("wrote \(out.path)")
