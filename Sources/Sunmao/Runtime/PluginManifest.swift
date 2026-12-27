import Foundation

/// `manifest.json` at the root of a plugin folder.
///
/// ```json
/// {
///   "id": "middle-click",
///   "name": "Middle Click",
///   "version": "1.0.0",
///   "apiVersion": 1,
///   "description": "Three-finger tap as middle click",
///   "icon": "computermouse",
///   "permissions": ["gesture", "input"],
///   "hosts": ["api.example.com"],
///   "settings": [{ "key": "fingers", "type": "select", "title": "Fingers", "options": [3, 4] }]
/// }
/// ```
struct PluginManifest: Decodable, Equatable {
    /// The host API version this build implements.
    static let currentAPIVersion = 1

    /// Unique, stable, lowercase: letters, digits, `-` and `.`.
    let id: String
    /// In the current language, if the plugin comes in it.
    var name: String
    let version: String
    /// The host API version the plugin was written against.
    let apiVersion: Int
    var description: String?
    var author: String?
    /// Where to read about the plugin. Shown if it is an https address.
    var homepage: String?
    /// An SF Symbol name shown for the plugin. A file `icon.png` in the
    /// plugin folder takes precedence.
    var icon: String?
    /// Entry script, relative to the plugin folder. Defaults to `main.js`.
    var main: String?
    /// Host modules the plugin may use. A module that names a permission is
    /// only installed when the manifest lists it.
    var permissions: [String]?
    /// Host names the `http` module may contact. Exact match, or `*.example.com`.
    var hosts: [String]?
    /// Addresses of apps that `apps.open` may open, without parameters, such as
    /// `wemeet://page/inmeeting`. See `AppLinks`.
    var links: [String]?
    /// Bluetooth services the plugin may talk to, as UUIDs. It sees only the
    /// paired devices that offer one of them.
    var bluetooth: [String]?
    /// Settings the host shows for the plugin. See `SettingDefinition`.
    var settings: [SettingDefinition]?

    var entry: String { main ?? "main.js" }
    var grantedPermissions: Set<String> { Set(permissions ?? []) }

    static func load(from directory: URL) throws -> PluginManifest {
        let url = directory.appendingPathComponent("manifest.json")
        let data: Data
        do {
            data = try Data(contentsOf: url)
        } catch {
            throw PluginError("manifest.json not found")
        }
        var manifest: PluginManifest
        do {
            manifest = try JSONDecoder().decode(PluginManifest.self, from: data)
        } catch let error as DecodingError {
            throw PluginError("manifest.json: \(describe(error))")
        }
        // A PluginError from a setting's own decoding passes through as is.
        try manifest.validate()
        manifest.translate(translations(in: directory))
        return manifest
    }

    /// The plugin's texts in the current language: `locales/<language>.json`,
    /// an object from the text as it is in the manifest and the script to its
    /// translation. Empty if there is none; then the original texts show.
    static func translations(in directory: URL) -> [String: String] {
        let file = directory.appendingPathComponent("locales/\(Localization.shared.current.rawValue).json")
        guard let data = try? Data(contentsOf: file) else { return [:] }
        return (try? JSONDecoder().decode([String: String].self, from: data)) ?? [:]
    }

    private mutating func translate(_ table: [String: String]) {
        guard !table.isEmpty else { return }
        name = table[name] ?? name
        description = description.map { table[$0] ?? $0 }
        settings = settings?.map { $0.translated(table) }
    }

    private func validate() throws {
        guard id.range(of: "^[a-z0-9][a-z0-9.-]*$", options: .regularExpression) != nil else {
            throw PluginError("manifest.json: id \"\(id)\" must be lowercase letters, digits, '-' or '.'")
        }
        guard id != "host" else {
            throw PluginError("manifest.json: id \"host\" is reserved")
        }
        guard apiVersion <= PluginManifest.currentAPIVersion else {
            throw PluginError(L("This plugin needs a newer version of Sunmao."))
        }
        guard apiVersion >= 1 else {
            throw PluginError(
                "manifest.json: apiVersion \(apiVersion) is not supported (this host implements \(PluginManifest.currentAPIVersion))"
            )
        }
        var keys: Set<String> = []
        for setting in settings ?? [] where !keys.insert(setting.key).inserted {
            throw PluginError("manifest.json: two settings use the key \"\(setting.key)\"")
        }
        for link in links ?? [] {
            if let problem = AppLinks.problem(with: link) {
                throw PluginError("manifest.json: links: \"\(link)\": \(problem)")
            }
        }
        for service in bluetooth ?? [] where UUID(uuidString: service) == nil {
            throw PluginError("manifest.json: bluetooth: \"\(service)\" is not the full UUID of a service")
        }
        guard !entry.contains(".."), !entry.hasPrefix("/") else {
            throw PluginError("manifest.json: main must be a path inside the plugin folder")
        }
    }

    private static func describe(_ error: DecodingError) -> String {
        switch error {
        case .keyNotFound(let key, _):
            return "missing required field \"\(key.stringValue)\""
        case .typeMismatch(_, let context), .valueNotFound(_, let context):
            let path = context.codingPath.map(\.stringValue).joined(separator: ".")
            return "field \"\(path)\" has the wrong type"
        case .dataCorrupted(let context):
            return "not valid JSON (\(context.debugDescription))"
        @unknown default:
            return "could not be read"
        }
    }
}

/// An error whose message is meant to be shown to the plugin author as is.
///
/// Errors a plugin has to expect in ordinary use, and may want to tell apart,
/// have a `code`, which never changes, and a text in the user's language for
/// showing. `message` is always English.
struct PluginError: LocalizedError {
    enum Code: String {
        case accessibilityMissing = "accessibility-missing"
        case screenRecordingMissing = "screen-recording-missing"
        case busy
        case clipMissing = "clip-missing"
        case clipboardDenied = "clipboard-denied"
        case keychain
        case noApp = "no-app"
        case bluetoothMissing = "bluetooth-missing"
        case unreachable
    }

    let message: String
    var code: Code?
    var userMessage: String?

    init(_ message: String, code: Code? = nil, userMessage: String? = nil) {
        self.message = message
        self.code = code
        self.userMessage = userMessage
    }

    /// What Sunmao's own interface shows.
    var errorDescription: String? { userMessage ?? message }

    static var accessibilityMissing: PluginError {
        PluginError("Accessibility permission is not granted to Sunmao", code: .accessibilityMissing,
                    userMessage: L("Accessibility permission is not granted to Sunmao"))
    }

    static var screenRecordingMissing: PluginError {
        PluginError("Screen Recording permission is not granted to Sunmao", code: .screenRecordingMissing,
                    userMessage: L("Screen Recording permission is not granted to Sunmao"))
    }

    static var selectionBusy: PluginError {
        PluginError("another screenshot selection is already in progress", code: .busy,
                    userMessage: L("another screenshot selection is already in progress"))
    }

    static var noApp: PluginError {
        PluginError("no app is installed that opens this address", code: .noApp,
                    userMessage: L("no app is installed that opens this address"))
    }

    static var bluetoothMissing: PluginError {
        PluginError("Bluetooth permission is not granted to Sunmao", code: .bluetoothMissing,
                    userMessage: L("Bluetooth permission is not granted to Sunmao"))
    }

    static var deviceUnreachable: PluginError {
        PluginError("the device did not answer", code: .unreachable, userMessage: L("The device did not answer"))
    }

    /// Most often because another device, such as a phone, has the channel.
    static func channelRefused(_ status: Int32) -> PluginError {
        PluginError("the device did not open the channel (error \(String(UInt32(bitPattern: status), radix: 16)))",
                    code: .unreachable, userMessage: L("The device did not answer"))
    }

    static var clipMissing: PluginError {
        PluginError("there is no clip with this id", code: .clipMissing,
                    userMessage: L("there is no clip with this id"))
    }
}
