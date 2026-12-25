import Foundation

/// How far the fingers on a trackpad came, from the last one landing to the
/// first one lifting.
struct SwipeProgress {
    /// One displacement per finger in millimetres; x to the right, y up.
    var moves: [(x: Double, y: Double)] = []
    /// Seconds from the first finger landing to the last one lifting.
    var duration = 0.0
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

    /// The direction if the fingers went far enough, else nil. A direction
    /// that is already `pending` holds until they have gone back a good part
    /// of the way: fingertips roll a little when they lift, and that must not
    /// undo what the user was shown.
    func direction(of progress: SwipeProgress, pending: Direction? = nil) -> Direction? {
        if let pending, direction(of: progress, over: minDistance * 0.7) == pending { return pending }
        return direction(of: progress, over: minDistance)
    }

    private func direction(of progress: SwipeProgress, over minDistance: Double) -> Direction? {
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
///
/// The verdict comes when the fingers have left, from where they were just
/// before: whoever changes their mind slides back and nothing happens.
struct SwipeTracker {
    enum Outcome {
        /// All fingers are still down.
        case moving(SwipeProgress)
        /// All fingers have left together.
        case ended(SwipeProgress)
        /// The touch became something else, or ended as something else.
        case cancelled
    }

    /// The longest time between the first and the last finger leaving. A
    /// finger that stays longer has gone on to do something else.
    static let liftingWindow = 0.3

    private var origins: [Int32: TouchFrame.Contact] = [:]
    private var began: Double?
    private var progress = SwipeProgress()
    private var liftedAt: Double?
    /// The fingers of the previous frame.
    private var previous: Set<Int32> = []
    /// A finger landed, or came back, after one had lifted.
    private var isSpoiled = false

    /// Feed every frame in order. Returns nil when there is nothing new.
    mutating func process(_ frame: TouchFrame) -> Outcome? {
        guard !frame.contacts.isEmpty else {
            defer { self = SwipeTracker() }
            guard let began, !isSpoiled else { return nil }
            guard frame.timestamp - (liftedAt ?? frame.timestamp) <= Self.liftingWindow else { return .cancelled }
            progress.duration = frame.timestamp - began
            return .ended(progress)
        }
        if began == nil { began = frame.timestamp }

        let known = Set(origins.keys), down = Set(frame.contacts.map(\.id))
        defer { previous = down }
        if !known.isSubset(of: down), liftedAt == nil { liftedAt = frame.timestamp }
        if let liftedAt {
            guard !isSpoiled else { return nil }
            isSpoiled = !down.isSubset(of: previous) || frame.timestamp - liftedAt > Self.liftingWindow
            return isSpoiled ? .cancelled : nil
        }

        // Another finger landed: start measuring from here. This lets a
        // finger that was moving the pointer become part of a swipe.
        if down.count > known.count {
            origins = Dictionary(frame.contacts.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        }
        progress.moves = frame.contacts.compactMap { contact in
            origins[contact.id].map { (contact.x - $0.x, contact.y - $0.y) }
        }
        return .moving(progress)
    }
}
