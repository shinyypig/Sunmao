import AppKit
import SwiftUI

/// Takes a secret but never shows one: not even its length. What is entered
/// replaces what was stored, on Return or when the field loses the focus.
struct SecretField: NSViewRepresentable {
    let title: String
    let isSet: Bool
    let placeholder: String?
    let commit: (String) -> Void

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeNSView(context: Context) -> NSSecureTextField {
        let field = NSSecureTextField()
        field.bezelStyle = .roundedBezel
        field.delegate = context.coordinator
        field.setContentHuggingPriority(.defaultLow, for: .horizontal)
        return field
    }

    func updateNSView(_ field: NSSecureTextField, context: Context) {
        context.coordinator.commit = commit
        field.placeholderString = isSet ? L("Saved in the keychain") : placeholder ?? L("Not set")
        field.setAccessibilityLabel(title)
    }

    final class Coordinator: NSObject, NSTextFieldDelegate {
        var commit: (String) -> Void = { _ in }

        func controlTextDidEndEditing(_ notification: Notification) {
            guard let field = notification.object as? NSTextField else { return }
            let secret = field.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
            field.stringValue = ""
            if !secret.isEmpty { commit(secret) }
        }
    }
}
