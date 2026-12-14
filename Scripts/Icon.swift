import AppKit

let output = URL(fileURLWithPath: ".build/Kernest.iconset", isDirectory: true)
try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
func color(_ value: UInt32) -> NSColor {
    NSColor(srgbRed: CGFloat(value >> 16) / 255, green: CGFloat((value >> 8) & 255) / 255,
            blue: CGFloat(value & 255) / 255, alpha: 1)
}
for base in [16, 32, 128, 256, 512] {
    for scale in [1, 2] {
        let size = base * scale
        let image = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: size, pixelsHigh: size,
                                     bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true,
                                     isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        NSGraphicsContext.saveGraphicsState()
        let context = NSGraphicsContext(bitmapImageRep: image)!
        NSGraphicsContext.current = context
        context.cgContext.scaleBy(x: CGFloat(size)/1024, y: CGFloat(size)/1024)
        let body = NSBezierPath(roundedRect: NSRect(x: 100, y: 100, width: 824, height: 824), xRadius: 184, yRadius: 184)
        NSGradient(starting: color(0x10181e), ending: color(0x265459))!.draw(in: body, angle: 78)
        for (y, top, bottom): (CGFloat, UInt32, UInt32) in [(392,0x47c6bb,0x12746f),(512,0x87f5e5,0x1bb5a8),(632,0xffffff,0xb8fdf2)] {
            let plate = NSBezierPath()
            plate.move(to: NSPoint(x: 512, y: y+149))
            plate.line(to: NSPoint(x: 792, y: y))
            plate.line(to: NSPoint(x: 512, y: y-149))
            plate.line(to: NSPoint(x: 232, y: y))
            plate.close()
            plate.lineJoinStyle = .round
            plate.lineWidth = 44
            color(0x173338).setStroke()
            plate.stroke()
            NSGradient(starting: color(bottom), ending: color(top))!.draw(in: plate, angle: 90)
        }
        NSGraphicsContext.restoreGraphicsState()
        let suffix = scale == 2 ? "@2x" : ""
        try image.representation(using: .png, properties: [:])!
            .write(to: output.appending(path: "icon_\(base)x\(base)\(suffix).png"))
    }
}
