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

    static func value(plugin: String, key: String) -> String? {
        var query = query(plugin, key)
        query[kSecReturnData] = true
        var result: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess, let data = result as? Data
        else { return nil }
        return String(data: data, encoding: .utf8)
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
        guard status == errSecSuccess else {
            let reason = SecCopyErrorMessageString(status, nil) as String? ?? "error \(status)"
            throw PluginError("the keychain refused: \(reason)")
        }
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
