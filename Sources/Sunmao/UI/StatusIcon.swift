import AppKit

/// The menu bar icon: Sunmao's mark in one color, which macOS adapts to the
/// menu bar. Faded with a pause sign in the corner while all plugins are
/// paused, and with a dot there when a plugin needs attention. The dot wins
/// the corner, the fading stays.
enum StatusIcon {
    private static let size = NSSize(width: 18, height: 18)

    static func image(needsAttention: Bool, isPaused: Bool) -> NSImage {
        let image = NSImage(size: size, flipped: false) { bounds in
            guard let context = NSGraphicsContext.current?.cgContext else { return false }
            let (tail, socket) = JointMark.pieces(in: bounds.insetBy(dx: 1.5, dy: 1.5), corner: 3.8, gap: 1.5)
            context.setFillColor(CGColor(gray: 0, alpha: isPaused ? 0.5 : 1))
            context.addPath(tail)
            context.fillPath()
            context.addPath(socket)
            context.fillPath()

            guard needsAttention || isPaused else { return true }
            // A template image has no colors, so the badge is set off from
            // the mark by a cleared edge.
            let badge = CGRect(x: bounds.maxX - 6.5, y: bounds.minY, width: 6.5, height: 6.5)
            context.setBlendMode(.clear)
            context.fillEllipse(in: badge.insetBy(dx: -1.5, dy: -1.5))
            context.setBlendMode(.normal)
            context.setFillColor(CGColor(gray: 0, alpha: 1))
            if needsAttention {
                context.fillEllipse(in: badge)
            } else {
                context.fill(CGRect(x: badge.minX + 0.5, y: badge.minY, width: 2, height: 6.5))
                context.fill(CGRect(x: badge.maxX - 2.5, y: badge.minY, width: 2, height: 6.5))
            }
            return true
        }
        image.isTemplate = true
        var description = "Sunmao"
        if isPaused { description += ", " + L("paused") }
        if needsAttention { description += ", " + L("a plugin needs attention") }
        image.accessibilityDescription = description
        return image
    }
}
