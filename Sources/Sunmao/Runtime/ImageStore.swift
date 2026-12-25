import CoreGraphics
import Foundation
import JavaScriptCore

/// Images a plugin is holding on to, by id. Thread-safe.
///
/// JavaScript never sees pixel data. A module that produces an image stores
/// it here and hands the plugin a small plain object, the image handle:
///
///     { type: "image", id: "image-3", width: 800, height: 600, scale: 2 }
///
/// `width` and `height` are in pixels; `scale` is pixels per point. A module
/// that consumes an image takes such a handle and looks it up again. Handles
/// are only valid inside the plugin that got them, and only until the plugin
/// is reloaded or the image is released or evicted.
final class ImageStore {
    struct Stored {
        let image: CGImage
        let scale: CGFloat
    }

    /// Oldest images are dropped beyond this many, so a plugin that never
    /// releases anything cannot grow without bound.
    static let capacity = 32
    /// The same in bytes: one picture of a large screen takes 80 MB.
    static let maxBytes = 300_000_000

    private let lock = NSLock()
    private var images: [String: Stored] = [:]
    private var order: [String] = []
    private var nextID = 1

    /// Stores an image and returns the handle to give to JavaScript.
    func add(_ image: CGImage, scale: CGFloat = 1) -> [String: Any] {
        lock.lock(); defer { lock.unlock() }
        let id = "image-\(nextID)"
        nextID += 1
        images[id] = Stored(image: image, scale: scale)
        order.append(id)
        func bytes() -> Int { images.values.reduce(0) { $0 + $1.image.bytesPerRow * $1.image.height } }
        while order.count > 1, order.count > ImageStore.capacity || bytes() > ImageStore.maxBytes {
            images.removeValue(forKey: order.removeFirst())
        }
        return [
            "type": "image",
            "id": id,
            "width": image.width,
            "height": image.height,
            "scale": Double(scale),
        ]
    }

    func stored(id: String) -> Stored? {
        lock.lock(); defer { lock.unlock() }
        return images[id]
    }

    /// Looks up the image behind a handle passed from JavaScript. Call on
    /// the plugin queue. `name` is the argument's name, for the error.
    func stored(for handle: JSValue?, _ name: String) throws -> Stored {
        guard let handle, handle.isObject,
              let id = handle.objectForKeyedSubscript("id"), id.isString
        else {
            throw PluginError("\(name) must be an image handle")
        }
        guard let stored = stored(id: id.toString()) else {
            throw PluginError("\(name) refers to an image that was released or is no longer kept")
        }
        return stored
    }

    func release(id: String) {
        lock.lock(); defer { lock.unlock() }
        images.removeValue(forKey: id)
        order.removeAll { $0 == id }
    }

    func removeAll() {
        lock.lock(); defer { lock.unlock() }
        images.removeAll()
        order.removeAll()
    }
}
