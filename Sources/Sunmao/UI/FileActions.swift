import AppKit

/// Opening the things Sunmao keeps on disk.
enum FileActions {
    static func openPluginsFolder() {
        // The user may have deleted it since launch.
        Paths.ensureDirectories()
        NSWorkspace.shared.open(Paths.plugins)
    }

    static func openLogsFolder() {
        Paths.ensureDirectories()
        NSWorkspace.shared.open(Paths.logs)
    }

    /// Opens a log file, or the logs folder while nothing has been logged.
    static func openLog(for source: String) {
        let url = LogStore.fileURL(for: source)
        if FileManager.default.fileExists(atPath: url.path) {
            NSWorkspace.shared.open(url)
        } else {
            openLogsFolder()
        }
    }

    static func reveal(_ url: URL) {
        NSWorkspace.shared.activateFileViewerSelecting([url])
    }
}
