import Carbon.HIToolbox
import CoreGraphics
import Foundation
import JavaScriptCore

/// `sunmao.input`: synthesizes mouse and keyboard events. Needs Accessibility.
///
///     sunmao.input.click({button, count, x, y})
///     sunmao.input.mouseDown({button, x, y}) / mouseUp({button, x, y})
///     sunmao.input.moveTo(x, y)
///     sunmao.input.scroll({dx, dy})
///     sunmao.input.position()              -> {x, y}
///     sunmao.input.key(combo) / keyDown(combo) / keyUp(combo)
///     sunmao.input.type(text)
///
/// CGEvent locations already are in the API's coordinate space, so points
/// pass through unchanged. Creating and posting events is thread-safe and
/// happens on the plugin queue.
final class InputModule: HostModule {
    static let name = "input"
    static let permission: String? = "input"

    private enum Button: String {
        case left, right, middle

        var cgButton: CGMouseButton {
            switch self {
            case .left: .left
            case .right: .right
            case .middle: .center
            }
        }

        var down: CGEventType {
            switch self {
            case .left: .leftMouseDown
            case .right: .rightMouseDown
            case .middle: .otherMouseDown
            }
        }

        var up: CGEventType {
            switch self {
            case .left: .leftMouseUp
            case .right: .rightMouseUp
            case .middle: .otherMouseUp
            }
        }

        var dragged: CGEventType {
            switch self {
            case .left: .leftMouseDragged
            case .right: .rightMouseDragged
            case .middle: .otherMouseDragged
            }
        }
    }

    private static let maxScroll = 1000.0
    private static let maxTextLength = 20_000

    private let source: CGEventSource?
    /// What the plugin is holding down, so that unloading it cannot leave a
    /// button or key stuck.
    private var heldButtons: [Button] = []
    private var heldKeys: Set<Int> = []
    /// Where our last event put the pointer. Events are delivered
    /// asynchronously, so right after posting one the system still reports
    /// the old location, and `moveTo(x, y); click()` would miss.
    private var posted: (point: CGPoint, time: DispatchTime)?

    init(context: PluginContext) {
        source = CGEventSource(stateID: .hidSystemState)
        // By default the user's own mouse freezes briefly after each
        // synthesized event.
        source?.localEventsSuppressionInterval = 0
    }

    func install(into namespace: JSValue) {
        namespace.setFunction("click") { [unowned self] arguments in
            let options = try Options(arguments, example: "{button: \"middle\"}")
            let button = try self.button(options)
            let count = try options.number("count") ?? 1
            guard (1...3).contains(count), count == count.rounded() else {
                throw PluginError("count must be 1, 2 or 3")
            }
            let point = try options.point()
            try self.requireAccessibility()
            let target = point ?? self.position
            // Apps recognize a double click by the second click carrying
            // click state 2, not by timing.
            for state in 1...Int(count) {
                try self.postMouse(button.down, button, at: target, clickState: state)
                try self.postMouse(button.up, button, at: target, clickState: state)
            }
            return nil
        }

        namespace.setFunction("mouseDown") { [unowned self] arguments in
            let options = try Options(arguments, example: "{button: \"left\"}")
            let button = try self.button(options)
            let point = try options.point()
            try self.requireAccessibility()
            try self.postMouse(button.down, button, at: point ?? self.position)
            if !self.heldButtons.contains(button) { self.heldButtons.append(button) }
            return nil
        }

        namespace.setFunction("mouseUp") { [unowned self] arguments in
            let options = try Options(arguments, example: "{button: \"left\"}")
            let button = try self.button(options)
            let point = try options.point()
            try self.requireAccessibility()
            try self.postMouse(button.up, button, at: point ?? self.position)
            self.heldButtons.removeAll { $0 == button }
            return nil
        }

        namespace.setFunction("moveTo") { [unowned self] arguments in
            let x = try arguments.number(at: 0, "x")
            let y = try arguments.number(at: 1, "y")
            guard x.isFinite, y.isFinite else { throw PluginError("x and y must be finite numbers") }
            try self.requireAccessibility()
            // With a button held, apps expect drag events instead of moves.
            let held = self.heldButtons.first
            try self.postMouse(held?.dragged ?? .mouseMoved, held ?? .left, at: CGPoint(x: x, y: y))
            return nil
        }

        namespace.setFunction("scroll") { [unowned self] arguments in
            let options = try Options(arguments, example: "{dy: 3}")
            let dx = try self.lines(options, "dx")
            let dy = try self.lines(options, "dy")
            try self.requireAccessibility()
            try self.scroll(dx: dx, dy: dy)
            return nil
        }

        namespace.setFunction("position") { [unowned self] _ in
            let point = self.position
            return ["x": Double(point.x), "y": Double(point.y)]
        }

        namespace.setFunction("key") { [unowned self] arguments in
            let combo = try KeyCombo(arguments.string(at: 0, "combo"))
            try self.requireAccessibility()
            try self.postKey(combo, down: true)
            try self.postKey(combo, down: false)
            return nil
        }

        namespace.setFunction("keyDown") { [unowned self] arguments in
            let combo = try KeyCombo(arguments.string(at: 0, "combo"))
            try self.requireAccessibility()
            try self.postKey(combo, down: true)
            self.heldKeys.insert(combo.keyCode)
            return nil
        }

        namespace.setFunction("keyUp") { [unowned self] arguments in
            let combo = try KeyCombo(arguments.string(at: 0, "combo"))
            try self.requireAccessibility()
            try self.postKey(combo, down: false)
            self.heldKeys.remove(combo.keyCode)
            return nil
        }

        namespace.setFunction("type") { [unowned self] arguments in
            let text = try arguments.string(at: 0, "text")
            guard text.utf16.count <= Self.maxTextLength else {
                throw PluginError("text must be at most \(Self.maxTextLength) characters; paste longer text instead")
            }
            try self.requireAccessibility()
            try self.type(text)
            return nil
        }
    }

    func teardown() {
        for button in heldButtons { try? postMouse(button.up, button, at: position) }
        for code in heldKeys {
            let event = CGEvent(keyboardEventSource: source, virtualKey: CGKeyCode(code), keyDown: false)
            event?.flags = []
            event?.post(tap: .cghidEventTap)
        }
        heldButtons.removeAll()
        heldKeys.removeAll()
    }

    // MARK: Arguments

    private func requireAccessibility() throws {
        // Without it macOS drops posted events silently.
        guard Permission.accessibility.isGranted else {
            throw PluginError(L("Accessibility permission is not granted to Sunmao"))
        }
    }

    private func button(_ options: Options) throws -> Button {
        guard let value = options["button"] else { return .left }
        guard value.isString, let button = Button(rawValue: value.toString()) else {
            throw PluginError("button must be \"left\", \"right\" or \"middle\"")
        }
        return button
    }

    private func lines(_ options: Options, _ name: String) throws -> Int {
        let value = try options.number(name) ?? 0
        guard abs(value) <= Self.maxScroll else {
            throw PluginError("\(name) must be between -\(Int(Self.maxScroll)) and \(Int(Self.maxScroll)) lines")
        }
        return Int(value.rounded(.awayFromZero))
    }

    // MARK: Events

    private var position: CGPoint {
        if let posted, DispatchTime.now() < posted.time + .milliseconds(50) { return posted.point }
        return CGEvent(source: nil)?.location ?? .zero
    }

    private func postMouse(_ type: CGEventType, _ button: Button, at point: CGPoint, clickState: Int = 1) throws {
        guard let event = CGEvent(
            mouseEventSource: source, mouseType: type, mouseCursorPosition: point, mouseButton: button.cgButton)
        else { throw PluginError("could not create a mouse event") }
        if type != .mouseMoved {
            event.setIntegerValueField(.mouseEventClickState, value: Int64(clickState))
            event.setIntegerValueField(.mouseEventButtonNumber, value: Int64(button.cgButton.rawValue))
        }
        event.post(tap: .cghidEventTap)
        posted = (point, .now())
    }

    /// Positive values scroll towards the bottom and the right, like the
    /// coordinate space; the wheel fields of CGEvent have the opposite sign.
    private func scroll(dx: Int, dy: Int) throws {
        var dx = dx, dy = dy
        // CGEvent documents wheel values as small, about 10 at most.
        while dx != 0 || dy != 0 {
            let stepX = min(max(dx, -10), 10), stepY = min(max(dy, -10), 10)
            guard let event = CGEvent(
                scrollWheelEvent2Source: source, units: .line, wheelCount: 2,
                wheel1: Int32(-stepY), wheel2: Int32(-stepX), wheel3: 0)
            else { throw PluginError("could not create a scroll event") }
            event.post(tap: .cghidEventTap)
            dx -= stepX
            dy -= stepY
        }
    }

    private func postKey(_ combo: KeyCombo, down: Bool) throws {
        guard let event = CGEvent(
            keyboardEventSource: source, virtualKey: CGKeyCode(combo.keyCode), keyDown: down)
        else { throw PluginError("could not create a key event") }
        // Replaces the modifiers the user is holding, typically those of the
        // hot key that got us here.
        event.flags = combo.eventFlags
        event.post(tap: .cghidEventTap)
    }

    private func type(_ text: String) throws {
        for chunk in TextChunk.split(text) {
            switch chunk {
            case .key(let code):
                for down in [true, false] {
                    let event = CGEvent(keyboardEventSource: source, virtualKey: CGKeyCode(code), keyDown: down)
                    event?.flags = []
                    event?.post(tap: .cghidEventTap)
                }
            case .text(let units):
                for down in [true, false] {
                    guard let event = CGEvent(keyboardEventSource: source, virtualKey: 0, keyDown: down) else {
                        throw PluginError("could not create a key event")
                    }
                    event.flags = []
                    event.keyboardSetUnicodeString(stringLength: units.count, unicodeString: units)
                    event.post(tap: .cghidEventTap)
                }
            }
            // Some apps lose events that arrive in one burst.
            usleep(1000)
        }
    }
}

/// `type(text)` cut into what single key events can carry.
enum TextChunk: Equatable {
    /// UTF-16 units delivered by one event.
    case text([UInt16])
    /// Line breaks and tabs are real key presses: apps act on the key, and
    /// many ignore the bare character.
    case key(Int)

    /// Apps read at most 20 UTF-16 units from one key event.
    static let capacity = 20

    static func split(_ text: String) -> [TextChunk] {
        var chunks: [TextChunk] = []
        var pending: [UInt16] = []

        func flush() {
            if !pending.isEmpty { chunks.append(.text(pending)) }
            pending = []
        }
        func append(_ units: [UInt16]) {
            if pending.count + units.count > capacity { flush() }
            pending += units
        }

        for character in text {
            switch character {
            case "\n", "\r", "\r\n":
                flush()
                chunks.append(.key(kVK_Return))
            case "\t":
                flush()
                chunks.append(.key(kVK_Tab))
            default:
                // Keep characters whole; only one longer than an event can
                // carry is cut, and then never inside a surrogate pair.
                let units = Array(character.utf16)
                if units.count <= capacity {
                    append(units)
                } else {
                    for scalar in character.unicodeScalars { append(Array(String(scalar).utf16)) }
                }
            }
        }
        flush()
        return chunks
    }
}

/// The trailing options object of a call.
private struct Options {
    private let object: JSValue?

    init(_ arguments: [JSValue], example: String) throws {
        object = arguments.value(at: 0)
        if let object, !object.isObject {
            throw PluginError("options must be an object, e.g. \(example)")
        }
    }

    subscript(name: String) -> JSValue? {
        guard let value = object?.objectForKeyedSubscript(name), !value.isUndefined, !value.isNull else { return nil }
        return value
    }

    func number(_ name: String) throws -> Double? {
        guard let value = self[name] else { return nil }
        guard value.isNumber, value.toDouble().isFinite else {
            throw PluginError("\(name) must be a finite number")
        }
        return value.toDouble()
    }

    /// `x` and `y`, or nil when neither is given.
    func point() throws -> CGPoint? {
        switch (try number("x"), try number("y")) {
        case (nil, nil): return nil
        case (let x?, let y?): return CGPoint(x: x, y: y)
        default: throw PluginError("x and y must be given together")
        }
    }
}
