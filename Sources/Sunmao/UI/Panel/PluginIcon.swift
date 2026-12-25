import AppKit
import ImageIO

/// The picture that stands for a plugin, wherever one is shown.
///
/// In order of preference: `icon.png` in the plugin's folder, the SF Symbol
/// named by `icon` in the manifest, and a generic symbol.
///
/// Cheap enough to call from a view's `body`: images are cached, and made
/// again when the file or the manifest changes. A view that takes the image
/// as a parameter is redrawn then, because a rescan of the Plugins folder
/// updates `PluginManager.records` and the new image is a different object.
@MainActor
enum PluginIcon {
    static let defaultSymbol = "puzzlepiece.extension"

    /// The icon, no larger than `size` points on either side and keeping its
    /// proportions.
    ///
    /// A symbol comes back as a template image (`isTemplate`), to be tinted
    /// with `foregroundStyle`; an `icon.png` keeps its own colors.
    static func image(for record: PluginRecord, size: CGFloat) -> NSImage {
        let file = record.directory.appendingPathComponent("icon.png")
        let modified = modificationDate(of: file)
        let symbol = record.manifest?.icon

        let key = "\(size) \(record.directory.path)" as NSString
        if let entry = cache.object(forKey: key), entry.modified == modified, entry.symbol == symbol {
            return entry.image
        }
        let image = modified.flatMap { _ in bitmap(at: file, size: size) }
            ?? symbol.flatMap { symbolImage($0, size: size) }
            ?? symbolImage(defaultSymbol, size: size)
            ?? NSImage()
        cache.setObject(Entry(image: image, modified: modified, symbol: symbol), forKey: key)
        return image
    }

    private final class Entry {
        let image: NSImage
        /// Nil when there was no icon file.
        let modified: Date?
        let symbol: String?

        init(image: NSImage, modified: Date?, symbol: String?) {
            self.image = image
            self.modified = modified
            self.symbol = symbol
        }
    }

    private static let cache: NSCache<NSString, Entry> = {
        let cache = NSCache<NSString, Entry>()
        cache.countLimit = 200
        return cache
    }()

    /// Nil unless there is a regular file, or a link to one.
    private static func modificationDate(of file: URL) -> Date? {
        guard let attributes = try? FileManager.default.attributesOfItem(atPath: file.resolvingSymlinksInPath().path),
              attributes[.type] as? FileAttributeType == .typeRegular
        else { return nil }
        return attributes[.modificationDate] as? Date
    }

    private static func bitmap(at file: URL, size: CGFloat) -> NSImage? {
        // Twice the size in points is enough for every current display.
        // ImageIO never enlarges, so a small picture stays as it is.
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: Int((size * 2).rounded(.up)),
        ]
        // Any folder can bring any picture, and a small file can unpack to an
        // enormous one.
        guard let source = CGImageSourceCreateWithURL(file as CFURL, nil),
              let info = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = info[kCGImagePropertyPixelWidth] as? Int, width <= 2048,
              let height = info[kCGImagePropertyPixelHeight] as? Int, height <= 2048,
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
        else { return nil }
        let scale = size / CGFloat(max(image.width, image.height))
        return NSImage(cgImage: image, size: NSSize(
            width: CGFloat(image.width) * scale, height: CGFloat(image.height) * scale
        ))
    }

    private static func symbolImage(_ name: String, size: CGFloat) -> NSImage? {
        guard let symbol = NSImage(systemSymbolName: name, accessibilityDescription: nil) else { return nil }
        func sized(_ points: CGFloat) -> NSImage? {
            symbol.withSymbolConfiguration(.init(pointSize: points, weight: .regular))
        }
        // The point size is that of matching text; wide symbols exceed it.
        guard let image = sized(size * 0.8) else { return nil }
        let excess = max(image.size.width, image.size.height) / size
        return excess > 1 ? sized(size * 0.8 / excess) : image
    }
}
