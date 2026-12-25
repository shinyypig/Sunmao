import AppKit

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private let permissions = PermissionsModel()
    private var statusItem: StatusItemController?
    private var permissionsWindow: PermissionsWindowController?

    func applicationDidFinishLaunching(_ notification: Notification) {
        let window = PermissionsWindowController(model: permissions)
        permissionsWindow = window
        statusItem = StatusItemController(
            permissions: permissions,
            showPermissions: { window.show() }
        )

        // First run, or a permission was revoked: guide the user straight away.
        if !permissions.allGranted {
            window.show()
        }
    }
}
