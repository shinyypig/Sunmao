import AppKit

/// A translucent rectangle that shows where a window is about to go. There
/// is one for the whole app, like there is one pointer. Main thread only.
@MainActor
final class FramePreview {
    static let shared = FramePreview()

    private var panel: NSPanel?
    private var box: PreviewBox?
    /// Who put it up: only they, or a newer preview, take it down.
    private var owner: String?
    private var timeout: Task<Void, Never>?
    var isShown: Bool { panel != nil }

    /// Frames are in global coordinates, origin top left. `start` is where it
    /// grows from when it is not on screen yet.
    func show(_ frame: CGRect, from start: CGRect?, symbol: String?, owner: String) {
        self.owner = owner
        guard let mainHeight = NSScreen.screens.first?.frame.height else { return }
        let target = ScreenGeometry.flip(frame, mainHeight: mainHeight)
        let center = CGPoint(x: target.midX, y: target.midY)
        guard let screen = NSScreen.screens.first(where: { $0.frame.contains(center) }) ?? NSScreen.main else { return }

        func local(_ rect: CGRect) -> CGRect { rect.offsetBy(dx: -screen.frame.minX, dy: -screen.frame.minY) }
        // Exactly the window's frame, so that the window fills it in the end.
        let end = local(target)

        if panel?.frame != screen.frame || box == nil {
            panel?.orderOut(nil)
            makePanel(on: screen)
            box?.frame = start.map { local(ScreenGeometry.flip($0, mainHeight: mainHeight)) } ?? end
            box?.alphaValue = 0
        }
        guard let panel, let box else { return }
        box.setSymbol(symbol)
        panel.orderFrontRegardless()
        animate(0.18) {
            box.animator().frame = end
            box.animator().alphaValue = 1
        }

        // Never left behind on the screen, whatever happened to the gesture
        // or the plugin.
        timeout?.cancel()
        timeout = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(10))
            if !Task.isCancelled { self?.hide(owner: owner) }
        }
    }

    func hide(owner: String) {
        guard self.owner == owner, let panel, let box else { return }
        self.owner = nil
        timeout?.cancel()
        self.panel = nil
        self.box = nil
        // Holds the panel until it has faded; a new preview gets its own.
        animate(0.2, { box.animator().alphaValue = 0 }) {
            MainActor.assumeIsolated { panel.orderOut(nil) }
        }
    }

    private func animate(_ duration: Double, _ changes: () -> Void, done: (@Sendable () -> Void)? = nil) {
        let isReduced = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        NSAnimationContext.runAnimationGroup({ context in
            context.duration = isReduced ? 0 : duration
            context.timingFunction = CAMediaTimingFunction(name: .easeOut)
            changes()
        }, completionHandler: done)
    }

    private func makePanel(on screen: NSScreen) {
        let panel = NSPanel(
            contentRect: screen.frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.level = .statusBar
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.ignoresMouseEvents = true
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.animationBehavior = .none
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        let content = NSView(frame: CGRect(origin: .zero, size: screen.frame.size))
        content.wantsLayer = true
        let box = PreviewBox(frame: .zero)
        content.addSubview(box)
        panel.contentView = content
        panel.setFrame(screen.frame, display: false)
        self.panel = panel
        self.box = box
    }
}

/// The rectangle itself, with an optional symbol in the middle.
final class PreviewBox: NSView {
    private let badge = NSView()
    private let image = NSImageView()
    private static let badgeSize: CGFloat = 72

    override init(frame: CGRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.cornerRadius = 16
        layer?.cornerCurve = .continuous
        layer?.borderWidth = 2

        badge.wantsLayer = true
        badge.layer?.cornerRadius = Self.badgeSize / 2
        badge.layer?.backgroundColor = NSColor.black.withAlphaComponent(0.6).cgColor
        badge.frame.size = CGSize(width: Self.badgeSize, height: Self.badgeSize)
        image.frame = badge.bounds
        image.contentTintColor = .white
        image.symbolConfiguration = .init(pointSize: 28, weight: .semibold)
        badge.addSubview(image)
        badge.isHidden = true
        addSubview(badge)
        centerBadge()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not used") }

    override var wantsUpdateLayer: Bool { true }

    override func updateLayer() {
        layer?.backgroundColor = NSColor.controlAccentColor.withAlphaComponent(0.22).cgColor
        layer?.borderColor = NSColor.controlAccentColor.withAlphaComponent(0.9).cgColor
    }

    override func setFrameSize(_ size: NSSize) {
        super.setFrameSize(size)
        centerBadge()
    }

    private func centerBadge() {
        badge.frame.origin = CGPoint(
            x: (bounds.width - Self.badgeSize) / 2, y: (bounds.height - Self.badgeSize) / 2)
    }

    func setSymbol(_ name: String?) {
        image.image = name.flatMap { NSImage(systemSymbolName: $0, accessibilityDescription: nil) }
        badge.isHidden = image.image == nil
    }
}
