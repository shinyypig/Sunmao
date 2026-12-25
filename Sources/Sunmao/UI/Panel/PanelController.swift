import AppKit
import SwiftUI

/// Shows and hides the panel, and takes care of the keyboard focus.
///
/// Plugins act on the frontmost app, so opening the panel must not change
/// which app that is. The panel gets the keyboard by becoming the key window
/// while Sunmao stays inactive. Should Sunmao become active all the same, it
/// hands activation back when the panel closes.
@MainActor
final class PanelController: NSObject, NSPopoverDelegate {
    enum CloseReason {
        /// Escape, or another click on the menu bar icon.
        case dismissed
        /// The user clicked elsewhere or switched apps or Spaces.
        case lostFocus
        /// Something else is about to open and take the focus.
        case openingOther
    }

    private let makeContent: () -> NSViewController
    /// Called whenever the panel opens or closes.
    private let visibilityChanged: () -> Void

    private var popover: NSPopover?
    private var previousApp: NSRunningApplication?
    private var monitors: [Any] = []
    private var workspaceObservers: [NSObjectProtocol] = []
    private var lostFocusAt: TimeInterval = 0

    /// Two reports of the same click are never further apart than this.
    private static let sameClick: TimeInterval = 0.25

    init(makeContent: @escaping () -> NSViewController, visibilityChanged: @escaping () -> Void) {
        self.makeContent = makeContent
        self.visibilityChanged = visibilityChanged
    }

    var isShown: Bool { popover != nil }

    func toggle(from view: NSView) {
        if isShown {
            close(.dismissed)
        } else if ProcessInfo.processInfo.systemUptime - lostFocusAt > Self.sameClick {
            show(from: view)
        }
        // Otherwise this very click has just closed the panel, as a click
        // outside it, and must not open it again.
    }

    private func show(from view: NSView) {
        guard view.window != nil else { return }
        let front = NSWorkspace.shared.frontmostApplication
        previousApp = front == .current ? nil : front

        let popover = NSPopover()
        popover.behavior = .transient
        // Like a menu, and the panel is really gone when a window opens.
        popover.animates = false
        popover.contentViewController = makeContent()
        popover.delegate = self
        // Left alone it takes the look of the menu bar, which can be dark in
        // light mode, while its content follows the app: unreadable.
        popover.appearance = NSApp.effectiveAppearance
        // Lets the content's own background reach into the arrow.
        popover.hasFullSizeContent = true
        popover.show(relativeTo: view.bounds, of: view, preferredEdge: .minY)
        guard popover.isShown else { return }
        self.popover = popover

        // Not `NSApp.activate`: the user's app is to stay the frontmost one.
        popover.contentViewController?.view.window?.makeKey()
        watchForDismissal()
        visibilityChanged()
    }

    func close(_ reason: CloseReason) {
        guard let popover else { return }
        // First, because closing calls the delegate.
        self.popover = nil
        stopWatching()
        popover.delegate = nil
        popover.close()
        visibilityChanged()

        switch reason {
        case .dismissed:
            returnFocus()
        case .lostFocus:
            lostFocusAt = ProcessInfo.processInfo.systemUptime
            // Usually the click activates the app it lands in. Step in only
            // if Sunmao is left active without a window to show for it.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) { [weak self] in
                guard let self, !self.isShown, NSApp.keyWindow == nil else { return }
                self.returnFocus()
            }
        case .openingOther:
            previousApp = nil
        }
    }

    private func returnFocus() {
        defer { previousApp = nil }
        guard NSApp.isActive, let previousApp, !previousApp.isTerminated else { return }
        NSApp.yieldActivation(to: previousApp)
        previousApp.activate(from: .current)
    }

    /// The popover closed by itself.
    func popoverDidClose(_ notification: Notification) {
        close(.lostFocus)
    }

    // MARK: Dismissal

    /// A transient popover misses some of what should close it while its app
    /// is not the active one, which here is the normal case.
    private func watchForDismissal() {
        // The click that opened the panel may still be reported.
        let opened = ProcessInfo.processInfo.systemUptime
        if let monitor = NSEvent.addGlobalMonitorForEvents(
            matching: [.leftMouseDown, .rightMouseDown, .otherMouseDown],
            handler: { [weak self] event in
                guard event.timestamp > opened else { return }
                self?.close(.lostFocus)
            }
        ) {
            monitors.append(monitor)
        }

        if let monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown, handler: { [weak self] event in
            let escape: UInt16 = 53
            guard let self, self.isShown, event.keyCode == escape else { return event }
            self.close(.dismissed)
            return nil
        }) {
            monitors.append(monitor)
        }

        let center = NSWorkspace.shared.notificationCenter
        workspaceObservers = [
            center.addObserver(
                forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main
            ) { [weak self] notification in
                let app = notification.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
                MainActor.assumeIsolated {
                    // Late news about the app that was in front already does
                    // not count.
                    guard let self, let app, app != .current, app != self.previousApp else { return }
                    self.close(.lostFocus)
                }
            },
            center.addObserver(
                forName: NSWorkspace.activeSpaceDidChangeNotification, object: nil, queue: .main
            ) { [weak self] _ in
                MainActor.assumeIsolated { self?.close(.lostFocus) }
            },
        ]
    }

    private func stopWatching() {
        monitors.forEach(NSEvent.removeMonitor)
        monitors = []
        workspaceObservers.forEach(NSWorkspace.shared.notificationCenter.removeObserver)
        workspaceObservers = []
    }
}
