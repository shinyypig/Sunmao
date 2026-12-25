import Foundation
import Observation

/// The log lines the log view shows: one source, from the chosen level up,
/// minus what was cleared.
@MainActor
@Observable
final class LogFeed {
    private(set) var source = ""
    private(set) var entries: [LogStore.Entry] = []
    private(set) var level = LogStore.Level.info
    /// Last entry hidden by Clear, per source. Clearing affects this view
    /// only, neither the log file nor the store.
    private var clearedThrough: [String: Int] = [:]

    /// Changes when the shown text must be rebuilt instead of appended to.
    var generation: String { "\(source)/\(level.rawValue)/\(clearedThrough[source] ?? -1)" }

    /// Shows `source` and keeps up with new entries until cancelled.
    func follow(_ source: String) async {
        // Every log line posts a notification. Keeping at most one pending,
        // and pausing after each refresh, bounds the work for chatty plugins.
        let (changes, continuation) = AsyncStream.makeStream(
            of: Void.self, bufferingPolicy: .bufferingNewest(1)
        )
        let observer = NotificationCenter.default.addObserver(
            forName: LogStore.didChange, object: nil, queue: nil
        ) { _ in continuation.yield() }
        defer { NotificationCenter.default.removeObserver(observer) }

        self.source = source
        level = LogStore.level(for: source)
        entries = []
        refresh()
        for await _ in changes {
            refresh()
            try? await Task.sleep(for: .milliseconds(100))
        }
    }

    /// Remembered for this source.
    func setLevel(_ level: LogStore.Level) {
        LogStore.setLevel(level, for: source)
        self.level = level
        // Always, because lines can come and go between the same first and
        // last one, which `refresh` would not notice.
        entries = []
        refresh()
    }

    func clear() {
        // Only what is on screen: a line that arrived since stays visible.
        guard let last = entries.last else { return }
        clearedThrough[source] = last.id
        refresh()
    }

    private func refresh() {
        let latest = LogText.visible(
            LogStore.shared.snapshot(source: source), from: level, clearedThrough: clearedThrough[source]
        )
        // Most notifications are about other sources.
        if latest.first?.id != entries.first?.id || latest.last?.id != entries.last?.id {
            entries = latest
        }
    }
}

/// The plain logic behind the log view.
enum LogText {
    private static let timeFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "HH:mm:ss.SSS"
        return formatter
    }()

    static func visible(
        _ entries: [LogStore.Entry], from level: LogStore.Level, clearedThrough: Int?
    ) -> [LogStore.Entry] {
        entries.filter { $0.level >= level && $0.id > clearedThrough ?? -1 }
    }

    static func line(_ entry: LogStore.Entry) -> String {
        "\(timeFormatter.string(from: entry.date)) [\(entry.level.rawValue)] \(entry.message)\n"
    }

    static func text(_ entries: [LogStore.Entry]) -> String {
        entries.map(line).joined()
    }

    /// How to get from the lines on screen to the current ones. Ids only
    /// ever increase, and old entries only leave from the front.
    static func difference(shown: [Int], current: [Int]) -> (removeFirst: Int, appendFrom: Int) {
        guard let first = current.first else { return (shown.count, 0) }
        let removed = shown.prefix { $0 < first }.count
        guard let last = shown.last else { return (0, 0) }
        return (removed, current.firstIndex { $0 > last } ?? current.count)
    }
}
