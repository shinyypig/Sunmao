import AppKit

/// The transient text overlay. There is one for the whole host: a new text
/// replaces the one on screen, whichever plugin it came from.
@MainActor
final class HUDOverlay {
    static let shared = HUDOverlay()

    private static let fadeOutDuration: TimeInterval = 0.25

    private var panel: NSPanel?
    private var owner: UUID?

    func show(_ text: String, symbol: String?, duration: TimeInterval, owner: UUID) {
        guard let screen = NSScreen.withPointer else { return }
        let replacing = panel != nil
        panel?.orderOut(nil)

        let panel = HUDOverlay.makePanel(text: text, symbol: symbol, visibleFrame: screen.visibleFrame)
        self.panel = panel
        self.owner = owner

        panel.alphaValue = replacing ? 1 : 0
        // The app is normally not active, so a plain orderFront would not do.
        panel.orderFrontRegardless()
        if !replacing {
            fade(panel, to: 1, over: 0.12)
        }

        DispatchQueue.main.asyncAfter(deadline: .now() + duration) { [weak self, weak panel] in
            guard let self, let panel, self.panel === panel else { return }
            self.fade(panel, to: 0, over: HUDOverlay.fadeOutDuration)
        }
        DispatchQueue.main.asyncAfter(
            deadline: .now() + duration + HUDOverlay.fadeOutDuration
        ) { [weak self, weak panel] in
            guard let self, let panel, self.panel === panel else { return }
            self.close()
        }
    }

    /// Closes the overlay if it is `owner`'s.
    func dismiss(owner: UUID) {
        guard self.owner == owner else { return }
        close()
    }

    private func close() {
        panel?.orderOut(nil)
        panel = nil
        owner = nil
    }

    private func fade(_ panel: NSPanel, to alpha: CGFloat, over duration: TimeInterval) {
        NSAnimationContext.runAnimationGroup { animation in
            animation.duration = duration
            panel.animator().alphaValue = alpha
        }
    }

    private static let pictureSpacing: CGFloat = 8

    /// Nil for a name that is not an SF Symbol: the text still says it all.
    private static func makePicture(_ symbol: String) -> NSImageView? {
        guard let image = Symbols.image(symbol)?
            .withSymbolConfiguration(.init(pointSize: 40, weight: .regular)) else { return nil }
        let view = NSImageView(image: image)
        view.contentTintColor = .labelColor
        view.imageScaling = .scaleNone
        return view
    }

    static func makePanel(text: String, symbol: String?, visibleFrame: CGRect) -> NSPanel {
        let label = NSTextField(wrappingLabelWithString: text)
        label.isSelectable = false
        label.font = .systemFont(ofSize: 16, weight: .medium)
        label.textColor = .labelColor
        label.alignment = .center
        label.maximumNumberOfLines = 4
        label.cell?.truncatesLastVisibleLine = true

        let maxWidth = min(UILayout.hudMaxTextWidth, visibleFrame.width - 2 * UILayout.hudPadding.width)
        let textSize = label.sizeThatFits(NSSize(width: maxWidth, height: .greatestFiniteMagnitude))
        let picture = symbol.flatMap(makePicture)
        let pictureSize = picture?.fittingSize ?? .zero
        let contentSize = NSSize(
            width: max(textSize.width, pictureSize.width),
            height: textSize.height + (picture == nil ? 0 : pictureSize.height + pictureSpacing))
        let frame = UILayout.hudFrame(textSize: contentSize, in: visibleFrame)

        let panel = NSPanel(
            contentRect: frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false
        )
        panel.configureOverlay(level: .screenSaver)
        panel.ignoresMouseEvents = true

        let background = NSVisualEffectView.rounded(material: .hudWindow, radius: 16)
        background.frame = NSRect(origin: .zero, size: frame.size)
        label.frame = background.bounds.insetBy(dx: UILayout.hudPadding.width, dy: UILayout.hudPadding.height)
        background.addSubview(label)
        if let picture {
            // The origin is at the bottom left.
            picture.frame = NSRect(
                x: label.frame.minX, y: label.frame.maxY - pictureSize.height,
                width: label.frame.width, height: pictureSize.height)
            label.frame.size.height -= pictureSize.height + pictureSpacing
            background.addSubview(picture)
        }
        panel.contentView = background
        return panel
    }
}

// MARK: Shared by the surfaces of sunmao.ui

extension NSScreen {
    static var withPointer: NSScreen? {
        let pointer = NSEvent.mouseLocation
        return screens.first { NSMouseInRect(pointer, $0.frame, false) } ?? main ?? screens.first
    }
}

extension NSPanel {
    /// Shown on every Space, over full-screen apps too, regardless of whether
    /// Sunmao is active (as an accessory app it hardly ever is).
    func configureOverlay(level: NSWindow.Level) {
        self.level = level
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        hidesOnDeactivate = false
        isReleasedWhenClosed = false
        isOpaque = false
        backgroundColor = .clear
        hasShadow = true
        animationBehavior = .none
    }
}

extension NSVisualEffectView {
    /// Uses a mask image rather than a layer's corner radius, so that the
    /// window's shadow follows the rounded shape.
    static func rounded(material: NSVisualEffectView.Material, radius: CGFloat) -> NSVisualEffectView {
        let view = NSVisualEffectView()
        view.material = material
        view.blendingMode = .behindWindow
        // Would look inactive otherwise: the app is not the active one.
        view.state = .active

        let side = radius * 2 + 1
        let mask = NSImage(size: NSSize(width: side, height: side), flipped: false) { rect in
            NSColor.black.setFill()
            NSBezierPath(roundedRect: rect, xRadius: radius, yRadius: radius).fill()
            return true
        }
        mask.capInsets = NSEdgeInsets(top: radius, left: radius, bottom: radius, right: radius)
        mask.resizingMode = .stretch
        view.maskImage = mask
        return view
    }
}
