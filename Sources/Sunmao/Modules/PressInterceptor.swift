import CoreGraphics
import Foundation

/// Takes clicks of the trackpad away from the system when somebody else
/// handles them. Needs Accessibility; without it nothing is intercepted.
///
/// macOS turns pressing the trackpad with several fingers into a left or a
/// right click, whichever it makes of the fingers, so a press that is meant
/// for a plugin has to be stopped before apps see it.
final class PressInterceptor {
    /// Asked for every press of a real button, on a thread of its own and with
    /// the user waiting: must be quick. Returns whether to swallow the click.
    private let handler: (CGPoint) -> Bool

    private var tap: CFMachPort?
    private var runLoop: CFRunLoop?
    /// The release that belongs to a swallowed press. Only on the tap's thread.
    private var awaitedRelease: CGEventType?

    init(handler: @escaping (CGPoint) -> Bool) {
        self.handler = handler
    }

    /// Does nothing if already running or not permitted, so it can be called
    /// again to find out whether the permission has come. Call from one queue.
    func start() {
        guard tap == nil, Permission.accessibility.isGranted else { return }
        let types: [CGEventType] = [
            .leftMouseDown, .leftMouseUp, .leftMouseDragged, .rightMouseDown, .rightMouseUp, .rightMouseDragged,
        ]
        let mask = types.reduce(CGEventMask(0)) { $0 | 1 << $1.rawValue }
        guard let tap = CGEvent.tapCreate(
            tap: .cgSessionEventTap, place: .headInsertEventTap, options: .defaultTap, eventsOfInterest: mask,
            callback: { _, type, event, context in
                guard let context else { return Unmanaged.passUnretained(event) }
                let interceptor = Unmanaged<PressInterceptor>.fromOpaque(context).takeUnretainedValue()
                return interceptor.swallows(type, event) ? nil : Unmanaged.passUnretained(event)
            },
            // Its owner lives as long as the app.
            userInfo: Unmanaged.passUnretained(self).toOpaque())
        else {
            LogStore.shared.log("host", .error, "gesture: could not watch for presses of the trackpad")
            return
        }
        self.tap = tap

        // Not the main thread: clicks would wait whenever the app is busy.
        let ready = DispatchSemaphore(value: 0)
        let thread = Thread { [self] in
            CFRunLoopAddSource(CFRunLoopGetCurrent(), CFMachPortCreateRunLoopSource(nil, tap, 0), .commonModes)
            runLoop = CFRunLoopGetCurrent()
            awaitedRelease = nil
            ready.signal()
            CFRunLoopRun()
        }
        thread.name = "sunmao.press-interceptor"
        thread.qualityOfService = .userInteractive
        thread.start()
        ready.wait()
    }

    func stop() {
        guard let tap else { return }
        CGEvent.tapEnable(tap: tap, enable: false)
        CFMachPortInvalidate(tap)
        if let runLoop { CFRunLoopStop(runLoop) }
        self.tap = nil
        runLoop = nil
    }

    private func swallows(_ type: CGEventType, _ event: CGEvent) -> Bool {
        switch type {
        case .tapDisabledByTimeout, .tapDisabledByUserInput:
            awaitedRelease = nil
            // Holding on without the permission could block all clicks.
            if let tap, Permission.accessibility.isGranted { CGEvent.tapEnable(tap: tap, enable: true) }
            return false
        case .leftMouseDown, .rightMouseDown:
            awaitedRelease = nil
            // Clicks made by programs, Sunmao included, have a process.
            guard event.getIntegerValueField(.eventSourceUnixProcessID) == 0, handler(event.location) else { return false }
            awaitedRelease = type == .leftMouseDown ? .leftMouseUp : .rightMouseUp
            return true
        case .leftMouseUp, .rightMouseUp:
            guard awaitedRelease == type else { return false }
            awaitedRelease = nil
            return true
        case .leftMouseDragged: return awaitedRelease == .leftMouseUp
        case .rightMouseDragged: return awaitedRelease == .rightMouseUp
        default: return false
        }
    }
}
