import Foundation

/// Collects log lines from the host and from plugins. Thread-safe.
///
/// Every line goes to `~/Library/Logs/Sunmao/<source>.log` and into a small
/// in-memory buffer for the UI. `source` is a plugin id, or "host".
final class LogStore: @unchecked Sendable {
    static let shared = LogStore()

    /// Posted on the main queue after new entries arrive.
    static let didChange = Notification.Name("SunmaoLogStoreDidChange")

    enum Level: String {
        case debug, info, warn, error
    }

    struct Entry: Identifiable {
        let id: Int
        let date: Date
        let source: String
        let level: Level
        let message: String
    }

    private let queue = DispatchQueue(label: "sunmao.log")
    private var entries: [Entry] = []
    private var nextID = 0
    private var handles: [String: FileHandle] = [:]
    private let capacity = 2000
    private let formatter: ISO8601DateFormatter = {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        formatter.timeZone = .current
        return formatter
    }()

    func log(_ source: String, _ level: Level, _ message: String) {
        let date = Date()
        queue.async { [self] in
            entries.append(Entry(id: nextID, date: date, source: source, level: level, message: message))
            nextID += 1
            if entries.count > capacity {
                entries.removeFirst(entries.count - capacity)
            }
            let line = "\(formatter.string(from: date)) [\(level.rawValue)] \(message)\n"
            handle(for: source)?.write(Data(line.utf8))
            DispatchQueue.main.async {
                NotificationCenter.default.post(name: LogStore.didChange, object: nil)
            }
        }
    }

    /// The buffered entries, optionally for a single source, oldest first.
    func snapshot(source: String? = nil) -> [Entry] {
        queue.sync {
            guard let source else { return entries }
            return entries.filter { $0.source == source }
        }
    }

    /// Deletes everything logged by a source, on disk too.
    func forget(_ source: String) {
        queue.async { [self] in
            entries.removeAll { $0.source == source }
            try? handles.removeValue(forKey: source)?.close()
            try? FileManager.default.removeItem(at: LogStore.fileURL(for: source))
            DispatchQueue.main.async {
                NotificationCenter.default.post(name: LogStore.didChange, object: nil)
            }
        }
    }

    static func fileURL(for source: String) -> URL {
        Paths.logs.appendingPathComponent("\(source).log")
    }

    private func handle(for source: String) -> FileHandle? {
        if let handle = handles[source] { return handle }
        let url = LogStore.fileURL(for: source)
        if !FileManager.default.fileExists(atPath: url.path) {
            FileManager.default.createFile(atPath: url.path, contents: nil)
        }
        guard let handle = try? FileHandle(forWritingTo: url) else { return nil }
        handle.seekToEndOfFile()
        handles[source] = handle
        return handle
    }
}
