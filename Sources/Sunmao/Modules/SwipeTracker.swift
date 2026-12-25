import Foundation

/// How far the fingers on a trackpad have come since the last one landed.
struct SwipeProgress {
    /// One displacement per finger in millimetres; x to the right, y up.
    var moves: [(x: Double, y: Double)] = []
}

/// What one subscriber accepts as a swipe: exactly so many fingers, all
/// going the same way, far enough and clearly along one axis. There is no
/// time limit, so fingers may rest before they move.
struct SwipeCriteria {
    enum Direction: String {
        case left, right, up, down
    }

    var fingers = 2
    /// Millimetres on the trackpad.
    var minDistance = 15.0

    /// The direction once the fingers have gone far enough, else nil.
    func direction(of progress: SwipeProgress) -> Direction? {
        let moves = progress.moves
        guard moves.count == fingers, !moves.isEmpty else { return nil }
        let x = moves.reduce(0) { $0 + $1.x } / Double(moves.count)
        let y = moves.reduce(0) { $0 + $1.y } / Double(moves.count)
        let isHorizontal = abs(x) > abs(y)
        let along = isHorizontal ? x : y, across = isHorizontal ? y : x
        guard abs(along) >= minDistance, abs(across) <= abs(along) / 2 else { return nil }

        // Every finger takes part: not a pinch, a turn, or a resting thumb.
        let sign: Double = along < 0 ? -1 : 1
        guard moves.allSatisfy({ (isHorizontal ? $0.x : $0.y) * sign >= minDistance / 2 }) else { return nil }
        return isHorizontal ? (x < 0 ? .left : .right) : (y < 0 ? .down : .up)
    }
}

/// Follows the fingers on one trackpad for swipes. Like `TapRecognizer` it
/// touches no hardware, so it can be tested with made up frames.
struct SwipeTracker {
    private var origins: [Int32: TouchFrame.Contact] = [:]
    /// Once a finger has lifted, what the others do no longer counts.
    private var hasLifted = false
    /// Subscriptions that already got their swipe. One per touch.
    private var fired: Set<Int> = []

    /// Feed every frame in order. Returns nil while there is nothing to judge.
    mutating func process(_ frame: TouchFrame) -> SwipeProgress? {
        guard !frame.contacts.isEmpty else {
            self = SwipeTracker()
            return nil
        }
        let down = Set(frame.contacts.map(\.id))
        if !Set(origins.keys).isSubset(of: down) { hasLifted = true }
        guard !hasLifted else { return nil }

        // Another finger landed: start measuring from here. This lets a
        // finger that was moving the pointer become part of a swipe.
        if down.count > origins.count {
            origins = Dictionary(frame.contacts.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
            return nil
        }
        return SwipeProgress(moves: frame.contacts.compactMap { contact in
            origins[contact.id].map { (contact.x - $0.x, contact.y - $0.y) }
        })
    }

    /// True the first time it is called for a subscription during a touch.
    mutating func fire(_ subscription: Int) -> Bool { fired.insert(subscription).inserted }
}
