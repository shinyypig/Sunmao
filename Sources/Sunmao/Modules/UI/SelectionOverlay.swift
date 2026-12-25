import AppKit

/// The interactive screenshot selection: the screen dims, the window under
/// the pointer lights up, a click chooses that window and a drag chooses a
/// rectangle. Escape or a right click cancels. This is how the common
/// screenshot tools work, so it needs no explanation on screen.
///
/// All of it runs on the main thread. Rectangles are in the global display
/// coordinate space of CoreGraphics: points, origin top left, y down.
@MainActor
final class SelectionOverlay {
    enum Choice: Equatable {
        case window(CGWindowID)
        case region(CGRect)
    }

    /// A window the pointer can pick.
    struct Candidate: Equatable {
        let id: CGWindowID
        let frame: CGRect
    }

    private static var current: SelectionOverlay?

    /// Shows the overlay. `completion` is called once, on the main thread,
    /// with the choice or nil when the user cancelled.
    static func present(completion: @escaping (Choice?) -> Void) {
        current?.finish(nil)
        let info = CGWindowListCopyWindowInfo(
            [.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []
        let overlay = SelectionOverlay(
            candidates: candidates(from: info, ownPID: ProcessInfo.processInfo.processIdentifier),
            completion: completion)
        current = overlay
        overlay.show()
    }

    /// Takes the overlay off the screen as if the user had cancelled.
    static func dismiss() {
        current?.finish(nil)
    }

    // MARK: Pure logic

    /// The windows worth offering, front to back as the system lists them:
    /// ordinary application windows that are visible and not tiny.
    nonisolated static func candidates(from info: [[String: Any]], ownPID: pid_t) -> [Candidate] {
        info.compactMap { window in
            guard (window[kCGWindowLayer as String] as? Int) == 0,
                  (window[kCGWindowAlpha as String] as? Double ?? 1) > 0.01,
                  (window[kCGWindowOwnerPID as String] as? pid_t) != ownPID,
                  let id = window[kCGWindowNumber as String] as? CGWindowID,
                  let bounds = window[kCGWindowBounds as String] as? NSDictionary,
                  let frame = CGRect(dictionaryRepresentation: bounds),
                  frame.width >= 40, frame.height >= 40
            else { return nil }
            return Candidate(id: id, frame: frame)
        }
    }

    /// The frontmost candidate under a point.
    nonisolated static func hit(_ point: CGPoint, in candidates: [Candidate]) -> Candidate? {
        candidates.first { $0.frame.contains(point) }
    }

    /// Movement below this is a click, not a drag.
    nonisolated static let dragThreshold: CGFloat = 4

    // MARK: State

    private let candidates: [Candidate]
    private var completion: ((Choice?) -> Void)?
    private var panels: [OverlayPanel] = []
    private var monitors: [Any] = []

    private var hovered: Candidate?
    private var dragStart: CGPoint?
    private var dragRect: CGRect?

    /// What is lit up right now.
    fileprivate var highlight: CGRect? { dragRect ?? hovered?.frame }
    private var isDragging: Bool { dragRect != nil }

    private init(candidates: [Candidate], completion: @escaping (Choice?) -> Void) {
        self.candidates = candidates
        self.completion = completion
    }

    private func show() {
        for screen in NSScreen.screens {
            guard let number = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber
            else { continue }
            let panel = OverlayPanel(
                contentRect: screen.frame, styleMask: [.borderless, .nonactivatingPanel],
                backing: .buffered, defer: false)
            panel.level = .screenSaver
            panel.isOpaque = false
            panel.backgroundColor = .clear
            panel.hasShadow = false
            // Set explicitly: otherwise clicks fall through transparent parts.
            panel.ignoresMouseEvents = false
            panel.acceptsMouseMovedEvents = true
            panel.hidesOnDeactivate = false
            panel.isReleasedWhenClosed = false
            panel.animationBehavior = .none
            panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]

            let view = OverlayView(frame: NSRect(origin: .zero, size: screen.frame.size))
            view.overlay = self
            view.screenFrame = CGDisplayBounds(number.uint32Value)
            panel.contentView = view
            panel.setFrame(screen.frame, display: true)
            panel.orderFrontRegardless()
            panels.append(panel)
        }

        // Key without activating Sunmao, so the user's app stays in front.
        let pointer = CGEvent(source: nil)?.location ?? .zero
        let underPointer = panels.first { ($0.contentView as? OverlayView)?.screenFrame.contains(pointer) == true }
        (underPointer ?? panels.first)?.makeKey()
        moved(to: pointer)

        // Escape must work even if the panel did not get the keyboard.
        let cancelOnEscape: (NSEvent) -> Void = { [weak self] event in
            if event.keyCode == 53 { self?.finish(nil) }
        }
        if let monitor = NSEvent.addGlobalMonitorForEvents(matching: .keyDown, handler: cancelOnEscape) {
            monitors.append(monitor)
        }
        if let monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown, handler: { event in
            cancelOnEscape(event)
            return event.keyCode == 53 ? nil : event
        }) {
            monitors.append(monitor)
        }
    }

    // MARK: Pointer, in global coordinates

    fileprivate func moved(to point: CGPoint) {
        guard dragStart == nil else { return }
        let candidate = Self.hit(point, in: candidates)
        guard candidate != hovered else { return }
        hovered = candidate
        redraw()
    }

    fileprivate func pressed(at point: CGPoint) {
        dragStart = point
    }

    fileprivate func dragged(to point: CGPoint) {
        guard let start = dragStart else { return }
        guard isDragging || hypot(point.x - start.x, point.y - start.y) >= Self.dragThreshold else { return }
        dragRect = CGRect(
            x: min(start.x, point.x), y: min(start.y, point.y),
            width: abs(point.x - start.x), height: abs(point.y - start.y))
        redraw()
    }

    fileprivate func released() {
        defer { dragStart = nil }
        if let rect = dragRect {
            dragRect = nil
            if rect.width >= 2, rect.height >= 2 {
                finish(.region(rect))
            } else {
                redraw()
            }
        } else if let hovered {
            finish(.window(hovered.id))
        }
        // A click on the bare desktop chooses nothing; the overlay stays.
    }

    fileprivate func cancel() {
        finish(nil)
    }

    private func redraw() {
        for panel in panels { panel.contentView?.needsDisplay = true }
    }

    private func finish(_ choice: Choice?) {
        guard let completion else { return }
        self.completion = nil
        for monitor in monitors { NSEvent.removeMonitor(monitor) }
        monitors.removeAll()
        for panel in panels { panel.orderOut(nil) }
        panels.removeAll()
        if Self.current === self { Self.current = nil }
        completion(choice)
    }
}

/// A borderless panel does not take the keyboard unless it says it can.
private final class OverlayPanel: NSPanel {
    override var canBecomeKey: Bool { true }
}

/// Draws the dimmed screen with the lit rectangle, and turns mouse events
/// into global coordinates.
final class OverlayView: NSView {
    weak var overlay: SelectionOverlay?
    /// This screen in global coordinates.
    var screenFrame = CGRect.zero

    // Top left origin, like the global space, so a point only needs shifting.
    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(
            rect: .zero, options: [.mouseMoved, .activeAlways, .inVisibleRect, .cursorUpdate],
            owner: self, userInfo: nil))
    }

    override func cursorUpdate(with event: NSEvent) { NSCursor.crosshair.set() }

    private func global(_ event: NSEvent) -> CGPoint {
        let local = convert(event.locationInWindow, from: nil)
        return CGPoint(x: screenFrame.minX + local.x, y: screenFrame.minY + local.y)
    }

    override func mouseMoved(with event: NSEvent) {
        NSCursor.crosshair.set()
        MainActor.assumeIsolated { overlay?.moved(to: global(event)) }
    }

    override func mouseDown(with event: NSEvent) {
        MainActor.assumeIsolated { overlay?.pressed(at: global(event)) }
    }

    override func mouseDragged(with event: NSEvent) {
        MainActor.assumeIsolated { overlay?.dragged(to: global(event)) }
    }

    override func mouseUp(with event: NSEvent) {
        MainActor.assumeIsolated { overlay?.released() }
    }

    override func rightMouseDown(with event: NSEvent) {
        MainActor.assumeIsolated { overlay?.cancel() }
    }

    override func keyDown(with event: NSEvent) {
        // Escape is handled by the overlay's monitors. Swallow the rest, so
        // typing does not beep.
    }

    override func draw(_ dirtyRect: NSRect) {
        let highlight = MainActor.assumeIsolated { overlay?.highlight }
        Self.draw(in: bounds, highlight: highlight?.offsetBy(dx: -screenFrame.minX, dy: -screenFrame.minY))
    }

    /// The whole picture, in the view's flipped coordinates.
    static func draw(in bounds: CGRect, highlight: CGRect?) {
        NSColor.black.withAlphaComponent(0.35).setFill()
        bounds.fill()

        guard let full = highlight, full.intersects(bounds) else { return }
        let lit = full.intersection(bounds)

        // Punch the lit rectangle out of the dimming.
        NSColor.clear.setFill()
        lit.fill(using: .copy)

        let border = NSBezierPath(rect: lit.insetBy(dx: 1, dy: 1))
        border.lineWidth = 2
        NSColor.controlAccentColor.setStroke()
        border.stroke()

        // The size, in points, of what will be captured.
        let text = "\(Int(full.width.rounded())) × \(Int(full.height.rounded()))" as NSString
        let attributes: [NSAttributedString.Key: Any] = [
            .font: NSFont.monospacedDigitSystemFont(ofSize: 11, weight: .medium),
            .foregroundColor: NSColor.white,
        ]
        let size = text.size(withAttributes: attributes)
        let pill = CGSize(width: size.width + 12, height: size.height + 6)
        // Above the top left corner; inside when there is no room above.
        var origin = CGPoint(x: lit.minX, y: lit.minY - pill.height - 4)
        if origin.y < bounds.minY + 2 { origin.y = lit.minY + 6; origin.x += 6 }
        origin.x = min(origin.x, bounds.maxX - pill.width - 2)
        let pillRect = CGRect(origin: origin, size: pill)
        NSColor.black.withAlphaComponent(0.75).setFill()
        NSBezierPath(roundedRect: pillRect, xRadius: 5, yRadius: 5).fill()
        text.draw(at: CGPoint(x: pillRect.minX + 6, y: pillRect.minY + 3), withAttributes: attributes)
    }
}
