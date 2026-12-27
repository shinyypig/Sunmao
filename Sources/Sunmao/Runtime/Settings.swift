import Foundation

/// The value of one setting: a boolean, a number, a string or a list of strings.
enum SettingValue: Equatable, Decodable {
    case bool(Bool)
    case number(Double)
    case string(String)
    case list([String])

    /// The value as JavaScript and JSON see it.
    var plain: Any {
        switch self {
        case .bool(let value):
            return value
        case .number(let value):
            return value.rounded() == value && abs(value) < 1e15 ? Int(value) : value
        case .string(let value):
            return value
        case .list(let value):
            return value
        }
    }

    init?(plain: Any) {
        if let number = plain as? NSNumber {
            // A JSON or JavaScript boolean arrives as an NSNumber too.
            let isBoolean = CFGetTypeID(number) == CFBooleanGetTypeID()
            self = isBoolean ? .bool(number.boolValue) : .number(number.doubleValue)
        } else if let string = plain as? String {
            self = .string(string)
        } else if let list = plain as? [String] {
            self = .list(list)
        } else {
            return nil
        }
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        if let value = try? container.decode(Bool.self) {
            self = .bool(value)
        } else if let value = try? container.decode(Double.self) {
            self = .number(value)
        } else if let value = try? container.decode([String].self) {
            self = .list(value)
        } else {
            self = .string(try container.decode(String.self))
        }
    }

    var label: String {
        switch self {
        case .bool(let value): value ? "On" : "Off"
        case .number: "\(plain)"
        case .string(let value): value
        case .list(let value): value.joined(separator: ", ")
        }
    }
}

/// One entry of `settings` in a plugin's manifest. The host draws a control
/// for it in the plugin's settings and stores what the user chooses.
///
/// ```json
/// { "key": "hotkey",   "type": "hotkey", "title": "Take screenshot", "default": "cmd+shift+2" }
/// { "key": "fingers",  "type": "select", "title": "Fingers", "options": [3, 4], "default": 3 }
/// { "key": "unit",     "type": "select", "title": "Unit",
///   "options": [{ "value": "c", "title": "Celsius" }, { "value": "f", "title": "Fahrenheit" }] }
/// { "key": "maxItems", "type": "number", "title": "Items to keep", "default": 50, "min": 1, "max": 500 }
/// { "key": "sound",    "type": "toggle", "title": "Play a sound", "default": false }
/// { "key": "city",     "type": "text",   "title": "City", "placeholder": "Berlin" }
/// { "key": "apps",     "type": "apps",   "title": "Ignore", "default": ["com.apple.Terminal"] }
/// ```
struct SettingDefinition: Decodable, Equatable {
    enum Kind: String, CaseIterable {
        /// A switch. Value: boolean. Default `false`.
        case toggle
        /// A text field. Value: string. Default `""`.
        case text
        /// A number field. Value: number, kept within `min` and `max`. Default `0`.
        case number
        /// A menu of `options`. Value: one of the option values. Default: the first.
        case select
        /// A shortcut recorder. Value: a key combo string, or `""` for none.
        case hotkey
        /// Apps ticked in a list of those installed. Value: an array of bundle
        /// ids, sorted. Default: none.
        case apps
        /// A field for a password or an API key, kept in the keychain and
        /// never shown again. Value: string, `""` for none. Has no default.
        case secret
    }

    struct Option: Equatable {
        let value: SettingValue
        var title: String
    }

    /// The name the plugin reads the value by. Unique within the plugin.
    let key: String
    let kind: Kind
    /// The label next to the control.
    var title: String
    /// A longer explanation under the control.
    var description: String?
    let defaultValue: SettingValue
    /// For `select`.
    var options: [Option]
    /// For `number`.
    let min: Double?
    let max: Double?
    let step: Double?
    /// For `text`.
    var placeholder: String?

    private enum CodingKeys: String, CodingKey {
        case key, type, title, description, options, min, max, step, placeholder
        case defaultValue = "default"
    }

    private struct OptionObject: Decodable {
        let value: SettingValue
        let title: String?
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)

        guard let key = try? container.decode(String.self, forKey: .key), !key.isEmpty else {
            throw PluginError("manifest.json: every setting needs a \"key\" string")
        }
        func fail(_ message: String) -> PluginError {
            PluginError("manifest.json: setting \"\(key)\": \(message)")
        }

        guard let type = try? container.decode(String.self, forKey: .type), let kind = Kind(rawValue: type) else {
            let kinds = Kind.allCases.map(\.rawValue).joined(separator: ", ")
            throw fail("\"type\" must be one of \(kinds)")
        }
        guard let title = try? container.decode(String.self, forKey: .title), !title.isEmpty else {
            throw fail("needs a \"title\" string")
        }

        self.key = key
        self.kind = kind
        self.title = title
        description = try? container.decode(String.self, forKey: .description)
        func number(_ field: CodingKeys) throws -> Double? {
            guard container.contains(field) else { return nil }
            guard let value = try? container.decode(Double.self, forKey: field) else {
                throw fail("\"\(field.stringValue)\" must be a number")
            }
            return value
        }
        min = try number(.min)
        max = try number(.max)
        step = try number(.step)
        if let min, let max, min > max { throw fail("\"min\" is greater than \"max\"") }
        if let step, step <= 0 { throw fail("\"step\" must be greater than 0") }
        placeholder = try? container.decode(String.self, forKey: .placeholder)

        // Options are bare values, or objects with a value and a title.
        var options: [Option] = []
        if kind == .select {
            guard var list = try? container.nestedUnkeyedContainer(forKey: .options) else {
                throw fail("a select needs an \"options\" array")
            }
            while !list.isAtEnd {
                if let value = try? list.decode(SettingValue.self) {
                    options.append(Option(value: value, title: value.label))
                } else if let object = try? list.decode(OptionObject.self) {
                    options.append(Option(value: object.value, title: object.title ?? object.value.label))
                } else {
                    throw fail("each option must be a string, a number, or {\"value\", \"title\"}")
                }
            }
            guard !options.isEmpty else { throw fail("\"options\" must not be empty") }
        }
        self.options = options

        var given: SettingValue?
        if container.contains(.defaultValue) {
            guard let value = try? container.decode(SettingValue.self, forKey: .defaultValue) else {
                throw fail("\"default\" must be a boolean, a number, a string or an array of strings")
            }
            given = value
        }

        switch (kind, given) {
        case (.toggle, nil):
            defaultValue = .bool(false)
        case (.text, nil), (.hotkey, nil), (.secret, nil):
            defaultValue = .string("")
        case (.number, nil):
            defaultValue = .number(0)
        case (.apps, nil):
            defaultValue = .list([])
        case (.apps, .list(let ids)?):
            defaultValue = .list(Set(ids).sorted())
        case (.select, nil):
            defaultValue = options[0].value
        case (.number, .number(let value)?):
            guard value >= min ?? -.infinity, value <= max ?? .infinity else {
                throw fail("the default is outside \"min\" and \"max\"")
            }
            defaultValue = given!
        case (.secret, _):
            throw fail("a secret cannot have a default: the manifest is public")
        case (.toggle, .bool?), (.text, .string?), (.hotkey, .string?):
            defaultValue = given!
        case (.select, let value?) where options.contains(where: { $0.value == value }):
            defaultValue = value
        case (.select, _):
            throw fail("the default must be one of the options")
        default:
            throw fail("the default does not fit the type \(kind.rawValue)")
        }
    }

    /// The same setting with its texts replaced where `table` has another.
    func translated(_ table: [String: String]) -> SettingDefinition {
        var result = self
        result.title = table[title] ?? title
        result.description = description.map { table[$0] ?? $0 }
        result.placeholder = placeholder.map { table[$0] ?? $0 }
        for index in options.indices {
            result.options[index].title = table[options[index].title] ?? options[index].title
        }
        return result
    }

    /// Brings a value into the shape this setting stores, or nil if it does
    /// not fit: wrong type, or not one of the options.
    func normalized(_ value: SettingValue) -> SettingValue? {
        switch (kind, value) {
        case (.toggle, .bool), (.text, .string), (.hotkey, .string), (.secret, .string):
            return value
        case (.number, .number(let number)):
            guard number.isFinite else { return nil }
            return .number(Swift.min(Swift.max(number, min ?? -.infinity), max ?? .infinity))
        case (.apps, .list(let ids)):
            // In a fixed order, so that the same choice is the same value.
            return .list(Set(ids).sorted())
        case (.select, _):
            return options.contains { $0.value == value } ? value : nil
        default:
            return nil
        }
    }
}

/// The values users chose for plugin settings. Thread-safe.
///
/// Kept as `settings.json` in each plugin's data folder, apart from the
/// plugin's own storage, so a plugin cannot be confused by, or clobber, what
/// the user set.
final class SettingsStore: @unchecked Sendable {
    static let shared = SettingsStore()

    /// Posted on the main queue after a value changed. `userInfo` has
    /// `"plugin"` (id) and `"key"`.
    static let didChange = Notification.Name("SunmaoSettingsDidChange")

    private let lock = NSLock()
    private var cache: [String: [String: Any]] = [:]
    /// By plugin and key, so that not every reading asks the keychain.
    private var secrets: [String: [String: String]] = [:]
    private var observers: [String: [Int: (String, SettingValue) -> Void]] = [:]
    private var nextToken = 1

    /// The current value: what the user chose if it still fits the
    /// definition, otherwise the default.
    func value(for definition: SettingDefinition, plugin id: String) -> SettingValue {
        if definition.kind == .secret { return .string(secret(definition.key, plugin: id)) }
        lock.lock(); defer { lock.unlock() }
        return lockedValue(for: definition, plugin: id)
    }

    /// Stores a value. Throws if it does not fit the definition.
    func set(_ value: SettingValue, for definition: SettingDefinition, plugin id: String) throws {
        guard let value = definition.normalized(value) else {
            throw PluginError("value does not fit the setting \"\(definition.key)\" (\(definition.kind.rawValue))")
        }
        if definition.kind == .secret, case .string(let secret) = value {
            // Without the lock, see `secret`.
            try SecretStore.set(secret, plugin: id, key: definition.key)
        }
        lock.lock()
        guard definition.kind == .secret || lockedValue(for: definition, plugin: id) != value else {
            lock.unlock()
            return
        }
        if definition.kind == .secret, case .string(let secret) = value {
            secrets[id, default: [:]][definition.key] = secret
        }
        var values = lockedValues(plugin: id)
        if value == definition.defaultValue || definition.kind == .secret {
            // Not storing defaults lets a plugin update change them.
            values.removeValue(forKey: definition.key)
        } else {
            values[definition.key] = value.plain
        }
        cache[id] = values
        save(values, plugin: id)
        let handlers = Array((observers[id] ?? [:]).values)
        lock.unlock()

        for handler in handlers { handler(definition.key, value) }
        DispatchQueue.main.async {
            NotificationCenter.default.post(
                name: SettingsStore.didChange, object: nil, userInfo: ["plugin": id, "key": definition.key])
        }
    }

    func reset(_ definition: SettingDefinition, plugin id: String) {
        try? set(definition.defaultValue, for: definition, plugin: id)
    }

    func forgetSecrets(plugin id: String) {
        lock.lock()
        secrets.removeValue(forKey: id)
        lock.unlock()
        SecretStore.removeAll(plugin: id)
    }

    /// Forgets the values of a plugin whose data folder is being deleted.
    func forget(plugin id: String) {
        lock.lock()
        cache.removeValue(forKey: id)
        lock.unlock()
        forgetSecrets(plugin: id)
    }

    /// Calls `handler` with key and new value after each change to one of
    /// the plugin's settings, on whichever thread made the change.
    func observe(plugin id: String, _ handler: @escaping (String, SettingValue) -> Void) -> Int {
        lock.lock(); defer { lock.unlock() }
        let token = nextToken
        nextToken += 1
        observers[id, default: [:]][token] = handler
        return token
    }

    func removeObserver(_ token: Int, plugin id: String) {
        lock.lock(); defer { lock.unlock() }
        observers[id]?.removeValue(forKey: token)
    }

    /// Asks the keychain without holding the lock: macOS may put a question to
    /// the user, and everybody else's settings must not wait for the answer.
    private func secret(_ key: String, plugin id: String) -> String {
        lock.lock()
        let known = secrets[id]?[key]
        lock.unlock()
        if let known { return known }
        do {
            let secret = try SecretStore.value(plugin: id, key: key) ?? ""
            lock.lock(); defer { lock.unlock() }
            secrets[id, default: [:]][key] = secret
            return secret
        } catch {
            // Not remembered, so that it is tried again.
            LogStore.shared.log(id, .error, "setting \"\(key)\": \(error.localizedDescription)")
            return ""
        }
    }

    // MARK: Storage, called with the lock held

    private func lockedValue(for definition: SettingDefinition, plugin id: String) -> SettingValue {
        guard let stored = lockedValues(plugin: id)[definition.key],
              let value = SettingValue(plain: stored),
              let normalized = definition.normalized(value)
        else { return definition.defaultValue }
        return normalized
    }

    private func lockedValues(plugin id: String) -> [String: Any] {
        if let values = cache[id] { return values }
        var values: [String: Any] = [:]
        if let data = try? Data(contentsOf: fileURL(plugin: id)),
           let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
            values = object
        }
        cache[id] = values
        return values
    }

    private func save(_ values: [String: Any], plugin id: String) {
        let url = fileURL(plugin: id)
        try? FileManager.default.createDirectory(
            at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        if let data = try? JSONSerialization.data(withJSONObject: values, options: [.prettyPrinted, .sortedKeys]) {
            try? data.write(to: url, options: .atomic)
        }
    }

    private func fileURL(plugin id: String) -> URL {
        Paths.data.appendingPathComponent(id, isDirectory: true).appendingPathComponent("settings.json")
    }
}
