import Foundation
import JavaScriptCore

/// `sunmao.storage`: a small persistent key-value store per plugin, kept as
/// one JSON file in the plugin's data folder. Always available.
///
///     sunmao.storage.get(key)          -> value, or undefined
///     sunmao.storage.set(key, value)   value must be JSON-serializable
///     sunmao.storage.remove(key)
///     sunmao.storage.keys()            -> [string]
final class StorageModule: HostModule {
    static let name = "storage"
    static let permission: String? = nil

    private let context: PluginContext
    private let fileURL: URL
    private var values: [String: Any] = [:]

    init(context: PluginContext) {
        self.context = context
        fileURL = context.dataDirectory.appendingPathComponent("storage.json")
        if let data = try? Data(contentsOf: fileURL),
           let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
            values = object
        }
    }

    func install(into namespace: JSValue) {
        namespace.setFunction("get") { [unowned self] arguments in
            let key = try arguments.string(at: 0, "key")
            return self.values[key]
        }

        namespace.setFunction("set") { [unowned self] arguments in
            let key = try arguments.string(at: 0, "key")
            guard let value = arguments.value(at: 1) else {
                throw PluginError("value must not be undefined or null; use remove(key) to delete")
            }
            // Round-trip through JSON so that only serializable data is kept.
            // Text cut in the middle of an emoji is not valid Unicode, which
            // JSON for JavaScript allows and JSONSerialization does not.
            let json = value.context.evaluateScript(
                "(v) => JSON.stringify(v, (_, x) => typeof x === 'string' ? x.toWellFormed() : x)"
            )?.call(withArguments: [value])
            guard let json, json.isString,
                  let object = try? JSONSerialization.jsonObject(
                      with: Data(json.toString().utf8), options: .fragmentsAllowed)
            else {
                throw PluginError("value is not JSON-serializable")
            }
            self.values[key] = object
            try self.save()
            return nil
        }

        namespace.setFunction("remove") { [unowned self] arguments in
            let key = try arguments.string(at: 0, "key")
            self.values.removeValue(forKey: key)
            try self.save()
            return nil
        }

        namespace.setFunction("keys") { [unowned self] _ in
            self.values.keys.sorted()
        }
    }

    private func save() throws {
        do {
            try FileManager.default.createDirectory(
                at: context.dataDirectory, withIntermediateDirectories: true)
            let data = try JSONSerialization.data(
                withJSONObject: values, options: [.prettyPrinted, .sortedKeys])
            try data.write(to: fileURL, options: .atomic)
        } catch {
            throw PluginError("could not save storage: \(error.localizedDescription)")
        }
    }
}
