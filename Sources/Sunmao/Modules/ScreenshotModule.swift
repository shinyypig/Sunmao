import CoreGraphics
import Foundation
import JavaScriptCore

/// `sunmao.screenshot`: captures the screen. `capture` and `select` use
/// Sunmao's own selection; the rest runs the system's `screencapture` tool.
///
///     sunmao.screenshot.capture({shadow})  -> Promise<{action, image} | null>
///     sunmao.screenshot.select({shadow})             -> Promise<image | null>
///     sunmao.screenshot.selectRegion()               -> Promise<image | null>
///     sunmao.screenshot.selectWindow()               -> Promise<image | null>
///     sunmao.screenshot.fullScreen({display})        -> Promise<image>
///     sunmao.screenshot.region({x, y, width, height}) -> Promise<image>
final class ScreenshotModule: HostModule {
    static let name = "screenshot"
    /// Everything, also without the user noticing.
    static let permission: String? = "screen"
    /// Only what the user picks each time.
    static let lesserPermission: String? = "screenshot"

    private let context: PluginContext
    /// Captures in progress. Only touched on the plugin queue.
    private var running: [UUID: Process] = [:]
    /// True while this plugin has the selection overlay up.
    private var isSelecting = false
    private let owner = UUID()

    init(context: PluginContext) {
        self.context = context
    }

    func install(into namespace: JSValue) {
        namespace.setFunction("capture") { [unowned self] arguments in
            self.select(shadow: try Self.shadowOption(arguments), edits: true)
        }

        namespace.setFunction("select") { [unowned self] arguments in
            self.select(shadow: try Self.shadowOption(arguments), edits: false)
        }

        // -s keeps the space bar from switching to window selection: the
        // plugin asked for a region. -o leaves out the window's shadow.
        namespace.setFunction("selectRegion") { [unowned self] _ in
            self.capture(["-i", "-s"], interactive: true)
        }

        namespace.setFunction("selectWindow") { [unowned self] _ in
            self.capture(["-i", "-w", "-o"], interactive: true)
        }

        namespace.setFunction("fullScreen") { [unowned self] arguments in
            try self.context.require("screen")
            let displays = DisplayGeometry.displays()
            var index = 0
            if let options = arguments.value(at: 0) {
                guard options.isObject else {
                    throw PluginError("options must be an object, like {display: 0}")
                }
                if let display = options.objectForKeyedSubscript("display"), !display.isUndefined, !display.isNull {
                    guard display.isNumber, let exact = Int(exactly: display.toDouble()),
                          displays.indices.contains(exact)
                    else {
                        throw PluginError(
                            "display must be a whole number from 0 to \(max(displays.count - 1, 0)), 0 being the main display")
                    }
                    index = exact
                }
            }
            // The tool counts from 1.
            return self.capture(["-D", String(index + 1)], interactive: false)
        }

        namespace.setFunction("region") { [unowned self] arguments in
            try self.context.require("screen")
            guard let frame = arguments.value(at: 0), frame.isObject else {
                throw PluginError("region must be an object {x, y, width, height}")
            }
            func number(_ key: String) throws -> Double {
                guard let value = frame.objectForKeyedSubscript(key), value.isNumber,
                      abs(value.toDouble()) < 1_000_000  // also rejects NaN
                else {
                    throw PluginError("region.\(key) must be a number, in points")
                }
                return value.toDouble()
            }
            let rect = CGRect(
                x: try number("x"), y: try number("y"),
                width: try number("width"), height: try number("height"))
            // `size`, because CGRect.width is never negative.
            guard rect.size.width > 0, rect.size.height > 0 else {
                throw PluginError("region.width and region.height must be greater than 0")
            }
            guard DisplayGeometry.displays().contains(where: { $0.intersects(rect) }) else {
                throw PluginError("region does not overlap any display")
            }
            return self.capture(["-R", DisplayGeometry.argument(for: rect)], interactive: false)
        }
    }

    func teardown() {
        // Takes a selection interface that is still up off the screen. The
        // termination handler cleans up the rest.
        for process in running.values where process.isRunning { process.terminate() }
        running.removeAll()
        if isSelecting {
            isSelecting = false
            DispatchQueue.main.async { [owner] in SelectionOverlay.dismiss(owner: owner) }
        }
    }

    private static func shadowOption(_ arguments: [JSValue]) throws -> Bool {
        guard let options = arguments.value(at: 0) else { return false }
        guard options.isObject else {
            throw PluginError("options must be an object, like {shadow: true}")
        }
        guard let value = options.objectForKeyedSubscript("shadow"), !value.isUndefined, !value.isNull else {
            return false
        }
        guard value.isBoolean else { throw PluginError("shadow must be true or false") }
        return value.toBool()
    }

    /// Runs Sunmao's own selection. With `edits` the user can draw on the
    /// picture and says what to do with it, so the promise is for
    /// `{action, image}` instead of the image alone.
    private func select(shadow: Bool, edits: Bool) -> JSValue {
        context.makePromise(in: JSContext.current()) { settle in
            guard Permission.screenRecording.isGranted else {
                settle(.failure(PluginError.screenRecordingMissing))
                return
            }
            guard InteractiveSelection.begin() else {
                settle(.failure(PluginError.selectionBusy))
                return
            }
            isSelecting = true
            let context = self.context, owner = self.owner
            Task { @MainActor [weak self] in
                let grabber: ScreenGrabber
                do {
                    grabber = try await ScreenGrabber.freeze()
                } catch {
                    InteractiveSelection.end()
                    context.perform { self?.isSelecting = false }
                    settle(.failure(PluginError("the screen could not be captured: \(error.localizedDescription)")))
                    return
                }
                guard context.isAlive else { return InteractiveSelection.end() }
                SelectionOverlay.present(grabber, edits: edits, owner: owner) { result in
                    InteractiveSelection.end()
                    context.perform { self?.isSelecting = false }
                    guard let result else { return settle(.success(NSNull())) }
                    var image = result.image
                    if shadow, result.isWindow {
                        image = ScreenshotRenderer.addingShadow(to: image, scale: result.scale) ?? image
                    }
                    let handle = context.images.add(image, scale: result.scale)
                    settle(.success(edits ? ["action": result.action.rawValue, "image": handle] : handle))
                }
            }
        }
    }

    /// Runs `screencapture` and returns the promise for its image.
    private func capture(_ mode: [String], interactive: Bool) -> JSValue {
        context.makePromise(in: JSContext.current()) { settle in
            guard Permission.screenRecording.isGranted else {
                settle(.failure(PluginError.screenRecordingMissing))
                return
            }
            guard !interactive || InteractiveSelection.begin() else {
                settle(.failure(PluginError.selectionBusy))
                return
            }
            self.run(mode, interactive: interactive, settle)
        }
    }

    /// Starts `screencapture` and settles with its image. `interactive`
    /// means the caller holds the selection, which ends with the tool, and
    /// that no picture means the user cancelled. On the plugin queue.
    private func run(
        _ mode: [String], interactive: Bool, _ settle: @escaping (Result<Any?, Error>) -> Void
    ) {
        let id = UUID()
        let file = FileManager.default.temporaryDirectory
            .appendingPathComponent("sunmao-\(id.uuidString).png")
        let errors = Pipe()
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
        process.arguments = ["-x", "-t", "png"] + mode + [file.path]
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = FileHandle.nullDevice
        process.standardError = errors

        process.terminationHandler = { [weak self, context] _ in
            if interactive { InteractiveSelection.end() }
            let data = try? Data(contentsOf: file)
            try? FileManager.default.removeItem(at: file)
            let message = String(decoding: errors.fileHandleForReading.availableData, as: UTF8.self)
                .trimmingCharacters(in: .whitespacesAndNewlines)
            context.perform { self?.running.removeValue(forKey: id) }
            guard context.isAlive else { return }

            guard let data else {
                if interactive {
                    // No file is how the tool reports a cancelled
                    // selection; anything it said may still help.
                    if !message.isEmpty { context.log(.debug, "screencapture: \(message)") }
                    settle(.success(NSNull()))
                } else {
                    settle(.failure(PluginError(
                        "the screen could not be captured" + (message.isEmpty ? "" : ": \(message)"))))
                }
                return
            }
            guard let (image, scale) = ImageFile.decode(data) else {
                settle(.failure(PluginError("the captured image could not be read")))
                return
            }
            // The tool records the resolution in the file.
            settle(.success(context.images.add(image, scale: scale ?? DisplayGeometry.mainScale())))
        }

        do {
            try process.run()
            running[id] = process
        } catch {
            process.terminationHandler = nil
            if interactive { InteractiveSelection.end() }
            settle(.failure(PluginError("could not start screencapture: \(error.localizedDescription)")))
        }
    }
}

/// There is one screen and one pointer, so only one selection can be going
/// on at a time, across all plugins.
private enum InteractiveSelection {
    private static let lock = NSLock()
    private static var active = false

    static func begin() -> Bool {
        lock.lock(); defer { lock.unlock() }
        guard !active else { return false }
        active = true
        return true
    }

    static func end() {
        lock.lock(); defer { lock.unlock() }
        active = false
    }
}

extension ScreenshotModule {
    /// The active displays in the order of the `display` index.
    static func displayIDs() -> [CGDirectDisplayID] {
        DisplayGeometry.displayIDs()
    }
}

/// Display lookups through CoreGraphics, which unlike NSScreen may be used
/// off the main thread.
private enum DisplayGeometry {
    /// Frames of the active displays, the main one first.
    static func displays() -> [CGRect] {
        displayIDs().map { CGDisplayBounds($0) }
    }

    /// The active displays, the main one first. This order defines the
    /// display index used across the host API.
    static func displayIDs() -> [CGDirectDisplayID] {
        var count: UInt32 = 0
        guard CGGetActiveDisplayList(0, nil, &count) == .success, count > 0 else { return [] }
        var ids = [CGDirectDisplayID](repeating: 0, count: Int(count))
        guard CGGetActiveDisplayList(count, &ids, &count) == .success else { return [] }
        return Array(ids.prefix(Int(count)))
    }

    static func mainScale() -> CGFloat {
        guard let mode = CGDisplayCopyDisplayMode(CGMainDisplayID()), mode.width > 0 else { return 1 }
        return CGFloat(mode.pixelWidth) / CGFloat(mode.width)
    }

    /// `x,y,w,h` in whole points, grown to cover all of `rect`.
    static func argument(for rect: CGRect) -> String {
        let whole = rect.integral
        return [whole.minX, whole.minY, whole.width, whole.height]
            .map { String(Int($0)) }
            .joined(separator: ",")
    }
}
