import AppKit

// 将已设计好的图标装进 macOS 各尺寸的图标画布。原图单独保留。
let source = URL(fileURLWithPath: CommandLine.arguments[1])
let folder = URL(fileURLWithPath: CommandLine.arguments[2])
let artwork = NSImage(contentsOf: source)!
try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
artwork.size = NSSize(width: 1254, height: 1254)
for n in [16, 32, 128, 256, 512] {
    for scale in [1, 2] {
        let pixels = n * scale
        let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: pixels, pixelsHigh: pixels, bitsPerSample: 8,
                                      samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        let ctx = NSGraphicsContext(bitmapImageRep: bitmap)!
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = ctx
        ctx.imageInterpolation = .high
        let factor = CGFloat(pixels)/1024
        ctx.cgContext.scaleBy(x: factor, y: factor)
        let tile = NSRect(x: 100, y: 100, width: 824, height: 824)
        let path = NSBezierPath(roundedRect: tile, xRadius: 227, yRadius: 227)
        NSGraphicsContext.saveGraphicsState()
        let shadow = NSShadow()
        shadow.shadowColor = NSColor.black.withAlphaComponent(0.23)
        shadow.shadowBlurRadius = 19 * factor
        shadow.shadowOffset = NSSize(width: 0, height: -12 * factor)
        shadow.set()
        NSColor.white.setFill()
        path.fill()
        NSGraphicsContext.restoreGraphicsState()
        path.addClip()
        artwork.draw(in: tile, from: NSRect(x: 89, y: 76, width: 1052, height: 1070), operation: .sourceOver, fraction: 1)
        NSGraphicsContext.restoreGraphicsState()
        let name = "icon_\(n)x\(n)" + (scale == 2 ? "@2x" : "") + ".png"
        try bitmap.representation(using: .png, properties: [:])!.write(to: folder.appendingPathComponent(name))
    }
}
