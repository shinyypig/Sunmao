import AppKit

/// The menu bar icon: faded with a pause sign in the corner while all
/// plugins are paused, and with a dot there when a plugin needs attention.
/// The dot wins the corner, the fading stays.
enum StatusIcon {
    static func image(needsAttention: Bool, isPaused: Bool) -> NSImage? {
        var description = "Sunmao"
        if isPaused { description += ", " + L("paused") }
        if needsAttention { description += ", " + L("a plugin needs attention") }
        guard let symbol = NSImage(systemSymbolName: "puzzlepiece.extension", accessibilityDescription: description)
        else { return nil }
        guard needsAttention || isPaused else { return symbol }

        let image = NSImage(size: symbol.size, flipped: false) { bounds in
            symbol.draw(in: bounds, from: .zero, operation: .sourceOver, fraction: isPaused ? 0.5 : 1)
            // A template image has no colors, so the badge is set off from
            // the puzzle piece by a cleared edge.
            let badge = NSRect(x: bounds.maxX - 6, y: bounds.minY, width: 6, height: 6)
            NSGraphicsContext.current?.compositingOperation = .clear
            NSBezierPath(ovalIn: badge.insetBy(dx: -1.5, dy: -1.5)).fill()
            NSGraphicsContext.current?.compositingOperation = .sourceOver
            NSColor.black.setFill()
            if needsAttention {
                NSBezierPath(ovalIn: badge).fill()
            } else {
                NSRect(x: badge.minX, y: badge.minY, width: 2, height: 6).fill()
                NSRect(x: badge.maxX - 2, y: badge.minY, width: 2, height: 6).fill()
            }
            return true
        }
        image.isTemplate = true
        image.accessibilityDescription = description
        return image
    }
}
