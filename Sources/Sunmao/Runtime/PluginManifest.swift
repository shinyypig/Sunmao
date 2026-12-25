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
///   "permissions": ["gesture", "input"],
///   "hosts": ["api.example.com"]
/// }
/// ```
struct PluginManifest: Codable, Equatable {
    /// The host API version this build implements.
    static let currentAPIVersion = 1

    /// Unique, stable, lowercase: letters, digits, `-` and `.`.
    let id: String
    let name: String
    let version: String
    /// The host API version the plugin was written against.
    let apiVersion: Int
    var description: String?
    /// Entry script, relative to the plugin folder. Defaults to `main.js`.
    var main: String?
    /// Host modules the plugin may use. A module that names a permission is
    /// only installed when the manifest lists it.
    var permissions: [String]?
    /// Host names the `http` module may contact. Exact match, or `*.example.com`.
    var hosts: [String]?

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
        let manifest: PluginManifest
        do {
            manifest = try JSONDecoder().decode(PluginManifest.self, from: data)
        } catch let error as DecodingError {
            throw PluginError("manifest.json: \(describe(error))")
        }
        try manifest.validate()
        return manifest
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
