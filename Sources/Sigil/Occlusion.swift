import CoreGraphics

/// Rectangle maths for "how much of this window is not hidden by the windows in front of it".
/// Shared by hint scanning (any sliver counts) and the window switcher (a share of the area).
enum Occlusion {
    /// The parts of `rect` not covered by `cover` (0–4 axis-aligned sub-rects).
    static func subtract(_ rect: CGRect, _ cover: CGRect) -> [CGRect] {
        let c = rect.intersection(cover)
        if c.isNull || c.isEmpty { return [rect] }
        var pieces: [CGRect] = []
        if c.minY > rect.minY {
            pieces.append(CGRect(x: rect.minX, y: rect.minY, width: rect.width, height: c.minY - rect.minY))
        }
        if c.maxY < rect.maxY {
            pieces.append(CGRect(x: rect.minX, y: c.maxY, width: rect.width, height: rect.maxY - c.maxY))
        }
        if c.minX > rect.minX {
            pieces.append(CGRect(x: rect.minX, y: c.minY, width: c.minX - rect.minX, height: c.height))
        }
        if c.maxX < rect.maxX {
            pieces.append(CGRect(x: c.maxX, y: c.minY, width: rect.maxX - c.maxX, height: c.height))
        }
        return pieces
    }

    /// The pieces of `rect` left showing after every cover is taken away. Pieces never overlap.
    static func uncoveredFragments(of rect: CGRect, covers: [CGRect]) -> [CGRect] {
        var fragments = [rect]
        for cover in covers where cover.intersects(rect) {
            fragments = fragments.flatMap { subtract($0, cover) }
            if fragments.isEmpty { break }
        }
        return fragments
    }

    /// Share of `rect`'s area left showing, 0…1. A rect with no area has share 0.
    static func uncoveredShare(of rect: CGRect, covers: [CGRect]) -> Double {
        let area = rect.width * rect.height
        guard area > 0, area.isFinite else { return 0 }
        let showing = uncoveredFragments(of: rect, covers: covers).reduce(CGFloat(0)) { $0 + $1.width * $1.height }
        return Double(min(max(showing / area, 0), 1))
    }
}
