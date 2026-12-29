// Draws the app icon. Run from the repo root:
//   swift scripts/make-icon.swift
import AppKit

func color(_ hex: Int, _ alpha: CGFloat = 1) -> NSColor {
    NSColor(srgbRed: CGFloat((hex >> 16) & 0xFF) / 255, green: CGFloat((hex >> 8) & 0xFF) / 255,
            blue: CGFloat(hex & 0xFF) / 255, alpha: alpha)
}

func polygon(_ points: [(CGFloat, CGFloat)]) -> NSBezierPath {
    let path = NSBezierPath()
    path.move(to: NSPoint(x: points[0].0, y: points[0].1))
    for point in points.dropFirst() { path.line(to: NSPoint(x: point.0, y: point.1)) }
    path.close()
    return path
}

/// A band of water with `crests` waves, filled down to the bottom edge.
func water(height: CGFloat, swell: CGFloat, crests: CGFloat, shift: CGFloat) -> NSBezierPath {
    let path = NSBezierPath()
    path.move(to: NSPoint(x: 100, y: 100))
    for x in stride(from: CGFloat(100), through: 924, by: 4) {
        path.line(to: NSPoint(x: x, y: height + swell * sin((x - 100) / 824 * crests * 2 * .pi + shift)))
    }
    path.line(to: NSPoint(x: 924, y: 100))
    path.close()
    return path
}

/// Everything is laid out on a 1024 point canvas.
func draw() {
    let tile = NSBezierPath(roundedRect: NSRect(x: 100, y: 100, width: 824, height: 824), xRadius: 186, yRadius: 186)

    NSGraphicsContext.saveGraphicsState()
    let shadow = NSShadow()
    shadow.shadowColor = color(0x000000, 0.35)
    shadow.shadowOffset = NSSize(width: 0, height: -12)
    shadow.shadowBlurRadius = 24
    shadow.set()
    color(0x261B33).setFill()
    tile.fill()
    NSGraphicsContext.restoreGraphicsState()

    tile.addClip()
    NSGradient(starting: color(0x1A1228), ending: color(0x4A3170))!.draw(in: tile, angle: 90)

    // Beams from the lamp.
    for beam in [polygon([(512, 668), (100, 830), (100, 560)]), polygon([(512, 668), (924, 830), (924, 560)])] {
        color(0xFFD27A, 0.26).setFill()
        beam.fill()
    }

    // Tower, with two coral stripes clipped to its shape.
    let tower = polygon([(406, 250), (618, 250), (574, 600), (450, 600)])
    color(0xFFF4E8).setFill()
    tower.fill()
    NSGraphicsContext.saveGraphicsState()
    tower.addClip()
    color(0xFF7A59).setFill()
    NSRect(x: 380, y: 332, width: 264, height: 76).fill()
    NSRect(x: 380, y: 478, width: 264, height: 68).fill()
    NSGraphicsContext.restoreGraphicsState()

    // Gallery, lamp room and roof.
    color(0xFFF4E8).setFill()
    NSBezierPath(roundedRect: NSRect(x: 418, y: 592, width: 188, height: 34), xRadius: 12, yRadius: 12).fill()
    color(0xFFB443).setFill()
    NSRect(x: 452, y: 626, width: 120, height: 92).fill()
    color(0xFFF0C2).setFill()
    NSBezierPath(ovalIn: NSRect(x: 481, y: 641, width: 62, height: 62)).fill()
    color(0xFF7A59).setFill()
    polygon([(432, 718), (592, 718), (512, 800)]).fill()
    NSBezierPath(ovalIn: NSRect(x: 497, y: 784, width: 30, height: 30)).fill()

    color(0x9D8CFF).setFill()
    water(height: 318, swell: 24, crests: 2.5, shift: 0.6).fill()
    color(0x2EC4A0).setFill()
    water(height: 246, swell: 26, crests: 2, shift: 3.4).fill()
}

func png(pixels: Int) -> Data {
    let bitmap = NSBitmapImageRep(
        bitmapDataPlanes: nil, pixelsWide: pixels, pixelsHigh: pixels, bitsPerSample: 8,
        samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
        bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: bitmap)
    let scale = NSAffineTransform()
    scale.scale(by: CGFloat(pixels) / 1024)
    scale.concat()
    draw()
    NSGraphicsContext.restoreGraphicsState()
    return bitmap.representation(using: .png, properties: [:])!
}

let files = FileManager.default
let iconset = files.temporaryDirectory.appendingPathComponent("Harbor-\(UUID().uuidString).iconset")
try files.createDirectory(at: iconset, withIntermediateDirectories: true)
for size in [16, 32, 128, 256, 512] {
    try png(pixels: size).write(to: iconset.appendingPathComponent("icon_\(size)x\(size).png"))
    try png(pixels: size * 2).write(to: iconset.appendingPathComponent("icon_\(size)x\(size)@2x.png"))
}
let output = "Sources/Harbor/Resources/AppIcon.icns"
try files.createDirectory(atPath: "Sources/Harbor/Resources", withIntermediateDirectories: true)
let iconutil = try Process.run(URL(fileURLWithPath: "/usr/bin/iconutil"), arguments: ["-c", "icns", iconset.path, "-o", output])
iconutil.waitUntilExit()
try files.removeItem(at: iconset)
print(iconutil.terminationStatus == 0 ? "Wrote \(output)" : "iconutil failed")
