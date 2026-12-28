// GridGeometry.swift
// FrameLit

import CoreGraphics
import Foundation

enum GridGeometry {

    /// Convert one grid frame into a rectangle inside `base`.
    ///
    /// - Parameters:
    ///   - frame: rectangle expressed in grid cells
    ///   - axis: selects the grid extent (24x12 or 12x24)
    ///   - base: the screen rectangle to subdivide (normally `visibleFrame`)
    static func rect(for frame: GridFrame,
                     axis: CommandAxis,
                     in base: CGRect) -> CGRect {
        let resolution = frame.resolution(for: axis)
        let columns = CGFloat(resolution.columns)
        let rows = CGFloat(resolution.rows)

        let unitW = base.width / columns
        let unitH = base.height / rows

        return CGRect(
            x: base.minX + CGFloat(frame.origin.x) * unitW,
            y: base.minY + CGFloat(frame.origin.y) * unitH,
            width: CGFloat(frame.size.width) * unitW,
            height: CGFloat(frame.size.height) * unitH
        )
    }

    /// Union of every enabled segment of an area, in screen coordinates.
    static func rect(for area: CommandArea,
                     axis: CommandAxis,
                     in base: CGRect) -> CGRect? {
        let rects = area.segments.map { rect(for: $0.frame, axis: axis, in: base) }
        guard let first = rects.first else { return nil }
        return rects.dropFirst().reduce(first) { $0.union($1) }
    }

    /// Apply the user's window margin to a target rectangle.
    ///
    /// - `padding` is the configured margin in points (`paddingAroundWindows`).
    /// - When `fitTightly` is set, the margin is omitted on any side that sits
    ///   against the screen edge, so windows can still reach the edge exactly.
    static func applyingWindowPadding(_ rect: CGRect,
                                      padding: CGFloat,
                                      fitTightly: Bool,
                                      screen: CGRect) -> CGRect {
        guard padding > 0 else { return rect }

        var result = rect
        let eps: CGFloat = 0.5

        let touchesLeft = abs(rect.minX - screen.minX) < eps
        let touchesRight = abs(rect.maxX - screen.maxX) < eps
        let touchesBottom = abs(rect.minY - screen.minY) < eps
        let touchesTop = abs(rect.maxY - screen.maxY) < eps

        let insetLeft = (fitTightly && touchesLeft) ? 0 : padding
        let insetRight = (fitTightly && touchesRight) ? 0 : padding
        let insetBottom = (fitTightly && touchesBottom) ? 0 : padding
        let insetTop = (fitTightly && touchesTop) ? 0 : padding

        result.origin.x += insetLeft
        result.origin.y += insetBottom
        result.size.width -= (insetLeft + insetRight)
        result.size.height -= (insetBottom + insetTop)

        // Never produce a degenerate rect.
        result.size.width = max(result.size.width, 1)
        result.size.height = max(result.size.height, 1)
        return result
    }

}
