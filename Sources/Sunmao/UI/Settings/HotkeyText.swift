import AppKit
import Carbon.HIToolbox

/// Key combos as text: the string a plugin's setting stores, and the symbols
/// the user reads. `KeyCombo` stays the only authority on what is valid.
enum HotkeyText {
    /// What a key press means while a shortcut is being recorded.
    enum Press: Equatable {
        case cancel
        case clear
        case record(String)
        /// Not usable as a shortcut; the text says why.
        case refuse(String)
    }

    static func press(keyCode: Int, modifiers: KeyCombo.Modifiers) -> Press {
        // Forward delete always reports fn, so fn does not count here.
        if modifiers.subtracting(.function).isEmpty {
            if keyCode == kVK_Escape { return .cancel }
            if keyCode == kVK_Delete || keyCode == kVK_ForwardDelete { return .clear }
        }
        guard let string = string(keyCode: keyCode, modifiers: modifiers), let combo = try? KeyCombo(string) else {
            return .refuse(L("This key cannot be used in a shortcut."))
        }
        // Without a modifier the key could no longer be typed anywhere.
        guard !combo.modifiers.isEmpty || functionKeys.contains(keyCode) else {
            return .refuse(L("Hold ⌘, ⌃, ⌥ or ⇧ as well."))
        }
        return .record(string)
    }

    /// The combo in the syntax `KeyCombo` parses, or nil if it has no name
    /// for the key, such as those on the numeric keypad.
    static func string(keyCode: Int, modifiers: KeyCombo.Modifiers) -> String? {
        guard let key = keyNames[keyCode], let bare = try? KeyCombo(key) else { return nil }
        func joined(_ modifiers: KeyCombo.Modifiers) -> String {
            (modifierTexts.filter { modifiers.contains($0.modifier) }.map(\.name) + [key]).joined(separator: "+")
        }
        // Parsing drops an fn that only comes with the key itself, as it
        // does for arrows. Written out, it would be noise.
        guard let combo = try? KeyCombo(joined(modifiers)), combo.keyCode == bare.keyCode else { return nil }
        return joined(combo.modifiers)
    }

    /// The combo as menus show it, such as "⇧⌘2". Nil if it is not valid.
    static func symbols(for string: String) -> String? {
        guard let combo = try? KeyCombo(string), let key = keyNames[combo.keyCode] else { return nil }
        // Menus always use this order.
        let order: [KeyCombo.Modifiers] = [.function, .control, .option, .shift, .command]
        let modifiers = order.filter(combo.modifiers.contains).compactMap { modifier in
            modifierTexts.first { $0.modifier == modifier }?.symbol
        }
        return modifiers.joined() + (keySymbols[key] ?? key.uppercased())
    }

    /// Whether two stored strings mean the same keys, however written.
    static func areSame(_ first: String, _ second: String) -> Bool {
        guard let first = try? KeyCombo(first), let second = try? KeyCombo(second) else { return false }
        return first == second
    }

    static func modifiers(_ flags: NSEvent.ModifierFlags) -> KeyCombo.Modifiers {
        var modifiers: KeyCombo.Modifiers = []
        if flags.contains(.command) { modifiers.insert(.command) }
        if flags.contains(.control) { modifiers.insert(.control) }
        if flags.contains(.option) { modifiers.insert(.option) }
        if flags.contains(.shift) { modifiers.insert(.shift) }
        if flags.contains(.function) { modifiers.insert(.function) }
        return modifiers
    }

    // MARK: Names

    private static let modifierTexts: [(modifier: KeyCombo.Modifiers, name: String, symbol: String)] = [
        (.command, "cmd", "⌘"),
        (.control, "ctrl", "⌃"),
        (.option, "alt", "⌥"),
        (.shift, "shift", "⇧"),
        (.function, "fn", "fn "),
    ]

    private static let functionKeyNames = (1...20).map { "f\($0)" }
    private static let functionKeys = Set(functionKeyNames.compactMap { try? KeyCombo($0).keyCode })

    /// Key code to name, found by parsing the names, so that the codes are
    /// written down in `KeyCombo` only.
    private static let keyNames: [Int: String] = {
        let names = "abcdefghijklmnopqrstuvwxyz0123456789-=[];',./\\`".map(String.init)
            + functionKeyNames + Array(keySymbols.keys)
        return Dictionary(
            names.compactMap { name in (try? KeyCombo(name)).map { ($0.keyCode, name) } },
            uniquingKeysWith: { first, _ in first }
        )
    }()

    /// Keys that are not shown as their name in capitals.
    private static var keySymbols: [String: String] { [
        "space": L("Space"), "tab": "⇥", "return": "↩", "escape": "⎋",
        "delete": "⌫", "forwarddelete": "⌦",
        "left": "←", "right": "→", "up": "↑", "down": "↓",
        "home": "↖", "end": "↘", "pageup": "⇞", "pagedown": "⇟",
    ] }
}
