import AppKit

/// An image floating above other windows. Drag to move; double-click, or
/// Escape after clicking it, closes it.
@MainActor
final class PinWindow {
    private let panel: PinPanel
    private var onClose: (() -> Void)?

    /// `topLeft` is in global display coordinates; nil means at the pointer.
    /// `onClose` is called once, however the window gets closed.
    init(image: CGImage, scale: CGFloat, topLeft: CGPoint?, onClose: @escaping () -> Void) {
        self.onClose = onClose

        let size = UILayout.pinSize(pixelWidth: image.width, pixelHeight: image.height, scale: scale)
        let frame: CGRect
        if let topLeft {
            let mainHeight = NSScreen.screens.first?.frame.height ?? 0
            frame = UILayout.pinFrame(
                size: size, topLeft: UILayout.appKitPoint(fromGlobal: topLeft, mainHeight: mainHeight))
        } else {
            // Nobody chose this position, so make sure the image can be seen.
            let atPointer = UILayout.pinFrame(size: size, topLeft: NSEvent.mouseLocation)
            frame = NSScreen.withPointer.map { UILayout.clamp(atPointer, into: $0.visibleFrame) } ?? atPointer
        }

        panel = PinPanel(
            contentRect: frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false
        )
        panel.configureOverlay(level: .floating)

        let view = PinView(frame: NSRect(origin: .zero, size: size))
        view.wantsLayer = true
        view.layer?.contents = image
        view.layer?.contentsGravity = .resize
        view.close = { [weak self] in self?.close() }
        panel.contentView = view
        panel.setFrame(frame, display: false)
    }

    func show() {
        panel.orderFrontRegardless()
    }

    func close() {
        guard let onClose else { return }
        self.onClose = nil
        panel.orderOut(nil)
        onClose()
    }
}

private final class PinPanel: NSPanel {
    /// Only true from a click until the focus goes elsewhere. When a key
    /// window closes, AppKit looks for another one that can take over; a pin
    /// must not catch the keystrokes meant for the user's app that way.
    var acceptsKey = false

    override var canBecomeKey: Bool { acceptsKey }
    override var canBecomeMain: Bool { false }

    override func resignKey() {
        super.resignKey()
        acceptsKey = false
    }

    /// The position is the caller's or the user's choice.
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect { frameRect }
}

private final class PinView: NSView {
    var close: (() -> Void)?

    override var acceptsFirstResponder: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    /// Dragging is started by hand in `mouseDown`; if AppKit did it, the view
    /// would not see the clicks.
    override var mouseDownCanMoveWindow: Bool { false }

    override func mouseDown(with event: NSEvent) {
        if event.clickCount >= 2 {
            close?()
            return
        }
        if let panel = window as? PinPanel {
            panel.acceptsKey = true
            panel.makeKey()
            panel.makeFirstResponder(self)
        }
        window?.performDrag(with: event)
    }

    override func keyDown(with event: NSEvent) {
        let isEscape = event.keyCode == 53
        if isEscape {
            close?()
        } else {
            super.keyDown(with: event)
        }
    }
}
