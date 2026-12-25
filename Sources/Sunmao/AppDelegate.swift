import AppKit

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private let permissions = PermissionsModel()
    private let plugins = PluginManager()
    private var statusItem: StatusItemController?
    private var permissionsWindow: PermissionsWindowController?

    func applicationDidFinishLaunching(_ notification: Notification) {
        let window = PermissionsWindowController(model: permissions)
        permissionsWindow = window
        statusItem = StatusItemController(
            permissions: permissions,
            plugins: plugins,
            showPermissions: { window.show() }
        )

        plugins.start()

        // First run, or a permission was revoked: guide the user straight away.
        if !permissions.allGranted {
            window.show()
        }
    }
}
