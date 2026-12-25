import CoreGraphics
import Foundation
import ImageIO
import JavaScriptCore
import UniformTypeIdentifiers

/// `sunmao.image`: what a plugin can do with an image handle on its own.
/// Always available, because handles only come from modules that do ask for
/// a permission.
///
///     sunmao.image.save(image, {directory, name, format}) -> Promise<path>
///     sunmao.image.release(image)
final class ImageModule: HostModule {
    static let name = "image"
    static let permission: String? = nil

    private let context: PluginContext

    init(context: PluginContext) {
        self.context = context
    }

    func install(into namespace: JSValue) {
        namespace.setFunction("save") { [unowned self] arguments in
            let stored = try self.context.images.stored(for: arguments.value(at: 0), "image")
            let request = try SaveRequest(options: arguments.value(at: 1))
            return self.context.makePromise(in: JSContext.current()) { settle in
                // Encoding is slow, and the first write to a folder can wait
                // for the user to answer a system prompt.
                DispatchQueue.global(qos: .userInitiated).async {
                    settle(Result { try request.write(stored).path })
                }
            }
        }

        namespace.setFunction("release") { [unowned self] arguments in
            guard let handle = arguments.value(at: 0), handle.isObject,
                  let id = handle.objectForKeyedSubscript("id"), id.isString
            else {
                throw PluginError("image must be an image handle")
            }
            self.context.images.release(id: id.toString())
            return nil
        }
    }
}

/// Where and how to save one image.
private struct SaveRequest {
    let directory: FileManager.SearchPathDirectory
    let directoryName: String
    let name: String
    let format: ImageFile.Format

    init(options: JSValue?) throws {
        if let options, !options.isObject {
            throw PluginError("options must be an object, like {directory: \"desktop\", name: \"Shot\"}")
        }

        directoryName = try SaveRequest.string("directory", in: options) ?? "desktop"
        switch directoryName {
        case "desktop": directory = .desktopDirectory
        case "downloads": directory = .downloadsDirectory
        case "pictures": directory = .picturesDirectory
        default:
            throw PluginError("directory must be \"desktop\", \"downloads\" or \"pictures\"")
        }

        let formatName = try SaveRequest.string("format", in: options) ?? "png"
        guard let format = ImageFile.Format(rawValue: formatName) else {
            throw PluginError("format must be \"png\" or \"jpeg\"")
        }
        self.format = format

        if let name = try SaveRequest.string("name", in: options) {
            try ImageFile.validate(name: name)
            self.name = name
        } else {
            name = ImageFile.defaultName(for: Date())
        }
    }

    func write(_ stored: ImageStore.Stored) throws -> URL {
        guard let data = ImageFile.encode(stored.image, scale: stored.scale, as: format) else {
            throw PluginError("could not encode the image as \(format.rawValue)")
        }
        guard let folder = FileManager.default.urls(for: directory, in: .userDomainMask).first else {
            throw PluginError("the \(directoryName) folder was not found")
        }
        do {
            return try ImageFile.write(data, to: folder, name: name, pathExtension: format.pathExtension)
        } catch {
            throw PluginError("could not save to the \(directoryName) folder: \(error.localizedDescription)")
        }
    }

    private static func string(_ key: String, in options: JSValue?) throws -> String? {
        guard let value = options?.objectForKeyedSubscript(key), !value.isUndefined, !value.isNull else {
            return nil
        }
        guard value.isString else { throw PluginError("\(key) must be a string") }
        return value.toString()
    }
}

/// Image encoding, decoding and file naming, free of JavaScript. Also used
/// by the screenshot and clipboard modules.
enum ImageFile {
    enum Format: String {
        case png, jpeg

        var type: UTType { self == .png ? .png : .jpeg }
        var pathExtension: String { self == .png ? "png" : "jpg" }
    }

    // MARK: Pixels

    /// Encodes with the resolution set from `scale`, so that a Retina image
    /// opens at its natural size elsewhere.
    static func encode(_ image: CGImage, scale: CGFloat, as format: Format) -> Data? {
        // JPEG has no transparency; without this it would turn black.
        guard let image = format == .jpeg ? flattened(image) : image else { return nil }
        let data = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(
            data, format.type.identifier as CFString, 1, nil)
        else { return nil }
        let properties: [CFString: Any] = [
            kCGImagePropertyDPIWidth: 72 * scale,
            kCGImagePropertyDPIHeight: 72 * scale,
            kCGImageDestinationLossyCompressionQuality: 0.9,
        ]
        CGImageDestinationAddImage(destination, image, properties as CFDictionary)
        return CGImageDestinationFinalize(destination) ? data as Data : nil
    }

    /// Decodes right away, so the result does not depend on `data`'s source.
    /// `scale` is nil when the file does not state a Retina resolution.
    static func decode(_ data: Data) -> (image: CGImage, scale: CGFloat?)? {
        let options = [kCGImageSourceShouldCacheImmediately: true] as CFDictionary
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let image = CGImageSourceCreateImageAtIndex(source, 0, options)
        else { return nil }
        let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any]
        let dpi = (properties?[kCGImagePropertyDPIWidth] as? NSNumber)?.doubleValue
        return (image, dpi.flatMap(scale(dpi:)))
    }

    /// Pixels per point for a resolution, 72 dpi being one. Only whole
    /// multiples count: 96 or 300 dpi says nothing about a screen. PNG stores
    /// pixels per meter, so 144 comes back as 143.99.
    static func scale(dpi: Double) -> CGFloat? {
        let scale = dpi / 72
        guard scale.isFinite, (0.95...4.05).contains(scale), abs(scale - scale.rounded()) < 0.01 else {
            return nil
        }
        return scale.rounded()
    }

    private static func flattened(_ image: CGImage) -> CGImage? {
        switch image.alphaInfo {
        case .none, .noneSkipFirst, .noneSkipLast: return image
        default: break
        }
        let rgb = image.colorSpace.flatMap { $0.model == .rgb && $0.supportsOutput ? $0 : nil }
        guard let space = rgb ?? CGColorSpace(name: CGColorSpace.sRGB),
              let canvas = CGContext(
                  data: nil, width: image.width, height: image.height, bitsPerComponent: 8,
                  bytesPerRow: 0, space: space, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)
        else { return nil }
        let bounds = CGRect(x: 0, y: 0, width: image.width, height: image.height)
        canvas.setFillColor(red: 1, green: 1, blue: 1, alpha: 1)
        canvas.fill(bounds)
        canvas.draw(image, in: bounds)
        return canvas.makeImage()
    }

    // MARK: Names

    /// Rejects anything that could leave the folder. `:` is what Finder shows
    /// as `/`, so it counts as a separator too.
    static func validate(name: String) throws {
        guard !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw PluginError("name must not be empty")
        }
        guard !name.contains(where: { "/\\:".contains($0) }), !name.contains("..") else {
            throw PluginError("name must be a plain file name without \"/\", \"\\\", \":\" or \"..\"")
        }
        guard !name.hasPrefix("."), !name.unicodeScalars.contains(where: { $0.value < 0x20 || $0.value == 0x7F }) else {
            throw PluginError("name must not start with \".\" or contain control characters")
        }
        // File names are limited to 255 bytes; leave room for the suffix.
        guard name.utf8.count <= 240 else {
            throw PluginError("name must be at most 240 bytes long")
        }
    }

    static func defaultName(for date: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd HH.mm.ss"
        return "Sunmao \(formatter.string(from: date))"
    }

    /// Writes to `name.ext`, or `name 2.ext`, `name 3.ext` ... if taken. The
    /// check is part of the write, so two saves at once cannot collide.
    static func write(_ data: Data, to folder: URL, name: String, pathExtension: String) throws -> URL {
        for number in 1...9999 {
            let suffix = number == 1 ? "" : " \(number)"
            let url = folder.appendingPathComponent("\(name)\(suffix).\(pathExtension)", isDirectory: false)
            do {
                try data.write(to: url, options: .withoutOverwriting)
                return url
            } catch CocoaError.fileWriteFileExists {
                continue
            }
        }
        throw PluginError("too many files are already named \"\(name)\"")
    }
}
