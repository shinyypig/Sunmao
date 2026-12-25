import AppKit

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private let permissions = PermissionsModel()
    private let plugins = PluginManager()
    private var statusItem: StatusItemController?
    private var permissionsWindow: PermissionsWindowController?
    private var pluginsWindow: PluginsWindowController?

    func applicationDidFinishLaunching(_ notification: Notification) {
        let permissionsWindow = PermissionsWindowController(model: permissions)
        self.permissionsWindow = permissionsWindow
        let pluginsWindow = PluginsWindowController(plugins: plugins, permissions: permissions)
        self.pluginsWindow = pluginsWindow

        Appearance.shared.apply()
        makeMainMenu()
        NotificationCenter.default.addObserver(
            forName: Localization.didChange, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.makeMainMenu()
                self?.statusItem?.languageChanged()
                // For their names, and for what they show themselves.
                self?.plugins.reloadAll()
            }
        }
        statusItem = StatusItemController(
            permissions: permissions,
            plugins: plugins,
            showPlugin: { pluginsWindow.show(selecting: $0) },
            showPlugins: { pluginsWindow.show() },
            showPermissions: { permissionsWindow.show() }
        )

        plugins.start()

        // First run, or a permission was revoked: guide the user straight away.
        if !permissions.allGranted {
            permissionsWindow.show()
        }
    }

    private func makeMainMenu() {
        NSApp.mainMenu = MainMenu.make(target: self, showPlugins: #selector(showPlugins(_:)))
    }

    /// Opening the app again is a way in when the menu bar item is hidden.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool {
        showPlugins(nil)
        return false
    }

    @objc private func showPlugins(_ sender: Any?) {
        // Cmd-, also works while the panel is open.
        statusItem?.closePanel()
        pluginsWindow?.show()
    }
}
