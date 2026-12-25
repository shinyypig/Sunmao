// Draws Resources/AppIcon.icns and docs/icon.png. Run after changing the mark:
//
//   Scripts/make-icon.sh
import AppKit

/// The icon on Apple's grid: a rounded square of 824 in a canvas of 1024 with
/// a small shadow. macOS recognizes this shape and gives it its own finish;
/// anything else ends up on a gray tile. The block has to be opaque, so it is
/// drawn whole, and the tail on top of it.
func drawIcon(_ context: CGContext, side: CGFloat) {
    context.scaleBy(x: side / 1024, y: side / 1024)
    let rect = CGRect(x: 100, y: 100, width: 824, height: 824)
    let corner: CGFloat = 185.4
    let block = CGPath(roundedRect: rect, cornerWidth: corner, cornerHeight: corner, transform: nil)
    func color(_ hex: Int, _ alpha: CGFloat = 1) -> CGColor {
        CGColor(srgbRed: CGFloat(hex >> 16 & 255) / 255, green: CGFloat(hex >> 8 & 255) / 255,
                blue: CGFloat(hex & 255) / 255, alpha: alpha)
    }
    func fill(_ path: CGPath, from start: Int, to end: Int) {
        context.saveGState()
        context.addPath(path)
        context.clip()
        let gradient = CGGradient(
            colorsSpace: CGColorSpace(name: CGColorSpace.sRGB)!, colors: [color(start), color(end)] as CFArray,
            locations: nil)!
        context.drawLinearGradient(
            gradient, start: CGPoint(x: rect.minX, y: rect.maxY), end: CGPoint(x: rect.maxX, y: rect.minY),
            options: [])
        context.restoreGState()
    }

    // Celadon and dai, the blue black of painted eyebrows: one light, one
    // dark, both muted, and each half of the area. Neither gets lost on a
    // light or a dark background. They touch; the contrast makes the seam.
    context.saveGState()
    context.setShadow(
        offset: CGSize(width: 0, height: -10 * side / 1024), blur: 10 * side / 1024, color: color(0, 0.3))
    context.addPath(block)
    context.setFillColor(color(0x465A65))
    context.fillPath()
    context.restoreGState()
    fill(block, from: 0x5B707B, to: 0x465A65)

    // The tail lies a little above the socket.
    let tail = JointMark.pieces(in: rect, corner: corner, gap: 0).tail
    context.saveGState()
    context.addPath(block)
    context.clip()
    context.setShadow(
        offset: CGSize(width: 10 * side / 1024, height: -8 * side / 1024), blur: 30 * side / 1024,
        color: color(0, 0.2))
    context.addPath(tail)
    context.setFillColor(color(0x9DBBAE))
    context.fillPath()
    context.restoreGState()
    fill(tail, from: 0xB9CFC4, to: 0x9DBBAE)
}

func writeIcon(side: Int, to file: URL) {
    let bitmap = NSBitmapImageRep(
        bitmapDataPlanes: nil, pixelsWide: side, pixelsHigh: side, bitsPerSample: 8, samplesPerPixel: 4,
        hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    drawIcon(NSGraphicsContext(bitmapImageRep: bitmap)!.cgContext, side: CGFloat(side))
    try! bitmap.representation(using: .png, properties: [:])!.write(to: file)
}

let folder = URL(fileURLWithPath: CommandLine.arguments[1])
for points in [16, 32, 128, 256, 512] {
    for scale in [1, 2] {
        let name = "icon_\(points)x\(points)\(scale == 2 ? "@2x" : "").png"
        writeIcon(side: points * scale, to: folder.appendingPathComponent(name))
    }
}
writeIcon(side: 256, to: URL(fileURLWithPath: CommandLine.arguments[2]))
