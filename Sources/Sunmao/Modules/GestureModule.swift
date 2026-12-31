import AppKit
import CoreGraphics
import IOKit
import JavaScriptCore

/// `sunmao.gesture`: multi-finger taps and swipes on the trackpad.
///
///     sunmao.gesture.onTap({fingers = 3, count = 1, maxDuration = 0.7, maxMovement = 8, press = false}, callback)
///         -> unsubscribe
///     sunmao.gesture.onSwipe({fingers = 2, minDistance = 15, onUpdate}, callback)
///         -> unsubscribe
///
/// Needs no system permission, except for `press`, which does nothing without
/// Accessibility. AppKit has no global events for these,
/// so this reads raw touches through a private framework; see `TouchMonitor`.
final class GestureModule: HostModule {
    static let name = "gesture"
    static let permission: String? = "gesture"

    private let context: PluginContext
    /// Callbacks by subscription. They stay here, on the plugin queue; the
    /// shared monitor never sees a JSValue.
    private var callbacks: [Int: JSValue] = [:]
    /// `onUpdate` functions, by subscription.
    private var updates: [Int: JSValue] = [:]

    init(context: PluginContext) {
        self.context = context
    }

    func install(into namespace: JSValue) {
        namespace.setFunction("onTap") { [unowned self] arguments in
            let criteria = try GestureModule.criteria(from: arguments.value(at: 0))
            let callback = try arguments.function(at: 1, "callback")
            return try self.subscribe(.tap(criteria), callback)
        }

        namespace.setFunction("onSwipe") { [unowned self] arguments in
            let criteria = try GestureModule.swipeCriteria(from: arguments.value(at: 0))
            let callback = try arguments.function(at: 1, "callback")
            var onUpdate: JSValue?
            if let value = arguments.value(at: 0)?.objectForKeyedSubscript("onUpdate"), !value.isUndefined, !value.isNull {
                onUpdate = try [value].function(at: 0, "onUpdate")
            }
            return try self.subscribe(.swipe(criteria), callback, onUpdate: onUpdate)
        }
    }

    func teardown() {
        for id in callbacks.keys { TouchMonitor.shared.unsubscribe(id) }
        callbacks.removeAll()
        updates.removeAll()
    }

    static func criteria(from options: JSValue?) throws -> TapCriteria {
        var criteria = TapCriteria()
        if let fingers = try fingers(options, from: 1) { criteria.fingers = fingers }
        if let count = try number(options, "count", in: 1...2, "1 or 2") {
            guard count == count.rounded() else { throw PluginError("count must be 1 or 2") }
            criteria.count = Int(count)
        }
        if let seconds = try number(options, "maxDuration", in: 0.1...2, "a number of seconds from 0.1 to 2") {
            criteria.maxDuration = seconds
        }
        if let millimetres = try number(options, "maxMovement", in: 1...30, "a number of millimetres from 1 to 30") {
            criteria.maxMovement = millimetres
        }
        if let value = options?.objectForKeyedSubscript("press"), !value.isUndefined, !value.isNull {
            guard value.isBoolean else { throw PluginError("press must be true or false") }
            guard !value.toBool() || criteria.count == 1 else { throw PluginError("press needs count 1") }
            criteria.press = value.toBool()
        }
        return criteria
    }

    static func swipeCriteria(from options: JSValue?) throws -> SwipeCriteria {
        var criteria = SwipeCriteria()
        // One finger moves the pointer; that is no swipe.
        if let fingers = try fingers(options, from: 2) { criteria.fingers = fingers }
        if let millimetres = try number(options, "minDistance", in: 5...60, "a number of millimetres from 5 to 60") {
            criteria.minDistance = millimetres
        }
        return criteria
    }

    private static func fingers(_ options: JSValue?, from minimum: Int) throws -> Int? {
        let expected = "a whole number from \(minimum) to 5"
        guard let fingers = try number(options, "fingers", in: Double(minimum)...5, expected) else { return nil }
        guard fingers == fingers.rounded() else { throw PluginError("fingers must be \(expected)") }
        return Int(fingers)
    }

    /// The option's value, or nil if it was left out.
    private static func number(
        _ options: JSValue?, _ name: String, in range: ClosedRange<Double>, _ expected: String
    ) throws -> Double? {
        guard let options else { return nil }
        guard options.isObject else { throw PluginError("options must be an object, e.g. {fingers: 3}") }
        guard let value = options.objectForKeyedSubscript(name), !value.isUndefined, !value.isNull else {
            return nil
        }
        guard value.isNumber, range.contains(value.toDouble()) else {
            throw PluginError("\(name) must be \(expected)")
        }
        return value.toDouble()
    }

    private func subscribe(_ gesture: TouchMonitor.Gesture, _ callback: JSValue, onUpdate: JSValue? = nil) throws -> Any {
        let context = context
        let id = try TouchMonitor.shared.subscribe(gesture) { [weak self] id, event, point in
            var plain: [String: Any] = ["fingers": event.fingers, "x": Double(point.x), "y": Double(point.y)]
            if event.isUpdate {
                plain["direction"] = event.direction?.rawValue ?? NSNull()
            } else {
                plain["direction"] = event.direction?.rawValue
            }
            context.perform {
                (event.isUpdate ? self?.updates[id] : self?.callbacks[id])?.call(withArguments: [plain])
            }
        }
        callbacks[id] = callback
        updates[id] = onUpdate

        let unsubscribe: @convention(block) () -> Void = { [weak self] in
            guard let self, self.callbacks.removeValue(forKey: id) != nil else { return }
            self.updates.removeValue(forKey: id)
            TouchMonitor.shared.unsubscribe(id)
        }
        return unsafeBitCast(unsubscribe, to: AnyObject.self)
    }
}

// MARK: - Recognizer

/// The fingers on one trackpad at one moment.
struct TouchFrame {
    struct Contact {
        /// Stays the same from landing to lifting.
        var id: Int32
        /// Position in millimetres.
        var x: Double
        var y: Double
    }

    /// Seconds, on any clock that does not jump.
    var timestamp: Double
    var contacts: [Contact]
}

/// What happened from the first finger landing on an empty trackpad to the
/// last one lifting. Only facts: whether it was a tap is up to `TapCriteria`.
struct TouchSequence: Equatable {
    /// How many different fingers touched the trackpad.
    var fingers = 0
    /// Seconds from the first finger landing to the last one lifting.
    var duration = 0.0
    /// The farthest any finger got from where it landed, in millimetres.
    var movement = 0.0
    /// Seconds between the first and the last finger landing.
    var landingSpan = 0.0
    /// Whether a finger landed, or came back, after one had lifted.
    var relanded = false
    var frames = 0
}

/// What one subscriber accepts as a tap: all fingers land almost together,
/// none lands after another has lifted, none moves much, and the whole
/// sequence is short. Scrolls, pinches, swipes and resting palms all fail.
struct TapCriteria {
    // Measured on real taps: a relaxed three-finger tap lasts 200 to 550 ms
    // and a fingertip rolls by up to about 5 mm. Deliberate swipes travel
    // several centimetres, so there is room to be generous.

    /// The longest time between the first and the last finger landing.
    static let landingWindow = 0.15

    var fingers = 3
    /// 2 for a double tap.
    var count = 1
    /// Seconds from the first finger landing to the last one lifting.
    var maxDuration = 0.7
    /// Millimetres from where a finger landed.
    var maxMovement = 8.0
    /// Whether the fingers work like a click in macOS: pressing the trackpad
    /// down counts, and tapping only while "Tap to click" is on.
    var press = false

    /// "Tap to click" in System Settings, which sets it for all trackpads.
    static var tapsClick: Bool {
        let domain = "com.apple.AppleMultitouchTrackpad" as CFString
        CFPreferencesAppSynchronize(domain)
        return CFPreferencesGetAppBooleanValue("Clicking" as CFString, domain, nil)
    }

    /// Whether fingers that did not press the trackpad made a tap.
    func acceptsTap(_ sequence: TouchSequence, tapsClick: @autoclosure () -> Bool = Self.tapsClick) -> Bool {
        rejection(of: sequence) == nil && (!press || tapsClick())
    }

    /// Whether pressing now, after `sequence` so far, is meant for the
    /// subscriber. How long the fingers have rested does not matter.
    func acceptsPress(_ sequence: TouchSequence) -> Bool {
        var sequence = sequence
        sequence.duration = 0
        return press && rejection(of: sequence) == nil
    }

    /// Why the sequence is not a tap, or nil if it is one.
    func rejection(of sequence: TouchSequence) -> String? {
        if sequence.fingers != fingers { return "expected \(fingers) finger(s)" }
        if sequence.relanded { return "a finger landed after one had lifted" }
        if sequence.landingSpan > Self.landingWindow {
            return String(format: "the last finger landed %.0f ms after the first", sequence.landingSpan * 1000)
        }
        // A negative duration means the clock jumped.
        if !(0...maxDuration).contains(sequence.duration) {
            return String(format: "longer than %.0f ms", maxDuration * 1000)
        }
        if sequence.movement > maxMovement { return String(format: "moved more than %.1f mm", maxMovement) }
        return nil
    }
}

/// Counts quick taps in a row for one subscription.
struct TapCounter {
    /// The longest pause between lifting and landing again.
    static let maxPause = 0.35

    private var taps = 0
    private var lastEnd = -Double.infinity

    /// A tap that took `duration` ended at `end`. Returns whether it
    /// completes `count` taps; counting then starts over.
    mutating func tapped(endedAt end: Double, duration: Double, count: Int) -> Bool {
        let pause = end - duration - lastEnd
        taps = (0...Self.maxPause).contains(pause) ? taps + 1 : 1
        lastEnd = end
        guard taps >= count else { return false }
        self = TapCounter()
        return true
    }

}

extension TouchSequence {
    /// One line for the log: the measurements, then each different verdict
    /// of the subscribers.
    func account(for subscribers: [TapCriteria]) -> String {
        var verdicts: [String] = []
        for criteria in subscribers {
            let verdict = criteria.rejection(of: self).map { "not a tap (\($0))" } ?? "tap"
            if !verdicts.contains(verdict) { verdicts.append(verdict) }
        }
        return String(
            format: "%d finger(s), %.0f ms, moved %.1f mm, %d frames: %@",
            fingers, duration * 1000, movement, frames, verdicts.joined(separator: "; "))
    }
}

/// Turns the touch frames of one trackpad into touch sequences. No hardware
/// or clock access, so it can be tested with made up frames.
struct TapRecognizer {
    private struct Progress {
        let start: Double
        var landings: [Int32: TouchFrame.Contact] = [:]
        /// Fingers that have left, even if they came back.
        var lifted: Set<Int32> = []
        var facts = TouchSequence()
    }

    private var progress: Progress?

    /// The touch so far, or nil if there is none or a finger has lifted.
    var current: TouchSequence? {
        guard let progress, progress.lifted.isEmpty else { return nil }
        var facts = progress.facts
        facts.fingers = progress.landings.count
        return facts
    }

    /// Feed every frame in order. Returns the sequence on the frame that
    /// ends it.
    mutating func process(_ frame: TouchFrame) -> TouchSequence? {
        guard !frame.contacts.isEmpty else {
            defer { progress = nil }
            guard let progress else { return nil }
            var facts = progress.facts
            facts.fingers = progress.landings.count
            facts.duration = frame.timestamp - progress.start
            return facts
        }

        var current = progress ?? Progress(start: frame.timestamp)
        defer { progress = current }
        current.facts.frames += 1

        let down = Set(frame.contacts.map(\.id))
        current.lifted.formUnion(Set(current.landings.keys).subtracting(down))

        for contact in frame.contacts {
            if current.lifted.contains(contact.id) {
                // It may be anywhere now, which says nothing about movement.
                current.facts.relanded = true
            } else if let landing = current.landings[contact.id] {
                let moved = hypot(contact.x - landing.x, contact.y - landing.y)
                current.facts.movement = max(current.facts.movement, moved)
            } else {
                if !current.lifted.isEmpty { current.facts.relanded = true }
                current.landings[contact.id] = contact
                current.facts.landingSpan = frame.timestamp - current.start
            }
        }
        return nil
    }
}

// MARK: - Monitor

/// Reads all trackpads while at least one plugin is subscribed.
///
/// Devices are managed on a queue of their own, because stopping one waits
/// for its thread and must not be able to hang the app. Frames arrive on that
/// thread, about a hundred times a second while the trackpad is touched, so
/// the callback does little more than feed a recognizer.
private final class TouchMonitor {
    static let shared = TouchMonitor()

    enum Gesture {
        case tap(TapCriteria)
        case swipe(SwipeCriteria)
    }

    struct Event {
        let fingers: Int
        /// Nil for a tap, and for an update when lifting would do nothing.
        var direction: SwipeCriteria.Direction?
        /// Not the swipe itself, but what it would be if the fingers lifted.
        var isUpdate = false
    }

    typealias Handler = (_ subscription: Int, Event, CGPoint) -> Void

    private struct Subscriber {
        let gesture: Gesture
        let handler: Handler

        var tap: TapCriteria? { if case .tap(let criteria) = gesture { criteria } else { nil } }
        var swipe: SwipeCriteria? { if case .swipe(let criteria) = gesture { criteria } else { nil } }
    }

    /// One trackpad, as seen by the frame callback.
    private struct Trackpad {
        var recognizer = TapRecognizer()
        var swipes = SwipeTracker()
        /// The swipe each subscription would get if the fingers lifted now.
        var pending: [Int: SwipeCriteria.Direction] = [:]
        /// By subscription.
        var taps: [Int: TapCounter] = [:]
        /// Whether a button was down at any time since the first finger landed.
        var wasPressed = false
        let width: Double
        let height: Double
    }

    private let lock = NSLock()
    // Guarded by `lock`.
    private var subscribers: [Int: Subscriber] = [:]
    private var nextID = 1
    private var trackpads: [UnsafeMutableRawPointer: Trackpad] = [:]

    private let queue = DispatchQueue(label: "sunmao.touch-monitor")
    // On `queue` only. `devices` keeps the device objects alive.
    private var devices: CFArray?
    private var deviceIDs: [UInt64] = []
    private var timer: DispatchSourceTimer?
    private var observesWake = false
    /// Kept once made: it costs nothing while nothing happens.
    private var devicePort: IONotificationPortRef?
    private var reportedStartFailure = false
    private lazy var interceptor = PressInterceptor { [unowned self] in self.handlePress(at: $0) }

    // MARK: Subscribing, from any thread

    func subscribe(_ gesture: Gesture, handler: @escaping Handler) throws -> Int {
        guard Multitouch.shared != nil else {
            throw PluginError("trackpad gestures are not available on this version of macOS")
        }
        lock.lock()
        let id = nextID
        nextID += 1
        subscribers[id] = Subscriber(gesture: gesture, handler: handler)
        lock.unlock()
        queue.async { self.update() }
        return id
    }

    func unsubscribe(_ id: Int) {
        lock.lock()
        subscribers.removeValue(forKey: id)
        lock.unlock()
        queue.async { self.update() }
    }

    // MARK: Devices, on `queue`

    private func update() {
        lock.lock()
        let wanted = !subscribers.isEmpty
        let wantsPresses = subscribers.values.contains { $0.tap?.press == true }
        lock.unlock()

        if wantsPresses { interceptor.start() } else { interceptor.stop() }

        if wanted, timer == nil {
            // Trackpads come and go with Bluetooth, which the system tells.
            // The timer is only for a device that stops without leaving.
            observeDevices()
            let timer = DispatchSource.makeTimerSource(queue: queue)
            timer.schedule(deadline: .now(), repeating: 300, leeway: .seconds(60))
            timer.setEventHandler { [unowned self] in
                self.rescan()
                self.update()  // the permission may have come
            }
            timer.resume()
            self.timer = timer
            observeWake()
        } else if !wanted, let timer {
            timer.cancel()
            self.timer = nil
            stopDevices()
        }
    }

    private func observeDevices() {
        guard devicePort == nil, let port = IONotificationPortCreate(kIOMainPortDefault) else { return }
        devicePort = port
        IONotificationPortSetDispatchQueue(port, queue)
        for event in [kIOFirstMatchNotification, kIOTerminatedNotification] {
            var iterator: io_iterator_t = 0
            let status = IOServiceAddMatchingNotification(
                port, event, IOServiceMatching("AppleMultitouchDevice"),
                { _, iterator in TouchMonitor.shared.devicesChanged(iterator) }, nil, &iterator)
            // Going through what is there already arms the notification.
            if status == KERN_SUCCESS { Self.drain(iterator) }
        }
    }

    private static func drain(_ iterator: io_iterator_t) {
        while case let service = IOIteratorNext(iterator), service != 0 { IOObjectRelease(service) }
    }

    private func devicesChanged(_ iterator: io_iterator_t) {
        Self.drain(iterator)
        // A new device needs a moment before it can be used.
        queue.asyncAfter(deadline: .now() + 1) {
            if self.timer != nil { self.rescan() }
        }
    }

    /// Devices can stay silent after sleep although they look unchanged, so
    /// start them afresh, once they have had time to return.
    private func observeWake() {
        guard !observesWake else { return }
        observesWake = true
        DispatchQueue.main.async { [self] in
            NSWorkspace.shared.notificationCenter.addObserver(
                forName: NSWorkspace.didWakeNotification, object: nil, queue: nil
            ) { [self] _ in
                queue.asyncAfter(deadline: .now() + 2) {
                    if self.timer != nil { self.rescan(force: true) }
                }
            }
        }
    }

    private func rescan(force: Bool = false) {
        guard let api = Multitouch.shared else { return }
        // Listing creates new objects each time; they stay inert unless
        // started, so an unchanged list is simply dropped.
        let found = api.createList()?.takeRetainedValue()
        let ids = Self.elements(of: found).map { api.registryID(of: $0) }.sorted()
        let allRunning = Self.elements(of: devices).allSatisfy { api.isRunning($0) }
        guard force || ids != deviceIDs || !allRunning else { return }

        stopDevices()
        devices = found
        deviceIDs = ids

        for device in Self.elements(of: found) {
            var width: Int32 = 0, height: Int32 = 0
            _ = api.getSurfaceDimensions(device, &width, &height)  // hundredths of a millimetre
            lock.lock()
            trackpads[device] = Trackpad(
                width: width > 0 ? Double(width) / 100 : 130,
                height: height > 0 ? Double(height) / 100 : 80)
            lock.unlock()

            _ = api.registerFrameCallback(device, contactFrameCallback)
            let status = api.start(device, 0)
            LogStore.shared.log(
                "host", .info, "gesture: watching a trackpad, \(width / 100) x \(height / 100) mm, start status \(status)")
            if status != 0, !reportedStartFailure {
                reportedStartFailure = true
                LogStore.shared.log("host", .error, "could not read a trackpad for gestures (error \(status))")
            }
        }
    }

    private func stopDevices() {
        guard let api = Multitouch.shared else { return }
        for device in Self.elements(of: devices) {
            api.unregisterFrameCallback(device, contactFrameCallback)
            // Waits for the device's thread, which may be in our callback:
            // must not be called with the lock held. After it returns, the
            // device can be released.
            if api.isRunning(device) { _ = api.stop(device) }
        }
        lock.lock()
        trackpads.removeAll()
        lock.unlock()
        devices = nil
        deviceIDs = []
    }

    private static func elements(of list: CFArray?) -> [UnsafeMutableRawPointer] {
        guard let list else { return [] }
        return (0..<CFArrayGetCount(list)).compactMap {
            CFArrayGetValueAtIndex(list, $0).map { UnsafeMutableRawPointer(mutating: $0) }
        }
    }

    // MARK: Frames, on the framework's threads

    fileprivate func handleFrame(
        _ device: UnsafeMutableRawPointer, _ contacts: UnsafeRawPointer?, count: Int, timestamp: Double
    ) {
        lock.lock()
        guard var trackpad = trackpads[device] else { return lock.unlock() }
        var frame = TouchFrame(timestamp: timestamp, contacts: [])
        if let contacts {
            for index in 0..<count {
                let contact = RawContact(contacts + index * RawContact.stride)
                guard contact.isTouching else { continue }
                frame.contacts.append(TouchFrame.Contact(
                    id: contact.id,
                    x: Double(contact.x) * trackpad.width,
                    y: Double(contact.y) * trackpad.height))
            }
        }
        // Not `secondsSinceLastEventType`, which is up to half a second late.
        if !frame.contacts.isEmpty, !trackpad.wasPressed {
            trackpad.wasPressed = [CGMouseButton.left, .right].contains {
                CGEventSource.buttonState(.hidSystemState, button: $0)
            }
        }
        let wasClick = trackpad.wasPressed
        var swiped: [(id: Int, subscriber: Subscriber, event: Event)] = []
        var updated = swiped
        if let outcome = trackpad.swipes.process(frame) {
            for (id, subscriber) in self.subscribers {
                guard let criteria = subscriber.swipe else { continue }
                let before = trackpad.pending[id]
                var after: SwipeCriteria.Direction?
                switch outcome {
                case .moving(let progress):
                    after = criteria.direction(of: progress, pending: before)
                    // With the trackpad pressed the fingers drag something.
                    if after != before, wasClick { after = nil }
                case .ended:
                    // What was pending, so that what was announced happens.
                    if let before {
                        swiped.append((id, subscriber, Event(fingers: criteria.fingers, direction: before)))
                    }
                case .cancelled:
                    break
                }
                trackpad.pending[id] = after
                if after != before {
                    updated.append((id, subscriber, Event(fingers: criteria.fingers, direction: after, isUpdate: true)))
                }
            }
        }
        let finished = trackpad.recognizer.process(frame)
        let subscribers = finished == nil ? [:] : self.subscribers
        var matching: [Int: Subscriber] = [:]
        if let finished {
            trackpad.wasPressed = false
            // Also drops the counters of ended subscriptions.
            var taps: [Int: TapCounter] = [:]
            for (id, subscriber) in subscribers {
                guard let criteria = subscriber.tap, !wasClick, criteria.acceptsTap(finished) else { continue }
                var counter = trackpad.taps[id] ?? TapCounter()
                if counter.tapped(endedAt: timestamp, duration: finished.duration, count: criteria.count) {
                    matching[id] = subscriber
                }
                taps[id] = counter
            }
            trackpad.taps = taps
        }
        trackpads[device] = trackpad
        lock.unlock()

        if !swiped.isEmpty { report(swiped, isDragging: wasClick) }

        // After the swipe itself, so that a preview goes when the real thing
        // has begun.
        if !updated.isEmpty {
            let point = CGEvent(source: nil)?.location ?? .zero
            for (id, subscriber, event) in updated { subscriber.handler(id, event, point) }
        }

        guard let sequence = finished else { return }

        // Every touch, to see why a tap was or was not recognized. Far too
        // many lines to write unless somebody is looking for them.
        let debug = LogStore.level(for: "host") == .debug
        let criteria = subscribers.sorted { $0.key < $1.key }.compactMap(\.value.tap)
        if debug, !criteria.isEmpty {
            LogStore.shared.log("host", .debug, "gesture: " + sequence.account(for: criteria))
        }

        if debug, wasClick { LogStore.shared.log("host", .debug, "gesture: no tap, the trackpad was pressed") }
        guard !matching.isEmpty else { return }
        let point = CGEvent(source: nil)?.location ?? .zero
        for (id, subscriber) in matching { subscriber.handler(id, Event(fingers: sequence.fingers), point) }
    }

    /// `isDragging`: with the trackpad pressed the fingers dragged something.
    private func report(_ swiped: [(id: Int, subscriber: Subscriber, event: Event)], isDragging: Bool) {
        if LogStore.level(for: "host") == .debug, let event = swiped.first?.event {
            LogStore.shared.log(
                "host", .debug, "gesture: \(event.fingers) finger(s), swipe \(event.direction?.rawValue ?? "")"
                    + (isDragging ? ", ignored, the trackpad was pressed" : ""))
        }
        guard !isDragging else { return }
        let point = CGEvent(source: nil)?.location ?? .zero
        for (id, subscriber, event) in swiped { subscriber.handler(id, event, point) }
    }

    // MARK: Presses, on the interceptor's thread

    /// A button went down. Without a subscriber that wants it, pressing the
    /// trackpad is a click, which the system handles, and not a tap.
    private func handlePress(at point: CGPoint) -> Bool {
        lock.lock()
        var matching: [Int: (Subscriber, Int)] = [:]
        for (device, trackpad) in trackpads {
            guard let touch = trackpad.recognizer.current else { continue }
            for (id, subscriber) in subscribers where subscriber.tap?.acceptsPress(touch) == true {
                matching[id] = (subscriber, touch.fingers)
                // Lifting the fingers must not count once more.
                trackpads[device]?.wasPressed = true
            }
        }
        lock.unlock()
        for (id, (subscriber, fingers)) in matching { subscriber.handler(id, Event(fingers: fingers), point) }
        return !matching.isEmpty
    }
}

private let contactFrameCallback: Multitouch.FrameCallback = { device, contacts, count, timestamp, _ in
    guard let device else { return }
    TouchMonitor.shared.handleFrame(device, contacts, count: Int(count), timestamp: timestamp)
}

// MARK: - MultitouchSupport

/// The fields we need from one element of the array passed to the frame
/// callback.
///
/// Published descriptions of this struct disagree on some fields, so this
/// layout was checked against the code of MultitouchSupport in macOS 27 on
/// Apple Silicon:
///
///     0x00  int32   frame
///     0x08  double  timestamp
///     0x10  int32   path: identifies the finger while it is tracked
///     0x14  int32   state, see `isTouching` (read by MTContact_isActive)
///     0x20  float   x, 0 to 1 from the left (read by MTContact_getCentroidPixel)
///     0x24  float   y, 0 to 1 from the bottom (same)
///     0x60          size (the stride with which MTGetPathFrame fills the array)
///
/// Everything else is deliberately left unread.
private struct RawContact {
    static let stride = 0x60

    let id: Int32
    let state: Int32
    let x: Float
    let y: Float

    init(_ pointer: UnsafeRawPointer) {
        id = pointer.load(fromByteOffset: 0x10, as: Int32.self)
        state = pointer.load(fromByteOffset: 0x14, as: Int32.self)
        x = pointer.load(fromByteOffset: 0x20, as: Float.self)
        y = pointer.load(fromByteOffset: 0x24, as: Float.self)
    }

    /// States: 0 not tracking, 1 start in range, 2 hover in range, 3 make
    /// touch, 4 touching, 5 break touch, 6 linger in range, 7 out of range.
    var isTouching: Bool { state == 3 || state == 4 }
}

/// The parts of the private MultitouchSupport framework we use, looked up at
/// run time. `shared` is nil if any of them is missing.
private struct Multitouch {
    typealias Device = UnsafeMutableRawPointer
    /// Device, contacts, number of contacts, timestamp in seconds, frame
    /// number. When the last contact goes away, one frame with none follows.
    typealias FrameCallback = @convention(c) (Device?, UnsafeRawPointer?, Int32, Double, Int32) -> Void

    let createList: @convention(c) () -> Unmanaged<CFArray>?
    let getService: @convention(c) (Device) -> io_service_t
    let getSurfaceDimensions: @convention(c) (
        Device, UnsafeMutablePointer<Int32>, UnsafeMutablePointer<Int32>
    ) -> OSStatus
    let registerFrameCallback: @convention(c) (Device, FrameCallback) -> UnsafeRawPointer?
    let unregisterFrameCallback: @convention(c) (Device, FrameCallback) -> Void
    let start: @convention(c) (Device, Int32) -> OSStatus
    let stop: @convention(c) (Device) -> OSStatus
    let isRunning: @convention(c) (Device) -> Bool

    static let shared = Multitouch()

    private init?() {
        let path = "/System/Library/PrivateFrameworks/MultitouchSupport.framework/MultitouchSupport"
        guard let library = dlopen(path, RTLD_LAZY),
              let createList = dlsym(library, "MTDeviceCreateList"),
              let getService = dlsym(library, "MTDeviceGetService"),
              let getSurfaceDimensions = dlsym(library, "MTDeviceGetSensorSurfaceDimensions"),
              let register = dlsym(library, "MTRegisterContactFrameCallback"),
              let unregister = dlsym(library, "MTUnregisterContactFrameCallback"),
              let start = dlsym(library, "MTDeviceStart"),
              let stop = dlsym(library, "MTDeviceStop"),
              let isRunning = dlsym(library, "MTDeviceIsRunning")
        else { return nil }

        func cast<T>(_ symbol: UnsafeMutableRawPointer) -> T { unsafeBitCast(symbol, to: T.self) }
        self.createList = cast(createList)
        self.getService = cast(getService)
        self.getSurfaceDimensions = cast(getSurfaceDimensions)
        registerFrameCallback = cast(register)
        unregisterFrameCallback = cast(unregister)
        self.start = cast(start)
        self.stop = cast(stop)
        self.isRunning = cast(isRunning)
    }

    /// Identifies the connection rather than the hardware, so a trackpad
    /// that disconnected and came back counts as a new one.
    func registryID(of device: Device) -> UInt64 {
        var id: UInt64 = 0
        IORegistryEntryGetRegistryEntryID(getService(device), &id)
        return id
    }
}
