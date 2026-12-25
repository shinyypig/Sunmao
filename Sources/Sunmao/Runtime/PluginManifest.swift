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
        guard apiVersion >= 1, apiVersion <= PluginManifest.currentAPIVersion else {
            throw PluginError(
                "manifest.json: apiVersion \(apiVersion) is not supported (this host implements \(PluginManifest.currentAPIVersion))"
            )
        }
        var keys: Set<String> = []
        for setting in settings ?? [] where !keys.insert(setting.key).inserted {
            throw PluginError("manifest.json: two settings use the key \"\(setting.key)\"")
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
struct PluginError: LocalizedError {
    let message: String
    init(_ message: String) { self.message = message }
    var errorDescription: String? { message }
}
