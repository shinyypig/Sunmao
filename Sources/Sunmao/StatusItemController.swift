import AppKit

@MainActor
final class StatusItemController: NSObject, NSMenuDelegate {
    private let statusItem: NSStatusItem
    private let permissions: PermissionsModel
    private let plugins: PluginManager
    private let showPermissions: () -> Void

    init(permissions: PermissionsModel, plugins: PluginManager, showPermissions: @escaping () -> Void) {
        self.permissions = permissions
        self.plugins = plugins
        self.showPermissions = showPermissions
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        super.init()

        statusItem.button?.image = NSImage(
            systemSymbolName: "puzzlepiece.extension",
            accessibilityDescription: "Sunmao"
        )

        let menu = NSMenu()
        menu.delegate = self
        statusItem.menu = menu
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
        plugins.setEnabled(id, !plugins.isEnabled(id))
    }

    @objc private func reloadPlugins() {
        plugins.reloadAll()
    }

    @objc private func openPluginsFolder() {
        NSWorkspace.shared.open(Paths.plugins)
    }

    @objc private func openLogsFolder() {
        NSWorkspace.shared.open(Paths.logs)
    }

    @objc private func openPermissions() {
        showPermissions()
    }
}
