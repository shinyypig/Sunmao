import AppKit
import Observation

@MainActor
final class StatusItemController: NSObject, NSMenuDelegate {
    private let statusItem: NSStatusItem
    private let permissions: PermissionsModel
    private let plugins: PluginManager
    private let showPlugins: () -> Void
    private let showPermissions: () -> Void

    init(
        permissions: PermissionsModel,
        plugins: PluginManager,
        showPlugins: @escaping () -> Void,
        showPermissions: @escaping () -> Void
    ) {
        self.permissions = permissions
        self.plugins = plugins
        self.showPlugins = showPlugins
        self.showPermissions = showPermissions
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        super.init()

        let menu = NSMenu()
        menu.delegate = self
        statusItem.menu = menu

        updateIcon()
    }

    /// Shows whether a plugin needs attention, now and after every change.
    private func updateIcon() {
        let count = withObservationTracking {
            plugins.records.filter(\.state.needsAttention).count
        } onChange: { [weak self] in
            // Called once, just before the change, so look again afterwards.
            Task { @MainActor in self?.updateIcon() }
        }
        statusItem.button?.image = StatusIcon.image(needsAttention: count > 0)
        statusItem.button?.toolTip = switch count {
        case 0: nil
        case 1: "1 plugin needs attention"
        default: "\(count) plugins need attention"
        }
    }

    /// The menu is rebuilt each time it opens, so it always shows the
    /// current plugins and their state.
    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()

        if plugins.records.isEmpty {
            let empty = NSMenuItem(title: "No Plugins Installed", action: nil, keyEquivalent: "")
            empty.isEnabled = false
            menu.addItem(empty)
        }
        for record in plugins.records {
            menu.addItem(pluginItem(for: record))
        }

        menu.addItem(.separator())
        menu.addItem(item("Plugins…", #selector(openPlugins), key: ","))
        menu.addItem(item("Reload Plugins", #selector(reloadPlugins), key: "r"))
        menu.addItem(item("Open Plugins Folder", #selector(openPluginsFolder)))
        menu.addItem(item("Open Logs Folder", #selector(openLogsFolder)))

        menu.addItem(.separator())
        permissions.refresh()
        let missing = permissions.missing.count
        menu.addItem(item(
            missing == 0 ? "Permissions…" : "Permissions… (\(missing) missing)",
            #selector(openPermissions)
        ))

        menu.addItem(.separator())
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String
        let about = NSMenuItem(title: "Sunmao \(version ?? "dev")", action: nil, keyEquivalent: "")
        about.isEnabled = false
        menu.addItem(about)
        menu.addItem(NSMenuItem(
            title: "Quit Sunmao",
            action: #selector(NSApplication.terminate(_:)),
            keyEquivalent: "q"
        ))
    }

    private func pluginItem(for record: PluginRecord) -> NSMenuItem {
        let menuItem = item(record.displayName, #selector(togglePlugin(_:)))
        menuItem.representedObject = record.id
        menuItem.state = plugins.isEnabled(record.id) ? .on : .off

        switch record.state {
        case .disabled, .running:
            break
        case .paused:
            menuItem.title += " — paused"
        case .loading:
            menuItem.title += " — loading"
        case .unresponsive:
            menuItem.title += " — not responding"
        case .failed(let message):
            menuItem.title += " — error"
            menuItem.toolTip = message
            // A folder without a usable manifest cannot be enabled.
            if record.manifest == nil {
                menuItem.action = nil
                menuItem.isEnabled = false
            }
        }
        return menuItem
    }

    private func item(_ title: String, _ action: Selector, key: String = "") -> NSMenuItem {
        let menuItem = NSMenuItem(title: title, action: action, keyEquivalent: key)
        menuItem.target = self
        return menuItem
    }

    @objc private func togglePlugin(_ sender: NSMenuItem) {
        guard let id = sender.representedObject as? String else { return }
        if !plugins.isEnabled(id), plugins.needsReview(id) {
            // Enabling grants what the plugin asks for, so show that first.
            showPlugins()
            return
        }
        plugins.setEnabled(id, !plugins.isEnabled(id))
    }

    @objc private func reloadPlugins() {
        plugins.reloadAll()
    }

    @objc private func openPluginsFolder() {
        FileActions.openPluginsFolder()
    }

    @objc private func openLogsFolder() {
        FileActions.openLogsFolder()
    }

    @objc private func openPlugins() {
        showPlugins()
    }

    @objc private func openPermissions() {
        showPermissions()
    }
}
