import Foundation

/// Which addresses of apps, such as `wemeet://page/inmeeting?...`, a plugin may
/// open. Such an address can make an app do things, so the manifest names each
/// one up to the `?`, and the user sees the list before enabling the plugin.
enum AppLinks {
    /// Web pages belong under `hosts`. The others reach beyond one app's own
    /// doings: files, scripts, connections to other computers.
    private static let refusedSchemes: Set<String> = [
        "http", "https", "file", "javascript", "data", "about", "blob", "ws", "wss",
        "applescript", "shortcuts", "ssh", "telnet", "ftp", "sftp", "smb", "afp", "nfs", "cifs", "vnc",
        "x-apple.systempreferences", "x-man-page", "itms-services", "sunmao",
    ]

    /// Why an entry of the manifest's `links` is refused, or nil if it is fine.
    static func problem(with link: String) -> String? {
        guard link.range(
            of: "\\A[a-z][a-z0-9+.-]*://[A-Za-z0-9][A-Za-z0-9_-]*([./][A-Za-z0-9_-]+)*\\z", options: .regularExpression) != nil
        else { return "expected the address of an app without parameters, such as \"wemeet://page/inmeeting\"" }
        let scheme = String(link.prefix { $0 != ":" })
        return refusedSchemes.contains(scheme) ? "\(scheme) addresses cannot be opened" : nil
    }

    /// Throws unless `text` is one of `links`, optionally with parameters.
    ///
    /// Compared as written. Nothing is normalized, so the app cannot see
    /// another address than the one that was checked.
    static func check(_ text: String, links: [String]) throws {
        let parts = text.split(separator: "?", maxSplits: 1, omittingEmptySubsequences: false)
        let address = String(parts[0])
        guard links.contains(address), problem(with: address) == nil else {
            throw PluginError("\"\(address.prefix(200))\" is not allowed: add it to \"links\" in manifest.json, without parameters")
        }
        if parts.count > 1 {
            guard parts[1].range(of: "\\A[A-Za-z0-9._~%&=+,:@-]*\\z", options: .regularExpression) != nil else {
                throw PluginError("the parameters contain a character that must be escaped; use encodeURIComponent")
            }
        }
    }
}
