import AppKit
import SwiftUI

/// A strip of cards with search and filters on top.
struct ShelfView: View {
    static let height: CGFloat = 292

    @Bindable var model: ShelfModel
    let placeholder: String
    let choose: ([String], _ plain: Bool) -> Void
    let keepOpen: (Bool) -> Void

    static let label = Color(nsColor: .labelColor)
    static let secondary = Color(nsColor: .secondaryLabelColor)

    var body: some View {
        VStack(spacing: 12) {
            header.padding(.horizontal, 18)
            if model.visible.isEmpty {
                Text(model.items.isEmpty ? L("Nothing here yet") : L("No matches"))
                    .font(.system(size: 14))
                    .foregroundStyle(Self.secondary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                cards
            }
        }
        .padding(.top, 14)
        .padding(.bottom, 16)
    }

    private var header: some View {
        HStack(spacing: 14) {
            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass").foregroundStyle(Self.secondary)
                ShelfSearchField(text: $model.query, placeholder: placeholder)
            }
            .padding(.horizontal, 10)
            .frame(width: 260, height: 30)
            .background(Self.label.opacity(0.07), in: Capsule())

            HStack(spacing: 4) {
                ForEach(ShelfModel.Filter.allCases, id: \.self) { filter in
                    let isSelected = model.filter == filter
                    Button { model.filter = filter } label: {
                        Text(filter.label)
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(isSelected ? .white : Self.label)
                            .padding(.horizontal, 11)
                            .frame(height: 26)
                            .background(isSelected ? Color.accentColor : .clear, in: Capsule())
                            .contentShape(Capsule())
                    }
                    .accessibilityAddTraits(isSelected ? .isSelected : [])
                }
            }
            // The empty part of the bar moves a shelf that stays open.
            WindowDragArea().frame(maxWidth: .infinity, maxHeight: 30)
            if !model.marks.isEmpty {
                Button { choose(model.marks, NSEvent.modifierFlags.contains(.shift)) } label: {
                    Text(model.marks.count == 1 ? L("Paste 1 Item") : L("Paste %@ Items", "\(model.marks.count)"))
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 11)
                        .frame(height: 26)
                        .background(Color.accentColor, in: Capsule())
                        .contentShape(Capsule())
                }
            }
            if model.canStayOpen {
                Button { keepOpen(!model.staysOpen) } label: {
                    Label(L("Keep Open"), systemImage: model.staysOpen ? "pin.fill" : "pin")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(model.staysOpen ? .white : Self.secondary)
                        .padding(.horizontal, 11)
                        .frame(height: 26)
                        .background(model.staysOpen ? Color.orange : .clear, in: Capsule())
                        .contentShape(Capsule())
                }
                .help(L("Stay open after pasting. Drag the empty part of this bar to move it."))
                .accessibilityAddTraits(model.staysOpen ? .isSelected : [])
            }
            Button(action: model.clear) {
                Text(model.confirmsClear ? L("Delete all but pinned?") : L("Clear"))
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(model.confirmsClear ? .white : Self.secondary)
                    .padding(.horizontal, 11)
                    .frame(height: 26)
                    .background(model.confirmsClear ? Color.red : .clear, in: Capsule())
                    .contentShape(Capsule())
            }
        }
        .buttonStyle(.plain)
    }

    private var cards: some View {
        ScrollViewReader { proxy in
            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(spacing: 12) {
                    ForEach(Array(model.visible.enumerated()), id: \.element.id) { index, item in
                        ShelfCard(
                            item: item, number: index < 9 ? index + 1 : nil,
                            isSelected: model.selection == item.id, isHovered: model.hovered == item.id,
                            mark: model.marks.firstIndex(of: item.id).map { $0 + 1 },
                            thumbnail: model.thumbnails[item.id],
                            pin: { model.togglePin(item.id) }, remove: { model.remove(item.id) }
                        )
                        .onTapGesture {
                            let modifiers = NSEvent.modifierFlags
                            // Once some are marked, clicks go on marking.
                            if modifiers.contains(.command) || !model.marks.isEmpty {
                                model.toggleMark(item.id)
                            } else {
                                choose([item.id], modifiers.contains(.shift))
                            }
                        }
                        .onHover { inside in
                            if inside { model.hovered = item.id } else if model.hovered == item.id { model.hovered = nil }
                        }
                        .onAppear { model.loadThumbnail(item) }
                    }
                }
                .padding(.horizontal, 18)
                .padding(.vertical, 3)
            }
            .onChange(of: model.selection) { _, id in
                withAnimation(.easeOut(duration: 0.15)) { proxy.scrollTo(id) }
            }
            // The selection can stay the same card, which is elsewhere now.
            .onChange(of: model.query) { proxy.scrollTo(model.selection) }
            .onChange(of: model.filter) { proxy.scrollTo(model.selection) }
        }
    }
}

private struct ShelfCard: View {
    let item: ShelfItem
    /// Position for Command and a digit.
    let number: Int?
    let isSelected: Bool
    let isHovered: Bool
    /// Its place among the marked ones.
    let mark: Int?
    let thumbnail: NSImage?
    let pin: () -> Void
    let remove: () -> Void

    private var shape: RoundedRectangle { RoundedRectangle(cornerRadius: 12, style: .continuous) }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            header
            content.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading).clipped()
            footer
        }
        .padding(11)
        .frame(width: 214)
        .frame(maxHeight: .infinity)
        .background(Color(nsColor: .controlBackgroundColor).opacity(0.85), in: shape)
        .overlay(shape.strokeBorder(
            isSelected ? Color.accentColor : ShelfView.label.opacity(0.12), lineWidth: isSelected ? 3 : 1))
        .overlay(alignment: .bottomTrailing) {
            if let mark {
                Text("\(mark)")
                    .font(.system(size: 13, weight: .bold).monospacedDigit())
                    .foregroundStyle(.white)
                    .frame(minWidth: 26, minHeight: 26)
                    .background(Color.accentColor, in: Capsule())
                    .padding(8)
            }
        }
        .contentShape(shape)
        .accessibilityElement(children: .combine)
    }

    private var header: some View {
        HStack(spacing: 6) {
            if let icon = AppIcons.icon(for: item.bundleId) {
                Image(nsImage: icon).resizable().frame(width: 18, height: 18)
            }
            Text(item.app ?? L("Unknown app"))
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(ShelfView.secondary)
                .lineLimit(1)
            Spacer(minLength: 2)
            if isHovered {
                button("trash", L("Delete"), ShelfView.secondary, remove)
            }
            if isHovered || item.isPinned {
                button(item.isPinned ? "pin.fill" : "pin", item.isPinned ? L("Unpin") : L("Pin"),
                       item.isPinned ? .orange : ShelfView.secondary, pin)
            }
        }
        .frame(height: 18)
    }

    private func button(_ symbol: String, _ label: String, _ color: Color, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(color)
                .frame(width: 20, height: 18)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(label)
        .accessibilityLabel(label)
    }

    @ViewBuilder
    private var content: some View {
        switch item.kind {
        case .text:
            Text(item.text.prefix(600).trimmingCharacters(in: .whitespacesAndNewlines))
                .font(.system(size: 12))
                .foregroundStyle(ShelfView.label)
        case .image:
            if let thumbnail {
                Image(nsImage: thumbnail).resizable().scaledToFit()
                    .clipShape(RoundedRectangle(cornerRadius: 5))
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                Image(systemName: "photo").font(.system(size: 30)).foregroundStyle(ShelfView.secondary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        case .files:
            VStack(alignment: .leading, spacing: 5) {
                ForEach(Array(item.files.prefix(5).enumerated()), id: \.offset) { _, path in
                    HStack(spacing: 6) {
                        Image(nsImage: NSWorkspace.shared.icon(forFile: path)).resizable().frame(width: 18, height: 18)
                        Text((path as NSString).lastPathComponent)
                            .font(.system(size: 12))
                            .foregroundStyle(ShelfView.label)
                            .lineLimit(1)
                            .truncationMode(.middle)
                    }
                }
            }
        }
    }

    private var footer: some View {
        HStack(spacing: 4) {
            Text([detail, age].compactMap { $0 }.joined(separator: " · "))
                .lineLimit(1)
            Spacer(minLength: 2)
            if item.imageText?.isEmpty == false {
                Image(systemName: "text.viewfinder").help(L("Contains text. Hold Shift while choosing to paste it."))
            }
            if let number, mark == nil { Text("⌘\(number)") }
        }
        .font(.system(size: 10).monospacedDigit())
        .foregroundStyle(ShelfView.secondary)
    }

    private var detail: String? {
        switch item.kind {
        case .text:
            let count = item.length ?? item.text.count
            return count == 1 ? L("1 character") : L("%@ characters", "\(count)")
        case .image:
            return item.width.flatMap { width in item.height.map { "\(width) × \($0)" } }
        case .files:
            return item.files.count == 1 ? L("1 file") : L("%@ files", "\(item.files.count)")
        }
    }

    private var age: String? {
        guard let date = item.date else { return nil }
        let seconds = max(Date().timeIntervalSince(date), 0)
        switch seconds {
        case ..<60: return L("now")
        case ..<3600: return L("%@m", "\(Int(seconds / 60))")
        case ..<86400: return L("%@h", "\(Int(seconds / 3600))")
        default: return L("%@d", "\(Int(seconds / 86400))")
        }
    }
}

@MainActor
enum AppIcons {
    private static var cache: [String: NSImage] = [:]

    static func forget() { cache.removeAll() }

    static func icon(for bundleId: String?) -> NSImage? {
        guard let bundleId else { return nil }
        if let known = cache[bundleId] { return known }
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleId) else { return nil }
        let icon = NSWorkspace.shared.icon(forFile: url.path)
        cache[bundleId] = icon
        return icon
    }
}

/// Moves the window when dragged.
private struct WindowDragArea: NSViewRepresentable {
    final class DragView: NSView {
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
        override func mouseDown(with event: NSEvent) {
            if (window as? ShelfKeyPanel)?.canBeDragged == true { window?.performDrag(with: event) }
        }
    }

    func makeNSView(context: Context) -> DragView { DragView() }
    func updateNSView(_ view: DragView, context: Context) {}
}

/// An AppKit field, because the panel has to find it to give it the keyboard.
struct ShelfSearchField: NSViewRepresentable {
    @Binding var text: String
    let placeholder: String

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeNSView(context: Context) -> NSTextField {
        let field = NSTextField()
        field.isBordered = false
        field.drawsBackground = false
        field.focusRingType = .none
        field.font = .systemFont(ofSize: 13)
        field.placeholderString = placeholder
        field.usesSingleLineMode = true
        field.cell?.isScrollable = true
        field.delegate = context.coordinator
        return field
    }

    func updateNSView(_ field: NSTextField, context: Context) {
        context.coordinator.parent = self
        if field.stringValue != text { field.stringValue = text }
    }

    final class Coordinator: NSObject, NSTextFieldDelegate {
        var parent: ShelfSearchField
        init(_ parent: ShelfSearchField) { self.parent = parent }

        func controlTextDidChange(_ notification: Notification) {
            guard let field = notification.object as? NSTextField else { return }
            parent.text = field.stringValue
        }
    }
}
