import AppKit
import CoreGraphics
import IOKit
import JavaScriptCore

/// `sunmao.gesture`: multi-finger taps on the trackpad.
///
///     sunmao.gesture.onTap({fingers = 3}, callback) -> unsubscribe
///
/// Needs no system permission. AppKit has no global multi-finger tap event,
/// so this reads raw touches through a private framework; see `TouchMonitor`.
final class GestureModule: HostModule {
    static let name = "gesture"
    static let permission: String? = "gesture"

    private let context: PluginContext
    /// Callbacks by subscription. They stay here, on the plugin queue; the
    /// shared monitor never sees a JSValue.
    private var callbacks: [Int: JSValue] = [:]

    init(context: PluginContext) {
        self.context = context
    }

    func install(into namespace: JSValue) {
        namespace.setFunction("onTap") { [unowned self] arguments in
            var fingers = 3
            if let options = arguments.value(at: 0) {
                guard options.isObject else {
                    throw PluginError("options must be an object, e.g. {fingers: 3}")
                }
                if let value = options.objectForKeyedSubscript("fingers"), !value.isUndefined, !value.isNull {
                    let number = value.isNumber ? value.toDouble() : 0
                    guard (1...5).contains(number), number == number.rounded() else {
                        throw PluginError("fingers must be a whole number from 1 to 5")
                    }
                    fingers = Int(number)
                }
            }
            let callback = try arguments.function(at: 1, "callback")
            return try self.subscribe(fingers: fingers, callback)
        }
    }

    func teardown() {
        for id in callbacks.keys { TouchMonitor.shared.unsubscribe(id) }
        callbacks.removeAll()
    }

    private func subscribe(fingers: Int, _ callback: JSValue) throws -> Any {
        let context = context
        let id = try TouchMonitor.shared.subscribe(fingers: fingers) { [weak self] id, point in
            context.perform {
                self?.callbacks[id]?.call(withArguments: [
                    ["fingers": fingers, "x": Double(point.x), "y": Double(point.y)] as [String: Any]
                ])
            }
        }
        callbacks[id] = callback

        let unsubscribe: @convention(block) () -> Void = { [weak self] in
            guard let self, self.callbacks.removeValue(forKey: id) != nil else { return }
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

/// Finds multi-finger taps in the touch frames of one trackpad.
///
/// A touch sequence runs from the first finger landing on an empty trackpad
/// to the last one lifting. It is a tap when all fingers land almost
/// together, none lands after another has lifted, none moves much, and the
/// whole sequence is short. Anything else, such as a scroll, a pinch, a
/// swipe or a resting palm, disqualifies the sequence until the trackpad is
/// empty again. No hardware or clock access, so it can be tested with made
/// up frames.
struct TapRecognizer {
    struct Tap: Equatable {
        var fingers: Int
        /// Seconds from the first finger landing to the last one lifting.
        var duration: Double
    }

    // Measured on real taps: a relaxed three-finger tap lasts 200 to 550 ms
    // and a fingertip rolls by up to about 5 mm. Deliberate swipes travel
    // several centimetres, so there is room to be generous.

    /// The longest time between the first and the last finger landing.
    static let landingWindow = 0.15
    static let maxDuration = 0.7
    /// Millimetres from where a finger landed.
    static let maxMovement = 8.0

    private struct Sequence {
        let start: Double
        var landings: [Int32: TouchFrame.Contact] = [:]
        /// Fingers that have left. None may come back, nor a new one land.
        var lifted: Set<Int32> = []
        var isTap = true
        /// Why this stopped being a tap, for diagnostics.
        var rejection: String?
        var frames = 0

        mutating func reject(_ reason: String) {
            isTap = false
            if rejection == nil { rejection = reason }
        }
    }

    private var sequence: Sequence?

    /// A one-line account of the touch sequence that just ended, set on the
    /// frame that ends it. Only for diagnostics.
    private(set) var lastSequence: String?

    /// Feed every frame in order. Returns a tap on the frame that ends it.
    mutating func process(_ frame: TouchFrame) -> Tap? {
        lastSequence = nil
        guard !frame.contacts.isEmpty else {
            defer { sequence = nil }
            guard var sequence else { return nil }
            let duration = frame.timestamp - sequence.start
            if sequence.isTap, !(0...Self.maxDuration).contains(duration) {
                sequence.reject("lasted too long")
            }
            lastSequence = String(
                format: "%d finger(s), %.0f ms, %d frames: %@",
                sequence.landings.count, duration * 1000, sequence.frames,
                sequence.isTap ? "tap" : "not a tap (\(sequence.rejection ?? "unknown"))")
            guard sequence.isTap else { return nil }
            return Tap(fingers: sequence.landings.count, duration: duration)
        }

        var current = sequence ?? Sequence(start: frame.timestamp)
        defer { sequence = current }
        current.frames += 1
        guard current.isTap else { return nil }

        let elapsed = frame.timestamp - current.start
        guard (0...Self.maxDuration).contains(elapsed) else {
            current.reject("held longer than \(Int(Self.maxDuration * 1000)) ms")
            return nil
        }

        let down = Set(frame.contacts.map(\.id))
        current.lifted.formUnion(Set(current.landings.keys).subtracting(down))

        for contact in frame.contacts {
            if let landing = current.landings[contact.id] {
                let moved = hypot(contact.x - landing.x, contact.y - landing.y)
                if moved > Self.maxMovement {
                    current.reject(String(format: "a finger moved %.1f mm", moved))
                } else if current.lifted.contains(contact.id) {
                    current.reject("a finger came back")
                }
            } else {
                if !current.lifted.isEmpty {
                    current.reject("a finger landed after another lifted")
                } else if elapsed > Self.landingWindow {
                    current.reject(String(format: "a finger landed %.0f ms after the first", elapsed * 1000))
                }
                current.landings[contact.id] = contact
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

    private struct Subscriber {
        let fingers: Int
        let handler: (Int, CGPoint) -> Void
    }

    /// One trackpad, as seen by the frame callback.
    private struct Trackpad {
        var recognizer = TapRecognizer()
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
    private var reportedStartFailure = false

    // MARK: Subscribing, from any thread

    func subscribe(fingers: Int, handler: @escaping (Int, CGPoint) -> Void) throws -> Int {
        guard Multitouch.shared != nil else {
            throw PluginError("trackpad gestures are not available on this version of macOS")
        }
        lock.lock()
        let id = nextID
        nextID += 1
        subscribers[id] = Subscriber(fingers: fingers, handler: handler)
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
        lock.unlock()

        if wanted, timer == nil {
            // Trackpads come and go with Bluetooth. Listing them takes well
            // under a millisecond, so polling is cheap enough.
            let timer = DispatchSource.makeTimerSource(queue: queue)
            timer.schedule(deadline: .now(), repeating: 10, leeway: .seconds(5))
            timer.setEventHandler { [unowned self] in self.rescan() }
            timer.resume()
            self.timer = timer
            observeWake()
        } else if !wanted, let timer {
            timer.cancel()
            self.timer = nil
            stopDevices()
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
        let tap = trackpad.recognizer.process(frame)
        let account = trackpad.recognizer.lastSequence
        trackpads[device] = trackpad
        let matching = tap.map { tap in subscribers.filter { $0.value.fingers == tap.fingers } } ?? [:]
        lock.unlock()

        // `defaults write <bundle id> gestureDebug -bool true` logs every
        // touch sequence, to see why a tap was or was not recognized.
        let debug = UserDefaults.standard.bool(forKey: "gestureDebug")
        if debug, let account {
            LogStore.shared.log("host", .debug, "gesture: " + account)
        }

        guard let tap, !matching.isEmpty else { return }
        if Self.wasClick(tap) {
            if debug { LogStore.shared.log("host", .debug, "gesture: ignored, the trackpad was pressed") }
            return
        }
        let point = CGEvent(source: nil)?.location ?? .zero
        for (id, subscriber) in matching { subscriber.handler(id, point) }
    }

    /// Pressing the trackpad down with several fingers is a click, which the
    /// system already handles, not a tap.
    private static func wasClick(_ tap: TapRecognizer.Tap) -> Bool {
        [CGEventType.leftMouseDown, .rightMouseDown].contains {
            CGEventSource.secondsSinceLastEventType(.hidSystemState, eventType: $0) < tap.duration
        }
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
