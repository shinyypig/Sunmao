import CoreGraphics

/// Sunmao's mark: a block of two pieces held together by a dovetail, the
/// simplest of the joints called 榫卯. The app icon, the menu bar icon and the
/// About page all draw it from here.
enum JointMark {
    /// The piece with the tail (榫) and the one with the socket (卯) in `rect`,
    /// with `gap` between them, or touching if it is 0. y points up or down, the mark is symmetrical.
    static func pieces(in rect: CGRect, corner: CGFloat, gap: CGFloat) -> (tail: CGPath, socket: CGPath) {
        let block = CGPath(roundedRect: rect, cornerWidth: corner, cornerHeight: corner, transform: nil)
        func point(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
            CGPoint(x: rect.minX + x * rect.width, y: rect.minY + y * rect.height)
        }
        // Everything left of the seam. Wider at its end than at its neck, so
        // that the pieces cannot be pulled apart.
        let seam = CGMutablePath()
        let neck: CGFloat = 0.36, end: CGFloat = 0.72
        seam.addLines(between: [
            point(-0.1, -0.1), point(neck, -0.1), point(neck, 0.36), point(end, 0.24),
            point(end, 0.76), point(neck, 0.64), point(neck, 1.1), point(-0.1, 1.1),
        ])
        seam.closeSubpath()
        guard gap > 0 else { return (block.intersection(seam), block.subtracting(seam)) }
        let line = seam.copy(strokingWithWidth: gap, lineCap: .butt, lineJoin: .round, miterLimit: 4)
        return (
            block.intersection(seam).subtracting(line),
            block.subtracting(seam).subtracting(line)
        )
    }
}
