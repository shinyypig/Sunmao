import AppKit
import Observation

/// One card on the shelf.
struct ShelfItem: Identifiable {
    enum Kind: String { case text, image, files }

    let id: String
    let kind: Kind
    var text = ""
    var files: [String] = []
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
    enum Filter: String, CaseIterable {
        case all = "All", text = "Text", images = "Images", files = "Files", pinned = "Pinned"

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
    private(set) var selection: String?
    private(set) var thumbnails: [String: NSImage] = [:]
    var hovered: String?
    /// The first click on Clear only asks.
    private(set) var confirmsClear = false

    var query = "" { didSet { if query != oldValue { refresh(selectFirst: true) } } }
    var filter = Filter.all { didSet { if filter != oldValue { refresh(selectFirst: true) } } }

    @ObservationIgnored private let keys: [String: String]
    @ObservationIgnored private let clips: ClipStore
    @ObservationIgnored private var loading: Set<String> = []
    @ObservationIgnored private let changed: (Change) -> Void

    init(items: [ShelfItem], clips: ClipStore, changed: @escaping (Change) -> Void) {
        self.items = items
        self.clips = clips
        self.changed = changed
        keys = Dictionary(items.map { item in
            (item.id, Self.key(([item.text, item.app ?? ""] + item.files).joined(separator: "\n")))
        }, uniquingKeysWith: { first, _ in first })
        refresh(selectFirst: true)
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
        let position = visible.firstIndex { $0.id == selection } ?? 0
        selection = visible[min(max(position + offset, 0), visible.count - 1)].id
    }

    func togglePin(_ id: String) {
        guard let index = items.firstIndex(where: { $0.id == id }) else { return }
        items[index].isPinned.toggle()
        changed(.pin(id, items[index].isPinned))
        refresh(selectFirst: false)
    }

    func remove(_ id: String) {
        items.removeAll { $0.id == id }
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
        changed(.clear)
        refresh(selectFirst: true)
    }

    func loadThumbnail(_ item: ShelfItem) {
        guard let clip = item.clip, item.kind == .image, loading.insert(item.id).inserted else { return }
        let clips = clips
        Task { @MainActor in
            let image = await Task.detached(priority: .userInitiated) {
                clips.thumbnail(clip, maxPixels: 480)
            }.value
            if let image { thumbnails[item.id] = NSImage(cgImage: image, size: .zero) }
        }
    }
}
