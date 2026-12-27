import AppKit

/// SF Symbols by name, with those macOS draws its own controls with but does
/// not offer to apps. If one is ever missing, the closest public one shows.
enum Symbols {
    private static let publicLikeness = [
        "person.closed.fill": "person.crop.circle.fill",
        "person.open.fill": "person.and.background.dotted",
        "person.and.sparkles.fill": "sparkles",
    ]

    static func image(_ name: String) -> NSImage? {
        if let image = NSImage(systemSymbolName: name, accessibilityDescription: nil) { return image }
        guard let likeness = publicLikeness[name] else { return nil }
        let find = NSSelectorFromString("imageWithPrivateSystemSymbolName:accessibilityDescription:")
        if NSImage.responds(to: find),
           let image = NSImage.perform(find, with: name, with: nil)?.takeUnretainedValue() as? NSImage {
            return image
        }
        return NSImage(systemSymbolName: likeness, accessibilityDescription: nil)
    }
}

/// What lines up with the titles of ordinary menu entries.
let menuMargin: CGFloat = 16

/// The heading of a menu: a name, and on the right a detail with a symbol.
@MainActor
final class MenuHeadingView: NSView {
    private let title = NSTextField(labelWithString: "")
    private let detail = NSTextField(labelWithString: "")
    private let picture = NSImageView()

    init(_ entry: MenuEntry) {
        super.init(frame: .zero)
        title.font = .systemFont(ofSize: 13, weight: .semibold)
        title.lineBreakMode = .byTruncatingTail
        title.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        detail.font = .monospacedDigitSystemFont(ofSize: 12, weight: .regular)
        detail.textColor = .secondaryLabelColor
        picture.contentTintColor = .secondaryLabelColor
        picture.symbolConfiguration = .init(pointSize: 13, weight: .regular)

        let space = NSView()
        space.setContentHuggingPriority(.init(1), for: .horizontal)
        let row = NSStackView(views: [title, space, detail, picture])
        row.spacing = 5
        row.edgeInsets = NSEdgeInsets(top: 5, left: menuMargin, bottom: 5, right: menuMargin)
        row.translatesAutoresizingMaskIntoConstraints = false
        addSubview(row)
        NSLayoutConstraint.activate([
            row.leadingAnchor.constraint(equalTo: leadingAnchor), row.trailingAnchor.constraint(equalTo: trailingAnchor),
            row.topAnchor.constraint(equalTo: topAnchor), row.bottomAnchor.constraint(equalTo: bottomAnchor),
            title.widthAnchor.constraint(lessThanOrEqualToConstant: 260),
        ])
        autoresizingMask = .width
        show(entry)
        frame.size = fittingSize
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    func show(_ entry: MenuEntry) {
        title.stringValue = entry.title
        detail.stringValue = entry.detail ?? ""
        picture.image = entry.detailSymbol.flatMap(Symbols.image)
        picture.isHidden = picture.image == nil
    }
}

/// Something to click in a menu.
@MainActor
class MenuControl: NSView {
    var pressed: () -> Void = {}
    private(set) var isHovered = false { didSet { needsDisplay = true } }
    private(set) var isPressed = false { didSet { needsDisplay = true } }

    override func updateTrackingAreas() {
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(
            rect: bounds, options: [.mouseEnteredAndExited, .activeAlways, .enabledDuringMouseDrag], owner: self))
        super.updateTrackingAreas()
    }

    override func mouseEntered(with event: NSEvent) { isHovered = true }
    override func mouseExited(with event: NSEvent) { isHovered = false }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func mouseDown(with event: NSEvent) { isPressed = true }
    override func mouseUp(with event: NSEvent) {
        isPressed = false
        if bounds.contains(convert(event.locationInWindow, from: nil)) { pressed() }
    }

    // A menu that opens again starts without the pointer on it.
    override func viewDidMoveToWindow() {
        isHovered = false
        isPressed = false
    }

    override func isAccessibilityElement() -> Bool { true }
    override func accessibilityPerformPress() -> Bool { pressed(); return true }
}

/// One of a few, as segments with symbols and their names below, like the
/// listening modes of AirPods.
@MainActor
final class MenuChoicesView: NSView {
    private static let segmentWidths: ClosedRange<CGFloat> = 56...84
    private static let trackHeight: CGFloat = 34

    private let segments: [MenuSegment]

    init(_ choices: [MenuEntry.Choice], invoke: @escaping (Int) -> Void) {
        segments = choices.map { _ in MenuSegment() }
        let widest = choices.map { MenuSegment.nameWidth($0.title) }.max() ?? 0
        let width = min(max(widest, Self.segmentWidths.lowerBound), Self.segmentWidths.upperBound)
        super.init(frame: NSRect(
            x: 0, y: 0, width: 2 * menuMargin + CGFloat(choices.count) * width, height: Self.trackHeight + 32))
        autoresizingMask = .width
        for (index, segment) in segments.enumerated() {
            addSubview(segment)
            segment.pressed = { [weak self, weak segment] in
                guard let self, let id = segment?.choice?.callbackID else { return }
                // At once; what is true follows with the next update.
                for (other, view) in segments.enumerated() { view.choice?.isChecked = other == index }
                invoke(id)
            }
        }
        show(choices)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override var isFlipped: Bool { true }

    func show(_ choices: [MenuEntry.Choice]) {
        for (segment, choice) in zip(segments, choices) { segment.choice = choice }
    }

    private var track: NSRect {
        NSRect(x: menuMargin, y: 5, width: bounds.width - 2 * menuMargin, height: Self.trackHeight)
    }

    override func layout() {
        super.layout()
        let width = track.width / CGFloat(max(segments.count, 1))
        for (index, segment) in segments.enumerated() {
            segment.trackHeight = Self.trackHeight
            segment.frame = NSRect(
                x: track.minX + CGFloat(index) * width, y: track.minY, width: width, height: bounds.height - track.minY - 5)
        }
    }

    override func draw(_ dirtyRect: NSRect) {
        NSColor.tertiarySystemFill.setFill()
        NSBezierPath(roundedRect: track, xRadius: track.height / 2, yRadius: track.height / 2).fill()
    }
}

@MainActor
private final class MenuSegment: MenuControl {
    static func nameWidth(_ name: String) -> CGFloat {
        ceil(NSAttributedString(string: name, attributes: [.font: NSFont.systemFont(ofSize: 11, weight: .medium)]).size().width) + 8
    }

    var trackHeight: CGFloat = 0
    var choice: MenuEntry.Choice? {
        didSet {
            guard choice != oldValue else { return }
            // For a name too long to show in full.
            toolTip = choice?.title
            needsDisplay = true
        }
    }

    override var isFlipped: Bool { true }

    override func draw(_ dirtyRect: NSRect) {
        guard let choice else { return }
        let isOn = choice.isChecked
        let shape = NSRect(x: 0, y: 0, width: bounds.width, height: trackHeight).insetBy(dx: 2, dy: 2)
        if isOn || isHovered || isPressed {
            (isOn ? NSColor.controlAccentColor : isPressed ? .secondarySystemFill : .tertiarySystemFill).setFill()
            NSBezierPath(roundedRect: shape, xRadius: shape.height / 2, yRadius: shape.height / 2).fill()
        }
        let isEnabled = choice.callbackID != nil
        drawSymbol(
            choice.symbol, size: 15, color: !isEnabled ? .tertiaryLabelColor : isOn ? .white : .labelColor,
            at: NSPoint(x: shape.midX, y: shape.midY))
        drawText(
            choice.title, font: .systemFont(ofSize: 11, weight: isOn ? .medium : .regular),
            color: !isEnabled ? .tertiaryLabelColor : isOn ? .labelColor : .secondaryLabelColor,
            in: NSRect(x: 0, y: trackHeight + 5, width: bounds.width, height: 15), alignment: .center)
    }

    override func accessibilityRole() -> NSAccessibility.Role? { .radioButton }
    override func accessibilityLabel() -> String? { choice?.title }
    override func accessibilityValue() -> Any? { choice?.isChecked == true ? 1 : 0 }
}

// MARK: Drawing, for flipped views

func drawSymbol(_ name: String, size: CGFloat, weight: NSFont.Weight = .medium, color: NSColor, at center: NSPoint) {
    guard let image = (Symbols.image(name) ?? Symbols.image("questionmark"))?.withSymbolConfiguration(
        .init(pointSize: size, weight: weight).applying(.init(paletteColors: [color]))) else { return }
    let size = image.size
    image.draw(
        in: NSRect(x: center.x - size.width / 2, y: center.y - size.height / 2, width: size.width, height: size.height),
        from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
}

func drawText(
    _ text: String, font: NSFont, color: NSColor, in rect: NSRect, alignment: NSTextAlignment = .left
) {
    let style = NSMutableParagraphStyle()
    style.alignment = alignment
    style.lineBreakMode = .byTruncatingTail
    NSAttributedString(string: text, attributes: [.font: font, .foregroundColor: color, .paragraphStyle: style]).draw(in: rect)
}
