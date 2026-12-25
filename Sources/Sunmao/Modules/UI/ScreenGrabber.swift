import CoreGraphics
import ScreenCaptureKit

/// Takes the pictures the selection overlay works with, through
/// ScreenCaptureKit. Needs the Screen Recording permission.
struct ScreenGrabber {
    /// One display as it looked when the selection began.
    struct Display {
        let id: CGDirectDisplayID
        /// In global coordinates: points, origin top left, y down.
        let frame: CGRect
        let image: CGImage

        /// The part of the picture inside a global rectangle.
        func crop(_ rect: CGRect) -> CGImage? {
            let scale = CGFloat(image.width) / frame.width
            let local = rect.intersection(frame).offsetBy(dx: -frame.minX, dy: -frame.minY)
            guard !local.isEmpty else { return nil }
            return image.cropping(to: CGRect(
                x: local.minX * scale, y: local.minY * scale,
                width: local.width * scale, height: local.height * scale).integral)
        }
    }

    let displays: [Display]
    /// A whole window without its shadow, also where others cover it.
    let window: (CGWindowID) async -> CGImage?

    /// Fails if the system does not answer in time: whoever waits for this
    /// keeps all other selections from starting.
    static func freeze(timeout: TimeInterval = 8) async throws -> ScreenGrabber {
        try await withCheckedThrowingContinuation { continuation in
            let answer = FirstAnswer(continuation)
            Task {
                do {
                    answer.give(.success(try await freezeNow()))
                } catch {
                    answer.give(.failure(error))
                }
            }
            DispatchQueue.global().asyncAfter(deadline: .now() + timeout) {
                answer.give(.failure(PluginError("macOS did not answer in time")))
            }
        }
    }

    /// Passes on the first of several answers.
    private final class FirstAnswer: @unchecked Sendable {
        private let lock = NSLock()
        private var continuation: CheckedContinuation<ScreenGrabber, Error>?

        init(_ continuation: CheckedContinuation<ScreenGrabber, Error>) {
            self.continuation = continuation
        }

        func give(_ result: Result<ScreenGrabber, Error>) {
            lock.lock()
            let waiting = continuation
            continuation = nil
            lock.unlock()
            waiting?.resume(with: result)
        }
    }

    private static func freezeNow() async throws -> ScreenGrabber {
        let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
        var displays: [Display] = []
        for display in content.displays {
            let image = try await capture(SCContentFilter(display: display, excludingWindows: []))
            displays.append(Display(
                id: display.displayID, frame: CGDisplayBounds(display.displayID), image: image))
        }
        let windows = content.windows
        return ScreenGrabber(displays: displays) { id in
            guard let window = windows.first(where: { $0.windowID == id }) else { return nil }
            return try? await capture(SCContentFilter(desktopIndependentWindow: window))
        }
    }

    private static func capture(_ filter: SCContentFilter) async throws -> CGImage {
        let scale = CGFloat(filter.pointPixelScale)
        let configuration = SCStreamConfiguration()
        configuration.width = Int(filter.contentRect.width * scale)
        configuration.height = Int(filter.contentRect.height * scale)
        configuration.captureResolution = .best
        configuration.showsCursor = false
        configuration.ignoreShadowsSingleWindow = true
        return try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: configuration)
    }
}
