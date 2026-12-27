import AppKit

/// A menu bar item owned by a plugin.
@MainActor
final class PluginStatusItem: NSObject, NSMenuDelegate {
    private let statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
    private let clickID: Int?
    private let invoke: (Int) -> Void
    private let warn: (String) -> Void

    private var entries: [MenuEntry] = []
    private var menuIsOpen = false
    /// A menu set while the current one is open, installed once it closes.
    private var waitingMenu: (entries: [MenuEntry]?, installed: () -> Void)?

    /// `invoke` is called with `clickID` or a menu entry's `callbackID`.
    init(clickID: Int?, invoke: @escaping (Int) -> Void, warn: @escaping (String) -> Void) {
        self.clickID = clickID
        self.invoke = invoke
        self.warn = warn
        super.init()
        // Not used by AppKit while a menu is set.
        statusItem.button?.target = self
        statusItem.button?.action = #selector(clicked)
    }

    func setAppearance(title: String?, symbol: String?) {
        guard let button = statusItem.button else { return }
        button.title = title ?? ""
        button.image = symbol.map(symbolImage)
        button.imagePosition = title == nil ? .imageOnly : (symbol == nil ? .noImage : .imageLeading)
    }

    private func symbolImage(_ name: String) -> NSImage {
        if let image = Symbols.image(name) { return image }
        warn("sunmao.ui.statusItem: \"\(name)\" is not an SF Symbol name on this system")
        // Something has to be visible, or the item could not be found at all.
        return NSImage(systemSymbolName: "questionmark.square.dashed", accessibilityDescription: name) ?? NSImage()
    }

    /// `installed` is called when callbacks of the previous menu can no
    /// longer be needed.
    func setMenu(_ entries: [MenuEntry]?, installed: @escaping () -> Void) {
        if menuIsOpen, waitingMenu == nil, let entries, change(to: entries) {
            // The click that is being handled may still be for the old ones.
            DispatchQueue.main.asyncAfter(deadline: .now() + 1) { installed() }
            return
        }
        if menuIsOpen || waitingMenu != nil {
            // Skips the menu that was waiting, but what it was going to
            // report still has to be reported, and not before the open menu
            // is gone.
            let skipped = waitingMenu?.installed
            waitingMenu = (entries, { skipped?(); installed() })
            return
        }
        install(entries, installed)
    }

    private func install(_ entries: [MenuEntry]?, _ installed: @escaping () -> Void) {
        self.entries = entries ?? []
        statusItem.menu = entries.map(makeMenu)
        // The action of the entry that closed the old menu may still be on
        // its way.
        DispatchQueue.main.asyncAfter(deadline: .now() + 1) { installed() }
    }

    func remove() {
        waitingMenu?.installed()
        waitingMenu = nil
        statusItem.menu?.cancelTrackingWithoutAnimation()
        NSStatusBar.system.removeStatusItem(statusItem)
    }

    private func makeMenu(_ entries: [MenuEntry]) -> NSMenu {
        let menu = NSMenu()
        menu.autoenablesItems = false
        menu.delegate = self
        for entry in entries {
            if entry.isSeparator {
                menu.addItem(.separator())
                continue
            }
            let item = NSMenuItem(title: "", action: #selector(chose(_:)), keyEquivalent: "")
            item.target = self
            if !entry.choices.isEmpty {
                item.view = MenuChoicesView(entry.choices, invoke: invoke)
            } else if entry.section != nil {
                item.view = MenuSectionView(entry, invoke: invoke)
            } else if entry.detail != nil {
                item.view = MenuHeadingView(entry)
            }
            show(entry, in: item)
            menu.addItem(item)
        }
        return menu
    }

    private func show(_ entry: MenuEntry, in item: NSMenuItem) {
        item.title = entry.title
        item.state = entry.isChecked ? .on : .off
        item.isEnabled = entry.callbackID != nil || !entry.choices.isEmpty || entry.section != nil
        item.representedObject = entry.callbackID
        (item.view as? MenuChoicesView)?.show(entry.choices)
        (item.view as? MenuHeadingView)?.show(entry)
        (item.view as? MenuSectionView)?.show(entry)
    }

    /// Changes the open menu in place, if the new one has the same lines.
    private func change(to entries: [MenuEntry]) -> Bool {
        guard let menu = statusItem.menu, entries.count == self.entries.count, entries.count == menu.numberOfItems,
              zip(entries, self.entries).allSatisfy({ $0.hasShape(of: $1) }) else { return false }
        self.entries = entries
        for (entry, item) in zip(entries, menu.items) where !entry.isSeparator { show(entry, in: item) }
        return true
    }

    func menuWillOpen(_ menu: NSMenu) {
        menuIsOpen = true
    }

    func menuDidClose(_ menu: NSMenu) {
        menuIsOpen = false
        // Not from inside the callback, while AppKit still uses the old menu.
        DispatchQueue.main.async { [weak self] in
            guard let self, !self.menuIsOpen, let waiting = self.waitingMenu else { return }
            self.waitingMenu = nil
            self.install(waiting.entries, waiting.installed)
        }
    }

    @objc private func chose(_ sender: NSMenuItem) {
        guard let id = sender.representedObject as? Int else { return }
        invoke(id)
    }

    @objc private func clicked() {
        guard let clickID else { return }
        invoke(clickID)
    }
}
