import AppKit

// What the selection overlay is made of. Everything that covers a display is
// a layer the system composes. Drawing it instead would fill a bitmap of the
// display's full size on the main thread, which on a 6K display is slow
// enough to notice when the overlay opens.

/// Shows a picture stretched to its frame.
final class PictureView: NSView {
    init(frame: CGRect, image: CGImage) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.contentsGravity = .resize
        layer?.contents = image
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not used") }

    override var wantsUpdateLayer: Bool { true }
    override func updateLayer() {}
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

/// The dimming with the lit rectangle left out, its border and its size.
final class DimmingView: NSView {
    /// What is lit, which may reach beyond this display.
    var lit: CGRect? {
        didSet { if lit != oldValue { arrange() } }
    }

    /// Above, below, left and right of the lit rectangle.
    private let shades = (0..<4).map { _ in NSView() }
    private let border = NSView()
    private let label = SizeLabel()

    override init(frame: CGRect) {
        super.init(frame: frame)
        for view in shades {
            view.wantsLayer = true
            view.layer?.backgroundColor = NSColor.black.withAlphaComponent(0.4).cgColor
            addSubview(view)
        }
        border.wantsLayer = true
        border.layer?.borderWidth = 2
        border.layer?.borderColor = NSColor.controlAccentColor.cgColor
        addSubview(border)
        addSubview(label)
        arrange()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not used") }

    override var isFlipped: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func hitTest(_ point: NSPoint) -> NSView? { super.hitTest(point) == nil ? nil : self }

    private func arrange() {
        let visible = lit?.intersection(bounds) ?? .null
        border.isHidden = visible.isEmpty
        label.isHidden = visible.isEmpty
        guard let lit, !visible.isEmpty else {
            for view in shades { view.frame = .zero }
            shades[0].frame = bounds
            return
        }
        shades[0].frame = CGRect(x: 0, y: 0, width: bounds.width, height: visible.minY)
        shades[1].frame = CGRect(x: 0, y: visible.maxY, width: bounds.width, height: bounds.maxY - visible.maxY)
        shades[2].frame = CGRect(x: 0, y: visible.minY, width: visible.minX, height: visible.height)
        shades[3].frame = CGRect(
            x: visible.maxX, y: visible.minY, width: bounds.maxX - visible.maxX, height: visible.height)

        // Just outside, so it stays visible around the editor's picture.
        border.frame = visible.insetBy(dx: -2, dy: -2).intersection(bounds)

        // The size, in points, of what will be captured.
        label.text = "\(Int(lit.width.rounded())) × \(Int(lit.height.rounded()))"
        let size = label.fittingSize
        // Above the top left corner; inside when there is no room above.
        var origin = CGPoint(x: visible.minX, y: visible.minY - size.height - 5)
        if origin.y < bounds.minY + 2 { origin.y = visible.minY + 6; origin.x += 6 }
        origin.x = min(origin.x, bounds.maxX - size.width - 2)
        label.frame = CGRect(origin: origin, size: size)
    }
}

/// White text on a dark pill.
private final class SizeLabel: NSView {
    private static let attributes: [NSAttributedString.Key: Any] = [
        .font: NSFont.monospacedDigitSystemFont(ofSize: 11, weight: .medium),
        .foregroundColor: NSColor.white,
    ]

    var text = "" {
        didSet { if text != oldValue { needsDisplay = true } }
    }

    override var isFlipped: Bool { true }

    override var fittingSize: NSSize {
        let size = (text as NSString).size(withAttributes: Self.attributes)
        return CGSize(width: ceil(size.width) + 12, height: ceil(size.height) + 6)
    }

    override func draw(_ dirtyRect: NSRect) {
        NSColor.black.withAlphaComponent(0.75).setFill()
        NSBezierPath(roundedRect: bounds, xRadius: 5, yRadius: 5).fill()
        (text as NSString).draw(at: CGPoint(x: 6, y: 3), withAttributes: Self.attributes)
    }
}

/// The handles around a chosen rectangle. Takes only the presses on its
/// edges; the rest goes to the canvas underneath.
final class SelectionFrameView: NSView {
    private static let handle: CGFloat = 8

    /// In coordinates of the superview.
    var selection: CGRect {
        didSet {
            frame = Self.frame(for: selection)
            needsDisplay = true
        }
    }
    private weak var overlay: SelectionOverlay?

    init(selection: CGRect, overlay: SelectionOverlay) {
        self.selection = selection
        self.overlay = overlay
        super.init(frame: Self.frame(for: selection))
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not used") }

    private static func frame(for selection: CGRect) -> CGRect { selection.insetBy(dx: -8, dy: -8) }

    override var isFlipped: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    /// `point` in coordinates of the superview, like in `hitTest`.
    func edges(at point: CGPoint) -> SelectionOverlay.Edges? { SelectionOverlay.edges(at: point, of: selection) }

    override func hitTest(_ point: NSPoint) -> NSView? { edges(at: point) == nil ? nil : self }

    override func draw(_ dirtyRect: NSRect) {
        // On the border, which lies just outside the selection.
        let line = convert(selection, from: superview).insetBy(dx: -1, dy: -1)
        let size = Self.handle
        for x in [line.minX, line.midX, line.maxX] {
            for y in [line.minY, line.midY, line.maxY] {
                let inMiddle = (x == line.midX, y == line.midY)
                if inMiddle.0, inMiddle.1 || line.width < 5 * size { continue }
                if inMiddle.1, line.height < 5 * size { continue }
                let dot = NSBezierPath(ovalIn: CGRect(
                    x: x - size / 2, y: y - size / 2, width: size, height: size).insetBy(dx: 0.75, dy: 0.75))
                NSColor.white.setFill()
                dot.fill()
                NSColor.controlAccentColor.setStroke()
                dot.lineWidth = 1.5
                dot.stroke()
            }
        }
    }

    private func point(_ event: NSEvent) -> CGPoint {
        superview?.convert(event.locationInWindow, from: nil) ?? .zero
    }

    override func mouseDown(with event: NSEvent) {
        guard let edges = edges(at: point(event)) else { return }
        overlay?.beginResizing(edges, at: point(event))
    }

    override func mouseDragged(with event: NSEvent) { overlay?.resize(to: point(event)) }
    override func mouseUp(with event: NSEvent) { overlay?.endResizing() }
}

extension SelectionOverlay.Edges {
    var cursor: NSCursor {
        let position: NSCursor.FrameResizePosition = switch self {
        case [.left, .top]: .topLeft
        case [.right, .top]: .topRight
        case [.left, .bottom]: .bottomLeft
        case [.right, .bottom]: .bottomRight
        case .left: .left
        case .right: .right
        case .top: .top
        default: .bottom
        }
        return .frameResize(position: position, directions: .all)
    }
}
