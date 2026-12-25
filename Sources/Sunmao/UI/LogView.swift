import AppKit
import SwiftUI

/// The live log of one source (a plugin id, or "host").
struct LogView: View {
    let source: String
    let feed: LogFeed

    var body: some View {
        VStack(spacing: 0) {
            LogTextView(entries: feed.entries, generation: feed.generation)
                .overlay {
                    if feed.entries.isEmpty {
                        Text(feed.level == .debug ? L("No Log Entries") : L("No Log Entries at This Level"))
                            .foregroundStyle(.secondary)
                    }
                }
            Divider()
            HStack {
                Picker(L("Level"), selection: Binding(get: { feed.level }, set: { feed.setLevel($0) })) {
                    Text(L("Debug")).tag(LogStore.Level.debug)
                    Text(L("Info")).tag(LogStore.Level.info)
                    Text(L("Warnings")).tag(LogStore.Level.warn)
                    Text(L("Errors")).tag(LogStore.Level.error)
                }
                .fixedSize()
                .help(L("Shows this level and everything more serious. The log file has all of it."))
                Button(L("Open Log File")) { FileActions.openLog(for: source) }
                Spacer()
                Button(L("Copy All"), action: copyAll)
                    .disabled(feed.entries.isEmpty)
                Button(L("Clear")) { feed.clear() }
                    .disabled(feed.entries.isEmpty)
                    .help(L("Clears this view. The log file is kept."))
            }
            .padding(10)
        }
        .task(id: source) { await feed.follow(source) }
    }

    private func copyAll() {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(LogText.text(feed.entries), forType: .string)
    }
}

/// An AppKit text view, because SwiftUI text cannot be selected across lines
/// and gives little control over following the end of the text.
struct LogTextView: NSViewRepresentable {
    let entries: [LogStore.Entry]
    let generation: String

    func makeNSView(context: Context) -> LogScrollView { LogScrollView() }

    func updateNSView(_ view: LogScrollView, context: Context) {
        view.show(entries, generation: generation)
    }
}

final class LogScrollView: NSScrollView {
    /// While the user is reading further up, old lines are kept so that the
    /// text does not move under them, but only up to this many.
    private static let maximumLines = 10_000

    // TextKit 1: its exact text height makes "scrolled to the end" reliable.
    private let textView = NSTextView(usingTextLayoutManager: false)
    private var shown: [(id: Int, length: Int)] = []
    private var generation: String?

    init() {
        super.init(frame: .zero)
        textView.isEditable = false
        textView.isSelectable = true
        textView.isVerticallyResizable = true
        textView.isHorizontallyResizable = false
        textView.autoresizingMask = [.width]
        textView.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: .greatestFiniteMagnitude)
        textView.textContainer?.widthTracksTextView = true
        textView.textContainerInset = NSSize(width: 6, height: 8)
        textView.setAccessibilityLabel(L("Log"))
        documentView = textView
        hasVerticalScroller = true
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    func show(_ entries: [LogStore.Entry], generation: String) {
        guard let storage = textView.textStorage else { return }
        let rebuild = generation != self.generation
        let follow = rebuild || isAtEnd
        self.generation = generation

        var (removeFirst, appendFrom) = rebuild
            ? (shown.count, 0)
            : LogText.difference(shown: shown.map(\.id), current: entries.map(\.id))
        if !follow, shown.count <= Self.maximumLines { removeFirst = 0 }
        guard removeFirst > 0 || appendFrom < entries.count else { return }

        storage.beginEditing()
        if removeFirst > 0 {
            let length = shown.prefix(removeFirst).reduce(0) { $0 + $1.length }
            storage.deleteCharacters(in: NSRange(location: 0, length: length))
            shown.removeFirst(removeFirst)
        }
        for entry in entries[appendFrom...] {
            let line = Self.attributedLine(entry)
            storage.append(line)
            shown.append((entry.id, line.length))
        }
        storage.endEditing()

        if follow { scrollToEnd() }
    }

    /// Resizing rewraps the text; stay at the end if that is where we were.
    override func setFrameSize(_ newSize: NSSize) {
        let follow = isAtEnd
        super.setFrameSize(newSize)
        if follow { scrollToEnd() }
    }

    var isAtEnd: Bool {
        // Not laid out yet: start at the end.
        guard contentView.bounds.height > 0 else { return true }
        return contentView.bounds.maxY >= textView.frame.maxY - 10
    }

    private func scrollToEnd() {
        if let container = textView.textContainer {
            textView.layoutManager?.ensureLayout(for: container)
        }
        textView.scrollToEndOfDocument(nil)
    }

    private static func attributedLine(_ entry: LogStore.Entry) -> NSAttributedString {
        NSAttributedString(string: LogText.line(entry), attributes: [
            .font: NSFont.monospacedSystemFont(ofSize: NSFont.smallSystemFontSize, weight: .regular),
            .foregroundColor: color(for: entry.level),
        ])
    }

    static func color(for level: LogStore.Level) -> NSColor {
        switch level {
        case .debug: .secondaryLabelColor
        case .info: .labelColor
        case .warn: .systemOrange
        case .error: .systemRed
        }
    }
}
