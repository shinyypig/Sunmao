import AppKit
import SwiftUI

/// The shelf along the bottom of the screen. At most one is open. Like the
/// picker it takes the keyboard without activating Sunmao, so that a plugin
/// can paste into the user's app right after a choice.
@MainActor
final class ShelfPanel: NSObject, NSWindowDelegate {
    struct Choice {
        /// More than one if several were marked, in that order.
        let ids: [String]
        let plain: Bool
    }

    private static var current: ShelfPanel?

    private let preview = ShelfPreview()
    private var isPreviewing = false
    /// Gets the choices made while the shelf stays open.
    private let chosen: ((Choice) -> Void)?
    private let owner: UUID
    private let model: ShelfModel
    private let panel = ShelfKeyPanel(
        contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
    private let previousApp = NSWorkspace.shared.frontmostApplication
    private var completion: ((Choice?) -> Void)?

    /// Opens the shelf, or closes the one that is open: pressing the hot key
    /// again puts it away.
    static func open(
        model: ShelfModel, placeholder: String, owner: UUID, chosen: ((Choice) -> Void)? = nil,
        completion: @escaping (Choice?) -> Void
    ) {
        OpenMenu.close()
        if let current {
            current.close(nil, returnsFocus: true)
            return completion(nil)
        }
        guard let screen = NSScreen.withPointer else { return completion(nil) }
        let shelf = ShelfPanel(model: model, owner: owner, chosen: chosen, completion: completion)
        current = shelf
        shelf.show(on: screen, placeholder: placeholder)
    }

    static func dismiss(owner: UUID) {
        guard let current, current.owner == owner else { return }
        current.close(nil, returnsFocus: true)
    }

    /// Shows other items if `owner`'s shelf is open.
    static func update(_ items: [ShelfItem], owner: UUID) {
        guard let current, current.owner == owner else { return }
        current.model.update(items)
    }

    private init(
        model: ShelfModel, owner: UUID, chosen: ((Choice) -> Void)?, completion: @escaping (Choice?) -> Void
    ) {
        self.chosen = chosen
        self.model = model
        self.owner = owner
        self.completion = completion
    }

    private func show(on screen: NSScreen, placeholder: String) {
        let margin: CGFloat = 12
        // Over the Dock, but beside it rather than under the notch of it.
        let frame = CGRect(
            x: screen.frame.minX + margin, y: screen.frame.minY + margin,
            width: screen.frame.width - 2 * margin, height: ShelfView.height)
        let content = NSVisualEffectView.rounded(material: .hudWindow, radius: 20)
        let hosting = ShelfHostingView(rootView: ShelfView(
            model: model, placeholder: placeholder,
            choose: { [weak self] ids, plain in self?.choose(ids, plain: plain) },
            keepOpen: { [weak self] in self?.keepOpen($0) }))
        model.selectionChanged = { [weak self] in self?.showPreview() }
        hosting.sizingOptions = []
        hosting.autoresizingMask = [.width, .height]
        content.frame = CGRect(origin: .zero, size: frame.size)
        hosting.frame = content.bounds
        content.addSubview(hosting)

        panel.configureOverlay(level: .statusBar)
        panel.contentView = content
        panel.delegate = self
        panel.handleKey = { [weak self] in self?.handle($0) ?? false }

        let animates = !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        panel.setFrame(animates ? frame.offsetBy(dx: 0, dy: -40) : frame, display: true)
        panel.alphaValue = animates ? 0 : 1
        panel.orderFrontRegardless()
        panel.makeKey()
        content.layoutSubtreeIfNeeded()
        if let field = Self.textField(in: hosting) { panel.makeFirstResponder(field) }
        if animates {
            NSAnimationContext.runAnimationGroup { context in
                context.duration = 0.16
                context.timingFunction = CAMediaTimingFunction(name: .easeOut)
                panel.animator().setFrame(frame, display: true)
                panel.animator().alphaValue = 1
            }
        }
    }

    private static func textField(in view: NSView) -> NSTextField? {
        if let field = view as? NSTextField, field.isEditable { return field }
        for subview in view.subviews {
            if let field = textField(in: subview) { return field }
        }
        return nil
    }

    // MARK: Choosing

    private func choose(_ ids: [String], plain: Bool) {
        guard !ids.isEmpty else { return }
        let choice = Choice(ids: ids, plain: plain)
        guard model.staysOpen, let chosen else { return close(choice, returnsFocus: true) }
        model.clearMarks()
        if releaseKeyboard() {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { chosen(choice) }
        } else {
            chosen(choice)
        }
    }

    /// While it stays open, the keyboard belongs to the user's app, or there
    /// would be nowhere to paste. A click on a card leaves it there; only the
    /// search field takes it.
    private func keepOpen(_ stays: Bool) {
        model.staysOpen = stays
        panel.becomesKeyOnlyIfNeeded = stays
        panel.canBeDragged = stays
        if stays {
            releaseKeyboard()
        } else {
            panel.makeKey()
        }
    }

    /// The only way to give up the keyboard without activating another app is
    /// to leave the screen for a moment. Returns whether there was a need.
    @discardableResult
    private func releaseKeyboard() -> Bool {
        guard panel.isKeyWindow else { return false }
        setPreviewing(false)
        panel.orderOut(nil)
        panel.orderFrontRegardless()
        return true
    }

    // MARK: Preview

    private func setPreviewing(_ previewing: Bool) {
        isPreviewing = previewing
        if previewing { showPreview() } else { preview.hide() }
    }

    private func showPreview() {
        guard isPreviewing else { return }
        guard let item = model.visible.first(where: { $0.id == model.selection }) else { return setPreviewing(false) }
        preview.show(item, clips: model.clips, above: panel)
    }

    private func close(_ choice: Choice?, returnsFocus: Bool) {
        // Ordering out resigns key, which ends up here again.
        guard let completion else { return }
        self.completion = nil
        if Self.current === self { Self.current = nil }
        setPreviewing(false)
        panel.orderOut(nil)
        AppIcons.forget()
        // Normally Sunmao never became active. If it did, step back.
        if returnsFocus, NSApp.isActive, let previousApp, previousApp != .current, !previousApp.isTerminated {
            NSApp.yieldActivation(to: previousApp)
            previousApp.activate(from: .current)
        }
        // The window server moves the keyboard focus asynchronously.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { completion(choice) }
    }

    func windowDidResignKey(_ notification: Notification) {
        if !model.staysOpen { close(nil, returnsFocus: false) }
    }

    /// Whether the key was used; otherwise it goes to the search field.
    private func handle(_ event: NSEvent) -> Bool {
        let modifiers = event.modifierFlags.intersection([.command, .shift, .option, .control])
        if modifiers == .command, let digit = event.charactersIgnoringModifiers.flatMap(Int.init), (1...9).contains(digit) {
            guard model.visible.indices.contains(digit - 1) else { return true }
            choose([model.visible[digit - 1].id], plain: false)
            return true
        }
        guard modifiers.isEmpty || modifiers == .shift else { return false }
        switch event.keyCode {
        case 123: model.move(by: -1)
        case 124: model.move(by: 1)
        case 36, 76:
            choose(model.chosen, plain: modifiers == .shift)
        case 49 where !model.isTyping && modifiers.isEmpty: setPreviewing(!isPreviewing)
        case 53:
            // One step back at a time.
            if isPreviewing {
                setPreviewing(false)
            } else if !model.marks.isEmpty {
                model.clearMarks()
            } else {
                close(nil, returnsFocus: true)
            }
        case 48, 125, 126: break
        default: return false
        }
        return true
    }
}

/// The first click counts although the shelf is not the key window.
private final class ShelfHostingView: NSHostingView<ShelfView> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

final class ShelfKeyPanel: NSPanel {
    var canBeDragged = false
    var handleKey: ((NSEvent) -> Bool)?

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    override func sendEvent(_ event: NSEvent) {
        // While an input method is composing, the keys are its.
        let isComposing = (firstResponder as? NSTextView)?.hasMarkedText() == true
        if event.type == .keyDown, !isComposing, handleKey?(event) == true { return }
        super.sendEvent(event)
    }

    /// The editing shortcuts normally come from the Edit menu, which a menu
    /// bar app does not show.
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        let actions = [
            "a": #selector(NSText.selectAll(_:)), "c": #selector(NSText.copy(_:)),
            "v": #selector(NSText.paste(_:)), "x": #selector(NSText.cut(_:)),
        ]
        guard event.modifierFlags.intersection([.command, .shift, .option, .control]) == .command,
              let action = event.charactersIgnoringModifiers.flatMap({ actions[$0] })
        else { return super.performKeyEquivalent(with: event) }
        return firstResponder?.tryToPerform(action, with: nil) ?? false
    }
}
