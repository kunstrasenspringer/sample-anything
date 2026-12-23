// Draws the app icon. Usage: swift make-icon.swift  (writes AppIcon.icns)
import AppKit

func draw(_ pixels: Int) -> Data {
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: pixels, pixelsHigh: pixels, bitsPerSample: 8,
                               samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                               colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    let context = NSGraphicsContext(bitmapImageRep: rep)!
    NSGraphicsContext.current = context
    let cg = context.cgContext
    cg.scaleBy(x: CGFloat(pixels) / 1024, y: CGFloat(pixels) / 1024)
    func color(_ hex: Int) -> NSColor {
        NSColor(deviceRed: CGFloat(hex >> 16) / 255, green: CGFloat(hex >> 8 & 255) / 255,
                blue: CGFloat(hex & 255) / 255, alpha: 1)
    }

    // Apple's icon grid: an 824-point tile centred on a 1024-point canvas.
    let tile = NSBezierPath(roundedRect: NSRect(x: 100, y: 100, width: 824, height: 824), xRadius: 186, yRadius: 186)
    cg.saveGState()
    cg.setShadow(offset: CGSize(width: 0, height: -10 * CGFloat(pixels) / 1024), blur: 24 * CGFloat(pixels) / 1024,
                 color: NSColor.black.withAlphaComponent(0.3).cgColor)
    color(0x1B1D2A).setFill()
    tile.fill()
    cg.restoreGState()
    NSGradient(starting: color(0x3A3F5C), ending: color(0x14151F))!.draw(in: tile, angle: -90)

    // The sampled part of the waveform.
    let heights: [CGFloat] = [120, 230, 400, 540, 330, 200, 110]
    let sampled = 2...4
    let width: CGFloat = 56, step: CGFloat = 96
    let left = 512 - CGFloat(heights.count - 1) / 2 * step
    let selection = NSRect(x: left + CGFloat(sampled.lowerBound) * step - 50, y: 192,
                           width: CGFloat(sampled.count - 1) * step + 100, height: 640)
    color(0xFF453A).withAlphaComponent(0.2).setFill()
    NSBezierPath(roundedRect: selection, xRadius: 50, yRadius: 50).fill()

    for (i, height) in heights.enumerated() {
        (sampled.contains(i) ? color(0xFF5A4F) : color(0xE9EBF5)).setFill()
        let bar = NSRect(x: left + CGFloat(i) * step - width / 2, y: 512 - height / 2, width: width, height: height)
        NSBezierPath(roundedRect: bar, xRadius: width / 2, yRadius: width / 2).fill()
    }
    context.flushGraphics()
    return rep.representation(using: .png, properties: [:])!
}

let folder = FileManager.default.temporaryDirectory.appending(path: "\(UUID().uuidString).iconset")
try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
for size in [16, 32, 128, 256, 512] {
    try draw(size).write(to: folder.appending(path: "icon_\(size)x\(size).png"))
    try draw(size * 2).write(to: folder.appending(path: "icon_\(size)x\(size)@2x.png"))
}
let iconutil = try Process.run(URL(filePath: "/usr/bin/iconutil"),
                               arguments: ["-c", "icns", folder.path, "-o", "AppIcon.icns"])
iconutil.waitUntilExit()
try FileManager.default.removeItem(at: folder)
exit(iconutil.terminationStatus)
