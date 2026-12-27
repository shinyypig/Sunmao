import AppKit

/// A line of a menu that unfolds in place, into tiles and switches.
@MainActor
final class MenuSectionView: NSView {
    private static let columns = 3
    private static let gap: CGFloat = 6
    private static let lineHeight: CGFloat = 24
    private static let tileHeight: CGFloat = 50
    private static let switchHeight: CGFloat = 30
    private static let minWidth: CGFloat = 248

    private let line = MenuSectionLine()
    private let tiles: [MenuTile]
    private let switches: [MenuSwitch]
    private var isUnfolded = false

    init(_ entry: MenuEntry, invoke: @escaping (Int) -> Void) {
        tiles = entry.section?.tiles.map { _ in MenuTile() } ?? []
        switches = entry.section?.switches.map { _ in MenuSwitch() } ?? []
        super.init(frame: NSRect(x: 0, y: 0, width: Self.minWidth, height: 0))
        autoresizingMask = .width
        clipsToBounds = true
        addSubview(line)
        (tiles + switches).forEach(addSubview)

        line.pressed = { [weak self] in self.map { $0.unfold(!$0.isUnfolded) } }
        for (index, tile) in tiles.enumerated() {
            tile.pressed = { [weak self, weak tile] in
                guard let self, let id = tile?.content?.callbackID else { return }
                // At once; what is true follows with the next update.
                for (other, view) in tiles.enumerated() { view.content?.isChecked = other == index }
                showChecked()
                invoke(id)
            }
        }
        for view in switches {
            view.pressed = { [weak view] in
                guard let id = view?.content?.callbackID else { return }
                view?.content?.isOn.toggle()
                invoke(id)
            }
        }
        show(entry)
        unfold(false)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override var isFlipped: Bool { true }

    func show(_ entry: MenuEntry) {
        guard let section = entry.section else { return }
        line.title = entry.title
        for (view, tile) in zip(tiles, section.tiles) { view.content = tile }
        for (view, content) in zip(switches, section.switches) { view.content = content }
        // To one scale, so that they can be compared, and up to the edge.
        let highest = section.tiles.flatMap(\.curve).map(abs).max() ?? 0
        let scale = 1 / max(highest, 0.25)
        tiles.forEach { $0.scale = scale }
        showChecked()
    }

    private func showChecked() {
        line.detail = tiles.first { $0.content?.isChecked == true }?.content?.title ?? ""
    }

    // MARK: Folding

    private func unfold(_ isUnfolded: Bool) {
        self.isUnfolded = isUnfolded
        line.isUnfolded = isUnfolded
        // Out of reach of VoiceOver, too.
        for view in tiles + switches { view.isHidden = !isUnfolded }
        let rows = CGFloat((tiles.count + Self.columns - 1) / Self.columns)
        let more = rows * (Self.tileHeight + Self.gap) + CGFloat(switches.count) * Self.switchHeight + 6
        setFrameSize(NSSize(width: frame.width, height: Self.lineHeight + (isUnfolded ? more : 0)))
        needsLayout = true
    }

    // A menu that opens again starts folded.
    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window == nil, isUnfolded { unfold(false) }
    }

    override func layout() {
        super.layout()
        line.frame = NSRect(x: 5, y: 0, width: bounds.width - 10, height: Self.lineHeight)
        let columns = CGFloat(Self.columns)
        let width = (bounds.width - 2 * menuMargin - (columns - 1) * Self.gap) / columns
        for (index, tile) in tiles.enumerated() {
            tile.frame = NSRect(
                x: menuMargin + CGFloat(index % Self.columns) * (width + Self.gap),
                y: Self.lineHeight + 6 + CGFloat(index / Self.columns) * (Self.tileHeight + Self.gap),
                width: width, height: Self.tileHeight)
        }
        var y = (tiles.last?.frame.maxY ?? Self.lineHeight) + Self.gap
        for view in switches {
            view.frame = NSRect(x: menuMargin, y: y, width: bounds.width - 2 * menuMargin, height: Self.switchHeight)
            y += Self.switchHeight
        }
    }
}

/// What is always there, looking like an ordinary entry, with the value in
/// use on the right.
@MainActor
private final class MenuSectionLine: MenuControl {
    var title = "" { didSet { needsDisplay = true } }
    var detail = "" { didSet { needsDisplay = true } }
    var isUnfolded = false { didSet { needsDisplay = true } }

    override var isFlipped: Bool { true }

    override func draw(_ dirtyRect: NSRect) {
        if isHovered || isPressed {
            (isPressed ? NSColor.secondarySystemFill : .tertiarySystemFill).setFill()
            NSBezierPath(roundedRect: bounds, xRadius: 8, yRadius: 8).fill()
        }
        let left = menuMargin - frame.minX
        let right = bounds.maxX - left
        drawSymbol(
            isUnfolded ? "chevron.up" : "chevron.down", size: 9, weight: .semibold, color: .secondaryLabelColor,
            at: NSPoint(x: right - 5, y: bounds.midY))
        let font = NSFont.menuFont(ofSize: 13)
        let text = NSRect(x: left, y: bounds.midY - 8, width: right - 16 - left, height: 17)
        drawText(title, font: font, color: .labelColor, in: text)
        drawText(detail, font: font, color: .secondaryLabelColor, in: text, alignment: .right)
    }

    override func accessibilityRole() -> NSAccessibility.Role? { .disclosureTriangle }
    override func accessibilityLabel() -> String? { detail.isEmpty ? title : "\(title), \(detail)" }
    override func isAccessibilityExpanded() -> Bool { isUnfolded }
}

@MainActor
private final class MenuTile: MenuControl {
    var content: MenuEntry.Section.Tile? { didSet { if content != oldValue { needsDisplay = true } } }
    var scale = 1.0 { didSet { needsDisplay = true } }

    override var isFlipped: Bool { true }

    override func draw(_ dirtyRect: NSRect) {
        guard let content else { return }
        let isOn = content.isChecked
        let shape = NSBezierPath(roundedRect: bounds, xRadius: 9, yRadius: 9)
        (isOn ? NSColor.controlAccentColor : isHovered ? .secondarySystemFill : .tertiarySystemFill).setFill()
        shape.fill()
        if isPressed {
            NSColor.black.withAlphaComponent(0.12).setFill()
            shape.fill()
        }
        let area = NSRect(x: 9, y: 7, width: bounds.width - 18, height: 20)
        // Level and faint while it is not known.
        let isKnown = content.curve.count > 1
        Curve.draw(
            isKnown ? content.curve : [0, 0], scale: scale, in: area,
            color: isOn ? .white : isKnown ? .labelColor.withAlphaComponent(0.7) : .quaternaryLabelColor)
        drawText(
            content.title, font: .systemFont(ofSize: 11, weight: isOn ? .medium : .regular),
            color: isOn ? .white : .secondaryLabelColor,
            in: NSRect(x: 3, y: bounds.maxY - 19, width: bounds.width - 6, height: 15), alignment: .center)
    }

    override func accessibilityRole() -> NSAccessibility.Role? { .radioButton }
    override func accessibilityLabel() -> String? { content?.title }
    override func accessibilityValue() -> Any? { content?.isChecked == true ? 1 : 0 }
}

/// Drawn here, since those of macOS turn grey in a menu, whose window is never
/// the active one.
@MainActor
private final class MenuSwitch: MenuControl {
    var content: MenuEntry.Section.Switch? { didSet { if content != oldValue { needsDisplay = true } } }

    override var isFlipped: Bool { true }

    override func draw(_ dirtyRect: NSRect) {
        guard let content else { return }
        let track = NSRect(x: bounds.maxX - 30, y: bounds.midY - 8, width: 30, height: 16)
        (content.isOn ? NSColor.controlAccentColor : isHovered ? .systemFill : .secondarySystemFill).setFill()
        NSBezierPath(roundedRect: track, xRadius: 8, yRadius: 8).fill()
        NSColor.white.setFill()
        let knob = NSRect(x: content.isOn ? track.maxX - 20 : track.minX + 2, y: track.minY + 2, width: 18, height: 12)
        NSBezierPath(roundedRect: knob, xRadius: 6, yRadius: 6).fill()
        drawText(
            content.title, font: .menuFont(ofSize: 13), color: .labelColor,
            in: NSRect(x: 0, y: bounds.midY - 8, width: track.minX - 8, height: 17))
    }

    override func accessibilityRole() -> NSAccessibility.Role? { .checkBox }
    override func accessibilityLabel() -> String? { content?.title }
    override func accessibilityValue() -> Any? { content?.isOn == true ? 1 : 0 }
}

/// A smooth line with a fading area below it. For flipped views.
private enum Curve {
    static func draw(_ values: [Double], scale: Double, in area: NSRect, color: NSColor) {
        guard values.count > 1 else { return }
        let step = area.width / CGFloat(values.count - 1)
        // Bands of an equalizer run into each other; without this there are steps.
        let rounded = values.indices.map { index in
            (values[max(index - 1, 0)] + 2 * values[index] + values[min(index + 1, values.count - 1)]) / 4
        }
        let points = rounded.enumerated().map { index, value in
            NSPoint(
                x: area.minX + step * CGFloat(index),
                y: area.midY - area.height / 2 * CGFloat(min(max(value * scale, -1), 1)))
        }
        // The slope at each point is that of its neighbors, but level at peaks,
        // so that the line never goes beyond them.
        let rises = zip(points, points.dropFirst()).map { $1.y - $0.y }
        let slopes = points.indices.map { index -> CGFloat in
            guard index > 0, index < rises.count else { return index == 0 ? rises[0] : rises[index - 1] }
            let (before, after) = (rises[index - 1], rises[index])
            return before * after <= 0 ? 0 : 2 * before * after / (before + after)
        }
        let line = NSBezierPath()
        line.move(to: points[0])
        for index in rises.indices {
            let (from, to) = (points[index], points[index + 1])
            line.curve(
                to: to,
                controlPoint1: NSPoint(x: from.x + step / 3, y: from.y + slopes[index] / 3),
                controlPoint2: NSPoint(x: to.x - step / 3, y: to.y - slopes[index + 1] / 3))
        }
        if let fill = line.copy() as? NSBezierPath {
            let bottom = area.maxY + 2
            fill.line(to: NSPoint(x: area.maxX, y: bottom))
            fill.line(to: NSPoint(x: area.minX, y: bottom))
            fill.close()
            NSGraphicsContext.saveGraphicsState()
            fill.addClip()
            let strength = color.alphaComponent
            NSGradient(starting: color.withAlphaComponent(0.25 * strength), ending: color.withAlphaComponent(0))?
                .draw(from: NSPoint(x: 0, y: area.minY), to: NSPoint(x: 0, y: bottom), options: [])
            NSGraphicsContext.restoreGraphicsState()
        }
        line.lineWidth = 1.5
        line.lineCapStyle = .round
        line.lineJoinStyle = .round
        color.setStroke()
        line.stroke()
    }
}
