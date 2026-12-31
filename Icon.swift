import AppKit

// Vector artwork in a 1024-unit square, with a transparent macOS margin.
func draw(pixels: Int) {
    let tile = NSBezierPath(roundedRect: NSRect(x: 88, y: 88, width: 848, height: 848),
                            xRadius: 190, yRadius: 190)
    NSGradient(starting: NSColor(white: 0.16, alpha: 1),
               ending: NSColor(white: 0.025, alpha: 1))!.draw(in: tile, angle: -90)
    NSColor(white: 0.24, alpha: 1).setStroke()
    tile.lineWidth = 4
    tile.stroke()
    // Skillissuelab's Ink mark, in its original 24-unit SVG coordinates.
    let unit: CGFloat = 34
    func point(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
        CGPoint(x: 512 + (x - 12) * unit, y: 512 - (y - 12) * unit)
    }
    let bubble = NSBezierPath()
    bubble.move(to: point(4, 4))
    for p in [point(20, 4), point(20, 17), point(16, 17), point(16, 21),
              point(11, 17), point(4, 17)] { bubble.line(to: p) }
    bubble.close()
    bubble.lineJoinStyle = .round
    bubble.lineWidth = max(0.55 * unit, 1024 / CGFloat(pixels))
    NSColor.white.setStroke()
    bubble.stroke()
    NSColor(srgbRed: 236/255, green: 48/255, blue: 19/255, alpha: 1).setFill()
    NSRect(origin: point(10, 12.5), size: NSSize(width: 4*unit, height: 4*unit)).fill()
}

for base in [16, 32, 128, 256, 512] {
    for scale in [1, 2] {
        let n = base * scale
        let image = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: n, pixelsHigh: n,
            bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
            colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: image)!
        NSGraphicsContext.current!.cgContext.scaleBy(x: CGFloat(n)/1024, y: CGFloat(n)/1024)
        draw(pixels: n)
        NSGraphicsContext.restoreGraphicsState()
        let suffix = scale == 2 ? "@2x" : ""
        let path = "dist/Ink.iconset/icon_\(base)x\(base)\(suffix).png"
        try image.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: path))
    }
}
