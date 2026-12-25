import AppKit

/// The interactive screenshot selection. The screen freezes and dims, and
/// the window under the pointer lights up, or the whole display where there
/// is none. A click chooses that, a drag chooses a rectangle.
///
/// With `edits`, the choice then stays on screen with a toolbar to draw on
/// it and to save or copy it, and a double click copies at once. The first
/// click opens the editor without waiting to see whether a second follows;
/// the second one then simply finishes.
///
/// A right click goes one step back, Escape cancels.
///
/// All of it runs on the main thread. Rectangles are in the global display
/// coordinate space of CoreGraphics: points, origin top left, y down.
@MainActor
final class SelectionOverlay {
    enum Action: String {
        case copy, save
    }

    struct Result {
        let image: CGImage
        /// Pixels per point.
        let scale: CGFloat
        let action: Action
        let isWindow: Bool
    }

    /// A window the pointer can pick.
    struct Candidate: Equatable {
        let id: CGWindowID
        let frame: CGRect
    }

    enum Stage {
        case selecting
        /// Chosen; the picture of the window is being taken.
        case loading
        case editing
    }

    private static var current: SelectionOverlay?

    /// Shows the overlay. `completion` is called once, on the main thread,
    /// with the result or nil when the user cancelled.
    static func present(_ grabber: ScreenGrabber, edits: Bool, owner: UUID? = nil, completion: @escaping (Result?) -> Void) {
        current?.finish(nil)
        let info = CGWindowListCopyWindowInfo(
            [.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []
        let overlay = SelectionOverlay(
            grabber: grabber,
            candidates: candidates(from: info),
            edits: edits, completion: completion)
        current = overlay
        overlay.owner = owner
        overlay.show()
    }

    /// Takes the overlay off the screen as if the user had cancelled.
    static func dismiss(owner: UUID) {
        guard let current, current.owner == owner else { return }
        current.finish(nil)
    }

    // MARK: Pure logic

    /// The windows worth offering, front to back as the system lists them:
    /// ordinary application windows that are visible and not tiny. Sunmao's own
    /// settings window counts; the overlay is not up yet when they are listed.
    nonisolated static func candidates(from info: [[String: Any]]) -> [Candidate] {
        info.compactMap { window in
            func number(_ key: CFString) -> NSNumber? { window[key as String] as? NSNumber }
            guard number(kCGWindowLayer)?.intValue == 0,
                  (number(kCGWindowAlpha)?.doubleValue ?? 1) > 0.01,
                  let id = number(kCGWindowNumber)?.uint32Value,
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

    /// Where the toolbar goes: below the selection's right end, else above
    /// it, else inside its bottom right corner. Always within `bounds`.
    nonisolated static func toolbarOrigin(_ size: CGSize, selection: CGRect, in bounds: CGRect) -> CGPoint {
        let gap: CGFloat = 8
        let visible = selection.intersection(bounds)
        var y = visible.maxY + gap
        if y + size.height > bounds.maxY - gap { y = visible.minY - gap - size.height }
        if y < bounds.minY + gap { y = visible.maxY - gap - size.height }
        let x = min(visible.maxX, bounds.maxX - gap) - size.width
        return CGPoint(x: max(x, bounds.minX + gap), y: max(y, bounds.minY + gap))
    }

    /// Movement below this is a click, not a drag.
    nonisolated static let dragThreshold: CGFloat = 4

    // MARK: State

    private let grabber: ScreenGrabber
    private let candidates: [Candidate]
    private let edits: Bool
    private var completion: ((Result?) -> Void)?
    private var panels: [OverlayPanel] = []
    private(set) var views: [OverlayView] = []
    private var monitors: [Any] = []

    private(set) var stage = Stage.selecting
    /// The display the pointer is on, or the selection was started on.
    private var display: ScreenGrabber.Display?
    private var owner: UUID?
    private var hovered: Candidate?
    private var dragStart: CGPoint?
    private var dragRect: CGRect?

    /// What was chosen, and when, by the clock of events.
    private var chosen: (frame: CGRect, isWindow: Bool)?
    private var chosenAt: TimeInterval = 0
    private var image: CGImage?
    private var copiesWhenLoaded = false
    /// Counts the choices, to tell a picture that comes too late.
    private var choices = 0
    private(set) var model = ScreenshotEditorModel()
    private var imageView: NSImageView?
    private(set) var canvas: AnnotationCanvas?
    private(set) var toolbar: ToolbarHostingView?

    /// What is lit up right now.
    var highlight: CGRect? { chosen?.frame ?? dragRect ?? hovered?.frame ?? display?.frame }

    init(
        grabber: ScreenGrabber, candidates: [Candidate], edits: Bool,
        completion: @escaping (Result?) -> Void
    ) {
        self.grabber = grabber
        self.candidates = candidates
        self.edits = edits
        self.completion = completion
        views = grabber.displays.map { OverlayView(display: $0, overlay: self) }
    }

    private func show() {
        for view in views {
            let screen = NSScreen.screens.first {
                ($0.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value
                    == view.display.id
            }
            guard let screen else { continue }
            let panel = OverlayPanel(
                contentRect: screen.frame, styleMask: [.borderless, .nonactivatingPanel],
                backing: .buffered, defer: false)
            panel.overlay = self
            panel.level = .screenSaver
            panel.backgroundColor = .black
            panel.hasShadow = false
            panel.acceptsMouseMovedEvents = true
            panel.hidesOnDeactivate = false
            panel.isReleasedWhenClosed = false
            panel.animationBehavior = .none
            panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
            panel.contentView = view
            panel.setFrame(screen.frame, display: true)
            panel.orderFrontRegardless()
            panels.append(panel)
        }
        guard !panels.isEmpty else { return finish(nil) }

        // Key without activating Sunmao, so the user's app stays in front.
        let pointer = CGEvent(source: nil)?.location ?? .zero
        (views.first { $0.display.frame.contains(pointer) }?.window ?? panels[0]).makeKey()
        moved(to: pointer)

        // Escape must work even if the panel did not get the keyboard.
        if let monitor = NSEvent.addGlobalMonitorForEvents(matching: .keyDown, handler: { [weak self] event in
            if event.keyCode == 53 { self?.escape() }
        }) {
            monitors.append(monitor)
        }
        if let monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown, handler: { [weak self] event in
            // An input method uses Escape to drop what is being composed.
            guard event.keyCode == 53, let self, self.canvas?.isComposing != true else { return event }
            self.escape()
            return nil
        }) {
            monitors.append(monitor)
        }
    }

    // MARK: Pointer, in global coordinates

    func moved(to point: CGPoint) {
        guard stage == .selecting, dragStart == nil else { return }
        let before = highlight
        hovered = Self.hit(point, in: candidates)
        display = grabber.displays.first { $0.frame.contains(point) } ?? display
        redraw(from: before)
    }

    func pressed(at point: CGPoint) {
        guard stage == .selecting else { return }
        moved(to: point)
        dragStart = point
    }

    func dragged(to point: CGPoint) {
        guard stage == .selecting, let start = dragStart, let display else { return }
        guard dragRect != nil || hypot(point.x - start.x, point.y - start.y) >= Self.dragThreshold else { return }
        let before = highlight
        // Stays on the display it began on: two displays can differ in scale.
        dragRect = CGRect(
            x: min(start.x, point.x), y: min(start.y, point.y),
            width: abs(point.x - start.x), height: abs(point.y - start.y)
        ).intersection(display.frame)
        redraw(from: before)
    }

    /// `time` is the event's timestamp.
    func released(at time: TimeInterval) {
        guard stage == .selecting, dragStart != nil, let display else { return }
        dragStart = nil
        chosenAt = time
        if let rect = dragRect {
            dragRect = nil
            guard rect.width >= 2, rect.height >= 2 else { return redraw(from: nil) }
            choose(rect.integral.intersection(display.frame))
        } else if let hovered {
            choose(hovered)
        } else {
            choose(display.frame)
        }
    }

    /// The second click of a double click, seen before any view gets it.
    /// Returns whether it was used.
    func doubleClicked(at time: TimeInterval, onToolbar: Bool) -> Bool {
        guard stage != .selecting else { return false }
        // The toolbar can open right under the pointer. The click that
        // follows the choice at once was not aimed at it.
        let followsChoice = time - chosenAt <= NSEvent.doubleClickInterval
        guard followsChoice || (model.tool == nil && !onToolbar) else { return false }
        if stage == .loading {
            copiesWhenLoaded = true
        } else {
            complete(.copy)
        }
        return true
    }

    func rightClicked() {
        if stage == .selecting { finish(nil) } else { backToSelecting() }
    }

    private func escape() {
        if let canvas, canvas.isTyping { canvas.discardText() } else { finish(nil) }
    }

    // MARK: Choosing

    private func choose(_ rect: CGRect) {
        chosen = (rect, false)
        loaded(display?.crop(rect))
    }

    private func choose(_ window: Candidate) {
        chosen = (window.frame, true)
        stage = .loading
        choices += 1
        let choice = choices
        Task { @MainActor in
            let picture = await grabber.window(window.id)
            guard stage == .loading, choice == choices, completion != nil else { return }
            // The window may have closed since the screen was frozen.
            if picture == nil, let display { chosen = (window.frame.intersection(display.frame), false) }
            loaded(picture ?? display?.crop(window.frame))
        }
    }

    private func loaded(_ picture: CGImage?) {
        guard let picture else { return finish(nil) }
        image = picture
        if !edits || copiesWhenLoaded {
            complete(.copy)
        } else {
            beginEditing(picture)
        }
    }

    private func complete(_ action: Action) {
        guard let image, let chosen else { return }
        canvas?.commitText()
        let flat = ScreenshotRenderer.flatten(image, size: chosen.frame.size, annotations: model.annotations)
        finish(Result(
            image: flat ?? image, scale: CGFloat(image.width) / chosen.frame.width,
            action: action, isWindow: chosen.isWindow))
    }

    // MARK: Editing

    private func beginEditing(_ picture: CGImage) {
        guard let chosen, let display, let view = views.first(where: { $0.display.id == display.id }) else { return }
        stage = .editing
        // Below the windows input methods show their candidates in, but
        // still above the menu bar and the Dock.
        for panel in panels { panel.level = NSWindow.Level(rawValue: NSWindow.Level.statusBar.rawValue + 1) }

        let frame = view.local(chosen.frame)
        let imageView = NSImageView(frame: frame)
        imageView.image = NSImage(cgImage: picture, size: frame.size)
        imageView.imageScaling = .scaleAxesIndependently
        view.addSubview(imageView)
        self.imageView = imageView

        let canvas = AnnotationCanvas(frame: frame, image: picture, model: model)
        view.addSubview(canvas)
        self.canvas = canvas

        let toolbar = ToolbarHostingView(rootView: ScreenshotToolbar(
            model: model,
            restyle: { [weak canvas] in canvas?.restyleText() },
            undo: { [weak canvas] in canvas?.undo() },
            save: { [weak self] in self?.complete(.save) },
            copy: { [weak self] in self?.complete(.copy) }))
        view.addSubview(toolbar)
        // Only in place does it know its final size.
        toolbar.layoutSubtreeIfNeeded()
        let size = toolbar.fittingSize
        toolbar.frame = CGRect(origin: Self.toolbarOrigin(size, selection: frame, in: view.bounds), size: size)
        self.toolbar = toolbar

        redraw(from: nil)
        view.window?.makeKey()
    }

    private func backToSelecting() {
        for view in [imageView, canvas, toolbar] as [NSView?] { view?.removeFromSuperview() }
        imageView = nil
        canvas = nil
        toolbar = nil
        image = nil
        chosen = nil
        copiesWhenLoaded = false
        model = ScreenshotEditorModel()
        stage = .selecting
        for panel in panels { panel.level = .screenSaver }
        redraw(from: nil)
        moved(to: CGEvent(source: nil)?.location ?? .zero)
    }

    /// The pointer over the editor says what a click would do.
    func cursor(at point: CGPoint, in view: OverlayView) -> NSCursor {
        guard stage == .editing else { return .crosshair }
        guard toolbar?.frame.contains(point) != true, canvas?.superview === view,
              canvas?.frame.contains(point) == true, let tool = model.tool
        else { return .arrow }
        return tool == .text ? .iBeam : .crosshair
    }

    // MARK: Drawing and ending

    /// Redraws what changed since `before` was lit; everything if nil.
    private func redraw(from before: CGRect?) {
        for view in views {
            guard let before, let now = highlight else { view.needsDisplay = true; continue }
            guard before != now else { continue }
            // Room for the border and the size label.
            view.setNeedsDisplay(view.local(before.union(now)).insetBy(dx: -120, dy: -40))
        }
    }

    private func finish(_ result: Result?) {
        guard let completion else { return }
        self.completion = nil
        for monitor in monitors { NSEvent.removeMonitor(monitor) }
        monitors.removeAll()
        for panel in panels { panel.orderOut(nil) }
        panels.removeAll()
        if Self.current === self { Self.current = nil }
        completion(result)
    }
}

/// A borderless panel does not take the keyboard unless it says it can.
private final class OverlayPanel: NSPanel {
    weak var overlay: SelectionOverlay?

    override var canBecomeKey: Bool { true }

    override func sendEvent(_ event: NSEvent) {
        if event.type == .leftMouseDown, event.clickCount == 2, let overlay {
            let point = contentView?.convert(event.locationInWindow, from: nil) ?? .zero
            let onToolbar = overlay.toolbar.map { $0.window === self && $0.frame.contains(point) } ?? false
            if overlay.doubleClicked(at: event.timestamp, onToolbar: onToolbar) { return }
        }
        super.sendEvent(event)
    }
}

/// One frozen, dimmed display. Turns mouse events into global coordinates.
final class OverlayView: NSView {
    let display: ScreenGrabber.Display
    private weak var overlay: SelectionOverlay?

    init(display: ScreenGrabber.Display, overlay: SelectionOverlay) {
        self.display = display
        self.overlay = overlay
        let bounds = CGRect(origin: .zero, size: display.frame.size)
        super.init(frame: bounds)
        let backdrop = NSImageView(frame: bounds)
        backdrop.image = NSImage(cgImage: display.image, size: bounds.size)
        backdrop.imageScaling = .scaleAxesIndependently
        addSubview(backdrop)
        addSubview(DimmingView(frame: bounds, owner: self))
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not used") }

    // Top left origin, like the global space, so a point only needs shifting.
    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { true }

    func local(_ rect: CGRect) -> CGRect { rect.offsetBy(dx: -display.frame.minX, dy: -display.frame.minY) }

    fileprivate var highlight: CGRect? {
        MainActor.assumeIsolated { overlay?.highlight }.map(local)
    }

    override var needsDisplay: Bool {
        didSet { if needsDisplay { subviews.first { $0 is DimmingView }?.needsDisplay = true } }
    }

    override func setNeedsDisplay(_ invalidRect: NSRect) {
        subviews.first { $0 is DimmingView }?.setNeedsDisplay(invalidRect)
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(
            rect: .zero, options: [.mouseMoved, .activeAlways, .inVisibleRect, .cursorUpdate],
            owner: self, userInfo: nil))
    }

    private func global(_ event: NSEvent) -> CGPoint {
        let local = convert(event.locationInWindow, from: nil)
        return CGPoint(x: display.frame.minX + local.x, y: display.frame.minY + local.y)
    }

    private func updateCursor(_ event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        MainActor.assumeIsolated { overlay?.cursor(at: point, in: self).set() }
    }

    override func cursorUpdate(with event: NSEvent) { updateCursor(event) }

    override func mouseMoved(with event: NSEvent) {
        updateCursor(event)
        MainActor.assumeIsolated { overlay?.moved(to: global(event)) }
    }

    override func mouseDown(with event: NSEvent) {
        MainActor.assumeIsolated { overlay?.pressed(at: global(event)) }
    }

    override func mouseDragged(with event: NSEvent) {
        MainActor.assumeIsolated { overlay?.dragged(to: global(event)) }
    }

    override func mouseUp(with event: NSEvent) {
        MainActor.assumeIsolated { overlay?.released(at: event.timestamp) }
    }

    override func rightMouseDown(with event: NSEvent) {
        MainActor.assumeIsolated { overlay?.rightClicked() }
    }

    override func keyDown(with event: NSEvent) {
        // Escape is handled by the overlay's monitors. Swallow the rest, so
        // typing does not beep.
    }
}

/// The dimming with the lit rectangle cut out, over the frozen picture.
private final class DimmingView: NSView {
    private weak var owner: OverlayView?

    init(frame: CGRect, owner: OverlayView) {
        self.owner = owner
        super.init(frame: frame)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not used") }

    override var isFlipped: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func draw(_ dirtyRect: NSRect) {
        let full = owner?.highlight
        let lit = full.map { $0.intersection(bounds) } ?? .null

        // A hole in the path rather than erasing afterwards, which would
        // also erase what lies underneath if the views share a layer.
        let dimming = NSBezierPath(rect: bounds)
        if !lit.isEmpty { dimming.appendRect(lit) }
        dimming.windingRule = .evenOdd
        NSColor.black.withAlphaComponent(0.4).setFill()
        dimming.fill()
        guard let full, !lit.isEmpty else { return }

        // Just outside, so it stays visible around the editor's picture.
        let border = NSBezierPath(rect: lit.insetBy(dx: -1, dy: -1).intersection(bounds.insetBy(dx: 1, dy: 1)))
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
        var origin = CGPoint(x: lit.minX, y: lit.minY - pill.height - 5)
        if origin.y < bounds.minY + 2 { origin.y = lit.minY + 6; origin.x += 6 }
        origin.x = min(origin.x, bounds.maxX - pill.width - 2)
        let pillRect = CGRect(origin: origin, size: pill)
        NSColor.black.withAlphaComponent(0.75).setFill()
        NSBezierPath(roundedRect: pillRect, xRadius: 5, yRadius: 5).fill()
        text.draw(at: CGPoint(x: pillRect.minX + 6, y: pillRect.minY + 3), withAttributes: attributes)
    }
}
