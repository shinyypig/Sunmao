import AppKit

@MainActor
final class StatusItemController: NSObject, NSMenuDelegate {
    private let statusItem: NSStatusItem
    private let permissions: PermissionsModel
    private let showPermissions: () -> Void
    private let permissionsItem = NSMenuItem()

    init(permissions: PermissionsModel, showPermissions: @escaping () -> Void) {
        self.permissions = permissions
        self.showPermissions = showPermissions
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        super.init()

        statusItem.button?.image = NSImage(
            systemSymbolName: "puzzlepiece.extension",
            accessibilityDescription: "Sunmao"
        )

        let menu = NSMenu()
        menu.delegate = self

        permissionsItem.target = self
        permissionsItem.action = #selector(openPermissions)
        menu.addItem(permissionsItem)

        menu.addItem(.separator())

        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String
        let about = NSMenuItem(title: "Sunmao \(version ?? "dev")", action: nil, keyEquivalent: "")
        about.isEnabled = false
        menu.addItem(about)

        let quit = NSMenuItem(
            title: "Quit Sunmao",
            action: #selector(NSApplication.terminate(_:)),
            keyEquivalent: "q"
        )
        menu.addItem(quit)

        statusItem.menu = menu
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        permissions.refresh()
        let missing = permissions.missing.count
        permissionsItem.title = missing == 0
            ? "Permissions…"
            : "Permissions… (\(missing) missing)"
    }

    @objc private func openPermissions() {
        showPermissions()
    }
}
