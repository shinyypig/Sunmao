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
/// A chosen rectangle can still be resized by its edges and corners.
///
/// A right click goes one step back, Escape cancels.
///
/// Taking the pictures of the displays takes a moment. The dimming does not
/// wait for them: it goes up at once over the live screen, letting the mouse
/// through, and the frozen pictures slide in underneath.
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

    enum Outcome {
        case chosen(Result)
        case cancelled
        case failed(Error)
    }

    /// A window the pointer can pick.
    struct Candidate: Equatable {
        let id: CGWindowID
        let frame: CGRect
    }

    /// Sides of a rectangle, two of them for a corner.
    struct Edges: OptionSet {
        let rawValue: Int
        static let left = Edges(rawValue: 1), right = Edges(rawValue: 2)
        static let top = Edges(rawValue: 4), bottom = Edges(rawValue: 8)
    }

    enum Stage {
        /// The pictures of the displays are being taken.
        case freezing
        case selecting
        /// Chosen; the picture of the window is being taken.
        case loading
        case editing
    }

    private static var current: SelectionOverlay?

    /// Shows the overlay. `completion` is called once, on the main thread,
    /// with what came of it.
    static func present(edits: Bool, owner: UUID? = nil, completion: @escaping (Outcome) -> Void) {
        current?.finish(.cancelled)
        let info = CGWindowListCopyWindowInfo(
            [.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []
        let overlay = SelectionOverlay(
            candidates: candidates(from: info),
            edits: edits, completion: completion)
        current = overlay
        overlay.owner = owner
        overlay.show()
        Task { @MainActor in await overlay.freeze() }
    }

    /// Takes the overlay off the screen as if the user had cancelled.
    static func dismiss(owner: UUID) {
        guard let current, current.owner == owner else { return }
        current.finish(.cancelled)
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

    /// The edges a press at `point` takes hold of, nil if none. Reaches
    /// further out than in, where the user may want to draw.
    nonisolated static func edges(at point: CGPoint, of rect: CGRect) -> Edges? {
        let outside: CGFloat = 7, inside: CGFloat = 4, corner: CGFloat = 12
        guard rect.insetBy(dx: -outside, dy: -outside).contains(point),
              !rect.insetBy(dx: inside, dy: inside).contains(point) else { return nil }
        let toX = min(point.x - rect.minX, rect.maxX - point.x), toY = min(point.y - rect.minY, rect.maxY - point.y)
        var edges: Edges = []
        // Along one edge, the corner begins a little before the other.
        if toX <= (toY <= inside ? corner : inside) { edges.insert(point.x < rect.midX ? .left : .right) }
        if toY <= (toX <= inside ? corner : inside) { edges.insert(point.y < rect.midY ? .top : .bottom) }
        return edges
    }

    /// `rect` with some edges moved, in whole points. They stop at `bounds`
    /// and short of the opposite edge.
    nonisolated static func resized(_ rect: CGRect, _ edges: Edges, by delta: CGSize, in bounds: CGRect) -> CGRect {
        let width = min(rect.width, 10), height = min(rect.height, 10)
        var (left, right, top, bottom) = (rect.minX, rect.maxX, rect.minY, rect.maxY)
        if edges.contains(.left) { left = max(min((left + delta.width).rounded(), right - width), bounds.minX) }
        if edges.contains(.right) { right = min(max((right + delta.width).rounded(), left + width), bounds.maxX) }
        if edges.contains(.top) { top = max(min((top + delta.height).rounded(), bottom - height), bounds.minY) }
        if edges.contains(.bottom) { bottom = min(max((bottom + delta.height).rounded(), top + height), bounds.maxY) }
        return CGRect(x: left, y: top, width: right - left, height: bottom - top)
    }

    /// Movement below this is a click, not a drag.
    nonisolated static let dragThreshold: CGFloat = 4

    // MARK: State

    /// Nil while freezing.
    private var grabber: ScreenGrabber?
    private let candidates: [Candidate]
    private let edits: Bool
    private var completion: ((Outcome) -> Void)?
    private var panels: [OverlayPanel] = []
    private(set) var views: [OverlayView] = []
    private var monitors: [Any] = []

    private(set) var stage = Stage.freezing
    /// The display the pointer is on, or the selection was started on.
    private var display: OverlayView?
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
    private var imageView: PictureView?
    private(set) var frameView: SelectionFrameView?
    private var resizing: (edges: Edges, start: CGPoint, frame: CGRect)?
    private(set) var canvas: AnnotationCanvas?
    private(set) var toolbar: ToolbarHostingView?

    /// What is lit up right now.
    var highlight: CGRect? { chosen?.frame ?? dragRect ?? hovered?.frame ?? display?.frame }

    init(
        candidates: [Candidate], edits: Bool,
        completion: @escaping (Outcome) -> Void
    ) {
        self.candidates = candidates
        self.edits = edits
        self.completion = completion
    }

    /// Puts up the dimming, which the mouse still goes through.
    private func show() {
        for screen in NSScreen.screens {
            let key = NSDeviceDescriptionKey("NSScreenNumber")
            guard let id = (screen.deviceDescription[key] as? NSNumber)?.uint32Value else { continue }
            let view = OverlayView(id: id, frame: CGDisplayBounds(id), overlay: self)
            views.append(view)
            let panel = OverlayPanel(
                contentRect: screen.frame, styleMask: [.borderless, .nonactivatingPanel],
                backing: .buffered, defer: false)
            panel.overlay = self
            panel.level = .screenSaver
            panel.isOpaque = false
            panel.backgroundColor = .clear
            // Until the screen is frozen, what is under the pointer keeps
            // its tooltips and hover effects, and they get in the picture.
            panel.ignoresMouseEvents = true
            panel.hasShadow = false
            panel.acceptsMouseMovedEvents = true
            panel.hidesOnDeactivate = false
            panel.isReleasedWhenClosed = false
            panel.animationBehavior = .none
            panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
            panel.contentView = view
            panel.setFrame(screen.frame, display: false)
            panels.append(panel)
        }
        moved(to: CGEvent(source: nil)?.location ?? .zero)
        for panel in panels { panel.orderFrontRegardless() }
        CATransaction.flush()
    }

    /// Takes the pictures of the displays, without the dimming on them.
    private func freeze() async {
        do {
            let grabber: ScreenGrabber
            do {
                grabber = try await ScreenGrabber.freeze(excluding: panels.map { CGWindowID($0.windowNumber) })
            } catch is ScreenGrabber.UnknownWindow {
                // Then the dimming has to go while the pictures are taken.
                for panel in panels { panel.orderOut(nil) }
                CATransaction.flush()
                try await Task.sleep(for: .milliseconds(50))
                grabber = try await ScreenGrabber.freeze()
            }
            // Dismissed in the meantime?
            guard completion != nil else { return }
            // An open menu is in the pictures now, and has the mouse.
            await OpenMenu.closeAndWait()
            guard completion != nil else { return }
            frozen(grabber)
        } catch {
            finish(.failed(error))
        }
    }

    /// From here on the user can choose.
    private func frozen(_ grabber: ScreenGrabber) {
        self.grabber = grabber
        for view in views {
            guard let picture = grabber.displays.first(where: { $0.id == view.id }) else { continue }
            view.show(picture.image)
        }
        // A display that has just been connected or removed has no picture.
        views.removeAll { !$0.isFrozen }
        for panel in panels where !views.contains(where: { $0.window === panel }) { panel.orderOut(nil) }
        panels.removeAll { panel in !views.contains { $0.window === panel } }
        guard !panels.isEmpty else { return finish(.cancelled) }
        for panel in panels {
            panel.backgroundColor = .black
            panel.ignoresMouseEvents = false
            panel.orderFrontRegardless()
        }
        stage = .selecting

        // Key without activating Sunmao, so the user's app stays in front.
        let pointer = CGEvent(source: nil)?.location ?? .zero
        (views.first { $0.area.contains(pointer) }?.window ?? panels[0]).makeKey()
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
        guard stage == .selecting || stage == .freezing, dragStart == nil else { return }
        hovered = Self.hit(point, in: candidates)
        display = views.first { $0.area.contains(point) } ?? display
        redraw()
    }

    func pressed(at point: CGPoint) {
        guard stage == .selecting else { return }
        moved(to: point)
        dragStart = point
    }

    func dragged(to point: CGPoint) {
        guard stage == .selecting, let start = dragStart, let display else { return }
        guard dragRect != nil || hypot(point.x - start.x, point.y - start.y) >= Self.dragThreshold else { return }
        // Stays on the display it began on: two displays can differ in scale.
        dragRect = CGRect(
            x: min(start.x, point.x), y: min(start.y, point.y),
            width: abs(point.x - start.x), height: abs(point.y - start.y)
        ).intersection(display.area)
        redraw()
    }

    /// `time` is the event's timestamp.
    func released(at time: TimeInterval) {
        guard stage == .selecting, dragStart != nil, let display else { return }
        dragStart = nil
        chosenAt = time
        if let rect = dragRect {
            dragRect = nil
            guard rect.width >= 2, rect.height >= 2 else { return redraw() }
            choose(rect.integral.intersection(display.area))
        } else if let hovered {
            choose(hovered)
        } else {
            choose(display.area)
        }
    }

    /// The second click of a double click, seen before any view gets it.
    /// Returns whether it was used.
    func doubleClicked(at time: TimeInterval, onControl: Bool) -> Bool {
        guard stage != .selecting else { return false }
        // The toolbar can open right under the pointer. The click that
        // follows the choice at once was not aimed at it.
        let followsChoice = time - chosenAt <= NSEvent.doubleClickInterval
        guard followsChoice || (model.tool == nil && !onControl) else { return false }
        if stage == .loading {
            copiesWhenLoaded = true
        } else {
            complete(.copy)
        }
        return true
    }

    func rightClicked() {
        if stage == .selecting { finish(.cancelled) } else { backToSelecting() }
    }

    private func escape() {
        if let canvas, canvas.isTyping { canvas.discardText() } else { finish(.cancelled) }
    }

    // MARK: Choosing

    /// Part of the frozen picture of the current display.
    private func crop(_ rect: CGRect) -> CGImage? {
        grabber?.displays.first { $0.id == display?.id }?.crop(rect)
    }

    private func choose(_ rect: CGRect) {
        chosen = (rect, false)
        loaded(crop(rect))
    }

    private func choose(_ window: Candidate) {
        chosen = (window.frame, true)
        stage = .loading
        choices += 1
        let choice = choices
        Task { @MainActor in
            let picture = await grabber?.window(window.id)
            guard stage == .loading, choice == choices, completion != nil else { return }
            // The window may have closed since the screen was frozen.
            if picture == nil, let display { chosen = (window.frame.intersection(display.area), false) }
            loaded(picture ?? crop(window.frame))
        }
    }

    private func loaded(_ picture: CGImage?) {
        guard let picture else { return finish(.cancelled) }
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
        finish(.chosen(Result(
            image: flat ?? image, scale: CGFloat(image.width) / chosen.frame.width,
            action: action, isWindow: chosen.isWindow)))
    }

    // MARK: Editing

    private func beginEditing(_ picture: CGImage) {
        guard let chosen, let view = display else { return }
        stage = .editing
        // Below the windows input methods show their candidates in, but
        // still above the menu bar and the Dock.
        for panel in panels { panel.level = NSWindow.Level(rawValue: NSWindow.Level.statusBar.rawValue + 1) }

        let frame = view.local(chosen.frame)
        // A rectangle is already there to see in the picture of the display.
        if chosen.isWindow {
            let imageView = PictureView(frame: frame, image: picture)
            view.addSubview(imageView)
            self.imageView = imageView
        }

        let canvas = AnnotationCanvas(frame: frame, image: picture, model: model)
        view.addSubview(canvas)
        self.canvas = canvas

        // The picture of a window is the whole window, nothing to resize.
        if !chosen.isWindow {
            let frameView = SelectionFrameView(selection: frame, overlay: self)
            view.addSubview(frameView)
            self.frameView = frameView
        }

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

        redraw()
        view.window?.makeKey()
    }

    // MARK: Resizing, in coordinates of the display's view

    func beginResizing(_ edges: Edges, at point: CGPoint) {
        guard stage == .editing, let chosen, !chosen.isWindow else { return }
        canvas?.commitText()
        resizing = (edges, point, chosen.frame)
        // It would be in the way, and jump about.
        toolbar?.isHidden = true
    }

    func resize(to point: CGPoint) {
        guard let resizing, let view = display else { return }
        let delta = CGSize(width: point.x - resizing.start.x, height: point.y - resizing.start.y)
        let rect = Self.resized(resizing.frame, resizing.edges, by: delta, in: view.area)
        guard rect != chosen?.frame, let picture = crop(rect) else { return }
        chosen = (rect, false)
        image = picture
        canvas?.move(to: view.local(rect), image: picture)
        frameView?.selection = view.local(rect)
        redraw()
    }

    func endResizing() {
        guard resizing != nil else { return }
        resizing = nil
        guard let toolbar, let chosen, let view = display else { return }
        toolbar.setFrameOrigin(Self.toolbarOrigin(
            toolbar.frame.size, selection: view.local(chosen.frame), in: view.bounds))
        toolbar.isHidden = false
    }

    private func backToSelecting() {
        for view in [imageView, canvas, frameView, toolbar] as [NSView?] { view?.removeFromSuperview() }
        imageView = nil
        canvas = nil
        frameView = nil
        resizing = nil
        toolbar = nil
        image = nil
        chosen = nil
        copiesWhenLoaded = false
        model = ScreenshotEditorModel()
        stage = .selecting
        for panel in panels { panel.level = .screenSaver }
        redraw()
        moved(to: CGEvent(source: nil)?.location ?? .zero)
    }

    /// The pointer over the editor says what a click would do.
    func cursor(at point: CGPoint, in view: OverlayView) -> NSCursor {
        guard stage == .editing else { return .crosshair }
        if toolbar?.frame.contains(point) != true, frameView?.superview === view,
           let edges = frameView?.edges(at: point) {
            return edges.cursor
        }
        guard toolbar?.frame.contains(point) != true, canvas?.superview === view,
              canvas?.frame.contains(point) == true, let tool = model.tool
        else { return .arrow }
        return tool == .text ? .iBeam : .crosshair
    }

    // MARK: Drawing and ending

    private func redraw() {
        for view in views { view.light(highlight.map(view.local)) }
    }

    private func finish(_ outcome: Outcome) {
        guard let completion else { return }
        self.completion = nil
        for monitor in monitors { NSEvent.removeMonitor(monitor) }
        monitors.removeAll()
        for panel in panels { panel.orderOut(nil) }
        panels.removeAll()
        if Self.current === self { Self.current = nil }
        completion(outcome)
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
            let onEdge = overlay.frameView.map { $0.window === self && $0.edges(at: point) != nil } ?? false
            if overlay.doubleClicked(at: event.timestamp, onControl: onToolbar || onEdge) { return }
        }
        super.sendEvent(event)
    }
}

/// One dimmed display, frozen after a moment. Turns mouse events into global coordinates.
final class OverlayView: NSView {
    let id: CGDirectDisplayID
    /// The display in global coordinates.
    let area: CGRect
    private weak var overlay: SelectionOverlay?
    private let dimming: DimmingView
    private(set) var isFrozen = false

    init(id: CGDirectDisplayID, frame area: CGRect, overlay: SelectionOverlay) {
        self.id = id
        self.area = area
        self.overlay = overlay
        let bounds = CGRect(origin: .zero, size: area.size)
        dimming = DimmingView(frame: bounds)
        super.init(frame: bounds)
        addSubview(dimming)
    }

    /// Puts the frozen picture under the dimming.
    func show(_ picture: CGImage) {
        addSubview(PictureView(frame: bounds, image: picture), positioned: .below, relativeTo: dimming)
        isFrozen = true
    }

    /// Leaves `rect` out of the dimming, in coordinates of this view.
    func light(_ rect: CGRect?) { dimming.lit = rect }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not used") }

    // Top left origin, like the global space, so a point only needs shifting.
    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { true }

    func local(_ rect: CGRect) -> CGRect { rect.offsetBy(dx: -area.minX, dy: -area.minY) }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(
            rect: .zero, options: [.mouseMoved, .activeAlways, .inVisibleRect, .cursorUpdate],
            owner: self, userInfo: nil))
    }

    private func global(_ event: NSEvent) -> CGPoint {
        let local = convert(event.locationInWindow, from: nil)
        return CGPoint(x: area.minX + local.x, y: area.minY + local.y)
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
