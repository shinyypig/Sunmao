import AppKit
import ApplicationServices
import JavaScriptCore

/// `sunmao.window`: find, move and focus the windows of other apps.
///
///     sunmao.window.focused()                 -> window | null
///     sunmao.window.list()                    -> [window], front to back
///     sunmao.window.at(x, y)                  -> window with titleBar | null
///     sunmao.window.setFrame(windowOrId, frame)
///     sunmao.window.animate(windowOrId, frame, {duration = 0.2}) -> Promise
///     sunmao.window.preview(frame | null, {from, symbol})
///     sunmao.window.minimize(windowOrId)
///     sunmao.window.focus(windowOrId)
///     sunmao.window.screens()                 -> [{index, main, frame, visibleFrame}]
///
/// Window ids are CGWindowIDs. The Accessibility calls run on the plugin
/// queue; each waits for the target app to answer, up to a timeout.
///
/// Sunmao's own windows are left out: a plugin has no business moving the
/// host's, and Accessibility calls into one's own process would run AppKit
/// code on the plugin queue.
final class WindowModule: HostModule {
    static let name = "window"
    static let permission: String? = "window"

    private let context: PluginContext

    init(context: PluginContext) {
        self.context = context
    }

    func install(into namespace: JSValue) {
        namespace.setFunction("focused") { _ in
            try WindowModule.requireAccessibility()
            return try WindowModule.focusedWindow() ?? NSNull()
        }

        namespace.setFunction("list") { _ in
            try WindowModule.requireAccessibility()
            return WindowModule.windowsOnScreen()
        }

        namespace.setFunction("at") { arguments in
            let point = CGPoint(x: try arguments.number(at: 0, "x"), y: try arguments.number(at: 1, "y"))
            try WindowModule.requireAccessibility()
            return try WindowModule.window(at: point) ?? NSNull()
        }

        namespace.setFunction("preview") { [unowned self] arguments in
            let owner = self.context.id
            guard let value = arguments.value(at: 0) else {
                DispatchQueue.main.async { FramePreview.shared.hide(owner: owner) }
                return nil
            }
            let frame = try WindowModule.frame(value)
            var start: CGRect?
            var symbol: String?
            if let options = arguments.value(at: 1) {
                guard options.isObject else { throw PluginError("options must be an object, like {from: window.frame}") }
                if let from = options.objectForKeyedSubscript("from"), !from.isUndefined, !from.isNull {
                    start = try WindowModule.frame(from, "from")
                }
                if let name = options.objectForKeyedSubscript("symbol"), !name.isUndefined, !name.isNull {
                    guard name.isString else { throw PluginError("symbol must be the name of an SF Symbol") }
                    symbol = name.toString()
                }
            }
            DispatchQueue.main.async {
                FramePreview.shared.show(frame, from: start, symbol: symbol, owner: owner)
            }
            return nil
        }

        namespace.setFunction("minimize") { arguments in
            let id = try WindowModule.windowID(arguments)
            try WindowModule.requireAccessibility()
            try AXWindow.find(id).minimize()
            return nil
        }

        namespace.setFunction("setFrame") { arguments in
            let id = try WindowModule.windowID(arguments)
            let frame = try WindowModule.frame(arguments.value(at: 1))
            try WindowModule.requireAccessibility()
            let window = try AXWindow.find(id)
            WindowAnimations.shared.end(WindowAnimations.shared.begin(id), id)
            try WindowAnimations.shared.exclusively(id) { try window.setFrame(frame) }
            return nil
        }

        namespace.setFunction("animate") { [unowned self] arguments in
            let id = try WindowModule.windowID(arguments)
            let frame = try WindowModule.frame(arguments.value(at: 1))
            var duration = 0.2
            if let options = arguments.value(at: 2) {
                guard options.isObject else { throw PluginError("options must be an object, like {duration: 0.2}") }
                if let value = options.objectForKeyedSubscript("duration"), !value.isUndefined, !value.isNull {
                    guard value.isNumber, (0...2).contains(value.toDouble()) else {
                        throw PluginError("duration must be a number of seconds from 0 to 2")
                    }
                    duration = value.toDouble()
                }
            }
            try WindowModule.requireAccessibility()
            let window = try AXWindow.find(id)
            if try onMainQueue({ NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }) { duration = 0 }
            let token = WindowAnimations.shared.begin(id)
            return self.context.makePromise(in: JSContext.current()) { settle in
                // Not on the plugin queue: the plugin stays responsive.
                DispatchQueue.global(qos: .userInteractive).async {
                    defer { WindowAnimations.shared.end(token, id) }
                    settle(Swift.Result {
                        try WindowAnimations.shared.exclusively(id) {
                            try window.animate(to: frame, duration: duration) {
                                WindowAnimations.shared.isCurrent(token, id)
                            }
                        }
                        return nil
                    })
                }
            }
        }

        namespace.setFunction("focus") { arguments in
            let id = try WindowModule.windowID(arguments)
            try WindowModule.requireAccessibility()
            try AXWindow.find(id).focus()
            return nil
        }

        namespace.setFunction("screens") { _ in
            try WindowModule.requireAccessibility()
            let unordered = try onMainQueue {
                NSScreen.screens.map { screen in
                    let key = NSDeviceDescriptionKey("NSScreenNumber")
                    let id = (screen.deviceDescription[key] as? NSNumber)?.uint32Value ?? 0
                    return (screen.frame, screen.visibleFrame, id)
                }
            }
            // The first screen is the one with the menu bar, whose bottom
            // left corner is AppKit's origin.
            guard let mainHeight = unordered.first?.0.height else { return [Any]() }
            // Same order as `sunmao.screenshot.fullScreen({display})`, so an
            // index means the same display in both namespaces.
            let order = ScreenshotModule.displayIDs()
            let screens = unordered.enumerated().sorted { a, b in
                let ia = order.firstIndex(of: a.element.2) ?? Int.max
                let ib = order.firstIndex(of: b.element.2) ?? Int.max
                return ia == ib ? a.offset < b.offset : ia < ib
            }.map(\.element)
            return screens.enumerated().map { index, screen in
                [
                    "index": index,
                    "main": index == 0,
                    "frame": ScreenGeometry.flip(screen.0, mainHeight: mainHeight).plainValue,
                    "visibleFrame": ScreenGeometry.flip(screen.1, mainHeight: mainHeight).plainValue,
                ] as [String: Any]
            }
        }
    }

    func teardown() {
        let owner = context.id
        DispatchQueue.main.async { FramePreview.shared.hide(owner: owner) }
    }

    private static func requireAccessibility() throws {
        guard Permission.accessibility.isGranted else {
            throw PluginError(L("Accessibility permission is not granted to Sunmao"))
        }
    }

    // MARK: Arguments

    private static func windowID(_ arguments: [JSValue]) throws -> CGWindowID {
        var value = arguments.value(at: 0)
        if let object = value, object.isObject { value = object.objectForKeyedSubscript("id") }
        guard let value, value.isNumber, let id = CGWindowID(exactly: value.toDouble()) else {
            throw PluginError("window must be a window from focused() or list(), or its id")
        }
        return id
    }

    private static func frame(_ value: JSValue?, _ name: String = "frame") throws -> CGRect {
        let numbers = ["x", "y", "width", "height"].compactMap { key -> Double? in
            guard let number = value?.objectForKeyedSubscript(key), number.isNumber, number.toDouble().isFinite else {
                return nil
            }
            return number.toDouble()
        }
        guard numbers.count == 4 else {
            throw PluginError("\(name) must be {x, y, width, height}, all numbers")
        }
        guard numbers[2] > 0, numbers[3] > 0 else {
            throw PluginError("\(name) width and height must be greater than 0")
        }
        return CGRect(x: numbers[0], y: numbers[1], width: numbers[2], height: numbers[3])
    }

    // MARK: Queries

    private static func focusedWindow() throws -> [String: Any]? {
        guard let pid = try onMainQueue({ NSWorkspace.shared.frontmostApplication?.processIdentifier }),
              pid != getpid()
        else { return nil }
        let app = AXUIElement.application(pid)
        guard let element = try app.element(kAXFocusedWindowAttribute) ?? app.element(kAXMainWindowAttribute),
              let frame = try element.frame()
        else { return nil }
        let title = try element.string(kAXTitleAttribute) ?? ""
        let id = element.windowID ?? WindowInfo.onScreen().filter { $0.pid == pid }
            .bestMatch(title: title, frame: frame)?.id
        // Without an id the window can still be described, just not addressed.
        return describe(id: id ?? 0, pid: pid, title: title, frame: frame)
    }

    /// The frontmost window under a point, and whether the point is on its
    /// title bar.
    private static func window(at point: CGPoint) throws -> [String: Any]? {
        guard let info = WindowInfo.onScreen(includingOwn: true).first(where: { $0.frame.contains(point) }),
              info.pid != getpid() else { return nil }
        let window = try AXWindow.find(info.id)
        var result = describe(
            id: info.id, pid: info.pid, title: try window.element.string(kAXTitleAttribute) ?? "", frame: info.frame)
        let height = try window.titleBarHeight()
        result["titleBar"] = point.y < info.frame.minY + height
        return result
    }

    private static func windowsOnScreen() -> [[String: Any]] {
        let windows = WindowInfo.onScreen()
        // The window server gives out titles only with Screen Recording
        // permission; ask the apps themselves for the rest.
        var titles: [CGWindowID: String] = [:]
        for pid in Set(windows.filter { $0.title == nil }.map(\.pid)) {
            let elements = (try? AXUIElement.application(pid, timeout: 0.25).elements(kAXWindowsAttribute)) ?? []
            for element in elements {
                AXUIElementSetMessagingTimeout(element, 0.25)
                // An app that has stopped answering costs one timeout.
                guard let title = try? element.string(kAXTitleAttribute) ?? "" else { break }
                if let id = element.windowID {
                    titles[id] = title
                } else if let frame = try? element.frame(),
                          let match = windows.filter({ $0.pid == pid && titles[$0.id] == nil })
                              .bestMatch(title: title, frame: frame) {
                    titles[match.id] = title
                }
            }
        }
        return windows.map {
            describe(id: $0.id, pid: $0.pid, title: $0.title ?? titles[$0.id] ?? "", frame: $0.frame)
        }
    }

    private static func describe(id: CGWindowID, pid: pid_t, title: String, frame: CGRect) -> [String: Any] {
        // NSRunningApplication, unlike most of AppKit, is thread-safe.
        let app = NSRunningApplication(processIdentifier: pid)
        return [
            "id": Int(id),
            "app": app?.localizedName ?? "",
            "bundleId": app?.bundleIdentifier ?? NSNull(),
            "pid": Int(pid),
            "title": title,
            "frame": frame.plainValue,
        ]
    }
}

/// Conversion between AppKit's coordinates (origin at the bottom left of the
/// main screen, y up) and those of the host API and CoreGraphics (origin at
/// its top left, y down).
enum ScreenGeometry {
    static func flip(_ rect: CGRect, mainHeight: CGFloat) -> CGRect {
        CGRect(x: rect.minX, y: mainHeight - rect.maxY, width: rect.width, height: rect.height)
    }
}

enum TitleBar {
    static let standardHeight: CGFloat = 28

    static func height(window: CGRect, closeButton: CGRect) -> CGFloat {
        let height = 2 * (closeButton.midY - window.minY)
        // Some apps draw their own buttons in odd places.
        return (16...90).contains(height) ? max(height, 22) : standardHeight
    }
}

private extension CGRect {
    var plainValue: [String: Any] {
        ["x": Double(minX), "y": Double(minY), "width": Double(width), "height": Double(height)]
    }

    func isClose(to other: CGRect) -> Bool {
        abs(minX - other.minX) < 2 && abs(minY - other.minY) < 2
            && abs(width - other.width) < 2 && abs(height - other.height) < 2
    }
}

/// Runs `body` on the main queue and waits for the result, but not forever:
/// the plugin queue holds the JavaScript lock here, and an unbounded wait
/// would deadlock if the main thread happened to need that lock.
func onMainQueue<T>(_ body: @escaping @MainActor () -> T) throws -> T {
    let box = ResultBox<T>()
    let done = DispatchSemaphore(value: 0)
    DispatchQueue.main.async {
        box.value = body()
        done.signal()
    }
    guard done.wait(timeout: .now() + 2) == .success, let value = box.value else {
        throw PluginError("Sunmao is busy, try again")
    }
    return value
}

/// Written before the semaphore is signalled and read after, never both.
private final class ResultBox<T>: @unchecked Sendable {
    var value: T?
}

/// A normal window as the window server sees it.
private struct WindowInfo {
    let id: CGWindowID
    let pid: pid_t
    /// Nil without Screen Recording permission.
    let title: String?
    let frame: CGRect

    init?(_ info: [String: Any]) {
        guard let id = info[kCGWindowNumber as String] as? NSNumber,
              let pid = info[kCGWindowOwnerPID as String] as? NSNumber,
              let bounds = info[kCGWindowBounds as String] as? NSDictionary,
              let frame = CGRect(dictionaryRepresentation: bounds)
        else { return nil }
        self.id = id.uint32Value
        self.pid = pid.int32Value
        self.frame = frame
        title = info[kCGWindowName as String] as? String
    }

    /// Front to back. Layer 0 leaves out the Dock, menus, overlays and the
    /// like.
    static func onScreen(includingOwn: Bool = false) -> [WindowInfo] {
        copy([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID).filter {
            ($0[kCGWindowLayer as String] as? NSNumber)?.intValue == 0
                && ($0[kCGWindowAlpha as String] as? NSNumber)?.doubleValue ?? 1 > 0
        }.compactMap(WindowInfo.init).filter { includingOwn || $0.pid != getpid() }
    }

    static func window(_ id: CGWindowID) -> WindowInfo? {
        copy(.optionIncludingWindow, id).compactMap(WindowInfo.init).first { $0.id == id }
    }

    private static func copy(_ options: CGWindowListOption, _ id: CGWindowID) -> [[String: Any]] {
        CGWindowListCopyWindowInfo(options, id) as? [[String: Any]] ?? []
    }
}

private extension Array where Element == WindowInfo {
    /// The window an Accessibility element most likely stands for, when its
    /// id cannot be asked for: same frame, and same title where known.
    func bestMatch(title: String, frame: CGRect) -> WindowInfo? {
        let candidates = filter { $0.frame.isClose(to: frame) }
        return candidates.first { $0.title == title } ?? candidates.first { $0.title == nil }
    }
}

/// A window that can be acted on.
private struct AXWindow {
    let app: AXUIElement
    let pid: pid_t
    let element: AXUIElement

    static func find(_ id: CGWindowID) throws -> AXWindow {
        guard let info = WindowInfo.window(id), info.pid != getpid() else {
            throw PluginError("there is no window with id \(id); it may have been closed")
        }
        let app = AXUIElement.application(info.pid)
        // The focused window first: it is the usual target, and some apps
        // leave dialogs out of their window list.
        let focused = try app.element(kAXFocusedWindowAttribute)
        let candidates = try [focused].compactMap { $0 } + app.elements(kAXWindowsAttribute)
        let element = try candidates.first { candidate in
            if let candidateID = candidate.windowID { return candidateID == id }
            guard let frame = try candidate.frame() else { return false }
            return try [info].bestMatch(title: candidate.string(kAXTitleAttribute) ?? "", frame: frame) != nil
        }
        guard let element else {
            throw PluginError("window \(id) cannot be controlled; it may be on another Space")
        }
        return AXWindow(app: app, pid: info.pid, element: element)
    }

    func setFrame(_ frame: CGRect) throws {
        try prepared { try place(frame) }
    }

    /// Moves in steps for as long as `isCurrent`. Steps follow the clock: an
    /// app that is slow to resize gets fewer of them, not a longer animation.
    func animate(to end: CGRect, duration: Double, while isCurrent: () -> Bool) throws {
        try prepared {
            if duration > 0, let start = try element.frame(), start != end {
                let began = ProcessInfo.processInfo.systemUptime
                var last = start
                while isCurrent() {
                    let now = ProcessInfo.processInfo.systemUptime
                    let progress = (now - began) / duration
                    guard progress < 1 else { break }
                    let step = WindowMotion.frame(from: start, to: end, progress: progress)
                    // What an app refuses shows at the end, in `place`.
                    if step.origin != last.origin { try? set(position: step.origin) }
                    if step.size != last.size { try? set(size: step.size) }
                    last = step
                    let rest = 1.0 / 120 - (ProcessInfo.processInfo.systemUptime - now)
                    if rest > 0 { Thread.sleep(forTimeInterval: rest) }
                }
            }
            // Whoever took over has moved the window by now.
            if isCurrent() { try place(end) }
        }
    }

    private func prepared(_ move: () throws -> Void) throws {
        if try element.bool("AXFullScreen") == true {
            throw PluginError("the window is in full screen and cannot be moved")
        }

        // Apps with this flag on (set by assistive tools) animate the change
        // and end up in the wrong place.
        let enhanced = "AXEnhancedUserInterface"
        let wasEnhanced = try app.bool(enhanced) == true
        if wasEnhanced { AXUIElementSetAttributeValue(app, enhanced as CFString, kCFBooleanFalse) }
        defer {
            if wasEnhanced { AXUIElementSetAttributeValue(app, enhanced as CFString, kCFBooleanTrue) }
        }

        try move()
    }

    private func place(_ frame: CGRect) throws {
        // macOS limits the size to the screen the window is on, so move it
        // first; the resize may then push it around, so move it again.
        try set(position: frame.origin)
        try set(size: frame.size)
        try set(position: frame.origin)
    }

    /// There is no attribute for this. The close button sits in the middle of
    /// the title bar, also where that is merged with a toolbar or tabs.
    func titleBarHeight() throws -> CGFloat {
        // In full screen the title bar is hidden.
        if try element.bool("AXFullScreen") == true { return 0 }
        guard let window = try element.frame(),
              let button = try element.element(kAXCloseButtonAttribute)?.frame(), button.height > 0
        else { return TitleBar.standardHeight }
        return TitleBar.height(window: window, closeButton: button)
    }

    func minimize() throws {
        let error = AXUIElementSetAttributeValue(element, kAXMinimizedAttribute as CFString, kCFBooleanTrue)
        try AXUIElement.check(error)
        guard error == .success else { throw PluginError("the window cannot be minimized") }
    }

    func focus() throws {
        if try element.bool(kAXMinimizedAttribute) == true {
            AXUIElementSetAttributeValue(element, kAXMinimizedAttribute as CFString, kCFBooleanFalse)
        }
        AXUIElementSetAttributeValue(element, kAXMainAttribute as CFString, kCFBooleanTrue)
        let raised = AXUIElementPerformAction(element, kAXRaiseAction as CFString)
        // NSRunningApplication.activate is only a request, which macOS may
        // ignore when it comes from an app in the background.
        if AXUIElementSetAttributeValue(app, kAXFrontmostAttribute as CFString, kCFBooleanTrue) != .success,
           NSRunningApplication(processIdentifier: pid)?.activate() != true {
            throw PluginError("the window's app could not be brought to the front")
        }
        guard raised == .success else {
            throw PluginError("the window could not be raised")
        }
    }

    private func set(position: CGPoint) throws {
        var position = position
        try set(kAXPositionAttribute, AXValueCreate(.cgPoint, &position), "moved")
    }

    private func set(size: CGSize) throws {
        var size = size
        try set(kAXSizeAttribute, AXValueCreate(.cgSize, &size), "resized")
    }

    private func set(_ attribute: String, _ value: AXValue?, _ verb: String) throws {
        guard let value else { return }
        let error = AXUIElementSetAttributeValue(element, attribute as CFString, value)
        try AXUIElement.check(error)
        guard error == .success else { throw PluginError("the window cannot be \(verb)") }
    }
}

private extension AXUIElement {
    /// Calls block until the app answers. The system's default is 6 seconds,
    /// too close to the limit on how long a plugin may run.
    static func application(_ pid: pid_t, timeout: Float = 1) -> AXUIElement {
        let element = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(element, timeout)
        return element
    }

    /// Throws for the errors that mean asking on is pointless. Others mean
    /// that this element does not have the attribute.
    static func check(_ error: AXError) throws {
        switch error {
        case .cannotComplete: throw PluginError("the window's app is not responding")
        case .invalidUIElement: throw PluginError("the window was closed")
        default: break
        }
    }

    private func copy(_ attribute: String) throws -> CFTypeRef? {
        var value: CFTypeRef?
        let error = AXUIElementCopyAttributeValue(self, attribute as CFString, &value)
        try AXUIElement.check(error)
        return error == .success ? value : nil
    }

    func string(_ attribute: String) throws -> String? {
        try copy(attribute) as? String
    }

    func bool(_ attribute: String) throws -> Bool? {
        try copy(attribute) as? Bool
    }

    func element(_ attribute: String) throws -> AXUIElement? {
        guard let value = try copy(attribute), CFGetTypeID(value) == AXUIElementGetTypeID() else { return nil }
        let element = value as! AXUIElement
        AXUIElementSetMessagingTimeout(element, 1)
        return element
    }

    func elements(_ attribute: String) throws -> [AXUIElement] {
        let elements = try copy(attribute) as? [AXUIElement] ?? []
        for element in elements { AXUIElementSetMessagingTimeout(element, 1) }
        return elements
    }

    /// Already in the API's coordinate space.
    func frame() throws -> CGRect? {
        var origin = CGPoint.zero
        var size = CGSize.zero
        guard let position = try copy(kAXPositionAttribute), CFGetTypeID(position) == AXValueGetTypeID(),
              let extent = try copy(kAXSizeAttribute), CFGetTypeID(extent) == AXValueGetTypeID(),
              AXValueGetValue(position as! AXValue, .cgPoint, &origin),
              AXValueGetValue(extent as! AXValue, .cgSize, &size)
        else { return nil }
        return CGRect(origin: origin, size: size)
    }

    /// There is no public way from an Accessibility element to its window
    /// id. Nil if the private one is gone; callers then compare frames.
    var windowID: CGWindowID? {
        var id: CGWindowID = 0
        guard let getWindow = AXUIElement.getWindow, getWindow(self, &id) == .success, id != 0 else { return nil }
        return id
    }

    private typealias GetWindow = @convention(c) (AXUIElement, UnsafeMutablePointer<CGWindowID>) -> AXError

    private static let getWindow: GetWindow? = {
        let defaultHandle = UnsafeMutableRawPointer(bitPattern: -2)  // RTLD_DEFAULT
        guard let symbol = dlsym(defaultHandle, "_AXUIElementGetWindow") else { return nil }
        return unsafeBitCast(symbol, to: GetWindow.self)
    }()
}
