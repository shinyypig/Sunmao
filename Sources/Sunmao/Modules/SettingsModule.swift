import Foundation
import JavaScriptCore

/// `sunmao.settings`: the values of the settings a plugin declares under
/// `settings` in its manifest. The host draws the controls and stores the
/// values; the plugin reads them and is told when one changes. Always
/// available.
///
///     sunmao.settings.get(key)                     -> boolean | number | string | [string]
///     sunmao.settings.all()                        -> {key: value}
///     sunmao.settings.set(key, value)
///     sunmao.settings.onChange(key, (value) => {})        -> unsubscribe
///     sunmao.settings.onChange((key, value) => {})        -> unsubscribe
///     sunmao.settings.bindHotkey(key, callback)           -> unbind
///
/// `bindHotkey` registers the key combo stored in a `hotkey` setting with
/// `sunmao.hotkey` and registers it again whenever the user changes it. An
/// empty value means no hot key. It needs the `hotkey` permission.
final class SettingsModule: HostModule {
    static let name = "settings"
    static let permission: String? = nil

    private let context: PluginContext
    private let definitions: [String: SettingDefinition]
    private var callbacks: [Int: (key: String?, function: JSValue)] = [:]
    private var nextID = 1
    private var observer: Int?

    init(context: PluginContext) {
        self.context = context
        definitions = Dictionary(
            (context.manifest.settings ?? []).map { ($0.key, $0) },
            uniquingKeysWith: { first, _ in first }
        )
    }

    func install(into namespace: JSValue) {
        let id = context.id

        namespace.setFunction("get") { [unowned self] arguments in
            let definition = try self.definition(arguments.string(at: 0, "key"))
            return SettingsStore.shared.value(for: definition, plugin: id).plain
        }

        namespace.setFunction("all") { [unowned self] _ in
            // Without secrets: whoever logs all settings would log those too.
            self.definitions.filter { $0.value.kind != .secret }
                .mapValues { SettingsStore.shared.value(for: $0, plugin: id).plain }
        }

        namespace.setFunction("set") { [unowned self] arguments in
            let definition = try self.definition(arguments.string(at: 0, "key"))
            guard let raw = arguments.value(at: 1)?.toObject(), let value = SettingValue(plain: raw) else {
                throw PluginError("value must be a boolean, a number, a string or an array of strings")
            }
            try SettingsStore.shared.set(value, for: definition, plugin: id)
            return nil
        }

        namespace.setFunction("onChange") { [unowned self] arguments in
            var key: String?
            let function: JSValue
            if arguments.value(at: 0)?.isString == true {
                key = try self.definition(arguments.string(at: 0, "key")).key
                function = try arguments.function(at: 1, "callback")
            } else {
                function = try arguments.function(at: 0, "callback")
            }
            let subscription = self.nextID
            self.nextID += 1
            self.callbacks[subscription] = (key, function)

            let unsubscribe: @convention(block) () -> Void = { [weak self] in
                self?.callbacks.removeValue(forKey: subscription)
            }
            return JSValue(object: unsubscribe, in: function.context)
        }

        // Written in JavaScript because it only combines two namespaces.
        let makeBindHotkey = namespace.context.evaluateScript("""
            (function (settings) {
                return function bindHotkey(key, callback) {
                    if (typeof callback !== 'function') throw new Error('callback must be a function');
                    let unregister = null;
                    const bind = () => {
                        if (unregister) { unregister(); unregister = null; }
                        const combo = settings.get(key);
                        if (!combo) return;
                        try {
                            unregister = sunmao.hotkey.register(combo, callback);
                        } catch (error) {
                            console.error('setting "' + key + '": ' + error.message);
                        }
                    };
                    bind();
                    const unsubscribe = settings.onChange((changed) => {
                        if (changed === key) return bind();
                        // The combo may have been held by another setting of
                        // this plugin that has just let go of it. Wait for
                        // that setting's own handler to run first.
                        if (!unregister) setTimeout(() => { if (!unregister) bind(); }, 0);
                    });
                    return () => {
                        unsubscribe();
                        if (unregister) { unregister(); unregister = null; }
                    };
                };
            })
            """)
        if let bindHotkey = makeBindHotkey?.call(withArguments: [namespace]) {
            namespace.setObject(bindHotkey, forKeyedSubscript: "bindHotkey" as NSString)
        }

        // The store reports changes on the thread that made them, usually
        // the main thread: only plain values cross over to the plugin queue.
        observer = SettingsStore.shared.observe(plugin: id) { [weak self] key, value in
            let plain = value.plain
            self?.context.perform {
                guard let self else { return }
                for (_, callback) in self.callbacks.sorted(by: { $0.key < $1.key }) {
                    if let wanted = callback.key {
                        if wanted == key { callback.function.call(withArguments: [plain]) }
                    } else {
                        // The same goes for listening to everything.
                        let isSecret = self.definitions[key]?.kind == .secret
                        callback.function.call(withArguments: isSecret ? [key] : [key, plain])
                    }
                }
            }
        }
    }

    func teardown() {
        if let observer {
            SettingsStore.shared.removeObserver(observer, plugin: context.id)
        }
        callbacks.removeAll()
    }

    private func definition(_ key: String) throws -> SettingDefinition {
        guard let definition = definitions[key] else {
            throw PluginError("unknown setting \"\(key)\": declare it under \"settings\" in manifest.json")
        }
        return definition
    }
}
