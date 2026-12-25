import AppKit

extension NSWindow {
    /// Drops the window's views once it is closed. A closed window that is
    /// kept goes on using memory, and its views go on updating.
    @MainActor
    func whenClosed(_ done: @escaping @MainActor () -> Void) {
        nonisolated(unsafe) var observer: NSObjectProtocol?
        observer = NotificationCenter.default.addObserver(
            forName: NSWindow.willCloseNotification, object: self, queue: .main
        ) { [weak self] _ in
            if let observer { NotificationCenter.default.removeObserver(observer) }
            observer = nil
            // After the closing itself, which still needs the views.
            DispatchQueue.main.async {
                self?.setFrameAutosaveName("")
                self?.contentViewController = nil
                done()
            }
        }
    }

    /// Brings the window to the front of everything and gives it the
    /// keyboard, although Sunmao is an accessory app and usually not active.
    @MainActor
    func present() {
        // Come to the Space the user is in instead of switching to another.
        collectionBehavior.insert(.moveToActiveSpace)
        if isMiniaturized { deminiaturize(nil) }

        // The plain `activate()` is a request that the system may turn down
        // while another app is active.
        NSApp.activate(ignoringOtherApps: true)
        makeKeyAndOrderFront(nil)
        // Visible above other apps even if activation is delayed or refused.
        orderFrontRegardless()
    }
}
