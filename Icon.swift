import AppKit

// Vector artwork in a 1024-unit square, with a transparent macOS margin.
func draw() {
    let tile = NSBezierPath(roundedRect: NSRect(x: 88, y: 88, width: 848, height: 848),
                            xRadius: 190, yRadius: 190)
    NSGradient(starting: NSColor(white: 0.16, alpha: 1),
               ending: NSColor(white: 0.025, alpha: 1))!.draw(in: tile, angle: -90)
    NSColor(white: 0.24, alpha: 1).setStroke()
    tile.lineWidth = 4
    tile.stroke()
    func bubble(_ color: NSColor, _ rect: CGRect, _ tail: [CGPoint]) {
        color.setFill()
        NSBezierPath(roundedRect: rect, xRadius: 76, yRadius: 76).fill()
        let tip = NSBezierPath()
        tip.move(to: tail[0])
        for point in tail.dropFirst() { tip.line(to: point) }
        tip.close()
        tip.fill()
    }
    bubble(.white, CGRect(x: 384, y: 272, width: 416, height: 352),
           [.init(x: 592,y: 296), .init(x: 724,y: 184), .init(x: 724,y: 296)])
    bubble(NSColor(white: 0.07, alpha: 1), CGRect(x: 196, y: 414, width: 488, height: 392),
           [.init(x: 268,y: 448), .init(x: 268,y: 268), .init(x: 480,y: 448)])
    bubble(NSColor(srgbRed: 0.94, green: 0.095, blue: 0.205, alpha: 1),
           CGRect(x: 224, y: 448, width: 424, height: 328),
           [.init(x: 300,y: 472), .init(x: 300,y: 340), .init(x: 452,y: 472)])
    NSColor.white.setFill()
    for y in [508, 668] { NSRect(x: 340, y: CGFloat(y), width: 192, height: 48).fill() }
    NSRect(x: 402, y: 552, width: 68, height: 120).fill()
    NSColor(white: 0.07, alpha: 1).setFill()
    NSRect(x: 464, y: 324, width: 248, height: 44).fill()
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
        draw()
        NSGraphicsContext.restoreGraphicsState()
        let suffix = scale == 2 ? "@2x" : ""
        let path = "dist/Ink.iconset/icon_\(base)x\(base)\(suffix).png"
        try image.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: path))
    }
}
