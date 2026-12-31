import AppKit

// Finder places the app and Applications alias on either side of the arrow.
let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 560, pixelsHigh: 284,
                              bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true,
                              isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: bitmap)
NSColor(white: 0.95, alpha: 1).setFill()
NSRect(x: 0, y: 0, width: 560, height: 284).fill()
let red = NSColor(srgbRed: 0.8, green: 0.04, blue: 0.12, alpha: 1)
red.setStroke()
let arrow = NSBezierPath()
arrow.lineWidth = 5
arrow.lineCapStyle = .round
arrow.lineJoinStyle = .round
arrow.move(to: CGPoint(x: 253, y: 152))
arrow.line(to: CGPoint(x: 307, y: 152))
arrow.move(to: CGPoint(x: 291, y: 168))
arrow.line(to: CGPoint(x: 307, y: 152))
arrow.line(to: CGPoint(x: 291, y: 136))
arrow.stroke()
let message = NSAttributedString(string: "Drag Ink to Applications", attributes: [
    .font: NSFont.systemFont(ofSize: 18, weight: .semibold), .foregroundColor: red])
message.draw(at: CGPoint(x: (560 - message.size().width) / 2, y: 236))
try bitmap.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: "dist/installer.png"))
