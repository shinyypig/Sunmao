import AppKit
import JavaScriptCore

/// `sunmao.ui`: everything a plugin can put on screen.
///
///     sunmao.ui.hud(text, {duration, symbol})
///     sunmao.ui.card({title, subtitle, symbol, level, duration})
///     sunmao.ui.pick({items, placeholder})                 -> Promise<item | null>
///     sunmao.ui.shelf({items, placeholder, onChoose, onPin, onRemove, onClear})
///         -> Promise<{ids, plain} | null>
///     sunmao.ui.updateShelf(items)
///     sunmao.ui.pickColor()                                -> Promise<{hex, red, green, blue} | null>
///     sunmao.ui.pin(image, {x, y})                         -> {close()}
///     sunmao.ui.statusItem({title, symbol, menu, onClick}) -> {update(changes), remove()}
///
/// This class lives on the plugin queue and holds the JavaScript callbacks
/// and promises. The windows live in `UISurfaces` on the main queue. The two
/// refer to each other's things by number only, so no `JSValue` can end up
/// being released on the main thread.
final class UIModule: HostModule {
    static let name = "ui"
    static let permission: String? = "ui"

    private static let maxDuration: TimeInterval = 60
    private static let maxHUDLength = 1000
    private static let maxPins = 50
    private static let maxStatusItems = 10

    private struct Pick {
        let items: [[String: Any]]
        let settle: (Result<Any?, Error>) -> Void
    }

    private struct StatusItem {
        var title: String?
        var symbol: String?
        var clickID: Int?
        var menuCallbackIDs: [Int]
    }

    private let context: PluginContext
    private let owner = UUID()
    private let surfaces = UISurfaces()

    private var nextID = 1
    private var callbacks: [Int: JSValue] = [:]
    private var picks: [Int: Pick] = [:]
    private var pins: Set<Int> = []
    private var statusItems: [Int: StatusItem] = [:]

    init(context: PluginContext) {
        self.context = context
    }

    func install(into namespace: JSValue) {
        namespace.setFunction("hud") { [unowned self] arguments in try self.hud(arguments) }
        namespace.setFunction("card") { [unowned self] arguments in try self.card(arguments) }
        namespace.setFunction("pick") { [unowned self] arguments in try self.pick(arguments) }
        namespace.setFunction("shelf") { [unowned self] arguments in try self.shelf(arguments) }
        namespace.setFunction("updateShelf") { [unowned self] arguments in
            guard let list = arguments.value(at: 0) else { throw PluginError("items must be an array") }
            let items = try self.shelfItems(UIOptions.elements(of: list, "items"))
            DispatchQueue.main.async { [owner = self.owner] in ShelfPanel.update(items, owner: owner) }
            return nil
        }
        namespace.setFunction("pickColor") { [unowned self] _ in
            self.context.makePromise(in: JSContext.current()) { settle in
                DispatchQueue.main.async {
                    let sampler = NSColorSampler()
                    sampler.show { color in
                        // Mentioned here so that it lives until it is done.
                        _ = sampler
                        settle(.success(color.flatMap(UIModule.describe) ?? NSNull()))
                    }
                }
            }
        }
        namespace.setFunction("pin") { [unowned self] arguments in try self.pin(arguments) }
        namespace.setFunction("statusItem") { [unowned self] arguments in try self.statusItem(arguments) }
    }

    func teardown() {
        callbacks.removeAll()
        picks.removeAll()
        pins.removeAll()
        statusItems.removeAll()
        DispatchQueue.main.async { [surfaces, owner] in
            surfaces.closeAll()
            PickerPanel.dismiss(owner: owner)
            ShelfPanel.dismiss(owner: owner)
            HUDOverlay.shared.dismiss(owner: owner)
            CardOverlay.shared.dismiss(owner: owner)
        }
    }

    /// In sRGB, whatever the display's own color space.
    static func describe(_ color: NSColor) -> [String: Any]? {
        guard let color = color.usingColorSpace(.sRGB) else { return nil }
        let parts = [color.redComponent, color.greenComponent, color.blueComponent].map {
            Int((min(max($0, 0), 1) * 255).rounded())
        }
        return [
            "hex": "#" + parts.map { String(format: "%02x", $0) }.joined(),
            "red": parts[0], "green": parts[1], "blue": parts[2],
        ]
    }

    private func makeID() -> Int {
        defer { nextID += 1 }
        return nextID
    }

    // MARK: hud

    private func hud(_ arguments: [JSValue]) throws -> Any? {
        let text = String(try arguments.string(at: 0, "text").prefix(UIModule.maxHUDLength))
        guard text.contains(where: { !$0.isWhitespace }) else { throw PluginError("text must not be empty") }
        let options = try UIOptions(arguments.value(at: 1), "options")
        let duration = try self.duration(in: options) ?? 1.5
        let symbol = try options.text("symbol")
        DispatchQueue.main.async { [owner] in
            HUDOverlay.shared.show(text, symbol: symbol, duration: duration, owner: owner)
        }
        return nil
    }

    private func duration(in options: UIOptions) throws -> TimeInterval? {
        guard let duration = try options.number("duration") else { return nil }
        guard duration > 0, duration <= UIModule.maxDuration else {
            throw PluginError("duration must be in seconds, more than 0 and at most \(Int(UIModule.maxDuration))")
        }
        return duration
    }

    // MARK: card

    private func card(_ arguments: [JSValue]) throws -> Any? {
        let options = try UIOptions(arguments.value(at: 0), "options")
        guard let title = try options.text("title") else { throw PluginError("title must be a string, and not empty") }
        let level = try options.number("level")
        if let level, !(0...100).contains(level) { throw PluginError("level must be from 0 to 100") }
        let card = Card(
            title: String(title.prefix(UIModule.maxHUDLength)),
            subtitle: try options.text("subtitle").map { String($0.prefix(UIModule.maxHUDLength)) },
            symbol: try options.text("symbol"), level: level.map { Int($0.rounded()) })
        let duration = try self.duration(in: options) ?? 4
        DispatchQueue.main.async { [owner] in
            CardOverlay.shared.show(card, duration: duration, owner: owner)
        }
        return nil
    }

    // MARK: pick

    private func pick(_ arguments: [JSValue]) throws -> Any? {
        let options = try UIOptions(arguments.value(at: 0), "options")
        let placeholder = try options.string("placeholder")
        guard let values = try options.array("items") else {
            throw PluginError("items must be an array of {title, subtitle, value}")
        }

        var rows: [PickerItem] = []
        var items: [[String: Any]] = []
        for (index, value) in values.enumerated() {
            let name = "items[\(index)]"
            guard !value.isUndefined, !value.isNull else { throw PluginError("\(name) must be an object") }
            let fields = try UIOptions(value, name, path: name + ".")
            guard let title = try fields.string("title") else { throw PluginError("\(name).title must be a string") }
            let subtitle = try fields.string("subtitle")
            rows.append(PickerItem(title: title, subtitle: subtitle))

            var item: [String: Any] = ["title": title]
            item["subtitle"] = subtitle
            item["value"] = fields.isNull("value") ? NSNull() : fields["value"]?.toObject()
            items.append(item)
        }

        let id = makeID()
        return context.makePromise(in: JSContext.current()) { settle in
            picks[id] = Pick(items: items, settle: settle)
            let finish: (Result<Int?, Error>) -> Void = { [weak self, context] result in
                context.perform { self?.finishPick(id, result) }
            }
            DispatchQueue.main.async { [owner] in
                let opened = PickerPanel.open(items: rows, placeholder: placeholder, owner: owner) { index in
                    finish(.success(index))
                }
                if !opened {
                    finish(.failure(PluginError("a picker is already open; only one can be open at a time")))
                }
            }
        }
    }

    private func finishPick(_ id: Int, _ result: Result<Int?, Error>) {
        guard let pick = picks.removeValue(forKey: id) else { return }
        pick.settle(result.map { index in index.map { pick.items[$0] } ?? NSNull() })
    }

    // MARK: shelf

    private func shelf(_ arguments: [JSValue]) throws -> Any? {
        let options = try UIOptions(arguments.value(at: 0), "options")
        let placeholder = try options.string("placeholder") ?? L("Search")
        guard let values = try options.array("items") else { throw PluginError("items must be an array") }
        let items = try shelfItems(values)

        var functions: [String: Int] = [:]
        for name in ["onChoose", "onPin", "onRemove", "onClear"] {
            guard let function = try options.function(name) else { continue }
            let id = makeID()
            callbacks[id] = function
            functions[name] = id
        }
        let clips = ClipStore(dataDirectory: context.dataDirectory)
        let changed: (ShelfModel.Change) -> Void = { [weak self, context, functions] change in
            let (name, arguments): (String, [Any]) = switch change {
            case .pin(let id, let isPinned): ("onPin", [id, isPinned])
            case .remove(let id): ("onRemove", [id])
            case .clear: ("onClear", [])
            }
            guard let callback = functions[name] else { return }
            context.perform { self?.callbacks[callback]?.call(withArguments: arguments) }
        }
        return context.makePromise(in: JSContext.current()) { settle in
            let finish: (ShelfPanel.Choice?) -> Void = { [weak self, context, functions] choice in
                context.perform { functions.values.forEach { self?.callbacks.removeValue(forKey: $0) } }
                settle(.success(choice.map { ["ids": $0.ids, "plain": $0.plain] } ?? NSNull()))
            }
            let chosen: ((ShelfPanel.Choice) -> Void)? = functions["onChoose"].map { callback in
                { [weak self, context] choice in
                    context.perform {
                        self?.callbacks[callback]?.call(withArguments: [["ids": choice.ids, "plain": choice.plain]])
                    }
                }
            }
            DispatchQueue.main.async { [owner] in
                let model = ShelfModel(items: items, clips: clips, canStayOpen: chosen != nil, changed: changed)
                ShelfPanel.open(
                    model: model, placeholder: placeholder, owner: owner, chosen: chosen, completion: finish)
            }
        }
    }

    private func shelfItems(_ values: [JSValue]) throws -> [ShelfItem] {
        let items = try values.enumerated().map { index, value in try shelfItem(value, "items[\(index)]") }
        guard Set(items.map(\.id)).count == items.count else { throw PluginError("every item needs its own id") }
        return items
    }

    private func shelfItem(_ value: JSValue, _ name: String) throws -> ShelfItem {
        guard value.isObject else { throw PluginError("\(name) must be an object") }
        let fields = try UIOptions(value, name, path: name + ".")
        guard let id = try fields.string("id") else { throw PluginError("\(name).id must be a string") }
        guard let kind = try fields.string("kind").flatMap(ShelfItem.Kind.init) else {
            throw PluginError("\(name).kind must be \"text\", \"image\" or \"files\"")
        }
        var item = ShelfItem(id: id, kind: kind)
        item.text = try fields.string("text") ?? ""
        item.files = try fields.array("files")?.map { file in
            // Asked first: not everything can be turned into a string.
            guard file.isString else { throw PluginError("\(name).files must be an array of strings") }
            return file.toString()
        } ?? []
        item.clip = try fields.string("clip")
        item.imageText = try fields.string("imageText")
        // Limited, because converting a number too large for Int would trap.
        func count(_ name: String) throws -> Int? { try fields.number(name).map { Int(min(max($0, 0), 1e12)) } }
        item.width = try count("width")
        item.height = try count("height")
        item.length = try count("length")
        item.app = try fields.string("app")
        item.bundleId = try fields.string("bundleId")
        item.date = try fields.number("date").map { Date(timeIntervalSince1970: min(max($0 / 1000, 0), 1e11)) }
        item.isPinned = fields["pinned"]?.toBool() ?? false
        return item
    }

    // MARK: pin

    private func pin(_ arguments: [JSValue]) throws -> Any? {
        let stored = try context.images.stored(for: arguments.value(at: 0), "image")
        let options = try UIOptions(arguments.value(at: 1), "options")
        let topLeft: CGPoint?
        switch (try options.number("x"), try options.number("y")) {
        case (let x?, let y?): topLeft = CGPoint(x: x, y: y)
        case (nil, nil): topLeft = nil
        default: throw PluginError("x and y must be given together, or both left out to pin at the pointer")
        }
        guard pins.count < UIModule.maxPins else {
            throw PluginError("\(UIModule.maxPins) images are pinned already; close some first")
        }

        let id = makeID()
        pins.insert(id)
        let closed: () -> Void = { [weak self, context] in
            context.perform { self?.pins.remove(id) }
        }
        DispatchQueue.main.async { [surfaces] in
            surfaces.pin(id, image: stored.image, scale: stored.scale, topLeft: topLeft, onClose: closed)
        }

        let handle = JSValue(newObjectIn: JSContext.current())!
        handle.setFunction("close") { [surfaces] _ in
            DispatchQueue.main.async { surfaces.closePin(id) }
            return nil
        }
        return handle
    }

    // MARK: statusItem

    private func statusItem(_ arguments: [JSValue]) throws -> Any? {
        let options = try UIOptions(arguments.value(at: 0), "options")
        var item = StatusItem(
            title: try options.text("title").map { String($0.prefix(200)) }, symbol: try options.text("symbol"), clickID: nil, menuCallbackIDs: []
        )
        try check(item)
        let onClick = try options.function("onClick")
        let menu = try options.array("menu").map(parseMenu)
        guard statusItems.count < UIModule.maxStatusItems else {
            throw PluginError("a plugin can have at most \(UIModule.maxStatusItems) status items; remove one first")
        }

        // Everything is valid: from here on nothing throws.
        let id = makeID()
        if let onClick {
            let clickID = makeID()
            callbacks[clickID] = onClick
            item.clickID = clickID
        }
        item.menuCallbackIDs = keep(menu)
        statusItems[id] = item

        let invoke: (Int) -> Void = { [weak self, context] callbackID in
            context.perform { context.call(self?.callbacks[callbackID]) }
        }
        let warn: (String) -> Void = { [context] message in context.log(.warn, message) }
        DispatchQueue.main.async { [surfaces, item] in
            surfaces.addStatusItem(
                id, PluginStatusItem(clickID: item.clickID, invoke: invoke, warn: warn),
                title: item.title, symbol: item.symbol, menu: menu?.entries
            )
        }

        let handle = JSValue(newObjectIn: JSContext.current())!
        handle.setFunction("update") { [weak self] arguments in
            try self?.updateStatusItem(id, arguments)
            return nil
        }
        handle.setFunction("remove") { [weak self] _ in
            self?.removeStatusItem(id)
            return nil
        }
        return handle
    }

    /// A field that is left out stays as it is; `null` clears it.
    private func updateStatusItem(_ id: Int, _ arguments: [JSValue]) throws {
        guard var item = statusItems[id] else { throw PluginError("the status item was removed") }
        let changes = try UIOptions(arguments.value(at: 0), "changes")

        if changes.isPresent("title") { item.title = try changes.text("title").map { String($0.prefix(200)) } }
        if changes.isPresent("symbol") { item.symbol = try changes.text("symbol") }
        try check(item)
        let menu = try changes.array("menu").map(parseMenu)

        if changes.isPresent("menu") {
            let oldIDs = item.menuCallbackIDs
            item.menuCallbackIDs = keep(menu)
            let installed: () -> Void = { [weak self, context] in
                context.perform { oldIDs.forEach { self?.callbacks.removeValue(forKey: $0) } }
            }
            DispatchQueue.main.async { [surfaces] in
                surfaces.statusItems[id]?.setMenu(menu?.entries, installed: installed)
            }
        }
        statusItems[id] = item
        DispatchQueue.main.async { [surfaces, item] in
            surfaces.statusItems[id]?.setAppearance(title: item.title, symbol: item.symbol)
        }
    }

    private func removeStatusItem(_ id: Int) {
        guard let item = statusItems.removeValue(forKey: id) else { return }
        for callbackID in item.menuCallbackIDs + [item.clickID].compactMap({ $0 }) {
            callbacks.removeValue(forKey: callbackID)
        }
        DispatchQueue.main.async { [surfaces] in surfaces.removeStatusItem(id) }
    }

    private func check(_ item: StatusItem) throws {
        guard item.title != nil || item.symbol != nil else {
            throw PluginError("a status item needs a title or a symbol, otherwise it would be invisible")
        }
    }

    private typealias ParsedMenu = (entries: [MenuEntry], callbacks: [Int: JSValue])

    private func parseMenu(_ values: [JSValue]) throws -> ParsedMenu {
        var functions: [Int: JSValue] = [:]
        let entries = try MenuEntry.parse(values) { function in
            let id = makeID()
            functions[id] = function
            return id
        }
        return (entries, functions)
    }

    private func keep(_ menu: ParsedMenu?) -> [Int] {
        guard let menu else { return [] }
        callbacks.merge(menu.callbacks) { _, new in new }
        return Array(menu.callbacks.keys)
    }
}

/// The pins and status items of one plugin. Emptied by `closeAll` before the
/// module goes away, so that no window is released on the plugin queue.
@MainActor
private final class UISurfaces {
    private var pins: [Int: PinWindow] = [:]
    private(set) var statusItems: [Int: PluginStatusItem] = [:]

    nonisolated init() {}

    func pin(_ id: Int, image: CGImage, scale: CGFloat, topLeft: CGPoint?, onClose: @escaping () -> Void) {
        let window = PinWindow(image: image, scale: scale, topLeft: topLeft) { [weak self] in
            self?.pins.removeValue(forKey: id)
            onClose()
        }
        pins[id] = window
        window.show()
    }

    func closePin(_ id: Int) {
        pins[id]?.close()
    }

    func addStatusItem(_ id: Int, _ item: PluginStatusItem, title: String?, symbol: String?, menu: [MenuEntry]?) {
        item.setAppearance(title: title, symbol: symbol)
        item.setMenu(menu, installed: {})
        statusItems[id] = item
    }

    func removeStatusItem(_ id: Int) {
        statusItems.removeValue(forKey: id)?.remove()
    }

    func closeAll() {
        for window in Array(pins.values) { window.close() }
        for item in statusItems.values { item.remove() }
        statusItems.removeAll()
    }
}
