import Foundation

/// Where Sunmao keeps things on disk.
enum Paths {
    /// ~/Library/Application Support/Sunmao
    static let appSupport: URL = {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return base.appendingPathComponent("Sunmao", isDirectory: true)
    }()

    /// One folder per installed plugin (or a symlink to one).
    static let plugins = appSupport.appendingPathComponent("Plugins", isDirectory: true)

    /// One folder per plugin for its own persistent data.
    static let data = appSupport.appendingPathComponent("Data", isDirectory: true)

    /// ~/Library/Logs/Sunmao, one `<plugin id>.log` per plugin plus `host.log`.
    /// Plain text so that an AI agent writing a plugin can read them.
    static let logs: URL = {
        let base = FileManager.default.urls(for: .libraryDirectory, in: .userDomainMask)[0]
        return base.appendingPathComponent("Logs/Sunmao", isDirectory: true)
    }()

    static func ensureDirectories() {
        for url in [plugins, data, logs] {
            try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        }
    }
}
