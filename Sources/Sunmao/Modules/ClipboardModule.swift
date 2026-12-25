import AppKit
import JavaScriptCore
import UniformTypeIdentifiers

/// `sunmao.clipboard`: the general pasteboard.
///
///     sunmao.clipboard.readText()          -> Promise<string | null>
///     sunmao.clipboard.writeText(text)
///     sunmao.clipboard.readImage()         -> Promise<image | null>
///     sunmao.clipboard.writeImage(image)
///     sunmao.clipboard.onChange(callback)  -> unsubscribe
///     sunmao.clipboard.capture()           -> Promise<clip | null>
///     sunmao.clipboard.restore(clipId | clipIds, {plain})
///     sunmao.clipboard.clipImage(clipId)   -> image
///     sunmao.clipboard.keepClips(clipIds)
///
/// Writes wait for the main queue, which is safe because that never waits for
/// a plugin queue.
final class ClipboardModule: HostModule {
    static let name = "clipboard"
    static let permission: String? = "clipboard"
    /// Putting something on the clipboard is harmless next to reading it.
    static let lesserPermission: String? = "clipboardWrite"

    private let context: PluginContext
    /// Identifies this plugin's subscriptions to the shared watcher.
    private let owner = UUID()
    /// Callbacks by subscription. Only touched on the plugin queue.
    private var callbacks: [UUID: JSValue] = [:]
    /// Clips on their way to the plugin, which cannot name them as ones to
    /// keep yet. Only touched on the plugin queue.
    private var arriving: Set<String> = []

    init(context: PluginContext) {
        self.context = context
    }

    func install(into namespace: JSValue) {
        // Reading returns promises: macOS may ask the user first, and large
        // contents take time. The plugin is not to stand still meanwhile.
        namespace.setFunction("readText") { [unowned self] _ in
            try self.context.require("clipboard")
            return try self.read({ $0.string(forType: .string) }) { $0 }
        }

        namespace.setFunction("writeText") { [unowned self] arguments in
            let text = try arguments.string(at: 0, "text")
            try self.write { $0.setString(text, forType: .string) }
            return nil
        }

        namespace.setFunction("readImage") { [unowned self] _ in
            try self.context.require("clipboard")
            let images = self.context.images
            return try self.read({ pasteboard in
                PasteboardContent.imageType(in: pasteboard.types ?? []).flatMap { pasteboard.data(forType: $0) }
            }) { data in
                ImageFile.decode(data).map { images.add($0.image, scale: $0.scale ?? 1) }
            }
        }

        namespace.setFunction("writeImage") { [unowned self] arguments in
            let stored = try self.context.images.stored(for: arguments.value(at: 0), "image")
            // PNG alone is enough: the pasteboard converts it to TIFF for
            // apps that ask for that.
            guard let data = ImageFile.encode(stored.image, scale: stored.scale, as: .png) else {
                throw PluginError("could not encode the image")
            }
            try self.write { $0.setData(data, forType: .png) }
            return nil
        }

        let clips = ClipStore(dataDirectory: context.dataDirectory)

        namespace.setFunction("capture") { [unowned self] _ in
            try self.context.require("clipboard")
            let id = UUID().uuidString
            self.arriving.insert(id)
            // Runs right before the promise settles, on the same queue.
            let arrived = { [weak self] in _ = self?.arriving.remove(id) }
            return try self.read({ pasteboard in
                ClipStore.read(pasteboard).map { ($0, NSWorkspace.shared.frontmostApplication) }
            }, before: arrived) { contents, app in
                guard var clip = try clips.add(contents, id: id) else { return nil }
                clip["app"] = app?.localizedName ?? NSNull()
                clip["bundleId"] = app?.bundleIdentifier ?? NSNull()
                return clip
            }
        }

        namespace.setFunction("restore") { [unowned self] arguments in
            try self.context.require("clipboard")
            var ids = arguments.value(at: 0)?.isArray == true ? arguments[0].toArray() as? [String] ?? [] : []
            if ids.isEmpty { ids = [try arguments.string(at: 0, "clipId")] }
            let plain = arguments.value(at: 1)?.objectForKeyedSubscript("plain")?.toBool() ?? false
            let all = try ids.map { id in
                guard let contents = clips.contents(id) else { throw PluginError.clipMissing }
                return contents
            }
            guard let contents = ClipStore.combined(all) else {
                throw PluginError("only texts, or only files, can be put on the clipboard together")
            }
            try self.write { ClipStore.write(contents, plain: plain, to: $0) }
            return nil
        }

        namespace.setFunction("clipImage") { [unowned self] arguments in
            try self.context.require("clipboard")
            let contents = clips.contents(try arguments.string(at: 0, "clipId"))
            guard let data = contents?.items.first?[NSPasteboard.PasteboardType.png.rawValue],
                  let (image, scale) = ImageFile.decode(data)
            else { throw PluginError("there is no image clip with this id") }
            return self.context.images.add(image, scale: scale ?? 1)
        }

        namespace.setFunction("keepClips") { [unowned self] arguments in
            try self.context.require("clipboard")
            guard let ids = arguments.value(at: 0), ids.isArray, let ids = ids.toArray() as? [String] else {
                throw PluginError("clipIds must be an array of strings")
            }
            clips.keepOnly(Set(ids).union(self.arriving))
            return nil
        }

        namespace.setFunction("onChange") { [unowned self] arguments in
            try self.context.require("clipboard")
            let id = UUID()
            self.callbacks[id] = try arguments.function(at: 0, "callback")
            let context = self.context
            let owner = self.owner
            DispatchQueue.main.async { [weak self] in
                ClipboardWatcher.shared.add(id, owner: owner) { types in
                    context.perform {
                        // Gone if unsubscribed while this was on its way.
                        self?.callbacks[id]?.call(withArguments: [["types": types]])
                    }
                }
            }
            let unsubscribe: @convention(block) () -> Void = { [weak self] in
                self?.callbacks.removeValue(forKey: id)
                DispatchQueue.main.async { ClipboardWatcher.shared.remove(id) }
            }
            return JSValue(object: unsubscribe, in: JSContext.current())
        }
    }

    func teardown() {
        callbacks.removeAll()
        let owner = owner
        DispatchQueue.main.async { ClipboardWatcher.shared.removeAll(owner: owner) }
    }

    /// Reads on the main queue, works on the result on a background queue, and
    /// resolves with what comes out of it, or null.
    private func read<T>(
        _ read: @escaping (NSPasteboard) -> T?, before: @escaping () -> Void = {},
        _ finish: @escaping (T) throws -> Any?
    ) throws -> JSValue {
        let context = context
        return context.makePromise(in: JSContext.current()) { settlePromise in
            let settle: (Swift.Result<Any?, Error>) -> Void = { result in
                context.perform(before)
                settlePromise(result)
            }
            DispatchQueue.main.async {
                do {
                    try ClipboardModule.checkReadable()
                } catch {
                    return settle(.failure(error))
                }
                guard let contents = read(.general) else { return settle(.success(NSNull())) }
                DispatchQueue.global(qos: .userInitiated).async {
                    settle(Swift.Result { try finish(contents) ?? NSNull() })
                }
            }
        }
    }

    private func write(_ body: @escaping (NSPasteboard) -> Bool) throws {
        let owner = owner
        let written = DispatchQueue.main.sync {
            let pasteboard = NSPasteboard.general
            pasteboard.clearContents()
            let written = body(pasteboard)
            ClipboardWatcher.shared.markSeen(pasteboard.changeCount, owner: owner)
            return written
        }
        guard written else { throw PluginError("could not write to the clipboard") }
    }

    /// The user can block an app from reading the pasteboard. Say so instead
    /// of pretending that it is empty.
    private static func checkReadable() throws {
        if NSPasteboard.general.accessBehavior == .alwaysDeny {
            throw PluginError(
                "reading the clipboard is turned off for Sunmao in System Settings", code: .clipboardDenied,
                userMessage: L("reading the clipboard is turned off for Sunmao in System Settings"))
        }
    }
}

/// Polls the pasteboard for all plugins with one timer, because macOS has no
/// notification for it. Use on the main queue only.
final class ClipboardWatcher {
    static let shared = ClipboardWatcher()

    private struct Subscriber {
        let owner: UUID
        /// The last change this subscriber needs no more word about.
        var seen: Int
        let notify: ([String]) -> Void
    }

    private var subscribers: [UUID: Subscriber] = [:]
    private var timer: Timer?
    private var observesScreens = false
    private var isSuspended = false
    private var areScreensAsleep = false

    func add(_ id: UUID, owner: UUID, notify: @escaping ([String]) -> Void) {
        subscribers[id] = Subscriber(owner: owner, seen: NSPasteboard.general.changeCount, notify: notify)
        observeScreens()
        if timer == nil, !areScreensAsleep { schedule() }
    }

    /// Looks twice a second while the user is there, and less often after a
    /// minute without any input: what nobody does cannot be a copy.
    private func schedule() {
        let idle = CGEventSource.secondsSinceLastEventType(
            .combinedSessionState, eventType: CGEventType(rawValue: ~0)!)
        let timer = Timer(timeInterval: idle > 60 ? 2 : 0.5, repeats: false) { [weak self] _ in
            guard let self else { return }
            poll()
            if !subscribers.isEmpty, !areScreensAsleep { schedule() }
        }
        // Lets the system put this together with other work.
        timer.tolerance = timer.timeInterval / 4
        // Common modes, so that an open menu does not hold it up.
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    private func observeScreens() {
        guard !observesScreens else { return }
        observesScreens = true
        let center = NSWorkspace.shared.notificationCenter
        center.addObserver(forName: NSWorkspace.screensDidSleepNotification, object: nil, queue: .main) { [self] _ in
            areScreensAsleep = true
            timer?.invalidate()
            timer = nil
        }
        center.addObserver(forName: NSWorkspace.screensDidWakeNotification, object: nil, queue: .main) { [self] _ in
            areScreensAsleep = false
            if timer == nil, !subscribers.isEmpty { schedule() }
        }
    }

    func remove(_ id: UUID) {
        subscribers.removeValue(forKey: id)
        stopIfIdle()
    }

    func removeAll(owner: UUID) {
        subscribers = subscribers.filter { $0.value.owner != owner }
        stopIfIdle()
    }

    /// Keeps a plugin from hearing about its own write.
    func markSeen(_ changeCount: Int, owner: UUID) {
        for (id, subscriber) in subscribers where subscriber.owner == owner {
            subscribers[id]?.seen = changeCount
        }
    }

    private func stopIfIdle() {
        guard subscribers.isEmpty else { return }
        timer?.invalidate()
        timer = nil
    }

    /// For Sunmao's own use of the clipboard, which is nobody's business.
    func suspend() {
        // What the user copied just before still counts.
        poll()
        isSuspended = true
    }

    func resume() {
        isSuspended = false
        let changeCount = NSPasteboard.general.changeCount
        for id in subscribers.keys { subscribers[id]?.seen = changeCount }
    }

    private func poll() {
        guard !isSuspended else { return }
        let pasteboard = NSPasteboard.general
        let changeCount = pasteboard.changeCount
        let behind = subscribers.filter { $0.value.seen != changeCount }
        guard !behind.isEmpty else { return }

        // Writers clear the pasteboard first and then fill it without another
        // change of the count. If it is empty, look again next time.
        let types = pasteboard.types ?? []
        guard !types.isEmpty else { return }

        for id in behind.keys { subscribers[id]?.seen = changeCount }
        guard !PasteboardContent.isPrivate(types) else { return }
        let kinds = PasteboardContent.kinds(of: types)
        for subscriber in behind.values { subscriber.notify(kinds) }
    }
}

/// Sorts pasteboard types into what the API talks about.
enum PasteboardContent {
    /// Set by password managers and the like, see https://nspasteboard.org.
    private static let privateTypes: Set<String> = [
        "org.nspasteboard.ConcealedType",
        "org.nspasteboard.TransientType",
    ]

    static func isPrivate(_ types: [NSPasteboard.PasteboardType]) -> Bool {
        types.contains { privateTypes.contains($0.rawValue) }
    }

    static func kinds(of types: [NSPasteboard.PasteboardType]) -> [String] {
        var kinds: [String] = []
        if types.contains(.string) { kinds.append("text") }
        if imageType(in: types) != nil { kinds.append("image") }
        if types.contains(.fileURL) { kinds.append("files") }
        return kinds
    }

    /// The best type to read an image from. A file's icon is not an image
    /// that anyone copied.
    static func imageType(in types: [NSPasteboard.PasteboardType]) -> NSPasteboard.PasteboardType? {
        if types.contains(.png) { return .png }
        if types.contains(.tiff) { return .tiff }
        return types.first { type in
            guard let type = UTType(type.rawValue) else { return false }
            return type.conforms(to: .image) && type != .icns
        }
    }
}
