import Foundation

/// Collects log lines from the host and from plugins. Thread-safe.
///
/// Every line goes to `~/Library/Logs/Sunmao/<source>.log` and into a small
/// in-memory buffer for the UI. `source` is a plugin id, or "host".
final class LogStore: @unchecked Sendable {
    static let shared = LogStore()

    /// Posted on the main queue after new entries arrive.
    static let didChange = Notification.Name("SunmaoLogStoreDidChange")

    /// From least to most serious.
    enum Level: String, CaseIterable, Comparable {
        case debug, info, warn, error

        static func < (a: Level, b: Level) -> Bool {
            allCases.firstIndex(of: a)! < allCases.firstIndex(of: b)!
        }
    }

    private static let levelsKey = "logLevels"

    /// The least serious level the user wants to see from a source. This is
    /// for showing: everything logged is kept and written to the file. Code
    /// whose debug lines are costly or many can ask first and not log them.
    static func level(for source: String) -> Level {
        let levels = UserDefaults.standard.dictionary(forKey: levelsKey) as? [String: String]
        return levels?[source].flatMap(Level.init) ?? .info
    }

    static func setLevel(_ level: Level?, for source: String) {
        var levels = UserDefaults.standard.dictionary(forKey: levelsKey) as? [String: String] ?? [:]
        levels[source] = level?.rawValue
        UserDefaults.standard.set(levels, forKey: levelsKey)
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
    /// Per source, so that a chatty one does not push out the others.
    private let capacity = 2000
    private var counts: [String: Int] = [:]
    private let formatter: ISO8601DateFormatter = {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        formatter.timeZone = .current
        return formatter
    }()

    /// Longer messages are cut, and more lines a second are left out: a
    /// plugin must not be able to fill the memory or the disk.
    static let maxLength = 16_000
    private static let maxLinesPerSecond = 500
    private static let maxFileSize: UInt64 = 5_000_000
    private let rateLock = NSLock()
    private var rates: [String: (second: Int, lines: Int)] = [:]
    /// Set while a notification is on its way to the main queue.
    private var isNotifying = false

    func log(_ source: String, _ level: Level, _ message: String) {
        let date = Date()
        rateLock.lock()
        let second = Int(date.timeIntervalSinceReferenceDate)
        let lines = rates[source].map { $0.second == second ? $0.lines + 1 : 1 } ?? 1
        rates[source] = (second, lines)
        rateLock.unlock()
        guard lines <= Self.maxLinesPerSecond + 1 else { return }
        if lines > Self.maxLinesPerSecond {
            append(source, .warn, "too many lines, leaving out the rest of this second", date)
        } else {
            append(source, level, message.utf16.count > Self.maxLength
                ? message.prefix(Self.maxLength) + "… (cut)" : message, date)
        }
    }

    private func append(_ source: String, _ level: Level, _ message: String, _ date: Date) {
        queue.async { [self] in
            entries.append(Entry(id: nextID, date: date, source: source, level: level, message: message))
            nextID += 1
            counts[source, default: 0] += 1
            if counts[source]! > capacity, let oldest = entries.firstIndex(where: { $0.source == source }) {
                entries.remove(at: oldest)
                counts[source]! -= 1
            }
            let line = "\(formatter.string(from: date)) [\(level.rawValue)] \(message)\n"
            write(line, source)
            guard !isNotifying else { return }
            isNotifying = true
            DispatchQueue.main.async { [self] in
                queue.async { self.isNotifying = false }
                NotificationCenter.default.post(name: LogStore.didChange, object: nil)
            }
        }
    }

    /// Starts the file over when it has become too large, keeping the one
    /// before as `<source>.old.log`.
    private func write(_ line: String, _ source: String) {
        guard let handle = handle(for: source) else { return }
        try? handle.write(contentsOf: Data(line.utf8))
        guard let size = try? handle.offset(), size > Self.maxFileSize else { return }
        try? handle.close()
        handles[source] = nil
        let file = LogStore.fileURL(for: source), old = Self.oldFileURL(for: source)
        try? FileManager.default.removeItem(at: old)
        try? FileManager.default.moveItem(at: file, to: old)
    }

    private static func oldFileURL(for source: String) -> URL {
        Paths.logs.appendingPathComponent("\(source).old.log")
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
            counts[source] = nil
            LogStore.setLevel(nil, for: source)
            try? handles.removeValue(forKey: source)?.close()
            try? FileManager.default.removeItem(at: LogStore.fileURL(for: source))
            try? FileManager.default.removeItem(at: Self.oldFileURL(for: source))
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
