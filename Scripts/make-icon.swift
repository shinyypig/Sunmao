// Draws Resources/AppIcon.icns. Run after changing the mark:
//
//   Scripts/make-icon.sh
import AppKit

/// The icon on Apple's grid: a rounded square of 824 in a canvas of 1024.
func drawIcon(_ context: CGContext, side: CGFloat) {
    context.scaleBy(x: side / 1024, y: side / 1024)
    let rect = CGRect(x: 100, y: 100, width: 824, height: 824)
    let corner: CGFloat = 186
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

    // Both pieces have a color of their own, so that neither gets lost on a
    // light or a dark background. They touch; the contrast makes the seam.
    let (tail, socket) = JointMark.pieces(in: rect, corner: corner, gap: 0.01)
    fill(socket, from: 0x6A5BFF, to: 0x4316B8)
    // The tail lies a little above the socket.
    context.saveGState()
    context.addPath(socket)
    context.clip()
    context.setShadow(
        offset: CGSize(width: 10 * side / 1024, height: -8 * side / 1024), blur: 36 * side / 1024,
        color: color(0, 0.35))
    context.addPath(tail)
    context.setFillColor(color(0x35C9E8))
    context.fillPath()
    context.restoreGState()
    fill(tail, from: 0x8CF5D8, to: 0x35C9E8)
}

let folder = URL(fileURLWithPath: CommandLine.arguments[1])
for points in [16, 32, 128, 256, 512] {
    for scale in [1, 2] {
        let side = points * scale
        let bitmap = NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: side, pixelsHigh: side, bitsPerSample: 8, samplesPerPixel: 4,
            hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        drawIcon(NSGraphicsContext(bitmapImageRep: bitmap)!.cgContext, side: CGFloat(side))
        let name = "icon_\(points)x\(points)\(scale == 2 ? "@2x" : "").png"
        try! bitmap.representation(using: .png, properties: [:])!.write(to: folder.appendingPathComponent(name))
    }
}
