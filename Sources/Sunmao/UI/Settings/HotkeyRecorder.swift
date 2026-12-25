import AppKit
import SwiftUI

/// A button that shows a shortcut and records a new one when clicked.
struct HotkeyRecorder: NSViewRepresentable {
    let title: String
    /// The stored combo string, empty for none.
    let combo: String
    /// Called with the new combo, or an empty string to remove it.
    let record: (String) -> Void
    /// Called with what is wrong with the keys just pressed, nil once that
    /// no longer matters.
    let report: (String?) -> Void

    func makeNSView(context: Context) -> HotkeyRecorderButton { HotkeyRecorderButton() }

    func updateNSView(_ button: HotkeyRecorderButton, context: Context) {
        button.combo = combo
        button.record = record
        button.report = report
        button.setAccessibilityLabel(title)
    }

    static func dismantleNSView(_ button: HotkeyRecorderButton, coordinator: ()) {
        button.finish()
    }
}

final class HotkeyRecorderButton: NSButton {
    private enum Phase {
        case idle
        case recording
        /// Done, but the keys are still down. Their repeats must reach
        /// neither the menu (holding ⌘W would close the window) nor a plugin
        /// that has just registered the new combo.
        case waitingForRelease
    }

    var combo = "" { didSet { updateTitle() } }
    var record: (String) -> Void = { _ in }
    var report: (String?) -> Void = { _ in }

    private static weak var active: HotkeyRecorderButton?
    private var phase = Phase.idle { didSet { updateTitle() } }
    private var monitor: Any?

    init() {
        super.init(frame: .zero)
        bezelStyle = .push
        setButtonType(.momentaryPushIn)
        target = self
        action = #selector(startRecording)
        setContentHuggingPriority(.defaultLow, for: .horizontal)
        updateTitle()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    @objc func startRecording() {
        Self.active?.finish()
        Self.active = self
        phase = .recording
        report(nil)

        HotkeyCapture.handler = { [weak self] combo in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.handleKey(keyCode: combo.keyCode, modifiers: combo.modifiers)
                // Hot keys do not repeat, and their release is not reported.
                if self.phase == .waitingForRelease { self.finish() }
            }
        }
        // A monitor sees keys before the main menu does, so ⌘W and ⌘Q can be
        // recorded instead of being carried out.
        monitor = NSEvent.addLocalMonitorForEvents(
            matching: [.keyDown, .keyUp, .flagsChanged, .leftMouseDown, .rightMouseDown, .otherMouseDown]
        ) { [weak self] event in
            MainActor.assumeIsolated { self?.consumes(event) ?? false } ? nil : event
        }
        NotificationCenter.default.addObserver(
            self, selector: #selector(windowResignedKey), name: NSWindow.didResignKeyNotification, object: window)
    }

    /// Stops listening, whatever the phase. Safe to call at any time.
    func finish() {
        guard phase != .idle else { return }
        phase = .idle
        HotkeyCapture.handler = nil
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        NotificationCenter.default.removeObserver(self, name: NSWindow.didResignKeyNotification, object: nil)
        Self.active = nil
    }

    override func viewWillMove(toWindow newWindow: NSWindow?) {
        super.viewWillMove(toWindow: newWindow)
        finish()
    }

    @objc private func windowResignedKey() {
        stopRecording()
    }

    /// Finishes from an event, where it is safe to change what is shown.
    private func stopRecording() {
        if phase == .recording { report(nil) }
        finish()
    }

    /// Handles an event sent to the app. True if nothing else may see it.
    func consumes(_ event: NSEvent) -> Bool {
        switch event.type {
        case .keyDown:
            if phase == .waitingForRelease, !event.isARepeat {
                finish()
                return false
            }
            // A repeat while recording is of a key pressed before.
            if !event.isARepeat {
                handleKey(keyCode: Int(event.keyCode), modifiers: HotkeyText.modifiers(event.modifierFlags))
            }
            return true
        case .keyUp:
            if phase == .waitingForRelease { finish() }
            return false
        case .flagsChanged:
            if phase == .waitingForRelease, HotkeyText.modifiers(event.modifierFlags).isEmpty { finish() }
            return false
        default:
            // A click ends recording. On this button that is all it does,
            // otherwise it would start again.
            let isRecording = phase == .recording
            stopRecording()
            return isRecording && event.window === window && bounds.contains(convert(event.locationInWindow, from: nil))
        }
    }

    func handleKey(keyCode: Int, modifiers: KeyCombo.Modifiers) {
        guard phase == .recording else { return }
        switch HotkeyText.press(keyCode: keyCode, modifiers: modifiers) {
        case .refuse(let reason):
            report(reason)
            return
        case .cancel:
            break
        case .clear:
            record("")
        case .record(let combo):
            record(combo)
        }
        report(nil)
        phase = .waitingForRelease
    }

    private func updateTitle() {
        if phase == .recording {
            title = L("Type shortcut…")
        } else if combo.isEmpty {
            title = L("Record Shortcut")
        } else {
            // A plugin or a manifest can hold something that does not parse.
            title = HotkeyText.symbols(for: combo) ?? combo
        }
        setAccessibilityValue(title)
    }
}
