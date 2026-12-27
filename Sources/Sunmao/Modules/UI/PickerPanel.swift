import AppKit

/// The searchable list. At most one is open in the whole host.
///
/// It takes the keyboard without activating Sunmao: a non-activating panel
/// can be the key window while the user's app stays the frontmost one. When
/// the panel goes away the system hands the keyboard back to that app, which
/// is what lets a plugin paste right after a choice.
@MainActor
final class PickerPanel: NSObject {
    private enum CloseReason {
        case chosen(Int)
        case cancelled
        /// The user clicked elsewhere; the focus is already where it belongs.
        case lostFocus
    }

    private static var current: PickerPanel?

    private let items: [PickerItem]
    private let owner: UUID
    private let visibleFrame: CGRect
    private let rowHeight: CGFloat
    private let previousApp = NSWorkspace.shared.frontmostApplication
    private var completion: ((Int?) -> Void)?
    /// Indices into `items` in the order shown.
    private var results: [Int]

    let panel: NSPanel
    let field = NSTextField()
    private let table = NSTableView()
    private let emptyLabel = NSTextField(labelWithString: L("No Matches"))

    /// How long to wait after closing before reporting the choice. The window
    /// server moves the keyboard focus asynchronously.
    private static let focusReturnDelay: TimeInterval = 0.05

    /// Returns false, and never calls `completion`, when a picker is open
    /// already. `completion` gets the index of the chosen item, or nil.
    static func open(
        items: [PickerItem], placeholder: String?, owner: UUID, completion: @escaping (Int?) -> Void
    ) -> Bool {
        OpenMenu.close()
        if let current {
            guard !current.panel.isKeyWindow else { return false }
            // It should have closed when it lost the focus. Do not let a
            // leftover block every plugin's picker from now on.
            current.close(.lostFocus)
        }
        guard let screen = NSScreen.withPointer else { return false }
        let picker = PickerPanel(
            items: items, placeholder: placeholder, owner: owner,
            visibleFrame: screen.visibleFrame, completion: completion
        )
        current = picker
        picker.show()
        return true
    }

    /// Closes the open picker if it is `owner`'s.
    static func dismiss(owner: UUID) {
        guard let current, current.owner == owner else { return }
        current.close(.cancelled)
    }

    init(
        items: [PickerItem], placeholder: String?, owner: UUID,
        visibleFrame: CGRect, completion: @escaping (Int?) -> Void
    ) {
        self.items = items
        self.owner = owner
        self.visibleFrame = visibleFrame
        self.completion = completion
        results = Array(items.indices)
        rowHeight = items.contains { $0.subtitle != nil } ? 44 : 30

        let frame = UILayout.pickerFrame(
            rows: items.count, totalRows: items.count, rowHeight: rowHeight, in: visibleFrame)
        panel = PickerKeyPanel(
            contentRect: frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false
        )
        super.init()

        panel.configureOverlay(level: .statusBar)
        panel.contentView = makeContent(placeholder: placeholder)
        panel.initialFirstResponder = field
        panel.delegate = self
        (panel as? PickerKeyPanel)?.cancel = { [weak self] in self?.close(.cancelled) }
        showResults()
    }

    private func show() {
        panel.orderFrontRegardless()
        panel.makeKey()
        panel.makeFirstResponder(field)
    }

    private func close(_ reason: CloseReason) {
        // Ordering out makes the panel resign key, which would end up here
        // again.
        guard let completion else { return }
        self.completion = nil
        if PickerPanel.current === self { PickerPanel.current = nil }
        panel.orderOut(nil)

        var choice: Int?
        switch reason {
        case .chosen(let index):
            choice = index
            returnFocus()
        case .cancelled:
            returnFocus()
        case .lostFocus:
            break
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + PickerPanel.focusReturnDelay) {
            completion(choice)
        }
    }

    /// Normally there is nothing to do, since Sunmao never became active. In
    /// case it did, put the user's app back in front.
    private func returnFocus() {
        guard NSApp.isActive, let previousApp, previousApp != .current, !previousApp.isTerminated else { return }
        NSApp.yieldActivation(to: previousApp)
        previousApp.activate(from: .current)
    }

    // MARK: Results

    private func filter() {
        results = PickerFilter.matches(field.stringValue, in: items)
        showResults()
    }

    private func showResults() {
        let frame = UILayout.pickerFrame(
            rows: results.count, totalRows: items.count, rowHeight: rowHeight, in: visibleFrame)
        if panel.frame != frame {
            panel.setFrame(frame, display: true)
            panel.invalidateShadow()
        }
        table.reloadData()
        emptyLabel.isHidden = !results.isEmpty
        select(0)
    }

    private func select(_ row: Int) {
        guard !results.isEmpty else { return }
        let row = min(max(row, 0), results.count - 1)
        table.selectRowIndexes([row], byExtendingSelection: false)
        table.scrollRowToVisible(row)
    }

    private func choose(row: Int) {
        guard results.indices.contains(row) else { return }
        close(.chosen(results[row]))
    }

    @objc private func rowClicked() {
        choose(row: table.clickedRow)
    }

    // MARK: Content

    private func makeContent(placeholder: String?) -> NSView {
        let content = NSVisualEffectView.rounded(material: .menu, radius: 16)
        content.frame = NSRect(origin: .zero, size: panel.frame.size)

        field.placeholderString = placeholder ?? L("Search")
        field.font = .systemFont(ofSize: 22)
        field.isBordered = false
        field.drawsBackground = false
        field.focusRingType = .none
        field.usesSingleLineMode = true
        field.lineBreakMode = .byTruncatingTail
        field.cell?.isScrollable = true
        field.delegate = self

        let divider = NSBox()
        divider.boxType = .separator

        let column = NSTableColumn(identifier: .init("item"))
        column.resizingMask = .autoresizingMask
        table.addTableColumn(column)
        table.columnAutoresizingStyle = .uniformColumnAutoresizingStyle
        table.headerView = nil
        table.style = .plain
        table.rowHeight = rowHeight
        table.intercellSpacing = .zero
        table.backgroundColor = .clear
        table.allowsMultipleSelection = false
        // The keyboard belongs to the text field.
        table.refusesFirstResponder = true
        table.dataSource = self
        table.delegate = self
        table.target = self
        table.action = #selector(rowClicked)

        let scroll = NSScrollView()
        scroll.documentView = table
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.scrollerStyle = .overlay
        scroll.automaticallyAdjustsContentInsets = false

        emptyLabel.textColor = .secondaryLabelColor
        emptyLabel.font = .systemFont(ofSize: 14)

        for view in [field, divider, scroll, emptyLabel] {
            view.translatesAutoresizingMaskIntoConstraints = false
            content.addSubview(view)
        }
        let padding = UILayout.pickerListPadding
        NSLayoutConstraint.activate([
            field.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 20),
            field.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -20),
            field.centerYAnchor.constraint(equalTo: content.topAnchor, constant: UILayout.pickerFieldHeight / 2),
            divider.leadingAnchor.constraint(equalTo: content.leadingAnchor),
            divider.trailingAnchor.constraint(equalTo: content.trailingAnchor),
            divider.centerYAnchor.constraint(equalTo: content.topAnchor, constant: UILayout.pickerFieldHeight),
            scroll.leadingAnchor.constraint(equalTo: content.leadingAnchor),
            scroll.trailingAnchor.constraint(equalTo: content.trailingAnchor),
            scroll.topAnchor.constraint(equalTo: content.topAnchor, constant: UILayout.pickerFieldHeight + padding),
            scroll.bottomAnchor.constraint(equalTo: content.bottomAnchor, constant: -padding),
            emptyLabel.centerXAnchor.constraint(equalTo: scroll.centerXAnchor),
            emptyLabel.centerYAnchor.constraint(equalTo: scroll.centerYAnchor),
        ])
        return content
    }
}

extension PickerPanel: NSWindowDelegate {
    func windowDidResignKey(_ notification: Notification) {
        close(.lostFocus)
    }
}

extension PickerPanel: NSTextFieldDelegate {
    func controlTextDidChange(_ notification: Notification) {
        filter()
    }

    /// Arrives here after the input method has had its turn, so Return and
    /// the arrows still work on the candidates while composing Chinese.
    func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
        let page = UILayout.pickerMaxRows - 1
        switch selector {
        case #selector(NSResponder.moveUp(_:)):
            select(table.selectedRow - 1)
        case #selector(NSResponder.moveDown(_:)):
            select(table.selectedRow + 1)
        case #selector(NSResponder.pageUp(_:)), #selector(NSResponder.scrollPageUp(_:)):
            select(table.selectedRow - page)
        case #selector(NSResponder.pageDown(_:)), #selector(NSResponder.scrollPageDown(_:)):
            select(table.selectedRow + page)
        case #selector(NSResponder.insertNewline(_:)):
            choose(row: table.selectedRow)
        case #selector(NSResponder.cancelOperation(_:)):
            close(.cancelled)
        case #selector(NSResponder.insertTab(_:)), #selector(NSResponder.insertBacktab(_:)):
            break
        default:
            return false
        }
        return true
    }
}

extension PickerPanel: NSTableViewDataSource, NSTableViewDelegate {
    func numberOfRows(in tableView: NSTableView) -> Int {
        results.count
    }

    func tableView(_ tableView: NSTableView, viewFor column: NSTableColumn?, row: Int) -> NSView? {
        let id = NSUserInterfaceItemIdentifier("cell")
        let cell = tableView.makeView(withIdentifier: id, owner: nil) as? PickerCell ?? PickerCell(identifier: id)
        cell.show(items[results[row]])
        return cell
    }

    func tableView(_ tableView: NSTableView, rowViewForRow row: Int) -> NSTableRowView? {
        PickerRow()
    }
}

private final class PickerKeyPanel: NSPanel {
    var cancel: (() -> Void)?

    // Borderless windows refuse the keyboard by default.
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    override func cancelOperation(_ sender: Any?) {
        cancel?()
    }

    /// The editing shortcuts normally come from the Edit menu, and a menu bar
    /// app has none.
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        let modifiers = event.modifierFlags.intersection([.command, .shift, .option, .control])
        guard modifiers == .command else { return super.performKeyEquivalent(with: event) }
        let action: Selector
        switch event.charactersIgnoringModifiers {
        case "a": action = #selector(NSText.selectAll(_:))
        case "c": action = #selector(NSText.copy(_:))
        case "v": action = #selector(NSText.paste(_:))
        case "x": action = #selector(NSText.cut(_:))
        case "w":
            cancel?()
            return true
        default: return super.performKeyEquivalent(with: event)
        }
        return firstResponder?.tryToPerform(action, with: nil) ?? false
    }
}

private final class PickerRow: NSTableRowView {
    /// The table never has the focus, which would make the selection grey.
    override var isEmphasized: Bool {
        get { true }
        set {}
    }

    override func drawSelection(in dirtyRect: NSRect) {
        NSColor.selectedContentBackgroundColor.setFill()
        NSBezierPath(roundedRect: bounds.insetBy(dx: 8, dy: 0), xRadius: 8, yRadius: 8).fill()
    }
}

private final class PickerCell: NSTableCellView {
    private let title = NSTextField(labelWithString: "")
    private let subtitle = NSTextField(labelWithString: "")

    init(identifier: NSUserInterfaceItemIdentifier) {
        super.init(frame: .zero)
        self.identifier = identifier

        title.font = .systemFont(ofSize: 14)
        subtitle.font = .systemFont(ofSize: 11)
        subtitle.textColor = .secondaryLabelColor
        for label in [title, subtitle] {
            label.lineBreakMode = .byTruncatingTail
            label.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        }

        let stack = NSStackView(views: [title, subtitle])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 1
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 20),
            stack.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor, constant: -20),
            stack.centerYAnchor.constraint(equalTo: centerYAnchor),
        ])
    }

    required init?(coder: NSCoder) { nil }

    func show(_ item: PickerItem) {
        title.stringValue = item.title
        subtitle.stringValue = item.subtitle ?? ""
        subtitle.isHidden = item.subtitle == nil
    }
}
