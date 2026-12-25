/// Lets a shortcut recorder have Sunmao's own hot keys while it is recording.
///
/// macOS turns a registered hot key into a Carbon event before any window
/// sees the key press. `HotkeyCenter` therefore asks here first: while a
/// handler is set, it gets the combo and no plugin is called.
///
/// Main thread only, like `HotkeyCenter`.
enum HotkeyCapture {
    static var handler: ((KeyCombo) -> Void)?
}
