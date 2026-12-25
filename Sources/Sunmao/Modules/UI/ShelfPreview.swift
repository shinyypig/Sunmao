import AppKit

/// The full content of one card, above the shelf, like Quick Look. It never
/// takes the keyboard, which stays with the shelf.
@MainActor
final class ShelfPreview {
    private let panel = PreviewPanel(
        contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
    private static let maxCharacters = 200_000

    init() {
        panel.configureOverlay(level: .statusBar)
    }

    func show(_ item: ShelfItem, clips: ClipStore, above shelf: NSWindow) {
        guard let screen = shelf.screen ?? NSScreen.main else { return }
        let gap: CGFloat = 12
        // Above the shelf, or below it if that was dragged to the top.
        let above = screen.visibleFrame.maxY - shelf.frame.maxY, below = shelf.frame.minY - screen.visibleFrame.minY
        let room = CGSize(width: min(860, screen.visibleFrame.width - 2 * gap), height: max(above, below) - 2 * gap)
        guard room.height > 80 else { return }

        let content = Self.content(item, clips: clips, room: room)
        let size = content.frame.size
        let background = NSVisualEffectView.rounded(material: .hudWindow, radius: 16)
        background.frame = CGRect(origin: .zero, size: size)
        background.addSubview(content)
        panel.contentView = background
        panel.setFrame(CGRect(
            x: min(max(shelf.frame.midX - size.width / 2, screen.visibleFrame.minX + gap),
                   screen.visibleFrame.maxX - size.width - gap),
            y: above >= below ? shelf.frame.maxY + gap : shelf.frame.minY - gap - size.height,
            width: size.width, height: size.height), display: true)
        panel.invalidateShadow()
        if panel.parent == nil { shelf.addChildWindow(panel, ordered: .above) }
    }

    func hide() {
        panel.parent?.removeChildWindow(panel)
        panel.orderOut(nil)
    }

    /// A view of the size it wants to be, at most `room`.
    static func content(_ item: ShelfItem, clips: ClipStore, room: CGSize) -> NSView {
        let contents = item.clip.flatMap(clips.contents)
        let padding: CGFloat = 14

        if item.kind == .image, let data = contents?.items.first?[NSPasteboard.PasteboardType.png.rawValue],
           let image = NSImage(data: data), image.size.width > 0, image.size.height > 0 {
            let fit = min(1, (room.width - 2 * padding) / image.size.width, (room.height - 2 * padding) / image.size.height)
            let size = CGSize(width: image.size.width * fit, height: image.size.height * fit)
            let view = NSImageView(image: image)
            view.imageScaling = .scaleProportionallyUpOrDown
            let holder = NSView(frame: CGRect(
                x: 0, y: 0, width: max(size.width, 60) + 2 * padding, height: max(size.height, 60) + 2 * padding))
            view.frame = holder.bounds.insetBy(dx: padding, dy: padding)
            holder.addSubview(view)
            return holder
        }

        let text: String = switch item.kind {
        case .files: item.files.joined(separator: "\n")
        case .image: L("The picture is no longer available.")
        case .text: contents?.text ?? item.text
        }
        let scroll = NSTextView.scrollableTextView()
        guard let view = scroll.documentView as? NSTextView else { return scroll }
        view.isEditable = false
        view.isSelectable = false
        view.drawsBackground = false
        view.textContainerInset = NSSize(width: padding - 5, height: padding)
        view.string = String(text.prefix(maxCharacters))
        view.font = .systemFont(ofSize: 13)
        view.textColor = .labelColor
        scroll.drawsBackground = false
        scroll.scrollerStyle = .overlay

        // Long texts fill the room anyway; no need to measure all of them.
        let measured = (String(text.prefix(20_000)) as NSString).boundingRect(
            with: CGSize(width: room.width - 2 * padding, height: .greatestFiniteMagnitude),
            options: [.usesLineFragmentOrigin, .usesFontLeading],
            attributes: [.font: NSFont.systemFont(ofSize: 13)])
        scroll.frame = CGRect(
            x: 0, y: 0, width: min(max(ceil(measured.width) + 2 * padding + 4, 320), room.width),
            height: min(max(ceil(measured.height) + 2 * padding + 4, 80), room.height))
        return scroll
    }
}

private final class PreviewPanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}
