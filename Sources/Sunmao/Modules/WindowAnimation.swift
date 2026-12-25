import CoreGraphics
import Foundation

/// Which animation currently has a window, so that a newer move stops an
/// older one. Thread-safe.
final class WindowAnimations: @unchecked Sendable {
    static let shared = WindowAnimations()

    private let lock = NSLock()
    private var owners: [CGWindowID: Int] = [:]
    private var next = 1

    /// Takes the window over from whatever was moving it.
    func begin(_ id: CGWindowID) -> Int {
        lock.lock(); defer { lock.unlock() }
        next += 1
        owners[id] = next
        return next
    }

    private var moving: [CGWindowID: NSLock] = [:]

    /// Runs one move of a window at a time. An animation that has been taken
    /// over ends after the step it is in.
    func exclusively<T>(_ id: CGWindowID, _ move: () throws -> T) rethrows -> T {
        lock.lock()
        let window = moving[id] ?? NSLock()
        moving[id] = window
        lock.unlock()
        window.lock(); defer { window.unlock() }
        return try move()
    }

    func isCurrent(_ token: Int, _ id: CGWindowID) -> Bool {
        lock.lock(); defer { lock.unlock() }
        return owners[id] == token
    }

    func end(_ token: Int, _ id: CGWindowID) {
        lock.lock(); defer { lock.unlock() }
        if owners[id] == token { owners[id] = nil }
    }
}

enum WindowMotion {
    /// The frame at `progress` from 0 to 1: fast at first, then settling.
    static func frame(from start: CGRect, to end: CGRect, progress: Double) -> CGRect {
        let eased = 1 - pow(1 - min(max(progress, 0), 1), 3)
        func between(_ a: CGFloat, _ b: CGFloat) -> CGFloat { (a + (b - a) * eased).rounded() }
        // Edges rather than sizes, so an edge that stays put does not jitter
        // from rounding.
        let left = between(start.minX, end.minX), right = between(start.maxX, end.maxX)
        let top = between(start.minY, end.minY), bottom = between(start.maxY, end.maxY)
        return CGRect(x: left, y: top, width: right - left, height: bottom - top)
    }
}
