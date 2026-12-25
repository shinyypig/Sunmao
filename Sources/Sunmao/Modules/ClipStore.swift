import AppKit
import CryptoKit
import ImageIO

/// Clipboard contents a plugin has kept, with their formatting, as files in
/// its data folder. JavaScript only gets a description and an id.
struct ClipStore {
    /// More than this is not kept: it would be slow to copy and to paste.
    static let maxBytes = 20_000_000

    let folder: URL

    init(dataDirectory: URL) {
        folder = dataDirectory.appendingPathComponent("clips", isDirectory: true)
    }

    enum Kind: String {
        case text, image, files
    }

    /// What was on the pasteboard, copied out of it.
    struct Contents {
        var kind: Kind
        /// One dictionary per pasteboard item, data by type.
        var items: [[String: Data]]
        var text: String?
        var files: [URL] = []
    }

    // MARK: Pasteboard, on the main queue

    /// Nil if there is nothing to keep. Only takes the types that matter:
    /// asking for data can make the app that copied produce it on the spot,
    /// in a dozen formats.
    static func read(_ pasteboard: NSPasteboard) -> Contents? {
        let types = pasteboard.types ?? []
        guard !types.isEmpty, !PasteboardContent.isPrivate(types) else { return nil }

        if types.contains(.fileURL) {
            let urls = pasteboard.readObjects(
                forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL] ?? []
            guard !urls.isEmpty else { return nil }
            return Contents(
                kind: .files,
                items: urls.map { [NSPasteboard.PasteboardType.fileURL.rawValue: $0.dataRepresentation] },
                text: urls.map(\.lastPathComponent).joined(separator: "\n"), files: urls)
        }
        // Before images: spreadsheets offer a picture of the cells as well.
        if let text = pasteboard.string(forType: .string), !text.isEmpty {
            var item = [NSPasteboard.PasteboardType.string.rawValue: Data(text.utf8)]
            for type in [NSPasteboard.PasteboardType.rtf, .html, .URL] where types.contains(type) {
                item[type.rawValue] = pasteboard.data(forType: type)
            }
            return Contents(kind: .text, items: [item], text: text)
        }
        if let type = PasteboardContent.imageType(in: types), let data = pasteboard.data(forType: type) {
            return Contents(kind: .image, items: [[type.rawValue: data]])
        }
        return nil
    }

    static func write(_ contents: Contents, plain: Bool, to pasteboard: NSPasteboard) -> Bool {
        if plain, contents.kind != .image {
            let text = contents.kind == .files ? contents.files.map(\.path).joined(separator: "\n") : contents.text
            return pasteboard.setString(text ?? "", forType: .string)
        }
        return pasteboard.writeObjects(contents.items.map { types in
            let item = NSPasteboardItem()
            for (type, data) in types { item.setData(data, forType: .init(type)) }
            return item
        })
    }

    /// Several clips as one: texts line by line and without formatting, files
    /// as one selection. Nil if they do not go together.
    static func combined(_ all: [Contents]) -> Contents? {
        guard all.count > 1 else { return all.first }
        if all.allSatisfy({ $0.kind == .text }) {
            let text = all.map { $0.text ?? "" }.joined(separator: "\n")
            return Contents(
                kind: .text, items: [[NSPasteboard.PasteboardType.string.rawValue: Data(text.utf8)]], text: text)
        }
        guard all.allSatisfy({ $0.kind == .files }) else { return nil }
        return Contents(kind: .files, items: all.flatMap(\.items), text: nil, files: all.flatMap(\.files))
    }

    // MARK: Files, on the plugin queue

    /// Returns the description for JavaScript, or nil if it is too large.
    func add(_ contents: Contents) throws -> [String: Any]? {
        var contents = contents
        var result: [String: Any] = ["kind": contents.kind.rawValue]
        var hash = SHA256()
        hash.update(data: Data(contents.kind.rawValue.utf8))
        let id = UUID().uuidString

        switch contents.kind {
        case .text:
            hash.update(data: Data((contents.text ?? "").utf8))
        case .files:
            for file in contents.files { hash.update(data: Data(file.path.utf8 + [0])) }
            result["files"] = contents.files.map(\.path)
        case .image:
            guard let (type, data) = contents.items.first?.first, let (image, scale) = ImageFile.decode(data)
            else { return nil }
            // TIFF is uncompressed; PNG is what apps ask for anyway.
            let png = type == NSPasteboard.PasteboardType.png.rawValue
                ? data : ImageFile.encode(image, scale: scale ?? 1, as: .png)
            guard let png else { return nil }
            contents.items = [[NSPasteboard.PasteboardType.png.rawValue: png]]
            hash.update(data: png)
            result["width"] = image.width
            result["height"] = image.height
        }

        let bytes = contents.items.reduce(0) { $0 + $1.values.reduce(0) { $0 + $1.count } }
        guard bytes <= Self.maxBytes else { return nil }
        do {
            try FileManager.default.createDirectory(
                at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            let plist: [String: Any] = ["kind": contents.kind.rawValue, "items": contents.items]
            let data = try PropertyListSerialization.data(fromPropertyList: plist, format: .binary, options: 0)
            try data.write(to: file(id), options: .atomic)
            try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file(id).path)
        } catch {
            throw PluginError("could not save the clip: \(error.localizedDescription)")
        }
        result["id"] = id
        result["text"] = contents.text ?? ""
        result["bytes"] = bytes
        result["hash"] = hash.finalize().map { String(format: "%02x", $0) }.joined()
        return result
    }

    func contents(_ id: String) -> Contents? {
        guard UUID(uuidString: id) != nil, let data = try? Data(contentsOf: file(id)),
              let plist = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any],
              let kind = (plist["kind"] as? String).flatMap(Kind.init),
              let items = plist["items"] as? [[String: Data]]
        else { return nil }
        let text = items.first?[NSPasteboard.PasteboardType.string.rawValue].map { String(decoding: $0, as: UTF8.self) }
        let files = items.compactMap { item in
            item[NSPasteboard.PasteboardType.fileURL.rawValue].flatMap { URL(dataRepresentation: $0, relativeTo: nil) }
        }
        return Contents(kind: kind, items: items, text: text, files: files)
    }

    /// A small version of an image clip, for showing.
    func thumbnail(_ id: String, maxPixels: Int) -> CGImage? {
        guard let data = contents(id)?.items.first?[NSPasteboard.PasteboardType.png.rawValue],
              let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        return CGImageSourceCreateThumbnailAtIndex(source, 0, [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixels,
        ] as CFDictionary)
    }

    /// Deletes every clip that is not in `ids`.
    func keepOnly(_ ids: Set<String>) {
        let files = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
        for file in files where !ids.contains(file.deletingPathExtension().lastPathComponent) {
            try? FileManager.default.removeItem(at: file)
        }
    }

    private func file(_ id: String) -> URL { folder.appendingPathComponent("\(id).plist") }
}
