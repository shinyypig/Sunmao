import AppKit

/// An accessory app shows no menu bar, but its main menu still provides the
/// key equivalents its windows need, such as Copy and Close.
@MainActor
enum MainMenu {
    static func make(target: AnyObject, showPlugins: Selector) -> NSMenu {
        let app = NSMenu(title: "Sunmao")
        app.addItem(withTitle: "Plugins…", action: showPlugins, keyEquivalent: ",").target = target
        app.addItem(.separator())
        app.addItem(withTitle: "Quit Sunmao", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")

        let edit = NSMenu(title: "Edit")
        edit.addItem(withTitle: "Cut", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        edit.addItem(withTitle: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        edit.addItem(withTitle: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        edit.addItem(withTitle: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")

        let window = NSMenu(title: "Window")
        window.addItem(withTitle: "Close", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        window.addItem(withTitle: "Minimize", action: #selector(NSWindow.performMiniaturize(_:)), keyEquivalent: "m")

        let main = NSMenu()
        for submenu in [app, edit, window] {
            let item = NSMenuItem(title: submenu.title, action: nil, keyEquivalent: "")
            item.submenu = submenu
            main.addItem(item)
        }
        return main
    }
}
