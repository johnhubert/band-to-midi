// Draws the app icon. Run it from the project folder after changing the design:
//   swift scripts/make-icon.swift && iconutil -c icns AppIcon.iconset -o Resources/AppIcon.icns && rm -r AppIcon.iconset
import AppKit

/// Draws in Apple's 1024-point icon grid: an 824-point rounded square with a margin around it.
func drawIcon() {
    let plate = NSBezierPath(roundedRect: NSRect(x: 100, y: 100, width: 824, height: 824), xRadius: 186, yRadius: 186)
    NSGradient(
        starting: NSColor(srgbRed: 0.36, green: 0.29, blue: 0.93, alpha: 1),
        ending: NSColor(srgbRed: 0.13, green: 0.12, blue: 0.42, alpha: 1)
    )!.draw(in: plate, angle: -90)

    // Notes in a piano roll, as (start, row, length).
    let notes: [(CGFloat, CGFloat, CGFloat)] = [(0, 0, 3), (2, 1, 2), (4, 2, 3), (6, 3, 2)]
    for (index, note) in notes.enumerated() {
        let bar = NSRect(x: 212 + note.0 * 75, y: 272 + note.1 * 128, width: note.2 * 75, height: 96)
        (index == 2 ? NSColor(srgbRed: 1, green: 0.72, blue: 0.25, alpha: 1) : .white).setFill()
        NSBezierPath(roundedRect: bar, xRadius: 30, yRadius: 30).fill()
    }
}

let folder = URL(fileURLWithPath: "AppIcon.iconset")
try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)

for size in [16, 32, 128, 256, 512] {
    for scale in [1, 2] {
        let pixels = size * scale
        let bitmap = NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: pixels, pixelsHigh: pixels, bitsPerSample: 8, samplesPerPixel: 4,
            hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0
        )!
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: bitmap)
        NSAffineTransform(transform: AffineTransform(scale: CGFloat(pixels) / 1024)).concat()
        drawIcon()
        let name = "icon_\(size)x\(size)\(scale == 2 ? "@2x" : "").png"
        try bitmap.representation(using: .png, properties: [:])!.write(to: folder.appendingPathComponent(name))
    }
}
