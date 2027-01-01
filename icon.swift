import AppKit
// Draws the DynoNotch icon: a dusk sky with a roof edge and a lamp under it.
let out = CommandLine.arguments[1]
for (name, px) in [("16x16",16),("16x16@2x",32),("32x32",32),("32x32@2x",64),("128x128",128),("128x128@2x",256),("256x256",256),("256x256@2x",512),("512x512",512),("512x512@2x",1024)] {
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: px, pixelsHigh: px, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    let s = CGFloat(px) / 1024
    let t = NSAffineTransform(); t.scale(by: s); t.concat()
    let bg = NSBezierPath(roundedRect: NSRect(x: 100, y: 100, width: 824, height: 824), xRadius: 185, yRadius: 185)
    NSGradient(colors: [NSColor(srgbRed: 0.55, green: 0.25, blue: 0.45, alpha: 1), NSColor(srgbRed: 0.13, green: 0.10, blue: 0.20, alpha: 1)])!.draw(in: bg, angle: 90)
    bg.addClip()
    NSColor(srgbRed: 0.95, green: 0.65, blue: 0.35, alpha: 1).setFill()
    NSBezierPath(ovalIn: NSRect(x: 402, y: 370, width: 220, height: 220)).fill()
    NSColor.black.setFill()
    let roof = NSBezierPath()
    roof.move(to: NSPoint(x: 100, y: 924)); roof.line(to: NSPoint(x: 924, y: 924)); roof.line(to: NSPoint(x: 924, y: 690))
    roof.line(to: NSPoint(x: 700, y: 690))
    roof.curve(to: NSPoint(x: 620, y: 560), controlPoint1: NSPoint(x: 640, y: 690), controlPoint2: NSPoint(x: 690, y: 560))
    roof.line(to: NSPoint(x: 404, y: 560))
    roof.curve(to: NSPoint(x: 324, y: 690), controlPoint1: NSPoint(x: 334, y: 560), controlPoint2: NSPoint(x: 384, y: 690))
    roof.line(to: NSPoint(x: 100, y: 690)); roof.close(); roof.fill()
    NSGraphicsContext.current?.flushGraphics()
    try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: "\(out)/icon_\(name).png"))
}
