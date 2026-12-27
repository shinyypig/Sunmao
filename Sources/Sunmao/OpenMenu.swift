import AppKit
import Carbon.HIToolbox

/// The menu of Sunmao, or of a plugin, that is open right now.
///
/// While one is open it has the mouse and the keyboard, and macOS holds back
/// hot keys until it closes.
@MainActor
enum OpenMenu {
    private static var current: NSMenu?
    private static var timer: Timer?

    /// Call once, when the app starts.
    static func watch() {
        let center = NotificationCenter.default
        center.addObserver(forName: NSMenu.didBeginTrackingNotification, object: nil, queue: nil) { note in
            let menu = note.object as? NSMenu
            MainActor.assumeIsolated { began(menu) }
        }
        center.addObserver(forName: NSMenu.didEndTrackingNotification, object: nil, queue: nil) { note in
            let menu = note.object as? NSMenu
            MainActor.assumeIsolated { ended(menu) }
        }
    }

    private static func began(_ menu: NSMenu?) {
        current = menu
        timer?.invalidate()
        let timer = Timer(timeInterval: 0.05, repeats: true) { _ in deliverHotKeys() }
        RunLoop.main.add(timer, forMode: .eventTracking)
        self.timer = timer
    }

    private static func ended(_ menu: NSMenu?) {
        guard menu === current else { return }
        current = nil
        timer?.invalidate()
        timer = nil
    }

    private nonisolated static func deliverHotKeys() {
        var type = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        var event: EventRef?
        while ReceiveNextEvent(1, &type, 0, true, &event) == noErr, let received = event {
            SendEventToEventTarget(received, GetEventDispatcherTarget())
            ReleaseEvent(received)
            event = nil
        }
    }

    /// For whatever needs the mouse or the keyboard itself.
    static func close() {
        current?.cancelTrackingWithoutAnimation()
    }

    /// Returns once the menu has let go of the mouse, or after half a second.
    static func closeAndWait() async {
        close()
        for _ in 0..<50 where current != nil { try? await Task.sleep(for: .milliseconds(10)) }
    }
}
