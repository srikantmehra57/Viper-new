import AppKit

// Render the folded V mark as a native application icon at every macOS icon size.
let directory = URL(fileURLWithPath: ".build/Viper.iconset", isDirectory: true)
try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
for size in [16, 32, 128, 256, 512] {
    for scale in [1, 2] {
        let pixels = size * scale
        let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: pixels, pixelsHigh: pixels, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        let context = NSGraphicsContext(bitmapImageRep: rep)!
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = context
        context.cgContext.scaleBy(x: CGFloat(pixels) / 1024, y: CGFloat(pixels) / 1024)
        let frame = NSRect(x: 100, y: 100, width: 824, height: 824)
        let tile = NSBezierPath(roundedRect: frame, xRadius: 184, yRadius: 184)
        let cg = context.cgContext
        cg.saveGState()
        cg.setShadow(offset: CGSize(width: 0, height: -14), blur: 22,
                     color: NSColor.black.withAlphaComponent(0.28).cgColor)
        NSColor.black.setFill()
        tile.fill()
        cg.restoreGState()

        tile.addClip()
        NSGradient(starting: NSColor(white: 0.145, alpha: 1), ending: NSColor(white: 0.025, alpha: 1))!
            .draw(in: frame, angle: -90)
        let blue = NSColor(srgbRed: 0.22, green: 0.53, blue: 1, alpha: 1)
        let glow = NSGradient(colors: [NSColor(srgbRed: 0.78, green: 0.89, blue: 1, alpha: 1),
                                       blue.withAlphaComponent(0.96), blue.withAlphaComponent(0.27),
                                       blue.withAlphaComponent(0)])!
        let source = CGPoint(x: 512, y: 63)
        glow.draw(fromCenter: source, radius: 0, toCenter: source, radius: 476, options: [])
        NSColor.white.withAlphaComponent(0.14).setStroke()
        tile.lineWidth = 12
        tile.stroke()

        // Same folded silhouette as ViperMark, in its 100-point coordinate space.
        cg.translateBy(x: 242, y: 800)
        cg.scaleBy(x: 5.4, y: -5.4)
        let left = NSBezierPath()
        left.move(to: .init(x: 0, y: 8))
        left.line(to: .init(x: 29, y: 8))
        left.line(to: .init(x: 61, y: 69))
        left.line(to: .init(x: 50, y: 95))
        left.line(to: .init(x: 42, y: 88))
        left.close()
        NSGradient(starting: .white, ending: NSColor(srgbRed: 0.52, green: 0.59, blue: 0.68, alpha: 1))!
            .draw(in: left, angle: 58)
        let right = NSBezierPath()
        right.move(to: .init(x: 70, y: 8))
        right.line(to: .init(x: 100, y: 8))
        right.line(to: .init(x: 53, y: 93))
        right.curve(to: .init(x: 42, y: 88), controlPoint1: .init(x: 50, y: 99), controlPoint2: .init(x: 46, y: 97))
        right.line(to: .init(x: 36, y: 76))
        right.close()
        NSColor.white.setFill()
        right.fill()
        NSGraphicsContext.restoreGraphicsState()
        let name = "icon_\(size)x\(size)\(scale == 2 ? "@2x" : "").png"
        try rep.representation(using: .png, properties: [:])!.write(to: directory.appendingPathComponent(name))
    }
}
