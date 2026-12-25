import AppKit

enum AnnotationTool: CaseIterable {
    case rectangle, arrow, pen, text, mosaic

    var label: String {
        switch self {
        case .rectangle: "Rectangle"
        case .arrow: "Arrow"
        case .pen: "Pen"
        case .text: "Text"
        case .mosaic: "Pixelate"
        }
    }

    var symbolName: String {
        switch self {
        case .rectangle: "rectangle"
        case .arrow: "arrow.up.right"
        case .pen: "scribble"
        case .text: "textformat"
        case .mosaic: "checkerboard.rectangle"
        }
    }
}

/// Something drawn on a screenshot. Coordinates are points from the top left
/// of the picture, so the same drawing serves the screen and the export.
struct Annotation {
    static let lineWidth: CGFloat = 3
    static let font = NSFont.systemFont(ofSize: 18, weight: .semibold)

    let tool: AnnotationTool
    let color: NSColor
    /// Pen: the whole path. Text: its top left corner. Otherwise start and end.
    var points: [CGPoint]
    var text = ""

    /// Too small to have been meant.
    var isEmpty: Bool {
        guard let first = points.first, let last = points.last else { return true }
        switch tool {
        case .text: return text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        case .pen: return points.count < 2
        case .rectangle, .arrow, .mosaic: return hypot(last.x - first.x, last.y - first.y) < 3
        }
    }

    /// Draws into the current graphics context, which must be flipped.
    /// `pixelated` is the picture for `mosaic`, `size` the picture's size.
    func draw(pixelated: NSImage?, size: CGSize) {
        guard let start = points.first, let end = points.last else { return }
        let rect = CGRect(
            x: min(start.x, end.x), y: min(start.y, end.y),
            width: abs(end.x - start.x), height: abs(end.y - start.y))
        color.set()

        switch tool {
        case .rectangle:
            let path = NSBezierPath(roundedRect: rect, xRadius: 2, yRadius: 2)
            path.lineWidth = Self.lineWidth
            path.stroke()
        case .arrow:
            Self.arrow(from: start, to: end).fill()
        case .pen:
            let path = NSBezierPath()
            path.move(to: start)
            for point in points.dropFirst() { path.line(to: point) }
            path.lineWidth = Self.lineWidth
            path.lineCapStyle = .round
            path.lineJoinStyle = .round
            path.stroke()
        case .text:
            (text as NSString).draw(at: start, withAttributes: [.font: Self.font, .foregroundColor: color])
        case .mosaic:
            NSGraphicsContext.saveGraphicsState()
            rect.clip()
            // Hard blocks, not a blur.
            NSGraphicsContext.current?.imageInterpolation = .none
            pixelated?.draw(
                in: CGRect(origin: .zero, size: size), from: .zero, operation: .sourceOver, fraction: 1,
                respectFlipped: true, hints: [.interpolation: NSImageInterpolation.none.rawValue])
            NSGraphicsContext.restoreGraphicsState()
        }
    }

    /// A shaft that widens towards a solid head.
    private static func arrow(from start: CGPoint, to end: CGPoint) -> NSBezierPath {
        let length = max(hypot(end.x - start.x, end.y - start.y), 0.1)
        let along = CGPoint(x: (end.x - start.x) / length, y: (end.y - start.y) / length)
        let head = min(18, length)
        func point(_ distance: CGFloat, _ side: CGFloat) -> CGPoint {
            CGPoint(
                x: start.x + along.x * distance - along.y * side,
                y: start.y + along.y * distance + along.x * side)
        }
        let path = NSBezierPath()
        path.move(to: point(0, 0.8))
        path.line(to: point(length - head * 0.85, 2.5))
        path.line(to: point(length - head, 8))
        path.line(to: end)
        path.line(to: point(length - head, -8))
        path.line(to: point(length - head * 0.85, -2.5))
        path.line(to: point(0, -0.8))
        path.close()
        return path
    }
}

/// Turns a captured picture and what was drawn on it into the final one.
enum ScreenshotRenderer {
    /// The picture reduced to blocks of about 10 points.
    static func pixelated(_ image: CGImage, size: CGSize) -> NSImage? {
        let width = max(Int(size.width / 10), 1), height = max(Int(size.height / 10), 1)
        guard let context = bitmap(width: width, height: height, like: image) else { return nil }
        context.interpolationQuality = .medium
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        return context.makeImage().map { NSImage(cgImage: $0, size: size) }
    }

    /// `size` is the picture's size in points.
    static func flatten(_ image: CGImage, size: CGSize, annotations: [Annotation]) -> CGImage? {
        guard !annotations.isEmpty else { return image }
        guard let context = bitmap(width: image.width, height: image.height, like: image) else { return nil }
        context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))

        // From here on: points, origin top left, as on screen.
        context.translateBy(x: 0, y: CGFloat(image.height))
        context.scaleBy(x: CGFloat(image.width) / size.width, y: -CGFloat(image.height) / size.height)
        let pixels = annotations.contains { $0.tool == .mosaic } ? pixelated(image, size: size) : nil
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: true)
        for annotation in annotations { annotation.draw(pixelated: pixels, size: size) }
        NSGraphicsContext.restoreGraphicsState()
        return context.makeImage()
    }

    /// Adds a soft shadow with a transparent margin, like a window's own.
    static func addingShadow(to image: CGImage, scale: CGFloat) -> CGImage? {
        let margin = Int(48 * scale)
        guard let context = bitmap(
            width: image.width + 2 * margin, height: image.height + 2 * margin, like: image) else { return nil }
        context.setShadow(
            offset: CGSize(width: 0, height: -12 * scale), blur: 32 * scale,
            color: CGColor(gray: 0, alpha: 0.45))
        context.draw(image, in: CGRect(x: margin, y: margin, width: image.width, height: image.height))
        return context.makeImage()
    }

    private static func bitmap(width: Int, height: Int, like image: CGImage) -> CGContext? {
        let own = image.colorSpace.flatMap { $0.model == .rgb && $0.supportsOutput ? $0 : nil }
        return CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
            space: own ?? CGColorSpace(name: CGColorSpace.sRGB)!,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
    }
}
