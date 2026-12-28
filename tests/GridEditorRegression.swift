// GridEditorRegression.swift
// FrameLit
//
// Drives the real AreaGridView / CommandEditorView with local AppKit events
// inside an isolated, never-ordered-front window and an isolated UserDefaults
// domain. Nothing here posts CGEvents, touches the desktop, TCC or the real
// preferences.

import AppKit
import Foundation

private var failures: [String] = []

private func check(_ condition: Bool, _ message: String) {
    print("\(condition ? "PASS" : "FAIL") \(message)")
    if !condition { failures.append(message) }
}

private func descendants(_ view: NSView) -> [NSView] {
    [view] + view.subviews.flatMap(descendants)
}

private struct RGB { var r: CGFloat; var g: CGFloat; var b: CGFloat }

private func distance(_ a: RGB, _ b: RGB) -> CGFloat {
    max(abs(a.r - b.r), abs(a.g - b.g), abs(a.b - b.b))
}

private let aqua = NSAppearance(named: .aqua)!
private let darkAqua = NSAppearance(named: .darkAqua)!

private func resolved(_ color: NSColor, in appearance: NSAppearance) -> RGB {
    var out = RGB(r: 0, g: 0, b: 0)
    appearance.performAsCurrentDrawingAppearance {
        let img = NSImage(size: NSSize(width: 4, height: 4))
        img.lockFocus()
        color.setFill()
        NSRect(x: 0, y: 0, width: 4, height: 4).fill()
        img.unlockFocus()
        if let rep = img.tiffRepresentation.flatMap({ NSBitmapImageRep(data: $0) }),
           let c = rep.colorAt(x: 2, y: 2)?.usingColorSpace(.sRGB) {
            out = RGB(r: c.redComponent, g: c.greenComponent, b: c.blueComponent)
        } else {
            let c = color.usingColorSpace(.sRGB) ?? .black
            out = RGB(r: c.redComponent, g: c.greenComponent, b: c.blueComponent)
        }
    }
    return out
}

private func isWhite(_ c: RGB) -> Bool { c.r >= 0.96 && c.g >= 0.96 && c.b >= 0.96 }

private func renderedCanvas(in appearance: NSAppearance) -> RGB {
    let fx = Fixture(command: makeCommand(frames: []), appearance: appearance)
    let rep = fx.render()
    let cellW = fx.grid.bounds.width / 24
    let cellH = fx.grid.bounds.height / 12
    return sample(rep, fx.grid, CGPoint(x: 2.5 * cellW, y: 8.5 * cellH))
}

private func isQuietCanvas(_ c: RGB, dark: Bool) -> Bool {
    let expected = renderedCanvas(in: dark ? darkAqua : aqua)
    return !isWhite(c) && distance(c, expected) < 0.08
}

private func selectedFill(in appearance: NSAppearance) -> RGB {
    renderedFill(in: appearance)
}

private func renderedFill(in appearance: NSAppearance) -> RGB {
    let fx = Fixture(command: makeCommand(frames: [frame(0, 0, 24, 12)]), appearance: appearance)
    let rep = fx.render()
    let cellW = fx.grid.bounds.width / 24
    let cellH = fx.grid.bounds.height / 12
    return sample(rep, fx.grid, CGPoint(x: 2.5 * cellW, y: 8.5 * cellH))
}

private func segmentsOf(_ command: CommandSpec) -> [AreaSegment] {
    command.targetArea?.area?.segments ?? []
}

private func makeCommand(axis: CommandAxis = .horizontal,
                         frames: [GridFrame],
                         ids: [UUID]? = nil) -> CommandSpec {
    let segments = frames.enumerated().map { index, frame in
        AreaSegment(id: ids?[index] ?? UUID(), frame: frame)
    }
    return CommandSpec(axis: axis, category: .custom, name: "Grid regression",
                       targetArea: CommandFeature(area: CommandArea(segments: segments)))
}

private func frame(_ x: Int, _ y: Int, _ w: Int, _ h: Int) -> GridFrame {
    GridFrame(origin: GridPoint(x: x, y: y), size: GridSize(width: w, height: h))
}

/// A grid inside an isolated window. Mouse points are in the grid's own
/// (top-left based) coordinates.
private final class Fixture {
    let window: NSWindow
    let grid: AreaGridView
    private(set) var command: CommandSpec
    var changes: [CommandSpec] = []

    init(command: CommandSpec, size: NSSize = NSSize(width: 480, height: 192),
         appearance: NSAppearance = aqua) {
        self.command = command
        window = NSWindow(contentRect: NSRect(origin: NSPoint(x: 40, y: 40),
                                              size: NSSize(width: size.width + 40, height: size.height + 40)),
                          styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.appearance = appearance
        let content = NSView(frame: NSRect(origin: .zero, size: window.contentRect(forFrameRect: window.frame).size))
        window.contentView = content
        grid = AreaGridView(axis: command.axis, command: command)
        grid.translatesAutoresizingMaskIntoConstraints = true
        grid.frame = NSRect(x: 20, y: 20, width: size.width, height: size.height)
        content.addSubview(grid)
        grid.onChange = { [unowned self] updated in
            self.command = updated
            self.changes.append(updated)
            // Mirror the editor: the saved command is pushed back into the view.
            self.grid.update(command: updated)
        }
        content.layoutSubtreeIfNeeded()
    }

    func event(_ type: NSEvent.EventType, _ point: CGPoint) -> NSEvent {
        NSEvent.mouseEvent(with: type, location: grid.convert(point, to: nil),
                           modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                           windowNumber: window.windowNumber, context: nil, eventNumber: 0,
                           clickCount: 1, pressure: 1)!
    }

    func escape() -> NSEvent {
        NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [],
                         timestamp: ProcessInfo.processInfo.systemUptime,
                         windowNumber: window.windowNumber, context: nil,
                         characters: "\u{1b}", charactersIgnoringModifiers: "\u{1b}",
                         isARepeat: false, keyCode: 53)!
    }

    /// Fraction-of-canvas helper for black-box drags: (0,0) top-left, (1,1) bottom-right.
    func p(_ nx: CGFloat, _ ny: CGFloat) -> CGPoint {
        CGPoint(x: grid.bounds.width * nx, y: grid.bounds.height * ny)
    }

    func drag(from a: CGPoint, to b: CGPoint, steps: Int = 8, release: Bool = true) {
        grid.mouseDown(with: event(.leftMouseDown, a))
        for i in 1...steps {
            let t = CGFloat(i) / CGFloat(steps)
            grid.mouseDragged(with: event(.leftMouseDragged,
                                          CGPoint(x: a.x + (b.x - a.x) * t, y: a.y + (b.y - a.y) * t)))
        }
        if release { grid.mouseUp(with: event(.leftMouseUp, b)) }
    }

    func render() -> NSBitmapImageRep {
        let rep = grid.bitmapImageRepForCachingDisplay(in: grid.bounds)!
        grid.cacheDisplay(in: grid.bounds, to: rep)
        return rep
    }

}

private func sample(_ rep: NSBitmapImageRep, _ grid: NSView, _ point: CGPoint) -> RGB {
    let scale = CGFloat(rep.pixelsWide) / grid.bounds.width
    let x = min(rep.pixelsWide - 1, max(0, Int(point.x * scale)))
    let y = min(rep.pixelsHigh - 1, max(0, Int(point.y * scale)))
    let c = rep.colorAt(x: x, y: y)?.usingColorSpace(.sRGB) ?? .black
    return RGB(r: c.redComponent, g: c.greenComponent, b: c.blueComponent)
}

/// Counts maximal runs of white pixels along a horizontal scan line.
private func whiteRuns(_ rep: NSBitmapImageRep, _ grid: NSView, y: CGFloat) -> Int {
    var runs = 0
    var inRun = false
    var x: CGFloat = 4
    while x < grid.bounds.width - 4 {
        let white = isWhite(sample(rep, grid, CGPoint(x: x, y: y)))
        if white && !inRun { runs += 1 }
        inRun = white
        x += 0.5
    }
    return runs
}

private func savePNG(_ rep: NSBitmapImageRep, to path: String) {
    let url = URL(fileURLWithPath: path)
    try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
    if let data = rep.representation(using: .png, properties: [:]) {
        try? data.write(to: url)
    }
}

// MARK: - Tests

private func moveAndClickTests() {
    // Inside drag moves the whole selection and preserves its size and ID.
    let id = UUID()
    let fx = Fixture(command: makeCommand(frames: [frame(6, 3, 8, 4)], ids: [id]))
    let cellW = fx.grid.bounds.width / 24
    let cellH = fx.grid.bounds.height / 12
    let start = CGPoint(x: 10 * cellW, y: 5 * cellH)
    fx.drag(from: start, to: CGPoint(x: start.x + 3 * cellW, y: start.y + cellH))
    check(fx.changes.count == 1, "interior drag commits exactly once on mouseUp")
    let moved = segmentsOf(fx.command)
    check(moved.count == 1 && moved[0].id == id, "interior drag keeps the segment and its stable ID")
    check(moved.first?.frame == frame(9, 4, 8, 4), "interior drag moves the selection and preserves width and height")

    // A plain click inside or outside must not mutate.
    let click = Fixture(command: makeCommand(frames: [frame(6, 3, 8, 4)]))
    let before = click.command
    click.grid.mouseDown(with: click.event(.leftMouseDown, CGPoint(x: 10 * cellW, y: 5 * cellH)))
    click.grid.mouseUp(with: click.event(.leftMouseUp, CGPoint(x: 10 * cellW, y: 5 * cellH)))
    check(click.changes.isEmpty && click.command == before, "click inside the selection does not mutate or collapse it")
    click.grid.mouseDown(with: click.event(.leftMouseDown, CGPoint(x: 22 * cellW, y: 10 * cellH)))
    click.grid.mouseUp(with: click.event(.leftMouseUp, CGPoint(x: 22 * cellW, y: 10 * cellH)))
    check(click.changes.isEmpty && click.command == before, "click on empty canvas does not mutate or collapse the selection")
}

private func boundaryClampedMoveTests() {
    let id = UUID()
    let fx = Fixture(command: makeCommand(frames: [frame(6, 3, 8, 4)], ids: [id]))
    let cellW = fx.grid.bounds.width / 24
    let cellH = fx.grid.bounds.height / 12
    let start = CGPoint(x: 10 * cellW, y: 5 * cellH)

    // Move left past screen edge: clamps to x = 0, preserves width and height
    fx.drag(from: start, to: CGPoint(x: start.x - 15 * cellW, y: start.y))
    check(fx.changes.count == 1, "boundary drag left commits once")
    check(segmentsOf(fx.command).first?.frame == frame(0, 3, 8, 4), "left boundary drag clamps to x=0 and preserves size")
    check(segmentsOf(fx.command).first?.id == id, "boundary drag preserves stable ID")

    // Move right past screen edge: clamps to x = 24 - 8 = 16
    let start2 = CGPoint(x: 4 * cellW, y: 5 * cellH)
    fx.drag(from: start2, to: CGPoint(x: start2.x + 25 * cellW, y: start2.y))
    check(segmentsOf(fx.command).first?.frame == frame(16, 3, 8, 4), "right boundary drag clamps to x=16 and preserves size")

    // Move top past screen edge: clamps to y = 0
    let start3 = CGPoint(x: 20 * cellW, y: 5 * cellH)
    fx.drag(from: start3, to: CGPoint(x: start3.x, y: start3.y - 12 * cellH))
    check(segmentsOf(fx.command).first?.frame == frame(16, 0, 8, 4), "top boundary drag clamps to y=0 and preserves size")

    // Move bottom past screen edge: clamps to y = 12 - 4 = 8
    let start4 = CGPoint(x: 20 * cellW, y: 2 * cellH)
    fx.drag(from: start4, to: CGPoint(x: start4.x, y: start4.y + 15 * cellH))
    check(segmentsOf(fx.command).first?.frame == frame(16, 8, 8, 4), "bottom boundary drag clamps to y=8 and preserves size")
}

private func allEdgeAndCornerResizeTests() {
    let cellW: CGFloat = 20
    let cellH: CGFloat = 16
    let size = NSSize(width: cellW * 24, height: cellH * 12)

    // Left edge resize
    do {
        let fx = Fixture(command: makeCommand(frames: [frame(6, 3, 12, 6)]), size: size)
        let leftHandle = CGPoint(x: 6 * cellW + 2, y: 6 * cellH)
        fx.drag(from: leftHandle, to: CGPoint(x: 2 * cellW, y: 6 * cellH))
        check(segmentsOf(fx.command).first?.frame == frame(2, 3, 16, 6), "left edge resize expands left edge")
    }

    // Right edge resize
    do {
        let fx = Fixture(command: makeCommand(frames: [frame(6, 3, 12, 6)]), size: size)
        let rightHandle = CGPoint(x: 18 * cellW - 2, y: 6 * cellH)
        fx.drag(from: rightHandle, to: CGPoint(x: 22 * cellW, y: 6 * cellH))
        check(segmentsOf(fx.command).first?.frame == frame(6, 3, 16, 6), "right edge resize expands right edge")
    }

    // Top edge resize
    do {
        let fx = Fixture(command: makeCommand(frames: [frame(6, 3, 12, 6)]), size: size)
        let topHandle = CGPoint(x: 12 * cellW, y: 3 * cellH + 2)
        fx.drag(from: topHandle, to: CGPoint(x: 12 * cellW, y: 1 * cellH))
        check(segmentsOf(fx.command).first?.frame == frame(6, 1, 12, 8), "top edge resize expands top edge")
    }

    // Bottom edge resize
    do {
        let fx = Fixture(command: makeCommand(frames: [frame(6, 3, 12, 6)]), size: size)
        let bottomHandle = CGPoint(x: 12 * cellW, y: 9 * cellH - 2)
        fx.drag(from: bottomHandle, to: CGPoint(x: 12 * cellW, y: 11 * cellH))
        check(segmentsOf(fx.command).first?.frame == frame(6, 3, 12, 8), "bottom edge resize expands bottom edge")
    }

    // Top-Left corner resize
    do {
        let fx = Fixture(command: makeCommand(frames: [frame(6, 3, 12, 6)]), size: size)
        let tlHandle = CGPoint(x: 6 * cellW + 2, y: 3 * cellH + 2)
        fx.drag(from: tlHandle, to: CGPoint(x: 4 * cellW, y: 1 * cellH))
        check(segmentsOf(fx.command).first?.frame == frame(4, 1, 14, 8), "top-left corner resizes both edges")
    }

    // Top-Right corner resize
    do {
        let fx = Fixture(command: makeCommand(frames: [frame(6, 3, 12, 6)]), size: size)
        let trHandle = CGPoint(x: 18 * cellW - 2, y: 3 * cellH + 2)
        fx.drag(from: trHandle, to: CGPoint(x: 20 * cellW, y: 1 * cellH))
        check(segmentsOf(fx.command).first?.frame == frame(6, 1, 14, 8), "top-right corner resizes both edges")
    }

    // Bottom-Left corner resize
    do {
        let fx = Fixture(command: makeCommand(frames: [frame(6, 3, 12, 6)]), size: size)
        let blHandle = CGPoint(x: 6 * cellW + 2, y: 9 * cellH - 2)
        fx.drag(from: blHandle, to: CGPoint(x: 4 * cellW, y: 11 * cellH))
        check(segmentsOf(fx.command).first?.frame == frame(4, 3, 14, 8), "bottom-left corner resizes both edges")
    }

    // Bottom-Right corner resize
    do {
        let fx = Fixture(command: makeCommand(frames: [frame(6, 3, 12, 6)]), size: size)
        let brHandle = CGPoint(x: 18 * cellW - 2, y: 9 * cellH - 2)
        fx.drag(from: brHandle, to: CGPoint(x: 20 * cellW, y: 11 * cellH))
        check(segmentsOf(fx.command).first?.frame == frame(6, 3, 14, 8), "bottom-right corner resizes both edges")
    }

    // Minimum clamp: dragging right edge far left cannot shrink below 1 cell
    do {
        let fx = Fixture(command: makeCommand(frames: [frame(6, 3, 12, 6)]), size: size)
        let rightHandle = CGPoint(x: 18 * cellW - 2, y: 6 * cellH)
        fx.drag(from: rightHandle, to: CGPoint(x: 0, y: 6 * cellH))
        let f = segmentsOf(fx.command).first?.frame
        check(f == frame(6, 3, 1, 6), "resize right edge past left clamps to minimum width of 1 cell (got \(String(describing: f)))")
    }

    // Minimum clamp: dragging bottom edge far up cannot shrink below 1 cell
    do {
        let fx = Fixture(command: makeCommand(frames: [frame(6, 3, 12, 6)]), size: size)
        let bottomHandle = CGPoint(x: 12 * cellW, y: 9 * cellH - 2)
        fx.drag(from: bottomHandle, to: CGPoint(x: 12 * cellW, y: 0))
        let f = segmentsOf(fx.command).first?.frame
        check(f == frame(6, 3, 12, 1), "resize bottom edge past top clamps to minimum height of 1 cell (got \(String(describing: f)))")
    }
}

private func oneCellSelectionTests() {
    let cellW: CGFloat = 20
    let cellH: CGFloat = 16
    let size = NSSize(width: cellW * 24, height: cellH * 12)

    // Center drag moves 1-cell selection
    do {
        let fx = Fixture(command: makeCommand(frames: [frame(5, 5, 1, 1)]), size: size)
        let center = CGPoint(x: 5.5 * cellW, y: 5.5 * cellH)
        fx.drag(from: center, to: CGPoint(x: 8.5 * cellW, y: 7.5 * cellH))
        check(segmentsOf(fx.command).first?.frame == frame(8, 7, 1, 1), "one-cell selection moves cleanly while preserving 1x1 size")
    }

    // Corner drag resizes 1-cell selection outward
    do {
        let fx = Fixture(command: makeCommand(frames: [frame(5, 5, 1, 1)]), size: size)
        let br = CGPoint(x: 6.0 * cellW - 1, y: 6.0 * cellH - 1)
        fx.drag(from: br, to: CGPoint(x: 9.0 * cellW, y: 8.0 * cellH))
        check(segmentsOf(fx.command).first?.frame == frame(5, 5, 4, 3), "one-cell selection corner handle resizes outward")
    }
}

private func emptyCanvasDrawTests() {
    let cellW: CGFloat = 20
    let cellH: CGFloat = 16
    let size = NSSize(width: cellW * 24, height: cellH * 12)

    let fx = Fixture(command: makeCommand(frames: [frame(2, 2, 4, 4)]), size: size)
    let start = CGPoint(x: 10 * cellW + 4, y: 4 * cellH + 4)
    let end = CGPoint(x: 16 * cellW + 4, y: 8 * cellH + 4)
    fx.drag(from: start, to: end)
    check(fx.changes.count == 1, "drawing on empty canvas commits new frame on mouseUp")
    check(segmentsOf(fx.command).first?.frame == frame(10, 4, 7, 5), "drawing on empty canvas creates new rectangle covering dragged range")
}

private func presetAndTruthfulRenderingTests() {
    let suite = "com.xxkingstuggle.FrameLit.GridEditorRegression.\(UUID().uuidString)"
    let store = UserDefaults(suiteName: suite)!
    defer { store.removePersistentDomain(forName: suite) }
    let preferences = Preferences(defaults: store)

    for axis in CommandAxis.allCases {
        let command = (axis == .horizontal ? preferences.horizontalCommands : preferences.verticalCommands)
            .first { !$0.isDivider && !$0.isSpecial }!
        let editor = CommandEditorView(command: command, preferences: preferences)
        let popups = descendants(editor).compactMap { $0 as? NSSegmentedControl }
        let titles = popups.first.map { control in (0..<control.segmentCount).map { control.label(forSegment: $0) ?? "" } } ?? []
        let expected = axis == .horizontal
            ? ["6×3", "12×6", "24×12", "36×18", "48×24"]
            : ["3×6", "6×12", "12×24", "18×36", "24×48"]
        check(titles == expected, "\(axis.rawValue): grid preset dropdown offers five symmetric resolutions \(expected) (got \(titles))")
    }

    // Switching presets must NOT mutate, snap, or save existing target geometry!
    do {
        var savedCommand: CommandSpec? = nil
        let unaligned = makeCommand(axis: .horizontal, frames: [frame(1, 1, 3, 3)])
        let window = NSWindow(contentRect: NSRect(x: 40, y: 40, width: 600, height: 500),
                              styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        let editor = CommandEditorView(command: unaligned, preferences: preferences)
        editor.frame = NSRect(x: 0, y: 0, width: 600, height: 500)
        window.appearance = aqua
        window.contentView = editor
        editor.layoutSubtreeIfNeeded()
        editor.onChange = { updated in savedCommand = updated }
        let popup = descendants(editor).compactMap { $0 as? NSSegmentedControl }.first!
        let grid = descendants(editor).compactMap { $0 as? AreaGridView }.first!

        // Switch to coarse preset "6×3" (index 0)
        popup.selectedSegment = 0
        NSApp.sendAction(popup.action!, to: popup.target, from: popup)

        check(savedCommand == nil, "switching preset dropdown does not save or call onChange")
        check(segmentsOf(unaligned).first?.frame == frame(1, 1, 3, 3), "command frame remains un-mutated on coarse preset switch")
        check(grid.preset == GridPreset(axis: .horizontal, divisor: 4), "grid view preset updated to 6×3")

        // Truthful rendering check on 6x3 preset (sample the blank window body,
        // avoiding its traffic lights, placeholder text, resize handles and size HUD):
        // Tile (0, 0) covers canonical 0..<4, 0..<4.
        // The selection covers canonical 1..<4, 1..<4.
        // Therefore, canonical (0.5, 0.5) inside tile (0, 0) is UNSELECTED (neutral canvas),
        // while a point inside canonical 1..<4 is SELECTED (window surface).
        let rep = grid.bitmapImageRepForCachingDisplay(in: grid.bounds)!
        grid.cacheDisplay(in: grid.bounds, to: rep)
        let unitW = grid.bounds.width / 24
        let unitH = grid.bounds.height / 12

        let unselectedSubregion = sample(rep, grid, CGPoint(x: 0.5 * unitW, y: 0.5 * unitH))
        let selectedSubregion = sample(rep, grid, CGPoint(x: 2.5 * unitW, y: 3.3 * unitH))

        check(isQuietCanvas(unselectedSubregion, dark: false), "truthful rendering: uncovered portion retains the quiet neutral canvas")
        check(distance(selectedSubregion, selectedFill(in: aqua)) < 0.08, "truthful rendering: covered portion is a continuous light window surface")
    }
}

private func multipleSegmentsPreservedTests() {
    let id0 = UUID()
    let id1 = UUID()
    let fx = Fixture(command: makeCommand(frames: [frame(0, 0, 4, 4), frame(12, 6, 6, 6)], ids: [id0, id1]))
    let cellW = fx.grid.bounds.width / 24
    let cellH = fx.grid.bounds.height / 12

    let start = CGPoint(x: 2 * cellW, y: 2 * cellH)
    fx.drag(from: start, to: CGPoint(x: 4 * cellW, y: 4 * cellH))

    check(fx.changes.count == 1, "drag on segment 0 commits exactly once")
    let segments = segmentsOf(fx.command)
    check(segments.count == 2, "both segments preserved")
    check(segments.first { $0.id == id0 }?.frame == frame(2, 2, 4, 4), "segment 0 moved with preserved stable ID")
    check(segments.first { $0.id == id1 }?.frame == frame(12, 6, 6, 6), "segment 1 preserved untouched with original ID and frame")
}

private func dragSaveIsolationTests() {
    let fx = Fixture(command: makeCommand(frames: [frame(6, 3, 8, 4)]))
    let cellW = fx.grid.bounds.width / 24
    let cellH = fx.grid.bounds.height / 12
    let start = CGPoint(x: 10 * cellW, y: 5 * cellH)

    fx.grid.mouseDown(with: fx.event(.leftMouseDown, start))
    var zeroSavesDuringDrag = true
    for i in 1...30 {
        let pt = CGPoint(x: start.x + CGFloat(i) * 2, y: start.y + CGFloat(i))
        fx.grid.mouseDragged(with: fx.event(.leftMouseDragged, pt))
        if !fx.changes.isEmpty { zeroSavesDuringDrag = false }
    }
    check(zeroSavesDuringDrag, "zero saves committed during 30 drag steps")
    fx.grid.mouseUp(with: fx.event(.leftMouseUp, CGPoint(x: start.x + 60, y: start.y + 30)))
    check(fx.changes.count == 1, "exactly one save committed on mouseUp")

    // Dragging and returning to start point commits zero saves
    let fx2 = Fixture(command: makeCommand(frames: [frame(6, 3, 8, 4)]))
    fx2.grid.mouseDown(with: fx2.event(.leftMouseDown, start))
    fx2.grid.mouseDragged(with: fx2.event(.leftMouseDragged, CGPoint(x: start.x + 30, y: start.y + 20)))
    fx2.grid.mouseDragged(with: fx2.event(.leftMouseDragged, start))
    fx2.grid.mouseUp(with: fx2.event(.leftMouseUp, start))
    check(fx2.changes.isEmpty, "dragging back to starting position commits 0 saves on mouseUp")
}

private func escapeCancelsGestureTests() {
    let fx = Fixture(command: makeCommand(frames: [frame(6, 3, 8, 4)]))
    let initial = fx.command
    let cellW = fx.grid.bounds.width / 24
    let cellH = fx.grid.bounds.height / 12
    let start = CGPoint(x: 10 * cellW, y: 5 * cellH)
    let target = CGPoint(x: 15 * cellW, y: 7 * cellH)

    fx.grid.mouseDown(with: fx.event(.leftMouseDown, start))
    fx.grid.mouseDragged(with: fx.event(.leftMouseDragged, target))
    check(fx.grid.previewSelectionFrame != nil, "gesture is actively previewing")

    fx.grid.keyDown(with: fx.escape())
    check(fx.grid.previewSelectionFrame == nil, "escape cancels previewSelectionFrame")

    fx.grid.mouseUp(with: fx.event(.leftMouseUp, target))
    check(fx.changes.isEmpty, "escape prevents any commit on mouseUp")
    check(fx.command == initial, "command unchanged after escape cancel")
}

private func livePreviewAndBadgeTests() {
    let suite = "com.xxkingstuggle.FrameLit.LivePreview.\(UUID().uuidString)"
    let store = UserDefaults(suiteName: suite)!
    defer { store.removePersistentDomain(forName: suite) }
    let preferences = Preferences(defaults: store)
    let command = makeCommand(frames: [frame(6, 3, 12, 6)])
    let window = NSWindow(contentRect: NSRect(x: 40, y: 40, width: 600, height: 500),
                          styleMask: [.borderless], backing: .buffered, defer: false)
    window.isReleasedWhenClosed = false
    let editor = CommandEditorView(command: command, preferences: preferences)
    editor.frame = NSRect(x: 0, y: 0, width: 600, height: 500)
    window.contentView = editor
    editor.layoutSubtreeIfNeeded()

    let grid = descendants(editor).compactMap { $0 as? AreaGridView }.first!
    let textFields = descendants(editor).compactMap { $0 as? NSTextField }

    let cellW = grid.bounds.width / 24
    let cellH = grid.bounds.height / 12
    let start = CGPoint(x: 10 * cellW, y: 5 * cellH)
    let target = CGPoint(x: 14 * cellW, y: 6 * cellH)

    let initialTexts = textFields.map(\.stringValue)
    let startLoc = grid.convert(start, to: nil)
    let targetLoc = grid.convert(target, to: nil)

    grid.mouseDown(with: NSEvent.mouseEvent(with: .leftMouseDown, location: startLoc, modifierFlags: [], timestamp: 0, windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!)
    grid.mouseDragged(with: NSEvent.mouseEvent(with: .leftMouseDragged, location: targetLoc, modifierFlags: [], timestamp: 0, windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!)

    let draggingTexts = textFields.map(\.stringValue)
    check(draggingTexts != initialTexts, "badge texts update live during drag before mouseUp")
    grid.mouseUp(with: NSEvent.mouseEvent(with: .leftMouseUp, location: targetLoc, modifierFlags: [], timestamp: 0, windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!)
}

private func oldLocationReturnsToWhiteTests() {
    let fx = Fixture(command: makeCommand(frames: [frame(0, 0, 4, 4)]))
    let cellW = fx.grid.bounds.width / 24
    let cellH = fx.grid.bounds.height / 12
    let oldPoint = CGPoint(x: 2.5 * cellW, y: 2.5 * cellH)
    let newPoint = CGPoint(x: 10.5 * cellW, y: 6.5 * cellH)

    let repBefore = fx.render()
    check(distance(sample(repBefore, fx.grid, oldPoint), selectedFill(in: aqua)) < 0.08, "old region is initially selected")
    check(isQuietCanvas(sample(repBefore, fx.grid, newPoint), dark: false), "new region is initially unselected and neutral")

    fx.drag(from: oldPoint, to: newPoint)

    let repAfter = fx.render()
    check(isQuietCanvas(sample(repAfter, fx.grid, oldPoint), dark: false), "old location visibly returns to neutral canvas after selection moves")
    check(distance(sample(repAfter, fx.grid, newPoint), selectedFill(in: aqua)) < 0.08, "new location becomes a continuous accent selection")
}

private func themeRenderingTests() {
    let environment = ProcessInfo.processInfo.environment
    let buildDir = environment["BUILD_DIR"] ?? "build"
    let artifactsDir = environment["GRID_EDITOR_ARTIFACTS"] ?? "\(buildDir)/grid-editor/grid-editor-shots"

    for (name, appearance) in [("light", aqua), ("dark", darkAqua)] {
        let fx = Fixture(command: makeCommand(frames: [frame(6, 3, 12, 6)]), appearance: appearance)
        let rep = fx.render()
        let accent = resolved(.controlAccentColor, in: appearance)
        let cellW = fx.grid.bounds.width / 24
        let cellH = fx.grid.bounds.height / 12

        let selected = sample(rep, fx.grid, CGPoint(x: 15.5 * cellW, y: 7.5 * cellH))
        check(distance(selected, selectedFill(in: appearance)) < 0.08, "\(name): selected region uses a continuous window surface beneath its decorations")
        let outline = sample(rep, fx.grid, CGPoint(x: 6.0 * cellW, y: 5.5 * cellH))
        check(distance(outline, accent) < 0.10, "\(name): selection has a continuous solid accent outline")
        let selectedRect = GridEditorGeometry(size: fx.grid.bounds.size,
                                              preset: fx.grid.preset).rect(for: frame(6, 3, 12, 6))
        let cornerPoint = CGPoint(x: selectedRect.minX + 0.5,
                                  y: selectedRect.minY + 0.5)
        let cornerOutline = sample(rep, fx.grid,
                                   cornerPoint)
        check(distance(cornerOutline, accent) > 0.12,
              "\(name): selection outline rounds its corner to match the canvas radius (corner \(cornerOutline), accent \(accent))")
        check(isQuietCanvas(cornerOutline, dark: name == "dark"),
              "\(name): selection shadow and fill stop at the same rounded corner (corner \(cornerOutline))")
        let unselected = sample(rep, fx.grid, CGPoint(x: 1.5 * cellW, y: 1.5 * cellH))
        check(isQuietCanvas(unselected, dark: name == "dark"), "\(name): unselected area is quiet neutral canvas, not white tiles")
        let runs = whiteRuns(rep, fx.grid, y: 1.5 * cellH)
        check(runs <= 1, "\(name): unselected row has no separate rounded white tiles (\(runs) white runs)")

        let shotName = "grid-editor-\(name).png"
        savePNG(rep, to: "\(artifactsDir)/\(shotName)")
        savePNG(rep, to: "\(buildDir)/grid-editor/\(shotName)")

        // Verify high-density 36×18 and 48×24 presets render cleanly without Moiré or white tiles
        for (cols, rows, divisor) in [(36, 18, 2.0 / 3.0), (48, 24, 0.5)] {
            let fineFrame = GridFrame(origin: GridPoint(x: cols / 4, y: rows / 4),
                                      size: GridSize(width: cols / 2, height: rows / 2),
                                      version: 1,
                                      grid: GridResolution(columns: cols, rows: rows))
            let fineFx = Fixture(command: makeCommand(frames: [fineFrame]), appearance: appearance)
            fineFx.grid.preset = GridPreset(axis: .horizontal, divisor: divisor)
            let fineRep = fineFx.render()
            let fCellW = fineFx.grid.bounds.width / CGFloat(cols)
            let fCellH = fineFx.grid.bounds.height / CGFloat(rows)
            let fineSel = sample(fineRep, fineFx.grid, CGPoint(x: (CGFloat(cols * 3 / 4) - 2.5) * fCellW,
                                                               y: (CGFloat(rows * 3 / 4) - 1.5) * fCellH))
            let fineUnsel = sample(fineRep, fineFx.grid, CGPoint(x: 1.5 * fCellW, y: 1.5 * fCellH))
            check(distance(fineSel, selectedFill(in: appearance)) < 0.08 && isQuietCanvas(fineUnsel, dark: name == "dark"),
                  "\(name) \(cols)×\(rows): high-density preset keeps window surface and quiet canvas without Moiré")
            savePNG(fineRep, to: "\(artifactsDir)/grid-editor-\(cols)x\(rows)-\(name).png")
            if cols == 48 {
                // Move + resize on 48×24 to verify post-gesture rendering
                fineFx.drag(from: CGPoint(x: 24.0 * fCellW, y: 12.0 * fCellH),
                            to: CGPoint(x: 25.0 * fCellW, y: 13.0 * fCellH))
                fineFx.drag(from: CGPoint(x: 37.0 * fCellW - 1, y: 13.0 * fCellH),
                            to: CGPoint(x: 39.0 * fCellW, y: 13.0 * fCellH))
                let editedRep = fineFx.render()
                savePNG(editedRep, to: "\(artifactsDir)/grid-editor-48x24-edited-\(name).png")
            }
        }
    }
}

private func gridGeometryParityTests() {
    for axis in CommandAxis.allCases {
        let screen = CGRect(x: 0, y: 0, width: 1920, height: 1080)
        let testFrames = [
            frame(0, 0, axis.gridColumns / 2, axis.gridRows),
            frame(axis.gridColumns / 2, 0, axis.gridColumns / 2, axis.gridRows),
            frame(0, 0, axis.gridColumns, axis.gridRows / 2),
            frame(2, 1, 6, 4),
            frame(1, 1, 1, 1)
        ]
        let geom = GridEditorGeometry(size: screen.size, preset: .finest(for: axis))
        for f in testFrames {
            let expected = GridGeometry.rect(for: f, axis: axis, in: screen)
            let actual = geom.rect(for: f)
            check(abs(actual.minX - expected.minX) < 0.001 &&
                  abs(actual.minY - expected.minY) < 0.001 &&
                  abs(actual.width - expected.width) < 0.001 &&
                  abs(actual.height - expected.height) < 0.001,
                  "\(axis.rawValue): frame \(f) GridEditorGeometry exactly matches GridGeometry.rect")
        }
    }
}

private final class SettingsTestDelegate: SettingsWindowDelegate {
    func preferencesDidChange() {}
    func resetDefaults(_ scope: Preferences.ResetScope) {}
}

private func minSettingsWindowLayoutTests() {
    let suite = "com.xxkingstuggle.FrameLit.SettingsLayout.\(UUID().uuidString)"
    let store = UserDefaults(suiteName: suite)!
    defer { store.removePersistentDomain(forName: suite) }
    let preferences = Preferences(defaults: store)
    let delegate = SettingsTestDelegate()
    let controller = SettingsWindowController(preferences: preferences, delegate: delegate)
    let window = controller.window!
    window.setContentSize(NSSize(width: 800, height: 560))
    window.orderFront(nil)
    RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.08))
    window.contentView?.layoutSubtreeIfNeeded()
    let grid = descendants(window.contentView!).compactMap { $0 as? AreaGridView }.first
    window.orderOut(nil)
    check(grid != nil && (grid?.bounds.width ?? 0) >= 300, "grid editor lays out cleanly at minimum 800×560 window size")
}

private func noDragClickPreservesGeometryTests() {
    // 1. Coarse horizontal preset (6x3, divisor 4) with unaligned frame (1, 1, 3, 3)
    let original = frame(1, 1, 3, 3)
    let coarsePreset = GridPreset(axis: .horizontal, divisor: 4)
    let size = NSSize(width: 480, height: 192)

    // Selection rect in 480x192: x=20..80, y=16..64.
    // Handles inside selection and near-edge outside grab margin:
    let testPoints: [(String, CGPoint)] = [
        ("left edge (LayoutReview point)", CGPoint(x: 21, y: 40)),
        ("right edge", CGPoint(x: 79, y: 40)),
        ("top edge", CGPoint(x: 50, y: 17)),
        ("bottom edge", CGPoint(x: 50, y: 63)),
        ("top-left corner", CGPoint(x: 21, y: 17)),
        ("top-right corner", CGPoint(x: 79, y: 17)),
        ("bottom-left corner", CGPoint(x: 21, y: 63)),
        ("bottom-right corner", CGPoint(x: 79, y: 63)),
        ("left outside near-edge", CGPoint(x: 18, y: 40)),
        ("right outside near-edge", CGPoint(x: 82, y: 40)),
        ("top outside near-edge", CGPoint(x: 50, y: 14)),
        ("bottom outside near-edge", CGPoint(x: 50, y: 66)),
        ("top-left outside near-corner", CGPoint(x: 18, y: 14)),
        ("top-right outside near-corner", CGPoint(x: 82, y: 14)),
        ("bottom-left outside near-corner", CGPoint(x: 18, y: 66)),
        ("bottom-right outside near-corner", CGPoint(x: 82, y: 66)),
    ]

    for (desc, point) in testPoints {
        let fx = Fixture(command: makeCommand(frames: [original]), size: size)
        fx.grid.preset = coarsePreset
        fx.grid.mouseDown(with: fx.event(.leftMouseDown, point))
        fx.grid.mouseUp(with: fx.event(.leftMouseUp, point))
        check(fx.changes.isEmpty, "coarse 6x3 no-drag click on \(desc) does not trigger onChange")
        check(segmentsOf(fx.command).first?.frame == original, "coarse 6x3 no-drag click on \(desc) preserves unaligned frame")
    }

    // 2. Fine preset (24x12, divisor 1) on narrow canvas (240x120) with near-edge clicks
    let narrowSize = NSSize(width: 240, height: 120)
    let finePreset = GridPreset(axis: .horizontal, divisor: 1)
    // Frame (2, 2, 4, 3) in 240x120: unit is (10, 10). Rect is x=20..60, y=20..50.
    let narrowOriginal = frame(2, 2, 4, 3)
    let narrowPoints: [(String, CGPoint)] = [
        ("narrow left edge", CGPoint(x: 21, y: 35)),
        ("narrow right edge", CGPoint(x: 59, y: 35)),
        ("narrow top edge", CGPoint(x: 40, y: 21)),
        ("narrow bottom edge", CGPoint(x: 40, y: 49)),
        ("narrow near-edge left outside", CGPoint(x: 18, y: 35)),
        ("narrow near-edge right outside", CGPoint(x: 62, y: 35)),
    ]
    for (desc, point) in narrowPoints {
        let fx = Fixture(command: makeCommand(frames: [narrowOriginal]), size: narrowSize)
        fx.grid.preset = finePreset
        fx.grid.mouseDown(with: fx.event(.leftMouseDown, point))
        fx.grid.mouseUp(with: fx.event(.leftMouseUp, point))
        check(fx.changes.isEmpty, "fine narrow canvas no-drag click on \(desc) does not trigger onChange")
        check(segmentsOf(fx.command).first?.frame == narrowOriginal, "fine narrow canvas no-drag click on \(desc) preserves frame")
    }

    // 3. Vertical coarse preset (3x6, divisor 4) with unaligned frame (1, 1, 3, 3)
    let vertPreset = GridPreset(axis: .vertical, divisor: 4)
    let vertOriginal = frame(1, 1, 3, 3)
    // Vertical grid: 12 cols x 24 rows. In 240x480: unit is (20, 20). Rect is x=20..80, y=20..80.
    let vertFx = Fixture(command: makeCommand(axis: .vertical, frames: [vertOriginal]), size: NSSize(width: 240, height: 480))
    vertFx.grid.preset = vertPreset
    vertFx.grid.mouseDown(with: vertFx.event(.leftMouseDown, CGPoint(x: 21, y: 50)))
    vertFx.grid.mouseUp(with: vertFx.event(.leftMouseUp, CGPoint(x: 21, y: 50)))
    check(vertFx.changes.isEmpty, "vertical coarse no-drag click on edge does not trigger onChange")
    check(segmentsOf(vertFx.command).first?.frame == vertOriginal, "vertical coarse no-drag click preserves unaligned frame")

    // 4. Subpixel / zero-drag events (mouseDragged at same point or < minMoveDistance) must not trigger commit
    let subpixelFx = Fixture(command: makeCommand(frames: [original]), size: size)
    subpixelFx.grid.preset = coarsePreset
    let edgePoint = CGPoint(x: 21, y: 40)
    subpixelFx.grid.mouseDown(with: subpixelFx.event(.leftMouseDown, edgePoint))
    subpixelFx.grid.mouseDragged(with: subpixelFx.event(.leftMouseDragged, edgePoint))
    subpixelFx.grid.mouseUp(with: subpixelFx.event(.leftMouseUp, edgePoint))
    check(subpixelFx.changes.isEmpty, "zero-distance mouseDragged does not trigger onChange")
    check(segmentsOf(subpixelFx.command).first?.frame == original, "zero-distance mouseDragged preserves unaligned frame")

    // 5. Legitimate tiny intentional drag on coarse preset snaps properly when moved to target tile
    let dragFx = Fixture(command: makeCommand(frames: [original]), size: size)
    dragFx.grid.preset = coarsePreset
    // Drag left edge outward past canonical 0 (x=21 dragged to x=0)
    dragFx.drag(from: CGPoint(x: 21, y: 40), to: CGPoint(x: 0, y: 40), steps: 4)
    check(dragFx.changes.count == 1, "intentional drag on coarse preset commits exactly once")
    check(segmentsOf(dragFx.command).first?.frame == frame(0, 1, 4, 3), "intentional left edge drag snaps to x=0 and expands width to 4")
}

private func editorReuseAxisSwitchPresetRetentionTests() {
    let suite = "com.xxkingstuggle.FrameLit.EditorReuse.\(UUID().uuidString)"
    let store = UserDefaults(suiteName: suite)!
    defer { store.removePersistentDomain(forName: suite) }
    let preferences = Preferences(defaults: store)

    var saveCount = 0
    let hCmd = makeCommand(axis: .horizontal, frames: [frame(1, 1, 3, 3)])
    let vCmd = makeCommand(axis: .vertical, frames: [frame(2, 2, 4, 4)])

    let window = NSWindow(contentRect: NSRect(x: 40, y: 40, width: 600, height: 500),
                          styleMask: [.borderless], backing: .buffered, defer: false)
    window.isReleasedWhenClosed = false
    let editor = CommandEditorView(command: hCmd, preferences: preferences)
    editor.frame = NSRect(x: 0, y: 0, width: 600, height: 500)
    window.contentView = editor
    editor.layoutSubtreeIfNeeded()
    editor.onChange = { _ in saveCount += 1 }

    let popup = descendants(editor).compactMap { $0 as? NSSegmentedControl }.first!
    let grid = descendants(editor).compactMap { $0 as? AreaGridView }.first!

    // Initial horizontal state: finest (24x12) by default
    check(popup.label(forSegment: popup.selectedSegment) == "24×12", "reuse test initial horizontal popup is 24 × 12")
    check(grid.preset == GridPreset(axis: .horizontal, divisor: 1), "reuse test initial horizontal grid preset is 24 × 12")

    // 1. Choose horizontal dropdown 6x3 (index 0)
    popup.selectedSegment = 0
    NSApp.sendAction(popup.action!, to: popup.target, from: popup)
    check(popup.label(forSegment: popup.selectedSegment) == "6×3", "horizontal popup updated to 6 × 3")
    check(grid.preset.columns == 6 && grid.preset.rows == 3 && grid.preset.divisor == 4, "horizontal grid preset matches 6 × 3")
    check(saveCount == 0, "selecting horizontal preset does not save")

    // 2. Update to vertical command
    editor.update(command: vCmd)
    check(popup.label(forSegment: popup.selectedSegment) == "12×24", "first vertical popup defaults to finest 12 × 24")
    check(grid.preset.columns == 12 && grid.preset.rows == 24 && grid.preset.divisor == 1, "first vertical grid preset defaults to 12 × 24")
    check(saveCount == 0, "switching to vertical command does not save")

    // Choose vertical dropdown 6x12 (index 1)
    popup.selectedSegment = 1
    NSApp.sendAction(popup.action!, to: popup.target, from: popup)
    check(popup.label(forSegment: popup.selectedSegment) == "6×12", "vertical popup updated to 6 × 12")
    check(grid.preset.columns == 6 && grid.preset.rows == 12 && grid.preset.divisor == 2, "vertical grid preset matches 6 × 12")
    check(saveCount == 0, "selecting vertical preset does not save")

    // 3. Update back to horizontal command
    editor.update(command: hCmd)
    check(popup.label(forSegment: popup.selectedSegment) == "6×3", "returning to horizontal command popup retains remembered 6 × 3")
    check(grid.preset.columns == 6 && grid.preset.rows == 3 && grid.preset.divisor == 4,
          "returning to horizontal command canvas preset retains remembered 6 × 3 (got \(grid.preset.title))")
    check(grid.preset == GridPreset(axis: .horizontal, divisor: 4), "returning to horizontal command canvas agrees with dropdown")
    check(saveCount == 0, "returning to horizontal command does not save")
    check(segmentsOf(hCmd).first?.frame == frame(1, 1, 3, 3), "horizontal command original frame preserved unchanged")

    // 4. Update back to vertical command
    editor.update(command: vCmd)
    check(popup.label(forSegment: popup.selectedSegment) == "6×12", "returning to vertical command popup retains remembered 6 × 12")
    check(grid.preset.columns == 6 && grid.preset.rows == 12 && grid.preset.divisor == 2,
          "returning to vertical command canvas preset retains remembered 6 × 12 (got \(grid.preset.title))")
    check(grid.preset == GridPreset(axis: .vertical, divisor: 2), "returning to vertical command canvas agrees with dropdown")
    check(saveCount == 0, "returning to vertical command does not save")
    check(segmentsOf(vCmd).first?.frame == frame(2, 2, 4, 4), "vertical command original frame preserved unchanged")
}

private func enlargedEditorTests() {
    let suite = "com.xxkingstuggle.FrameLit.Enlarged.\(UUID().uuidString)"
    let store = UserDefaults(suiteName: suite)!
    defer { store.removePersistentDomain(forName: suite) }
    let preferences = Preferences(defaults: store)
    let original = makeCommand(frames: [frame(2, 2, 12, 6)])
    let editor = CommandEditorView(command: original, preferences: preferences)
    let parent = NSWindow(contentRect: NSRect(x: 40, y: 40, width: 600, height: 700),
                          styleMask: [.titled, .closable], backing: .buffered, defer: false)
    parent.isReleasedWhenClosed = false
    parent.contentView = editor
    var changes: [CommandSpec] = []
    editor.onChange = { changes.append($0) }
    let button = descendants(editor).compactMap { $0 as? NSButton }.first { $0.identifier?.rawValue == "gridEditor.expand" }!
    button.performClick(nil)
    guard let controller = editor.enlargedEditor, let window = controller.window else {
        check(false, "enlarge button opens native editor"); return
    }
    window.orderOut(nil)
    defer { editor.closeEnlargedEditor(); parent.close() }
    check(window.styleMask.contains(.resizable), "enlarged window is independently resizable")
    check(window.parent == nil, "enlarged editor can move independently of settings window")
    button.performClick(nil); window.orderOut(nil)
    check(editor.enlargedEditor === controller, "repeated enlarge reuses the existing window")
    let grid = controller.grid
    let smallGrid = descendants(editor).compactMap { $0 as? AreaGridView }.first!
    window.setContentSize(NSSize(width: 1120, height: 828))
    window.contentView!.layoutSubtreeIfNeeded()
    window.appearance = aqua
    grid.displayIfNeeded()
    if let selectedFrame = grid.displayFrames.first,
       let rep = grid.bitmapImageRepForCachingDisplay(in: grid.bounds) {
        grid.cacheDisplay(in: grid.bounds, to: rep)
        let rect = GridEditorGeometry(size: grid.bounds.size, preset: grid.preset).rect(for: selectedFrame)
        let cornerPoint = CGPoint(x: rect.minX + 0.5, y: rect.minY + 0.5)
        let corner = sample(rep, grid, cornerPoint)
        check(distance(corner, resolved(.controlAccentColor, in: aqua)) > 0.12,
              "enlarged canvas selection outline rounds its corner to match the canvas radius (corner \(corner))")
        check(isQuietCanvas(corner, dark: false),
              "enlarged canvas selection shadow and fill stop at the same rounded corner (corner \(corner))")
    } else {
        check(false, "enlarged canvas renders for rounded selection-corner regression")
    }
    let largeSize = grid.bounds.size
    window.setContentSize(NSSize(width: 820, height: 598))
    window.contentView!.layoutSubtreeIfNeeded()
    check(grid.bounds.width < largeSize.width && grid.bounds.height < largeSize.height, "canvas adapts in both dimensions when window shrinks")
    check(largeSize.width > 1000 && grid.bounds.width > 700, "large and compact windows provide a larger editing canvas")
    check(changes.isEmpty && grid.displayFrames == smallGrid.displayFrames, "resizing window never saves or alters target coordinates")
    controller.selectPreset(at: 4)
    check(smallGrid.preset.columns == 48 && grid.preset == smallGrid.preset, "enlarged resolution selection synchronizes to embedded editor")
    check(changes.isEmpty, "resolution switch alone never rewrites selection")
    func event(_ type: NSEvent.EventType, _ point: CGPoint) -> NSEvent {
        NSEvent.mouseEvent(with: type, location: grid.convert(point, to: nil), modifierFlags: [],
                          timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                          context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!
    }
    let a = CGPoint(x: grid.bounds.width * 0.25, y: grid.bounds.height * 0.5)
    let b = CGPoint(x: a.x + grid.bounds.width / 8, y: a.y)
    grid.mouseDown(with: event(.leftMouseDown, a))
    grid.mouseDragged(with: event(.leftMouseDragged, b))
    check(changes.isEmpty, "enlarged drag previews without saving")
    grid.mouseUp(with: event(.leftMouseUp, b))
    check(changes.count == 1, "enlarged drag commits exactly once")
    check(grid.displayFrames == smallGrid.displayFrames && grid.displayFrames.first != segmentsOf(original).first?.frame,
          "enlarged drag synchronizes exact saved geometry to embedded canvas")
    var external = changes.last ?? original
    external.targetArea = original.targetArea
    editor.update(command: external)
    check(grid.displayFrames.first == segmentsOf(original).first?.frame, "command page updates synchronize back to enlarged canvas")
    let environment = ProcessInfo.processInfo.environment
    let buildDir = environment["BUILD_DIR"] ?? "build"
    let output = environment["GRID_EDITOR_ARTIFACTS"] ?? "\(buildDir)/grid-editor-shots"
    for (name, appearance, size) in [("enlarged-light", aqua, NSSize(width: 1120, height: 828)),
                                     ("enlarged-compact", aqua, NSSize(width: 820, height: 598)),
                                     ("enlarged-dark", darkAqua, NSSize(width: 1120, height: 828))] {
        window.appearance = appearance
        window.setContentSize(size)
        let content = window.contentView!
        content.layoutSubtreeIfNeeded()
        check(!content.hasAmbiguousLayout && grid.bounds.height > 250, "\(name) has usable, unambiguous layout")
        if let rep = content.bitmapImageRepForCachingDisplay(in: content.bounds) {
            appearance.performAsCurrentDrawingAppearance { content.cacheDisplay(in: content.bounds, to: rep) }
            try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: output).appendingPathComponent(name + ".png"))
        }
    }
    window.setContentSize(NSSize(width: 820, height: 598))
    window.performClose(nil)
    check(editor.enlargedEditor == nil && parent.childWindows?.isEmpty != false, "closing detached editor releases it and removes parent relationship")
    editor.openEnlargedEditor(); editor.enlargedEditor?.window?.orderOut(nil)
    check(abs((editor.enlargedEditor?.window?.contentView?.bounds.width ?? 0) - 820) < 1, "reopening restores independent window size")
    NotificationCenter.default.post(name: NSWindow.willCloseNotification, object: parent)
    check(editor.enlargedEditor == nil, "closing settings closes even a hidden enlarged editor")
    editor.openEnlargedEditor(); editor.enlargedEditor?.window?.orderOut(nil)
    editor.update(command: makeCommand(axis: .vertical, frames: [frame(0, 0, 6, 24)]))
    check(editor.enlargedEditor == nil, "switching commands closes old detached editor before editing another command")
}

@main
enum GridEditorRegression {
    static func main() {
        _ = NSApplication.shared
        moveAndClickTests()
        boundaryClampedMoveTests()
        allEdgeAndCornerResizeTests()
        oneCellSelectionTests()
        emptyCanvasDrawTests()
        presetAndTruthfulRenderingTests()
        multipleSegmentsPreservedTests()
        dragSaveIsolationTests()
        escapeCancelsGestureTests()
        livePreviewAndBadgeTests()
        oldLocationReturnsToWhiteTests()
        themeRenderingTests()
        gridGeometryParityTests()
        minSettingsWindowLayoutTests()
        noDragClickPreservesGeometryTests()
        editorReuseAxisSwitchPresetRetentionTests()
        enlargedEditorTests()
        print("Grid editor regression: \(failures.count) failures")
        exit(failures.isEmpty ? 0 : 1)
    }
}
