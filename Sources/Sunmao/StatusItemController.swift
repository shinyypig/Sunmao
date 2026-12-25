import AppKit
import Observation
import SwiftUI

/// The menu bar icon. A click opens the panel, a right click a small menu.
@MainActor
final class StatusItemController: NSObject {
    private let statusItem: NSStatusItem
    private let permissions: PermissionsModel
    private let plugins: PluginManager
    private let showPlugin: (String) -> Void
    private let showPlugins: () -> Void
    private let showPermissions: () -> Void

    private lazy var panel = PanelController(
        makeContent: { [unowned self] in makePanelContent() },
        visibilityChanged: { [unowned self] in updateHighlight() }
    )

    init(
        permissions: PermissionsModel,
        plugins: PluginManager,
        showPlugin: @escaping (String) -> Void,
        showPlugins: @escaping () -> Void,
        showPermissions: @escaping () -> Void
    ) {
        self.permissions = permissions
        self.plugins = plugins
        self.showPlugin = showPlugin
        self.showPlugins = showPlugins
        self.showPermissions = showPermissions
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        super.init()

        statusItem.button?.target = self
        statusItem.button?.action = #selector(clicked)
        // On the press, like a menu.
        statusItem.button?.sendAction(on: [.leftMouseDown, .rightMouseDown])

        trackIcon()
    }

    /// Call before opening a window from outside the panel.
    func closePanel() {
        panel.close(.openingOther)
    }

    /// Keeps the icon up to date from now on. Call once.
    private func trackIcon() {
        withObservationTracking(updateIcon) { [weak self] in
            // Called once, just before the change, so look again afterwards.
            Task { @MainActor in self?.trackIcon() }
        }
    }

    /// Shows whether a plugin needs attention and whether all are paused.
    private func updateIcon() {
        let count = plugins.records.filter(\.state.needsAttention).count
        let isPaused = plugins.isPaused
        statusItem.button?.image = StatusIcon.image(needsAttention: count > 0, isPaused: isPaused)

        var notes: [String] = []
        if isPaused { notes.append(L("All plugins are paused")) }
        if count > 0 { notes.append(count == 1 ? L("1 plugin needs attention") : L("%@ plugins need attention", "\(count)")) }
        statusItem.button?.toolTip = notes.isEmpty ? nil : notes.joined(separator: "\n")
    }

    /// Keeps the icon highlighted while the panel is open.
    private func updateHighlight() {
        // The button clears its highlight once it has handled the click.
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.statusItem.button?.highlight(self.panel.isShown)
        }
    }

    @objc private func clicked() {
        guard let button = statusItem.button else { return }
        // VoiceOver presses the button without a mouse event.
        let event = NSApp.currentEvent
        if event?.type == .rightMouseDown
            || event?.type == .leftMouseDown && event?.modifierFlags.contains(.control) == true {
            panel.close(.dismissed)
            showMenu(from: button)
        } else {
            panel.toggle(from: button)
        }
    }

    func languageChanged() { updateIcon() }

    // MARK: Panel

    private func makePanelContent() -> NSViewController {
        permissions.refresh()
        let view = PanelView(
            plugins: plugins,
            actions: PanelActions(
                showPlugin: { [unowned self] id in closePanel(); showPlugin(id) },
                showSettings: { [unowned self] in openPlugins() }
            )
        )
        let hosting = NSHostingController(rootView: view)
        // The popover follows the size of the content.
        hosting.sizingOptions = .preferredContentSize
        return hosting
    }

    // MARK: Menu

    private func showMenu(from button: NSStatusBarButton) {
        let menu = NSMenu()
        menu.addItem(withTitle: L("Settings…"), action: #selector(openPlugins), keyEquivalent: ",").target = self
        menu.addItem(.separator())
        menu.addItem(withTitle: L("Quit Sunmao"), action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")

        // The system places a status item's own menu correctly, but while
        // there is one, every click opens it. So it is set for one click.
        statusItem.menu = menu
        button.performClick(nil)
        statusItem.menu = nil
    }

    @objc private func openPlugins() {
        closePanel()
        showPlugins()
    }

    @objc private func openPermissions() {
        closePanel()
        showPermissions()
    }
}
