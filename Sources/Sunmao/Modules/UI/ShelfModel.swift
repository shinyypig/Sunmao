import AppKit
import Observation

/// One card on the shelf.
struct ShelfItem: Identifiable {
    enum Kind: String { case text, image, files }

    let id: String
    let kind: Kind
    var text = ""
    var files: [String] = []
    /// Text recognized in an image. Searched, but not shown.
    var imageText: String?
    /// Where the picture of an image comes from, see `ClipStore`.
    var clip: String?
    var width: Int?
    var height: Int?
    /// Of the full text, which `text` may be only the beginning of.
    var length: Int?
    var app: String?
    var bundleId: String?
    var date: Date?
    var isPinned = false
}

/// What the shelf shows and what is selected. Main thread only.
@MainActor
@Observable
final class ShelfModel {
    enum Filter: CaseIterable {
        case all, text, images, files, pinned

        var label: String {
            switch self {
            case .all: L("All")
            case .text: L("Text")
            case .images: L("Images")
            case .files: L("Files")
            case .pinned: L("Pinned")
            }
        }

        func includes(_ item: ShelfItem) -> Bool {
            switch self {
            case .all: true
            case .text: item.kind == .text
            case .images: item.kind == .image
            case .files: item.kind == .files
            case .pinned: item.isPinned
            }
        }
    }

    enum Change {
        case pin(String, Bool)
        case remove(String)
        case clear
    }

    private(set) var items: [ShelfItem]
    /// What is shown, in the order given: the most recent first.
    private(set) var visible: [ShelfItem] = []
    private(set) var selection: String? { didSet { if selection != oldValue { selectionChanged?() } } }
    /// Cards marked to be chosen together, in the order they were marked.
    private(set) var marks: [String] = []
    /// Stays open when something is chosen.
    var staysOpen = false
    /// Whether the shelf offers to stay open.
    let canStayOpen: Bool
    private(set) var thumbnails: [String: NSImage] = [:]
    var hovered: String?
    /// The first click on Clear only asks.
    private(set) var confirmsClear = false

    var query = "" {
        didSet {
            guard query != oldValue else { return }
            isTyping = !query.isEmpty
            refresh(selectFirst: true)
        }
    }
    var filter = Filter.all { didSet { if filter != oldValue { refresh(selectFirst: true) } } }

    @ObservationIgnored private var keys: [String: String] = [:]
    @ObservationIgnored let clips: ClipStore
    @ObservationIgnored var selectionChanged: (() -> Void)?
    /// The last key typed text into the search field.
    @ObservationIgnored private(set) var isTyping = false
    @ObservationIgnored private var loading: Set<String> = []
    @ObservationIgnored private let changed: (Change) -> Void

    init(
        items: [ShelfItem], clips: ClipStore, canStayOpen: Bool = false, changed: @escaping (Change) -> Void
    ) {
        self.items = items
        self.clips = clips
        self.canStayOpen = canStayOpen
        self.changed = changed
        makeKeys()
        refresh(selectFirst: true)
    }

    /// Takes new contents while open, for example something just copied.
    func update(_ items: [ShelfItem]) {
        self.items = items
        makeKeys()
        let ids = Set(items.map(\.id))
        marks.removeAll { !ids.contains($0) }
        refresh(selectFirst: false)
    }

    private func makeKeys() {
        keys = Dictionary(items.map { item in
            let parts = [item.text, item.imageText ?? "", item.app ?? ""] + item.files
            return (item.id, Self.key(parts.joined(separator: "\n")))
        }, uniquingKeysWith: { first, _ in first })
    }

    /// Case, accents and full-width forms do not matter when searching.
    private static func key(_ text: String) -> String {
        text.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: nil)
    }

    private func refresh(selectFirst: Bool) {
        let terms = Self.key(query).split(whereSeparator: \.isWhitespace)
        let position = visible.firstIndex { $0.id == selection } ?? 0
        visible = items.filter { item in
            filter.includes(item) && terms.allSatisfy { keys[item.id]?.contains($0) == true }
        }
        if selectFirst {
            selection = visible.first?.id
        } else if !visible.contains(where: { $0.id == selection }) {
            // The neighbour takes the place of one that went away.
            selection = visible.isEmpty ? nil : visible[min(position, visible.count - 1)].id
        }
        confirmsClear = false
    }

    func move(by offset: Int) {
        guard !visible.isEmpty else { return }
        isTyping = false
        let position = visible.firstIndex { $0.id == selection } ?? 0
        selection = visible[min(max(position + offset, 0), visible.count - 1)].id
    }

    func toggleMark(_ id: String) {
        if let index = marks.firstIndex(of: id) { marks.remove(at: index) } else { marks.append(id) }
        selection = id
    }

    func clearMarks() { marks.removeAll() }

    /// What Return chooses.
    var chosen: [String] { marks.isEmpty ? [selection].compactMap { $0 } : marks }

    func togglePin(_ id: String) {
        guard let index = items.firstIndex(where: { $0.id == id }) else { return }
        items[index].isPinned.toggle()
        changed(.pin(id, items[index].isPinned))
        refresh(selectFirst: false)
    }

    func remove(_ id: String) {
        items.removeAll { $0.id == id }
        marks.removeAll { $0 == id }
        changed(.remove(id))
        refresh(selectFirst: false)
    }

    /// Pinned ones stay.
    func clear() {
        guard confirmsClear else {
            confirmsClear = true
            return
        }
        items.removeAll { !$0.isPinned }
        marks.removeAll { id in !items.contains { $0.id == id } }
        changed(.clear)
        refresh(selectFirst: true)
    }

    func loadThumbnail(_ item: ShelfItem) {
        guard let clip = item.clip, item.kind == .image, loading.insert(item.id).inserted else { return }
        let clips = clips
        Self.thumbnailQueue.addOperation { [weak self] in
            // Closed in the meantime?
            guard self != nil, let image = clips.thumbnail(clip, maxPixels: 480) else { return }
            DispatchQueue.main.async {
                self?.thumbnails[item.id] = NSImage(cgImage: image, size: .zero)
            }
        }
    }

    /// Two at a time: each takes about 10 MB for a picture of the screen while
    /// it is made, and a shelf full of them all at once would add up.
    private static let thumbnailQueue: OperationQueue = {
        let queue = OperationQueue()
        queue.maxConcurrentOperationCount = 2
        queue.qualityOfService = .userInitiated
        return queue
    }()
}
