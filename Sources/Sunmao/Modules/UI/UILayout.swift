import CoreGraphics

/// Where the surfaces of `sunmao.ui` go. Pure arithmetic, no AppKit objects.
///
/// Plugins speak the global display space (origin at the top left of the main
/// display, y down); AppKit windows use the bottom left of the main display,
/// y up. All rectangles below are in AppKit's space unless stated.
enum UILayout {
    // MARK: Coordinates

    /// `mainHeight` is the height of the main display, `NSScreen.screens[0]`.
    static func appKitPoint(fromGlobal point: CGPoint, mainHeight: CGFloat) -> CGPoint {
        CGPoint(x: point.x, y: mainHeight - point.y)
    }

    /// Moves `rect` the shortest way into `bounds`. If it does not fit, its
    /// top left corner is what stays visible.
    static func clamp(_ rect: CGRect, into bounds: CGRect) -> CGRect {
        var origin = rect.origin
        origin.x = max(min(origin.x, bounds.maxX - rect.width), bounds.minX)
        origin.y = min(max(origin.y, bounds.minY), bounds.maxY - rect.height)
        return CGRect(origin: origin, size: rect.size)
    }

    // MARK: HUD

    static let hudMaxTextWidth: CGFloat = 520
    static let hudPadding = CGSize(width: 22, height: 14)
    private static let hudBottomMargin: CGFloat = 96

    static func hudFrame(textSize: CGSize, in visibleFrame: CGRect) -> CGRect {
        let size = CGSize(
            width: textSize.width.rounded(.up) + 2 * hudPadding.width,
            height: textSize.height.rounded(.up) + 2 * hudPadding.height
        )
        let origin = CGPoint(
            x: (visibleFrame.midX - size.width / 2).rounded(),
            y: (visibleFrame.minY + hudBottomMargin).rounded()
        )
        return clamp(CGRect(origin: origin, size: size), into: visibleFrame)
    }

    // MARK: Pin

    /// `topLeft` is the image's top left corner.
    static func pinFrame(size: CGSize, topLeft: CGPoint) -> CGRect {
        CGRect(x: topLeft.x, y: topLeft.y - size.height, width: size.width, height: size.height)
    }

    /// An image's size in points; never less than one point on a side.
    static func pinSize(pixelWidth: Int, pixelHeight: Int, scale: CGFloat) -> CGSize {
        let scale = scale > 0 ? scale : 1
        return CGSize(width: max(CGFloat(pixelWidth) / scale, 1), height: max(CGFloat(pixelHeight) / scale, 1))
    }

    // MARK: Picker

    static let pickerWidth: CGFloat = 620
    static let pickerFieldHeight: CGFloat = 54
    static let pickerListPadding: CGFloat = 6
    static let pickerMaxRows = 9

    /// Height for `rows` results. No results still take one row, which says so.
    static func pickerHeight(rows: Int, rowHeight: CGFloat) -> CGFloat {
        let visible = min(max(rows, 1), pickerMaxRows)
        return pickerFieldHeight + 2 * pickerListPadding + CGFloat(visible) * rowHeight
    }

    /// The upper edge is placed for the tallest the picker can get with
    /// `totalRows`, so it stays put while filtering changes the height.
    static func pickerFrame(rows: Int, totalRows: Int, rowHeight: CGFloat, in visibleFrame: CGRect) -> CGRect {
        let width = min(pickerWidth, visibleFrame.width)
        let tallest = pickerHeight(rows: totalRows, rowHeight: rowHeight)
        let preferredTop = visibleFrame.maxY - visibleFrame.height * 0.2
        let top = min(max(preferredTop, visibleFrame.minY + tallest), visibleFrame.maxY).rounded()
        let height = pickerHeight(rows: rows, rowHeight: rowHeight)
        return CGRect(
            x: (visibleFrame.midX - width / 2).rounded(), y: top - height,
            width: width, height: height
        )
    }
}
