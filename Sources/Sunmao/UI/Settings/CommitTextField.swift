import AppKit
import SwiftUI

/// A text field that hands over its text on Return and when it loses the
/// focus, not on every key press. Escape puts the old text back.
///
/// In AppKit because SwiftUI gives no reliable end of editing when the field
/// disappears, for instance when another plugin is selected.
struct CommitTextField: NSViewRepresentable {
    let title: String
    let text: String
    var placeholder: String?
    var alignment = NSTextAlignment.natural
    /// Takes the text the user entered and returns the one to show for it,
    /// which differs when the entry was corrected or refused.
    let commit: (String) -> String

    func makeNSView(context: Context) -> CommittingTextField { CommittingTextField() }

    func updateNSView(_ field: CommittingTextField, context: Context) {
        field.commitText = commit
        field.placeholderString = placeholder
        field.alignment = alignment
        field.setAccessibilityLabel(title)
        field.show(text)
    }
}

final class CommittingTextField: NSTextField, NSTextFieldDelegate {
    var commitText: (String) -> String = { $0 }
    private var stored = ""
    /// The user has typed something that is not handed over yet.
    private var hasDraft = false

    init() {
        super.init(frame: .zero)
        isEditable = true
        isSelectable = true
        isBordered = true
        isBezeled = true
        bezelStyle = .roundedBezel
        drawsBackground = true
        usesSingleLineMode = true
        lineBreakMode = .byTruncatingTail
        cell?.isScrollable = true
        delegate = self
        setContentHuggingPriority(.defaultLow, for: .horizontal)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    /// Shows a stored value, but never over what the user is typing.
    func show(_ text: String) {
        stored = text
        if !hasDraft, stringValue != text { stringValue = text }
    }

    func controlTextDidChange(_ notification: Notification) {
        hasDraft = true
    }

    func controlTextDidEndEditing(_ notification: Notification) {
        commitDraft()
    }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
        guard selector == #selector(cancelOperation(_:)), hasDraft else { return false }
        hasDraft = false
        stringValue = stored
        return true
    }

    override func viewWillMove(toWindow newWindow: NSWindow?) {
        super.viewWillMove(toWindow: newWindow)
        commitDraft()
        // Editing goes on in a window that is closed or left for another
        // app, but the user would expect the entry to count by then.
        let center = NotificationCenter.default
        center.removeObserver(self, name: NSWindow.didResignKeyNotification, object: nil)
        if let newWindow {
            center.addObserver(
                self, selector: #selector(commitDraft), name: NSWindow.didResignKeyNotification, object: newWindow)
        }
    }

    @objc private func commitDraft() {
        guard hasDraft else { return }
        hasDraft = false
        show(commitText(stringValue))
    }
}
