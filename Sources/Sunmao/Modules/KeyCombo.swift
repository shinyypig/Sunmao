import Carbon.HIToolbox
import CoreGraphics

/// A key with modifiers, parsed from strings such as `"cmd+shift+2"`.
///
/// Letters, digits and punctuation name key positions on the ANSI US layout,
/// not the characters the user's current layout produces: hot keys and
/// synthesized key events are both addressed by position.
struct KeyCombo: Hashable {
    struct Modifiers: OptionSet, Hashable {
        let rawValue: Int
        static let command = Modifiers(rawValue: 1 << 0)
        static let control = Modifiers(rawValue: 1 << 1)
        static let option = Modifiers(rawValue: 1 << 2)
        static let shift = Modifiers(rawValue: 1 << 3)
        static let function = Modifiers(rawValue: 1 << 4)
    }

    let keyCode: Int
    let modifiers: Modifiers

    init(_ string: String) throws {
        let parts = string.lowercased().split(separator: "+", omittingEmptySubsequences: false)
            .map { $0.trimmingCharacters(in: .whitespaces) }

        func fail(_ problem: String) -> PluginError {
            PluginError("invalid key combo \"\(string)\": \(problem)")
        }

        var modifiers: Modifiers = []
        for part in parts.dropLast() {
            guard let modifier = Self.modifierNames[part] else {
                if part.isEmpty {
                    throw fail("empty name around \"+\"; the plus character is \"shift+=\"")
                }
                if Self.keyCodes[part] != nil {
                    throw fail("exactly one key is allowed and it must come last, e.g. \"cmd+shift+2\"")
                }
                throw fail("unknown modifier \"\(part)\"; use cmd, ctrl, alt, shift or fn")
            }
            guard !modifiers.contains(modifier) else {
                throw fail("modifier \"\(part)\" is repeated")
            }
            modifiers.insert(modifier)
        }

        let key = parts.last ?? ""
        guard let code = Self.keyCodes[key] else {
            if key.isEmpty {
                throw fail("the key is missing; expected something like \"cmd+shift+2\"")
            }
            if Self.modifierNames[key] != nil {
                throw fail("it has only modifiers; end it with a key, e.g. \"cmd+shift+2\"")
            }
            if let base = Self.shifted[key] {
                throw fail("name the key by its unshifted character: \"shift+\(base)\" instead of \"\(key)\"")
            }
            throw fail(
                "unknown key \"\(key)\"; use a letter, digit, f1-f20, space, return, tab, escape, delete, "
                    + "forwarddelete, left, right, up, down, home, end, pageup, pagedown or one of - = [ ] ; ' , . / \\ `")
        }
        keyCode = code
        self.modifiers = Self.keysWithFunctionFlag.contains(code)
            // These report the fn flag with or without fn, so it cannot
            // distinguish two combos.
            ? modifiers.subtracting(.function)
            : modifiers
    }

    /// Whether it may be a hot key: with cmd, ctrl or alt, or a function key.
    /// Anything less is ordinary typing, which the `hotkey` permission promises
    /// not to see, and which nobody could type any more.
    var isAllowedAsHotKey: Bool {
        !modifiers.isDisjoint(with: [.command, .control, .option]) || Self.functionKeys.contains(keyCode)
    }

    private static let fKeyCodes = Set((1...20).compactMap { keyCodes["f\($0)"] })

    /// Flags for a synthesized event, including the ones real hardware sets
    /// for the key itself. System shortcuts such as ctrl+left compare them.
    var eventFlags: CGEventFlags {
        var flags: CGEventFlags = []
        if modifiers.contains(.command) { flags.insert(.maskCommand) }
        if modifiers.contains(.control) { flags.insert(.maskControl) }
        if modifiers.contains(.option) { flags.insert(.maskAlternate) }
        if modifiers.contains(.shift) { flags.insert(.maskShift) }
        if modifiers.contains(.function) || Self.keysWithFunctionFlag.contains(keyCode) {
            flags.insert(.maskSecondaryFn)
        }
        if Self.arrowKeys.contains(keyCode) { flags.insert(.maskNumericPad) }
        return flags
    }

    /// Modifier mask for `RegisterEventHotKey`.
    var carbonModifiers: UInt32 {
        var mask = 0
        if modifiers.contains(.command) { mask |= cmdKey }
        if modifiers.contains(.control) { mask |= controlKey }
        if modifiers.contains(.option) { mask |= optionKey }
        if modifiers.contains(.shift) { mask |= shiftKey }
        if modifiers.contains(.function) { mask |= Int(kEventKeyModifierFnMask) }
        return UInt32(mask)
    }

    // MARK: Names

    private static let modifierNames: [String: Modifiers] = [
        "cmd": .command,
        "ctrl": .control,
        "alt": .option, "opt": .option, "option": .option,
        "shift": .shift,
        "fn": .function,
    ]

    private static let arrowKeys: Set<Int> = [kVK_LeftArrow, kVK_RightArrow, kVK_UpArrow, kVK_DownArrow]

    private static let functionKeys = [
        kVK_F1, kVK_F2, kVK_F3, kVK_F4, kVK_F5, kVK_F6, kVK_F7, kVK_F8, kVK_F9, kVK_F10,
        kVK_F11, kVK_F12, kVK_F13, kVK_F14, kVK_F15, kVK_F16, kVK_F17, kVK_F18, kVK_F19, kVK_F20,
    ]

    private static let keysWithFunctionFlag: Set<Int> = arrowKeys.union(functionKeys).union([
        kVK_Home, kVK_End, kVK_PageUp, kVK_PageDown, kVK_ForwardDelete,
    ])

    private static let keyCodes: [String: Int] = {
        var codes: [String: Int] = [
            "a": kVK_ANSI_A, "b": kVK_ANSI_B, "c": kVK_ANSI_C, "d": kVK_ANSI_D, "e": kVK_ANSI_E,
            "f": kVK_ANSI_F, "g": kVK_ANSI_G, "h": kVK_ANSI_H, "i": kVK_ANSI_I, "j": kVK_ANSI_J,
            "k": kVK_ANSI_K, "l": kVK_ANSI_L, "m": kVK_ANSI_M, "n": kVK_ANSI_N, "o": kVK_ANSI_O,
            "p": kVK_ANSI_P, "q": kVK_ANSI_Q, "r": kVK_ANSI_R, "s": kVK_ANSI_S, "t": kVK_ANSI_T,
            "u": kVK_ANSI_U, "v": kVK_ANSI_V, "w": kVK_ANSI_W, "x": kVK_ANSI_X, "y": kVK_ANSI_Y,
            "z": kVK_ANSI_Z,
            "0": kVK_ANSI_0, "1": kVK_ANSI_1, "2": kVK_ANSI_2, "3": kVK_ANSI_3, "4": kVK_ANSI_4,
            "5": kVK_ANSI_5, "6": kVK_ANSI_6, "7": kVK_ANSI_7, "8": kVK_ANSI_8, "9": kVK_ANSI_9,
            "-": kVK_ANSI_Minus, "=": kVK_ANSI_Equal,
            "[": kVK_ANSI_LeftBracket, "]": kVK_ANSI_RightBracket,
            ";": kVK_ANSI_Semicolon, "'": kVK_ANSI_Quote,
            ",": kVK_ANSI_Comma, ".": kVK_ANSI_Period, "/": kVK_ANSI_Slash,
            "\\": kVK_ANSI_Backslash, "`": kVK_ANSI_Grave,
            "space": kVK_Space, "tab": kVK_Tab,
            "return": kVK_Return, "enter": kVK_Return,
            "escape": kVK_Escape, "esc": kVK_Escape,
            "delete": kVK_Delete, "forwarddelete": kVK_ForwardDelete,
            "left": kVK_LeftArrow, "right": kVK_RightArrow, "up": kVK_UpArrow, "down": kVK_DownArrow,
            "home": kVK_Home, "end": kVK_End, "pageup": kVK_PageUp, "pagedown": kVK_PageDown,
        ]
        for (index, code) in functionKeys.enumerated() { codes["f\(index + 1)"] = code }
        return codes
    }()

    /// Shifted characters on the US layout, only used to explain mistakes.
    private static let shifted: [String: String] = [
        "!": "1", "@": "2", "#": "3", "$": "4", "%": "5", "^": "6", "&": "7", "*": "8", "(": "9",
        ")": "0", "_": "-", "{": "[", "}": "]", ":": ";", "\"": "'", "<": ",", ">": ".", "?": "/",
        "|": "\\", "~": "`",
    ]
}
