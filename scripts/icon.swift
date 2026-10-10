import AppKit
import Foundation

// Generate Starlight's vector app icon (a cut-glass star on a whitish dawn sky) at every macOS icon size.
let output = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
func drawIcon(size: Int, to url: URL) throws {
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: size, pixelsHigh: size, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    let scale = CGFloat(size) / 1024
    let transform = AffineTransform(scale: scale)
    (transform as NSAffineTransform).concat()
    let tileRect = NSRect(x: 70, y: 70, width: 884, height: 884)
    let tile = NSBezierPath(roundedRect: tileRect, xRadius: 204, yRadius: 204)
    func hex(_ value: Int, _ alpha: CGFloat = 1) -> NSColor {
        NSColor(deviceRed: CGFloat((value >> 16) & 0xFF) / 255, green: CGFloat((value >> 8) & 0xFF) / 255,
                blue: CGFloat(value & 0xFF) / 255, alpha: alpha)
    }
    // A whitish dawn: the faintest periwinkle overhead warming to peach below.
    NSGradient(colors: [hex(0xFFE3D3), hex(0xFFF3EC), hex(0xFBF7FF), hex(0xE6E9FF)],
               atLocations: [0, 0.38, 0.66, 1], colorSpace: .deviceRGB)!.draw(in: tile, angle: 90)
    NSGraphicsContext.saveGraphicsState()
    tile.addClip()
    let center = NSPoint(x: 512, y: 512)
    func radial(_ colors: [NSColor], _ stops: [CGFloat], radius: CGFloat) {
        var locations = stops
        NSGradient(colors: colors, atLocations: &locations, colorSpace: .deviceRGB)!
            .draw(fromCenter: center, radius: 0, toCenter: center, radius: radius, options: [])
    }
    func polar(_ degrees: CGFloat, _ radius: CGFloat) -> NSPoint {
        NSPoint(x: center.x + cos(degrees * .pi / 180) * radius, y: center.y + sin(degrees * .pi / 180) * radius)
    }
    // The star's own light on the morning air.
    radial([hex(0xFFFFFF, 0.95), hex(0xC9CFFF, 0.38), hex(0xC9CFFF, 0)], [0, 0.45, 1], radius: 400)
    // (direction, length, lit tint, shaded tint): faint iridescence, as light splits in glass.
    let arms: [(CGFloat, CGFloat, Int, Int)] = [
        (90, 340, 0xDDF0FF, 0x5C8FF0), (45, 196, 0xFFEAF8, 0xB98BE8), (0, 316, 0xFFE4F2, 0x8E7BEA), (-45, 196, 0xDDFBF5, 0x5FB6D8),
        (-90, 340, 0xD3F2FF, 0x4E86D6), (-135, 196, 0xFFF2D6, 0x7FA6EC), (180, 316, 0xFFEFCC, 0x6FA0F2), (135, 196, 0xEDE6FF, 0x86B4F6),
    ]
    let waist: CGFloat = 80
    let outline = NSBezierPath()
    for (index, arm) in arms.enumerated() {
        let before = polar(arm.0 + 22.5, waist), after = polar(arm.0 - 22.5, waist)
        if index == 0 { outline.move(to: before) } else { outline.line(to: before) }
        outline.line(to: polar(arm.0, arm.1)); outline.line(to: after)
    }
    outline.close()
    // A soft coloured shadow lifts the glass off the pale ground.
    NSGraphicsContext.saveGraphicsState()
    let lift = NSShadow()
    lift.shadowColor = hex(0x6E7BE0, 0.55)
    lift.shadowBlurRadius = 46 * scale
    lift.shadowOffset = NSSize(width: 0, height: -14 * scale)
    lift.set()
    hex(0xBFC8FF).setFill()
    outline.fill()
    NSGraphicsContext.restoreGraphicsState()
    for arm in arms {
        let tip = polar(arm.0, arm.1)
        // Light comes from the upper left, so the facet turned toward it is the bright one.
        for side in [CGFloat(1), -1] {
            let facet = NSBezierPath()
            facet.move(to: center); facet.line(to: polar(arm.0 + side * 22.5, waist)); facet.line(to: tip); facet.close()
            let lit = cos((arm.0 + side * 60 - 135) * .pi / 180) > 0
            NSGraphicsContext.saveGraphicsState()
            facet.addClip()
            NSGradient(colors: lit ? [NSColor.white, hex(arm.2), hex(arm.2)] : [hex(arm.2), hex(arm.3), hex(arm.3)])!
                .draw(from: center, to: tip, options: [.drawsAfterEndingLocation])
            NSGraphicsContext.restoreGraphicsState()
        }
        let ridge = NSBezierPath()
        ridge.move(to: center); ridge.line(to: tip)
        ridge.lineWidth = 3
        NSColor.white.withAlphaComponent(0.9).setStroke()
        ridge.stroke()
        let seam = NSBezierPath()
        seam.move(to: center); seam.line(to: polar(arm.0 + 22.5, waist))
        seam.lineWidth = 2
        NSColor.white.withAlphaComponent(0.55).setStroke()
        seam.stroke()
    }
    outline.lineWidth = 3
    outline.lineJoinStyle = .miter
    NSColor.white.withAlphaComponent(0.95).setStroke()
    outline.stroke()
    // The heart of the jewel burns white.
    radial([NSColor.white, NSColor.white.withAlphaComponent(0.85), NSColor.white.withAlphaComponent(0)], [0, 0.3, 1], radius: 96)
    NSGraphicsContext.restoreGraphicsState()
    hex(0xFFFFFF, 0.7).setStroke()
    tile.lineWidth = 5
    tile.stroke()
    NSGraphicsContext.restoreGraphicsState()
    try rep.representation(using: .png, properties: [:])!.write(to: url)
}
for size in [16, 32, 128, 256, 512] {
    try drawIcon(size: size, to: output.appendingPathComponent("icon_\(size)x\(size).png"))
    try drawIcon(size: size * 2, to: output.appendingPathComponent("icon_\(size)x\(size)@2x.png"))
}
