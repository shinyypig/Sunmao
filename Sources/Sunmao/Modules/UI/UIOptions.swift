import Foundation
import JavaScriptCore

/// Reads named fields of an options object, with errors that name the field.
/// Use on the plugin queue only.
struct UIOptions {
    private let object: JSValue?
    /// Prepended to field names in errors, e.g. `items[2].`
    private let path: String

    init(_ value: JSValue?, _ name: String, path: String = "") throws {
        if let value, !value.isObject || value.isArray {
            throw PluginError("\(name) must be an object")
        }
        object = value
        self.path = path
    }

    /// The field, or nil when missing, `undefined` or `null`.
    subscript(_ name: String) -> JSValue? {
        guard let value = object?.objectForKeyedSubscript(name), !value.isUndefined, !value.isNull else { return nil }
        return value
    }

    func isNull(_ name: String) -> Bool {
        object?.objectForKeyedSubscript(name)?.isNull ?? false
    }

    /// True for `null` too: that is how a field is cleared.
    func isPresent(_ name: String) -> Bool {
        self[name] != nil || isNull(name)
    }

    /// Like `string`, but an empty string counts as nil.
    func text(_ name: String) throws -> String? {
        try string(name).flatMap { $0.isEmpty ? nil : $0 }
    }

    func string(_ name: String) throws -> String? {
        guard let value = self[name] else { return nil }
        guard value.isString else { throw PluginError("\(path)\(name) must be a string") }
        return value.toString()
    }

    func number(_ name: String) throws -> Double? {
        guard let value = self[name] else { return nil }
        guard value.isNumber, value.toDouble().isFinite else { throw PluginError("\(path)\(name) must be a number") }
        return value.toDouble()
    }

    func bool(_ name: String) throws -> Bool? {
        guard let value = self[name] else { return nil }
        guard value.isBoolean else { throw PluginError("\(path)\(name) must be true or false") }
        return value.toBool()
    }

    func function(_ name: String) throws -> JSValue? {
        guard let value = self[name] else { return nil }
        return try [value].function(at: 0, "\(path)\(name)")
    }

    func array(_ name: String) throws -> [JSValue]? {
        try self[name].map { try Self.elements(of: $0, path + name) }
    }

    static func elements(of value: JSValue, _ name: String) throws -> [JSValue] {
        guard value.isArray else { throw PluginError("\(name) must be an array") }
        let count = Int(value.objectForKeyedSubscript("length").toUInt32())
        // Checked before copying: a sparse array can claim any length.
        guard count <= maxArrayCount else {
            throw PluginError("\(name) has \(count) entries; the limit is \(maxArrayCount)")
        }
        return (0..<count).map { value.objectAtIndexedSubscript($0) }
    }

    static let maxArrayCount = 2000
}
