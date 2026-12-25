import Foundation
import Security

/// Settings of the type `secret`, kept in the user's login keychain instead
/// of a file. macOS ties each entry to the app that made it.
enum SecretStore {
    private static let service = "Sunmao"

    private static func query(_ plugin: String, _ key: String) -> [CFString: Any] {
        [
            kSecClass: kSecClassGenericPassword,
            kSecAttrService: service,
            // A plugin id cannot contain a slash.
            kSecAttrAccount: "\(plugin)/\(key)",
        ]
    }

    /// Nil if there is none. Throws if the keychain does not give it out. May
    /// wait for the user, whom macOS can ask for permission.
    static func value(plugin: String, key: String) throws -> String? {
        var query = query(plugin, key)
        query[kSecReturnData] = true
        var result: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        if status == errSecItemNotFound { return nil }
        try check(status)
        return (result as? Data).flatMap { String(data: $0, encoding: .utf8) }
    }

    private static func check(_ status: OSStatus) throws {
        guard status != errSecSuccess else { return }
        let reason = SecCopyErrorMessageString(status, nil) as String? ?? "error \(status)"
        throw PluginError("the keychain refused: \(reason)", code: .keychain, userMessage: L("the keychain refused: %@", reason))
    }

    /// An empty value removes the entry.
    static func set(_ value: String, plugin: String, key: String) throws {
        let query = query(plugin, key)
        var status: OSStatus
        if value.isEmpty {
            status = SecItemDelete(query as CFDictionary)
            if status == errSecItemNotFound { status = errSecSuccess }
        } else {
            let data = [kSecValueData: Data(value.utf8)] as [CFString: Any]
            status = SecItemUpdate(query as CFDictionary, data as CFDictionary)
            if status == errSecItemNotFound {
                status = SecItemAdd(query.merging(data) { $1 } as CFDictionary, nil)
            }
        }
        try check(status)
    }

    static func removeAll(plugin: String) {
        let query: [CFString: Any] = [
            kSecClass: kSecClassGenericPassword, kSecAttrService: service,
            kSecMatchLimit: kSecMatchLimitAll, kSecReturnAttributes: true,
        ]
        var result: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess else { return }
        for item in result as? [[CFString: Any]] ?? [] {
            guard let account = item[kSecAttrAccount] as? String, account.hasPrefix(plugin + "/") else { continue }
            try? set("", plugin: plugin, key: String(account.dropFirst(plugin.count + 1)))
        }
    }
}
