import AppKit
import SwiftUI

/// What is being drawn on the screenshot, shared by canvas and toolbar.
@MainActor
@Observable
final class ScreenshotEditorModel {
    static let colors: [NSColor] = [.systemRed, .systemYellow, .systemBlue, .black, .white]

    /// Nil at first: then a double click still copies.
    var tool: AnnotationTool?
    var color = ScreenshotEditorModel.colors[0]
    var size = AnnotationSize.medium
    var annotations: [Annotation] = []
}

/// Lies exactly over the captured picture and draws the annotations.
final class AnnotationCanvas: NSView, NSTextFieldDelegate {
    private let model: ScreenshotEditorModel
    private var image: CGImage
    private var pixelated: [AnnotationSize: NSImage] = [:]
    private var current: Annotation?
    private var field: NSTextField?

    init(frame: CGRect, image: CGImage, model: ScreenshotEditorModel) {
        self.model = model
        self.image = image
        super.init(frame: frame)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not used") }

    override var isFlipped: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    /// Shows another part of the screen. What was drawn stays where it is on
    /// the screen, also if that is now outside.
    func move(to frame: CGRect, image: CGImage) {
        let shift = CGPoint(x: self.frame.minX - frame.minX, y: self.frame.minY - frame.minY)
        for index in model.annotations.indices {
            model.annotations[index].points = model.annotations[index].points.map {
                CGPoint(x: $0.x + shift.x, y: $0.y + shift.y)
            }
        }
        self.frame = frame
        self.image = image
        pixelated.removeAll()
        needsDisplay = true
    }

    override func draw(_ dirtyRect: NSRect) {
        // Views do not clip by themselves, but the exported picture ends here.
        bounds.clip()
        for annotation in model.annotations + (current.map { [$0] } ?? []) {
            annotation.draw(pixelated: blocks)
        }
    }

    /// Kept, because it is drawn again with every move of the pointer.
    private func blocks(_ size: AnnotationSize) -> NSImage? {
        if let known = pixelated[size] { return known }
        let made = ScreenshotRenderer.pixelated(image, size: bounds.size, block: size.blockSize)
        pixelated[size] = made
        return made
    }

    // MARK: Drawing

    override func mouseDown(with event: NSEvent) {
        press(at: convert(event.locationInWindow, from: nil))
    }

    override func mouseDragged(with event: NSEvent) {
        drag(to: convert(event.locationInWindow, from: nil))
    }

    override func mouseUp(with event: NSEvent) {
        release()
    }

    func press(at point: CGPoint) {
        let wasTyping = field != nil
        commitText()
        guard let tool = model.tool else { return }
        if tool == .text {
            // A click outside the text being typed only ends it.
            if !wasTyping { beginText(at: point) }
        } else {
            current = Annotation(tool: tool, color: model.color, size: model.size, points: [point])
        }
    }

    func drag(to point: CGPoint) {
        guard var annotation = current, let start = annotation.points.first else { return }
        annotation.points = annotation.tool == .pen ? annotation.points + [point] : [start, point]
        current = annotation
        needsDisplay = true
    }

    func release() {
        if let current, !current.isEmpty { model.annotations.append(current) }
        current = nil
        needsDisplay = true
    }

    func undo() {
        if field != nil {
            discardText()
        } else if !model.annotations.isEmpty {
            model.annotations.removeLast()
        }
        needsDisplay = true
    }

    // MARK: Text

    var isTyping: Bool { field != nil }

    /// True while an input method is still composing.
    var isComposing: Bool {
        (field?.currentEditor() as? NSTextView)?.hasMarkedText() ?? false
    }

    private func beginText(at point: CGPoint) {
        let field = NSTextField(frame: CGRect(x: point.x, y: point.y, width: 0, height: 0))
        field.drawsBackground = false
        field.isBordered = false
        field.focusRingType = .none
        // One line that scrolls; by default it would wrap to one not shown.
        field.usesSingleLineMode = true
        field.cell?.wraps = false
        field.cell?.isScrollable = true
        field.placeholderString = L("Text")
        field.delegate = self
        addSubview(field)
        self.field = field
        restyleText()
        window?.makeKey()
        window?.makeFirstResponder(field)
    }

    /// Gives the text being typed the chosen color and size.
    func restyleText() {
        guard let field else { return }
        let height = ceil(model.size.font.boundingRectForFont.height) + 4
        field.font = model.size.font
        field.textColor = model.color
        (field.currentEditor() as? NSTextView)?.insertionPointColor = model.color
        // Grows and shrinks around the line it was started on.
        field.frame = CGRect(
            x: field.frame.minX, y: field.frame.midY - height / 2,
            width: max(bounds.maxX - field.frame.minX, 120), height: height)
    }

    /// Return ends the text.
    func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
        guard selector == #selector(NSResponder.insertNewline(_:)) else { return false }
        commitText()
        return true
    }

    /// Turns the text being typed into an annotation.
    func commitText() {
        guard let field else { return }
        self.field = nil
        let width = (field.stringValue as NSString).size(withAttributes: [.font: model.size.font]).width
        // Text fields draw their text 2 points in from the edge. Longer text
        // than fits there starts further left, or it would be cut off.
        let x = max(min(field.frame.minX + 2, bounds.maxX - width - 4), 0)
        let annotation = Annotation(
            tool: .text, color: model.color, size: model.size, points: [CGPoint(x: x, y: field.frame.minY)],
            text: field.stringValue)
        field.removeFromSuperview()
        if !annotation.isEmpty { model.annotations.append(annotation) }
        needsDisplay = true
    }

    func discardText() {
        field?.removeFromSuperview()
        field = nil
    }
}

/// Tools, sizes, colors, undo, and the two ways to finish.
struct ScreenshotToolbar: View {
    let model: ScreenshotEditorModel
    /// Color or size changed.
    let restyle: () -> Void
    let undo: () -> Void
    let save: () -> Void
    let copy: () -> Void

    private static let label = Color(nsColor: .labelColor)

    var body: some View {
        HStack(spacing: 4) {
            ForEach(AnnotationTool.allCases, id: \.self) { tool in
                let isSelected = model.tool == tool
                Button { model.tool = isSelected ? nil : tool } label: {
                    glyph(tool.symbolName)
                        .foregroundStyle(isSelected ? .white : Self.label)
                        .background(isSelected ? Color.accentColor : .clear, in: RoundedRectangle(cornerRadius: 6))
                }
                .help(tool.label)
                .accessibilityLabel(tool.label)
            }
            divider
            ForEach(AnnotationSize.allCases, id: \.self) { size in
                Button { model.size = size; restyle() } label: {
                    Circle()
                        .fill(model.size == size ? Color.accentColor : Self.label.opacity(0.45))
                        .frame(width: 4 + size.lineWidth, height: 4 + size.lineWidth)
                        .frame(width: 20, height: 26)
                        .contentShape(Rectangle())
                }
                .help(size.label)
                .accessibilityLabel(size.label)
                .accessibilityAddTraits(model.size == size ? .isSelected : [])
            }
            divider
            ForEach(ScreenshotEditorModel.colors, id: \.self) { color in
                Button { model.color = color; restyle() } label: {
                    Circle()
                        .fill(Color(nsColor: color))
                        .overlay(Circle().stroke(Self.label.opacity(0.25), lineWidth: 1))
                        .frame(width: 14, height: 14)
                        .padding(3)
                        .overlay(Circle().stroke(model.color == color ? Color.accentColor : .clear, lineWidth: 2))
                        .contentShape(Circle())
                }
                .accessibilityLabel(color.accessibilityName)
            }
            divider
            Button(action: undo) { glyph("arrow.uturn.backward").foregroundStyle(Self.label) }
                .help(L("Undo"))
                .accessibilityLabel(L("Undo"))
            divider
            Button(action: save) { finish(L("Save"), "square.and.arrow.down", filled: false) }
            Button(action: copy) { finish(L("Copy"), "doc.on.doc", filled: true) }
        }
        .buttonStyle(.plain)
        .padding(6)
        .background(Color(nsColor: .windowBackgroundColor), in: RoundedRectangle(cornerRadius: 10))
        .overlay(RoundedRectangle(cornerRadius: 10).stroke(Self.label.opacity(0.15), lineWidth: 1))
        .fixedSize()
    }

    private func glyph(_ symbol: String) -> some View {
        Image(systemName: symbol)
            .font(.system(size: 14))
            .frame(width: 28, height: 26)
            .contentShape(Rectangle())
    }

    private var divider: some View {
        Rectangle().fill(Self.label.opacity(0.15)).frame(width: 1, height: 18).padding(.horizontal, 3)
    }

    private func finish(_ title: String, _ symbol: String, filled: Bool) -> some View {
        Label(title, systemImage: symbol)
            .font(.system(size: 12, weight: .medium))
            .foregroundStyle(filled ? .white : Self.label)
            .padding(.horizontal, 9)
            .frame(height: 26)
            .background(filled ? Color.accentColor : Self.label.opacity(0.08), in: RoundedRectangle(cornerRadius: 6))
            .contentShape(Rectangle())
    }
}

/// Reacts to the first click even if the overlay is not the key window.
final class ToolbarHostingView: NSHostingView<ScreenshotToolbar> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}
