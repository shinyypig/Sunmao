import AppKit

/// The menu bar icon, with a dot in the corner when a plugin needs attention.
enum StatusIcon {
    static func image(needsAttention: Bool) -> NSImage? {
        let description = needsAttention ? "Sunmao, a plugin needs attention" : "Sunmao"
        guard let symbol = NSImage(systemSymbolName: "puzzlepiece.extension", accessibilityDescription: description)
        else { return nil }
        guard needsAttention else { return symbol }

        let image = NSImage(size: symbol.size, flipped: false) { bounds in
            symbol.draw(in: bounds)
            // A template image has no colors, so the dot is set off from the
            // puzzle piece by a cleared ring.
            let dot = NSRect(x: bounds.maxX - 6, y: bounds.minY, width: 6, height: 6)
            NSGraphicsContext.current?.compositingOperation = .clear
            NSBezierPath(ovalIn: dot.insetBy(dx: -1.5, dy: -1.5)).fill()
            NSGraphicsContext.current?.compositingOperation = .sourceOver
            NSColor.black.setFill()
            NSBezierPath(ovalIn: dot).fill()
            return true
        }
        image.isTemplate = true
        image.accessibilityDescription = description
        return image
    }
}
