// GridEditorSupport.swift
// FrameLit
//
// Pure, UI-free pieces of the target-area editor: the snap-resolution presets,
// the preview geometry, the move/resize/draw arithmetic and the readout text.
// Legacy grid coordinates remain canonical. Fine-lens edits carry an explicit
// versioned resolution; switching a lens never converts an existing selection.

import CoreGraphics
import Foundation

// MARK: - Presets

/// Snap resolution used while editing. `divisor` canonical cells make up one
/// editor tile, so every preset divides the canonical grid exactly.
struct GridPreset: Equatable, Hashable, Codable {
    let axis: CommandAxis
    /// Original 24×12 / 12×24 canonical cells represented by one editing step.
    /// Fractional divisors express the 36- and 48-column / row fine lenses.
    let divisor: Double

    var columns: Int { Int((Double(axis.gridColumns) / divisor).rounded()) }
    var rows: Int { Int((Double(axis.gridRows) / divisor).rounded()) }
    var resolution: GridResolution { GridResolution(columns: columns, rows: rows) }
    var title: String { "\(columns) × \(rows)" }

    static func presets(for axis: CommandAxis) -> [GridPreset] {
        [4, 2, 1, 2.0 / 3, 0.5].map { GridPreset(axis: axis, divisor: $0) }
    }

    /// Existing pages retain the legacy default; a new lens is opt-in per command.
    static func finest(for axis: CommandAxis) -> GridPreset {
        GridPreset(axis: axis, divisor: 1)
    }

    static func saved(_ title: String, for axis: CommandAxis) -> GridPreset? {
        presets(for: axis).first { $0.title == title }
    }
}

// MARK: - Handles

/// Which edges of a selection a gesture drags. The empty set means "move".
struct GridHandle: OptionSet, Hashable {
    let rawValue: Int
    static let left = GridHandle(rawValue: 1)
    static let right = GridHandle(rawValue: 2)
    static let top = GridHandle(rawValue: 4)
    static let bottom = GridHandle(rawValue: 8)

    var isMove: Bool { isEmpty }
    var isCorner: Bool {
        !intersection([.left, .right]).isEmpty && !intersection([.top, .bottom]).isEmpty
    }
}

// MARK: - Geometry

/// Static preview geometry for one canvas size and preset.
///
/// The canvas content rectangle maps linearly onto the whole screen, exactly
/// like `GridGeometry.rect(for:axis:in:)` maps a frame onto a screen rectangle
/// (`x = minX + origin.x * width / columns`), so a stored frame occupies the
/// same fractions of the preview as of the screen.
struct GridEditorGeometry {
    static let padding: CGFloat = 0

    let size: CGSize
    let preset: GridPreset
    /// The area that stands for the whole screen.
    let content: CGRect
    /// Size of one cell in the active lens.
    let unit: CGSize
    /// Space left between neighbouring tiles.
    let gap: CGFloat
    /// Tile rectangles in row-major order (the drawn tile, inset by the gap).
    let tileRects: [CGRect]
    /// One rounded path per tile, built once per size/preset.
    let tilePaths: [CGPath]
    /// All tiles in a single path, for one-pass fills and strokes.
    let allTilesPath: CGPath

    init(size: CGSize, preset: GridPreset) {
        self.size = size
        self.preset = preset
        let pad = Self.padding
        content = CGRect(x: pad, y: pad,
                         width: max(1, size.width - 2 * pad),
                         height: max(1, size.height - 2 * pad))
        unit = CGSize(width: content.width / CGFloat(preset.columns),
                      height: content.height / CGFloat(preset.rows))
        let tileW = unit.width
        let tileH = unit.height
        gap = 0
        let radius: CGFloat = 0

        var rects: [CGRect] = []
        var paths: [CGPath] = []
        let all = CGMutablePath()
        for row in 0..<preset.rows {
            for col in 0..<preset.columns {
                let rect = CGRect(x: content.minX + CGFloat(col) * tileW,
                                  y: content.minY + CGFloat(row) * tileH,
                                  width: tileW, height: tileH)
                    .insetBy(dx: gap / 2, dy: gap / 2)
                let path = CGPath(roundedRect: rect, cornerWidth: radius, cornerHeight: radius, transform: nil)
                rects.append(rect)
                paths.append(path)
                all.addPath(path)
            }
        }
        tileRects = rects
        tilePaths = paths
        allTilesPath = all
    }

    func tileIndex(col: Int, row: Int) -> Int { row * preset.columns + col }

    func tileRect(col: Int, row: Int) -> CGRect { tileRects[tileIndex(col: col, row: row)] }

    /// The exact rectangle (no gap inset) a canonical frame covers.
    func rect(for frame: GridFrame) -> CGRect {
        let resolution = frame.resolution(for: preset.axis)
        return CGRect(x: content.minX + CGFloat(frame.origin.x) * content.width / CGFloat(resolution.columns),
                      y: content.minY + CGFloat(frame.origin.y) * content.height / CGFloat(resolution.rows),
                      width: CGFloat(frame.size.width) * content.width / CGFloat(resolution.columns),
                      height: CGFloat(frame.size.height) * content.height / CGFloat(resolution.rows))
    }

    /// A view point as (unclamped) cells in the active editing lens.
    func editingPoint(_ point: CGPoint) -> CGPoint {
        CGPoint(x: (point.x - content.minX) / unit.width,
                y: (point.y - content.minY) / unit.height)
    }

    /// A frame in legacy coordinates, expressed in this lens without rounding.
    func editingPoint(for framePoint: GridPoint, in frame: GridFrame) -> CGPoint {
        let resolution = frame.resolution(for: preset.axis)
        return CGPoint(x: CGFloat(framePoint.x) * CGFloat(preset.columns) / CGFloat(resolution.columns),
                       y: CGFloat(framePoint.y) * CGFloat(preset.rows) / CGFloat(resolution.rows))
    }

    func frame(origin: GridPoint, size: GridSize, in preset: GridPreset) -> GridFrame {
        GridFrame(origin: origin, size: size,
                  version: preset.divisor == 1 ? nil : GridFrame.currentVersion,
                  grid: preset.divisor == 1 ? nil : preset.resolution)
    }

    /// A view point as (unclamped) canonical grid coordinates.
    func canonicalPoint(_ point: CGPoint) -> CGPoint {
        CGPoint(x: (point.x - content.minX) / unit.width,
                y: (point.y - content.minY) / unit.height)
    }
}

// MARK: - Gesture arithmetic

enum GridEditing {

    /// Smallest edit step in canonical cells: one editor tile.
    static func minimumSpan(_ preset: GridPreset) -> Int { 1 }

    /// Moves a frame by whole tiles, preserving its size. The result is clamped
    /// so the frame stays on the screen (which may leave it off the tile
    /// lattice only if it was off the lattice already).
    static func moved(_ frame: GridFrame, byCanonical delta: CGPoint, preset: GridPreset) -> GridFrame {
        let stepTilesX = Int(delta.x.rounded())
        let stepTilesY = Int(delta.y.rounded())
        guard stepTilesX != 0 || stepTilesY != 0 else { return frame }

        if preset.divisor < 1 {
            let src = frame.resolution(for: preset.axis)
            let dst = preset.resolution
            let baseX = Int((Double(frame.origin.x) * Double(dst.columns) / Double(src.columns)).rounded())
            let baseY = Int((Double(frame.origin.y) * Double(dst.rows) / Double(src.rows)).rounded())
            let width = max(1, Int((Double(frame.size.width) * Double(dst.columns) / Double(src.columns)).rounded()))
            let height = max(1, Int((Double(frame.size.height) * Double(dst.rows) / Double(src.rows)).rounded()))
            let x = clamp(baseX + stepTilesX, 0, dst.columns - width)
            let y = clamp(baseY + stepTilesY, 0, dst.rows - height)
            return GridFrame(origin: GridPoint(x: x, y: y),
                             size: GridSize(width: width, height: height),
                             version: GridFrame.currentVersion,
                             grid: dst)
        }

        let resolution = frame.resolution(for: preset.axis)
        let stepX = max(1, Int((Double(resolution.columns) / Double(preset.columns)).rounded()))
        let stepY = max(1, Int((Double(resolution.rows) / Double(preset.rows)).rounded()))
        let x = clamp(frame.origin.x + stepTilesX * stepX, 0, resolution.columns - frame.size.width)
        let y = clamp(frame.origin.y + stepTilesY * stepY, 0, resolution.rows - frame.size.height)
        return GridFrame(origin: GridPoint(x: x, y: y), size: frame.size,
                         version: frame.version, grid: frame.grid)
    }

    /// Drags the edges named by `handle` to the tile boundary nearest the
    /// canonical point. Edges not named stay exactly where they were, and the
    /// result is at least one tile large and inside the screen.
    static func resized(_ frame: GridFrame, handle: GridHandle, to point: CGPoint, preset: GridPreset) -> GridFrame {
        if preset.divisor < 1 {
            let src = frame.resolution(for: preset.axis)
            let dst = preset.resolution
            var x0 = Int((Double(frame.origin.x) * Double(dst.columns) / Double(src.columns)).rounded())
            var x1 = Int((Double(frame.origin.x + frame.size.width) * Double(dst.columns) / Double(src.columns)).rounded())
            var y0 = Int((Double(frame.origin.y) * Double(dst.rows) / Double(src.rows)).rounded())
            var y1 = Int((Double(frame.origin.y + frame.size.height) * Double(dst.rows) / Double(src.rows)).rounded())
            if handle.contains(.left) {
                x0 = clamp(Int(point.x.rounded()), 0, max(0, x1 - 1))
            }
            if handle.contains(.right) {
                x1 = clamp(Int(point.x.rounded()), min(dst.columns, x0 + 1), dst.columns)
            }
            if handle.contains(.top) {
                y0 = clamp(Int(point.y.rounded()), 0, max(0, y1 - 1))
            }
            if handle.contains(.bottom) {
                y1 = clamp(Int(point.y.rounded()), min(dst.rows, y0 + 1), dst.rows)
            }
            return GridFrame(origin: GridPoint(x: x0, y: y0),
                             size: GridSize(width: x1 - x0, height: y1 - y0),
                             version: GridFrame.currentVersion,
                             grid: dst)
        }

        let resolution = frame.resolution(for: preset.axis)
        let stepX = max(1, Int((Double(resolution.columns) / Double(preset.columns)).rounded()))
        let stepY = max(1, Int((Double(resolution.rows) / Double(preset.rows)).rounded()))
        var x0 = frame.origin.x, x1 = frame.origin.x + frame.size.width
        var y0 = frame.origin.y, y1 = frame.origin.y + frame.size.height
        if handle.contains(.left) {
            x0 = clamp(Int(point.x.rounded()) * stepX, 0, max(0, x1 - 1))
        }
        if handle.contains(.right) {
            x1 = clamp(Int(point.x.rounded()) * stepX, min(resolution.columns, x0 + 1), resolution.columns)
        }
        if handle.contains(.top) {
            y0 = clamp(Int(point.y.rounded()) * stepY, 0, max(0, y1 - 1))
        }
        if handle.contains(.bottom) {
            y1 = clamp(Int(point.y.rounded()) * stepY, min(resolution.rows, y0 + 1), resolution.rows)
        }
        return GridFrame(origin: GridPoint(x: x0, y: y0),
                         size: GridSize(width: x1 - x0, height: y1 - y0),
                         version: frame.version, grid: frame.grid)
    }

    /// The tile under a canonical point, clamped to the lattice.
    static func tile(at point: CGPoint, preset: GridPreset) -> (col: Int, row: Int) {
        (clamp(Int(point.x.rounded(.down)), 0, preset.columns - 1),
         clamp(Int(point.y.rounded(.down)), 0, preset.rows - 1))
    }

    /// The frame covering every tile from `a` to `b` inclusive.
    static func drawn(from a: (col: Int, row: Int), to b: (col: Int, row: Int), preset: GridPreset) -> GridFrame {
        GridFrame(
            origin: GridPoint(x: min(a.col, b.col), y: min(a.row, b.row)),
            size: GridSize(width: abs(a.col - b.col) + 1, height: abs(a.row - b.row) + 1),
            version: preset.divisor == 1 ? nil : GridFrame.currentVersion,
            grid: preset.divisor == 1 ? nil : preset.resolution)
    }

    /// Smallest rectangle containing every frame — the rectangle
    /// `GridGeometry.rect(for: CommandArea, …)` resolves an area to.
    static func union(of frames: [GridFrame]) -> GridFrame? {
        guard let first = frames.first else { return nil }
        var x0 = first.origin.x, y0 = first.origin.y
        var x1 = x0 + first.size.width, y1 = y0 + first.size.height
        for frame in frames.dropFirst() {
            x0 = min(x0, frame.origin.x)
            y0 = min(y0, frame.origin.y)
            x1 = max(x1, frame.origin.x + frame.size.width)
            y1 = max(y1, frame.origin.y + frame.size.height)
        }
        return GridFrame(origin: GridPoint(x: x0, y: y0), size: GridSize(width: x1 - x0, height: y1 - y0))
    }

    /// Edit-resolution hit zones: which handle of `rect` a point grabs, or
    /// `nil` when it is outside the selection and its grab margin. An empty
    /// handle is the interior (move). Edge bands shrink on small selections so
    /// a movable centre always remains.
    static func handle(at point: CGPoint, in rect: CGRect,
                       band: CGFloat = 7, outside: CGFloat = 4) -> GridHandle? {
        guard rect.insetBy(dx: -outside, dy: -outside).contains(point) else { return nil }
        let bx = min(band, rect.width / 3)
        let by = min(band, rect.height / 3)
        var handle: GridHandle = []
        if point.x <= rect.minX + bx { handle.insert(.left) }
        if point.x >= rect.maxX - bx { handle.insert(.right) }
        if point.y <= rect.minY + by { handle.insert(.top) }
        if point.y >= rect.maxY - by { handle.insert(.bottom) }
        return handle
    }

    static func clamp(_ value: Int, _ low: Int, _ high: Int) -> Int {
        max(low, min(high, value))
    }
}

// MARK: - Readout

enum GridReadout {

    private static let superscripts: [Character: Character] = [
        "0": "⁰", "1": "¹", "2": "²", "3": "³", "4": "⁴",
        "5": "⁵", "6": "⁶", "7": "⁷", "8": "⁸", "9": "⁹",
    ]
    private static let subscripts: [Character: Character] = [
        "0": "₀", "1": "₁", "2": "₂", "3": "₃", "4": "₄",
        "5": "₅", "6": "₆", "7": "₇", "8": "₈", "9": "₉",
    ]

    /// `numerator/denominator` with Unicode super/subscripts around U+2044.
    static func fractionLabel(_ numerator: Int, _ denominator: Int) -> String {
        let top = String(numerator).map { superscripts[$0] ?? $0 }
        let bottom = String(denominator).map { subscripts[$0] ?? $0 }
        return String(top) + "\u{2044}" + String(bottom)
    }

    /// A fraction of the screen in lowest terms: `0`, `1`, `½`-style otherwise.
    static func reduced(_ numerator: Int, of denominator: Int) -> String {
        guard numerator != 0 else { return "0" }
        let g = gcd(abs(numerator), denominator)
        let n = numerator / g, d = denominator / g
        return d == 1 ? String(n) : fractionLabel(n, d)
    }

    static func sizeText(_ frame: GridFrame, axis: CommandAxis) -> String {
        let resolution = frame.resolution(for: axis)
        return "\(reduced(frame.size.width, of: resolution.columns)) × \(reduced(frame.size.height, of: resolution.rows))"
    }

    /// Localized live readout of the rectangle a command's area resolves to.
    static func text(for frame: GridFrame?, axis: CommandAxis) -> String {
        guard let frame else {
            return Localization.string("command:content.targetArea.readout.empty")
        }
        let resolution = frame.resolution(for: axis)
        return Localization.format("command:content.targetArea.readout",
                                   reduced(frame.size.width, of: resolution.columns),
                                   reduced(frame.size.height, of: resolution.rows),
                                   reduced(frame.origin.x, of: resolution.columns),
                                   reduced(frame.origin.y, of: resolution.rows))
    }

    static func percentText(_ span: Int, of total: Int) -> String {
        guard total > 0 else { return "0%" }
        let pct = (Double(span) / Double(total)) * 100.0
        return "\(Int(pct.rounded()))%"
    }

    /// Percentage size + grid origin capsule readout (e.g. `50% × 100% · 起点 (0, 0)`).
    static func stageCapsuleText(for frame: GridFrame?, axis: CommandAxis) -> String {
        guard let frame else {
            return Localization.string("command:content.targetArea.readout.empty")
        }
        let resolution = frame.resolution(for: axis)
        return Localization.format(
            "command:stage.readout.percentOrigin",
            percentText(frame.size.width, of: resolution.columns),
            percentText(frame.size.height, of: resolution.rows),
            "\(frame.origin.x)",
            "\(frame.origin.y)"
        )
    }

    private static func gcd(_ a: Int, _ b: Int) -> Int {
        b == 0 ? a : gcd(b, a % b)
    }
}
