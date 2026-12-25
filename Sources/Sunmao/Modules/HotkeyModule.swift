import Carbon.HIToolbox
import Foundation
import JavaScriptCore

/// `sunmao.hotkey`: system-wide keyboard shortcuts.
///
///     sunmao.hotkey.register(combo, callback) -> unregister
///
/// Needs no system permission. The combo syntax is `KeyCombo`'s.
final class HotkeyModule: HostModule {
    static let name = "hotkey"
    static let permission: String? = "hotkey"

    private let context: PluginContext
    /// Callbacks by registration. They stay here, on the plugin queue;
    /// `HotkeyCenter` lives on the main thread and never sees a JSValue.
    private var callbacks: [UInt32: JSValue] = [:]

    init(context: PluginContext) {
        self.context = context
    }

    func install(into namespace: JSValue) {
        namespace.setFunction("register") { [unowned self] arguments in
            let combo = try arguments.string(at: 0, "combo")
            let callback = try arguments.function(at: 1, "callback")
            return try self.register(combo, callback)
        }
    }

    func teardown() {
        for id in callbacks.keys { release(id) }
        callbacks.removeAll()
    }

    private func register(_ string: String, _ callback: JSValue) throws -> Any {
        let combo = try KeyCombo(string)
        guard combo.isAllowedAsHotKey else {
            throw PluginError("hot key \"\(string)\" needs cmd, ctrl or alt; only function keys work without")
        }
        let context = context

        // Carbon hot keys are main-thread only, and the caller needs the
        // outcome now. The main thread never waits for a plugin queue, so
        // waiting for it here cannot deadlock.
        let (id, clashesWithSystem) = try DispatchQueue.main.sync {
            let id = try HotkeyCenter.shared.register(combo, named: string, owner: context) { [weak self] id in
                context.perform {
                    self?.callbacks[id]?.call(withArguments: [])
                }
            }
            return (id, HotkeyCenter.shared.isSystemShortcut(combo))
        }
        callbacks[id] = callback

        if clashesWithSystem {
            context.log(.warn, "hot key \"\(string)\" is also a macOS keyboard shortcut and may not fire; "
                + "choose another, or turn the macOS one off in System Settings > Keyboard > Keyboard Shortcuts")
        }

        let unregister: @convention(block) () -> Void = { [weak self] in
            guard let self, self.callbacks.removeValue(forKey: id) != nil else { return }
            self.release(id)
        }
        return unsafeBitCast(unregister, to: AnyObject.self)
    }

    private func release(_ id: UInt32) {
        DispatchQueue.main.async { HotkeyCenter.shared.unregister(id) }
    }
}

/// Owns every hot key of the app and the one event handler that receives
/// them. Main thread only.
private final class HotkeyCenter {
    static let shared = HotkeyCenter()

    private struct Entry {
        let combo: KeyCombo
        let owner: PluginContext
        let reference: EventHotKeyRef
        let fire: (UInt32) -> Void
    }

    private static let signature: OSType = 0x534E_4D4F  // "SNMO"

    private var entries: [UInt32: Entry] = [:]
    private var nextID: UInt32 = 1
    private var handler: EventHandlerRef?

    func register(
        _ combo: KeyCombo, named string: String, owner: PluginContext, fire: @escaping (UInt32) -> Void
    ) throws -> UInt32 {
        dispatchPrecondition(condition: .onQueue(.main))
        try installHandler()

        if let (id, entry) = entries.first(where: { $0.value.combo == combo }) {
            guard !entry.owner.isAlive else {
                let holder = entry.owner === owner ? "this plugin" : "the plugin \"\(entry.owner.id)\""
                throw PluginError("hot key \"\(string)\" is already registered by \(holder)")
            }
            // On a reload the new instance can get here before the old one
            // has been torn down, since each has its own queue.
            unregister(id)
        }

        let id = nextID
        // An ordinary registration succeeds even when another app holds the
        // combo exclusively, but then never fires. Only an exclusive one
        // reports that, so try it first; keeping it would silence other apps.
        let probe = try add(combo, named: string, id: id, options: OptionBits(kEventHotKeyExclusive))
        UnregisterEventHotKey(probe)
        let reference = try add(combo, named: string, id: id, options: OptionBits(kEventHotKeyNoOptions))

        nextID += 1
        entries[id] = Entry(combo: combo, owner: owner, reference: reference, fire: fire)
        return id
    }

    func unregister(_ id: UInt32) {
        dispatchPrecondition(condition: .onQueue(.main))
        guard let entry = entries.removeValue(forKey: id) else { return }
        UnregisterEventHotKey(entry.reference)
    }

    /// True if the combo is an enabled shortcut in System Settings. macOS
    /// accepts the registration, but usually acts on the shortcut itself.
    func isSystemShortcut(_ combo: KeyCombo) -> Bool {
        var list: Unmanaged<CFArray>?
        guard CopySymbolicHotKeys(&list) == noErr,
              let shortcuts = list?.takeRetainedValue() as? [[String: Any]]
        else { return false }
        return shortcuts.contains { shortcut in
            guard shortcut[kHISymbolicHotKeyEnabled as String] as? Bool == true,
                  shortcut[kHISymbolicHotKeyCode as String] as? Int == combo.keyCode,
                  let modifiers = shortcut[kHISymbolicHotKeyModifiers as String] as? Int
            else { return false }
            // The fn bit comes with the key for arrows and function keys.
            let ignored = combo.modifiers.contains(.function) ? 0 : Int(kEventKeyModifierFnMask)
            return modifiers & ~ignored == Int(combo.carbonModifiers)
        }
    }

    private func add(_ combo: KeyCombo, named string: String, id: UInt32, options: OptionBits) throws -> EventHotKeyRef {
        var reference: EventHotKeyRef?
        let status = RegisterEventHotKey(
            UInt32(combo.keyCode), combo.carbonModifiers,
            EventHotKeyID(signature: Self.signature, id: id),
            GetEventDispatcherTarget(), options, &reference)
        if status == OSStatus(eventHotKeyExistsErr) {
            throw PluginError("hot key \"\(string)\" is already taken by another app")
        }
        guard status == noErr, let reference else {
            throw PluginError("macOS refused the hot key \"\(string)\" (error \(status))")
        }
        return reference
    }

    private func installHandler() throws {
        guard handler == nil else { return }
        var type = EventTypeSpec(
            eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        // The dispatcher target, unlike the application target, also gets
        // hot keys while a menu is open.
        let status = InstallEventHandler(GetEventDispatcherTarget(), { _, event, _ in
            var id = EventHotKeyID()
            let status = GetEventParameter(
                event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID),
                nil, MemoryLayout<EventHotKeyID>.size, nil, &id)
            guard status == noErr, id.signature == HotkeyCenter.signature,
                  let entry = HotkeyCenter.shared.entries[id.id]
            else { return OSStatus(eventNotHandledErr) }
            // HOOK for the shortcut recorder in the plugin settings: while it
            // records, it gets the combo and the plugin does not.
            if let capture = HotkeyCapture.handler {
                capture(entry.combo)
                return noErr
            }
            entry.fire(id.id)
            return noErr
        }, 1, &type, nil, &handler)
        guard status == noErr else {
            throw PluginError("could not install the hot key handler (error \(status))")
        }
    }
}
