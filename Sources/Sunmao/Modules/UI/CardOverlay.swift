import AppKit

/// What a card says.
struct Card: Equatable {
    let title: String
    let subtitle: String?
    let symbol: String?
    /// In percent, shown as a ring.
    let level: Int?
}

/// The card that slides in at the top right, like the one of AirPods. There is
/// one for the whole host: a new card replaces the one on screen.
@MainActor
final class CardOverlay {
    static let shared = CardOverlay()

    private static let margin: CGFloat = 12
    private static let slide: CGFloat = 28
    private static let duration: TimeInterval = 0.3

    private var panel: NSPanel?
    private var owner: UUID?

    func show(_ card: Card, duration: TimeInterval, owner: UUID) {
        guard let area = (panel?.screen ?? NSScreen.withPointer)?.visibleFrame else { return }
        let replacing = panel != nil
        panel?.orderOut(nil)

        let panel = Self.makePanel(card, in: area)
        self.panel = panel
        self.owner = owner
        let place = panel.frame
        if replacing {
            panel.orderFrontRegardless()
        } else {
            panel.alphaValue = 0
            panel.setFrame(Self.away(from: place), display: false)
            panel.orderFrontRegardless()
            move(panel, to: place, alpha: 1)
        }

        DispatchQueue.main.asyncAfter(deadline: .now() + duration) { [weak self, weak panel] in
            guard let self, let panel, self.panel === panel else { return }
            self.move(panel, to: Self.away(from: place), alpha: 0)
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + duration + Self.duration) { [weak self, weak panel] in
            guard let self, let panel, self.panel === panel else { return }
            self.close()
        }
    }

    /// Closes the card if it is `owner`'s.
    func dismiss(owner: UUID) {
        guard self.owner == owner else { return }
        close()
    }

    private func close() {
        panel?.orderOut(nil)
        panel = nil
        owner = nil
    }

    /// Only a little, or it would show on a display to the right.
    private static func away(from place: NSRect) -> NSRect {
        NSWorkspace.shared.accessibilityDisplayShouldReduceMotion ? place : place.offsetBy(dx: slide, dy: 0)
    }

    private func move(_ panel: NSPanel, to frame: NSRect, alpha: CGFloat) {
        NSAnimationContext.runAnimationGroup { animation in
            animation.duration = Self.duration
            animation.timingFunction = CAMediaTimingFunction(name: alpha > 0 ? .easeOut : .easeIn)
            panel.animator().setFrame(frame, display: true)
            panel.animator().alphaValue = alpha
        }
    }

    static func makePanel(_ card: Card, in area: NSRect) -> NSPanel {
        let content = makeContent(card)
        content.layoutSubtreeIfNeeded()
        let size = content.fittingSize
        let frame = NSRect(
            x: area.maxX - margin - size.width, y: area.maxY - margin - size.height,
            width: size.width, height: size.height)

        let panel = NSPanel(
            contentRect: frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.configureOverlay(level: .screenSaver)
        panel.ignoresMouseEvents = true
        let background = NSVisualEffectView.rounded(material: .popover, radius: 20)
        background.frame = NSRect(origin: .zero, size: size)
        content.frame = background.bounds
        content.autoresizingMask = [.width, .height]
        background.addSubview(content)
        panel.contentView = background
        return panel
    }

    private static func makeContent(_ card: Card) -> NSView {
        func label(_ text: String, _ font: NSFont, _ color: NSColor) -> NSTextField {
            let label = NSTextField(labelWithString: text)
            label.font = font
            label.textColor = color
            label.lineBreakMode = .byTruncatingTail
            label.widthAnchor.constraint(lessThanOrEqualToConstant: 240).isActive = true
            return label
        }
        let texts = NSStackView(views: [label(card.title, .systemFont(ofSize: 13, weight: .semibold), .labelColor)])
        texts.orientation = .vertical
        texts.alignment = .leading
        texts.spacing = 1
        if let subtitle = card.subtitle {
            texts.addArrangedSubview(label(subtitle, .systemFont(ofSize: 12), .secondaryLabelColor))
        }

        let space = NSView()
        space.setContentHuggingPriority(.init(1), for: .horizontal)
        let row = NSStackView(views: [texts, space])
        row.spacing = 12
        row.edgeInsets = NSEdgeInsets(top: 0, left: 16, bottom: 0, right: 14)
        // An unknown symbol is left out: the text still says it all.
        if let image = card.symbol.flatMap(Symbols.image)?.withSymbolConfiguration(.init(pointSize: 24, weight: .regular)) {
            let picture = NSImageView(image: image)
            picture.contentTintColor = .labelColor
            picture.widthAnchor.constraint(equalToConstant: 34).isActive = true
            row.insertArrangedSubview(picture, at: 0)
        }
        if let level = card.level { row.addArrangedSubview(LevelRing(level)) }
        NSLayoutConstraint.activate([
            row.widthAnchor.constraint(greaterThanOrEqualToConstant: 250),
            row.heightAnchor.constraint(equalToConstant: 64),
        ])
        return row
    }
}

/// A ring with the number inside, red when little is left.
private final class LevelRing: NSView {
    private static let low = 20
    private let level: Int

    init(_ level: Int) {
        self.level = level
        super.init(frame: .zero)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override var intrinsicContentSize: NSSize { NSSize(width: 38, height: 38) }

    override func draw(_ dirtyRect: NSRect) {
        let center = NSPoint(x: bounds.midX, y: bounds.midY)
        func arc(_ degrees: CGFloat, _ color: NSColor) {
            let path = NSBezierPath()
            path.appendArc(withCenter: center, radius: 17, startAngle: 90, endAngle: 90 - degrees, clockwise: true)
            path.lineWidth = 3.5
            path.lineCapStyle = .round
            color.setStroke()
            path.stroke()
        }
        arc(359.99, .systemGray.withAlphaComponent(0.35))
        if level > 0 { arc(359.99 * CGFloat(level) / 100, level <= Self.low ? .systemRed : .systemGreen) }

        let text = NSAttributedString(string: "\(level)", attributes: [
            .font: NSFont.monospacedDigitSystemFont(ofSize: 12, weight: .semibold), .foregroundColor: NSColor.labelColor,
        ])
        let size = text.size()
        text.draw(at: NSPoint(x: center.x - size.width / 2, y: center.y - size.height / 2))
    }
}
