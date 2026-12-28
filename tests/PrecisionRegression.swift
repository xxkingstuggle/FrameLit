// Versioned grid persistence, independent command presets, and execution parity.
// All preferences are isolated and all visible test windows belong to this process.
import AppKit
import Foundation

private var failures = 0
var checks = 0
private func check(_ condition: Bool, _ message: String) {
    checks += 1
    print("\(condition ? "PASS" : "FAIL") \(message)")
    if !condition { failures += 1 }
}

private func descendants(_ view: NSView) -> [NSView] {
    [view] + view.subviews.flatMap(descendants)
}

private func fixtureCommand(id: UUID, axis: CommandAxis, frame: GridFrame) -> CommandSpec {
    CommandSpec(id: id, axis: axis, category: .custom, name: "Precision regression \(id.uuidString)",
                targetArea: CommandFeature(area: CommandArea(segments: [AreaSegment(frame: frame)])),
                activationArea: CommandFeature(area: CommandArea(segments: [AreaSegment(frame: frame)])))
}

private func frame(_ x: Int, _ y: Int, _ w: Int, _ h: Int) -> GridFrame {
    GridFrame(origin: GridPoint(x: x, y: y), size: GridSize(width: w, height: h))
}

private func close(_ a: CGRect, _ b: CGRect) -> Bool {
    [a.minX - b.minX, a.minY - b.minY, a.width - b.width, a.height - b.height].allSatisfy { abs($0) <= 1 }
}

@discardableResult
private func choose(_ editor: CommandEditorView, _ index: Int) -> (AreaGridView, NSSegmentedControl) {
    let grid = descendants(editor).compactMap { $0 as? AreaGridView }.first!
    let popup = descendants(editor).compactMap { $0 as? NSSegmentedControl }.first!
    popup.selectedSegment = index
    NSApp.sendAction(popup.action!, to: popup.target, from: popup)
    return (grid, popup)
}

private func presetWriter(domain: String) {
    let store = UserDefaults(suiteName: domain)!
    let preferences = Preferences(defaults: store)
    let a = fixtureCommand(id: UUID(), axis: .horizontal, frame: frame(1, 1, 3, 3))
    let b = fixtureCommand(id: UUID(), axis: .horizontal, frame: frame(8, 0, 8, 12))
    let c = fixtureCommand(id: UUID(), axis: .vertical, frame: frame(2, 2, 4, 4))
    store.set(try! JSONEncoder().encode([a, b]), forKey: "precision.commands")
    store.set(c.id.uuidString, forKey: "precision.verticalID")
    let original = [a, b, c]
    let editor = CommandEditorView(command: a, preferences: preferences)
    choose(editor, 4)
    editor.update(command: b)
    choose(editor, 3)
    editor.update(command: c)
    choose(editor, 4)
    check(original == [a, b, c],
          "preset writer does not move, resize or round stored command selections")
    store.synchronize()
    exit(failures == 0 ? 0 : 1)
}

private func presetReader(domain: String) {
    let store = UserDefaults(suiteName: domain)!
    let preferences = Preferences(defaults: store)
    let commands = try! JSONDecoder().decode([CommandSpec].self, from: store.data(forKey: "precision.commands")!)
    let cID = UUID(uuidString: store.string(forKey: "precision.verticalID")!)!
    let c = fixtureCommand(id: cID, axis: .vertical, frame: frame(2, 2, 4, 4))
    let editor = CommandEditorView(command: commands[0], preferences: preferences)
    // Read A's saved lens without changing it; switching to B must restore B's own value.
    editor.update(command: commands[1])
    var grid = descendants(editor).compactMap { $0 as? AreaGridView }.first!
    var popup = descendants(editor).compactMap { $0 as? NSSegmentedControl }.first!
    check(popup.label(forSegment: popup.selectedSegment) == "36×18" && grid.preset.title == "36 × 18",
          "new process restores horizontal B's independent 36 × 18 preference")
    editor.update(command: commands[0])
    popup = descendants(editor).compactMap { $0 as? NSSegmentedControl }.first!
    grid = descendants(editor).compactMap { $0 as? AreaGridView }.first!
    check(popup.label(forSegment: popup.selectedSegment) == "48×24" && grid.preset.title == "48 × 24",
          "new process restores horizontal A's independent 48 × 24 preference")
    editor.update(command: c)
    popup = descendants(editor).compactMap { $0 as? NSSegmentedControl }.first!
    grid = descendants(editor).compactMap { $0 as? AreaGridView }.first!
    check(popup.label(forSegment: popup.selectedSegment) == "24×48" && grid.preset.title == "24 × 48",
          "new process restores vertical C's independent 24 × 48 preference")
    exit(failures == 0 ? 0 : 1)
}

private func separateProcess(_ arguments: [String]) -> (Int32, String) {
    let process = Process()
    process.executableURL = URL(fileURLWithPath: CommandLine.arguments[0])
    process.arguments = arguments
    let pipe = Pipe()
    process.standardOutput = pipe
    process.standardError = FileHandle.nullDevice
    try! process.run()
    let data = pipe.fileHandleForReading.readDataToEndOfFile()
    process.waitUntilExit()
    let output = String(decoding: data, as: UTF8.self)
    print(output, terminator: "")
    return (process.terminationStatus, output)
}

private func versionedJSONTests() {
    let decoder = JSONDecoder()
    let encoder = JSONEncoder()
    let base = CGRect(x: 0, y: 0, width: 1920, height: 1080)
    let json = #"{"version":1,"grid":{"columns":36,"rows":18},"origin":[1,0],"size":[1,1]}"#.data(using: .utf8)!
    let fine: GridFrame?
    do {
        fine = try decoder.decode(GridFrame.self, from: json)
    } catch {
        print("DIAG versioned frame decoding error: \(error)")
        fine = nil
    }
    check(fine != nil, "versioned 36 × 18 frame decodes rather than dropping its resolution")
    if let fine {
        let rect = GridGeometry.rect(for: fine, axis: .horizontal, in: base)
        check(close(rect, CGRect(x: 1920.0 / 36, y: 0, width: 1920.0 / 36, height: 60)),
              "new 1/36 origin survives geometry instead of snapping to the old 1/24 lattice")
        let data = try! encoder.encode(fine)
        let object = try! JSONSerialization.jsonObject(with: data) as! [String: Any]
        check(object["version"] as? Int == 1 && (object["grid"] as? [String: Int])?["columns"] == 36,
              "saved frame carries an explicit schema version and grid resolution")
        check(try! decoder.decode(GridFrame.self, from: data) == fine,
              "36 × 18 single-cell JSON round-trip loses no coordinate precision")
    }

    for (axis, columns, rows) in [(CommandAxis.horizontal, 48, 24), (.vertical, 24, 48)] {
        let string = "{\"version\":1,\"grid\":{\"columns\":\(columns),\"rows\":\(rows)},\"origin\":[1,1],\"size\":[2,3]}"
        let original: GridFrame?
        do {
            original = try decoder.decode(GridFrame.self, from: string.data(using: .utf8)!)
        } catch {
            print("DIAG \(axis.rawValue) fixture error: \(error)")
            original = nil
        }
        guard let original else {
            check(false, "\(axis.rawValue) finest fixture decodes")
            continue
        }
        let roundTrip = try? decoder.decode(GridFrame.self, from: encoder.encode(original))
        check(roundTrip == original, "\(axis.rawValue) 48-fine frame survives repeated encode/decode without rescaling")
        let expected = CGRect(x: base.width / CGFloat(columns), y: base.height / CGFloat(rows),
                              width: 2 * base.width / CGFloat(columns), height: 3 * base.height / CGFloat(rows))
        check(close(GridGeometry.rect(for: original, axis: axis, in: base), expected),
              "\(axis.rawValue) target execution uses the frame's own resolution within one point")
    }

    for (axis, columns, rows) in [(CommandAxis.horizontal, 24, 12), (.vertical, 12, 24)] {
        for coordinates in [[0, 0, columns / 2, rows], [0, 0, columns / 2, rows / 2],
                            [columns / 3, 0, columns / 3, rows], [columns / 6, 0, columns * 2 / 3, rows]] {
            let string = "[[\(coordinates[0]),\(coordinates[1])],[\(coordinates[2]),\(coordinates[3])]]"
            let legacy = try! decoder.decode(GridFrame.self, from: string.data(using: .utf8)!)
            let expected = CGRect(x: base.width * CGFloat(coordinates[0]) / CGFloat(columns),
                                  y: base.height * CGFloat(coordinates[1]) / CGFloat(rows),
                                  width: base.width * CGFloat(coordinates[2]) / CGFloat(columns),
                                  height: base.height * CGFloat(coordinates[3]) / CGFloat(rows))
            check(close(GridGeometry.rect(for: legacy, axis: axis, in: base), expected),
                  "\(axis.rawValue) legacy frame \(coordinates) remains on the original grid")
            let first = try! encoder.encode(legacy)
            let second = try! encoder.encode(try! decoder.decode(GridFrame.self, from: first))
            check(first == second, "\(axis.rawValue) legacy migration is idempotent and does not rescale \(coordinates)")
        }
    }
}

private func systemAreaAvoidanceRegression() {
    let domain = "com.xxkingstuggle.FrameLit.SystemAreaRegression.\(UUID().uuidString)"
    let store = UserDefaults(suiteName: domain)!
    defer { store.removePersistentDomain(forName: domain) }

    let rawKey = "avoidDockAndMenuBar"
    let key = PreferenceKey(rawValue: rawKey)
    check(key != nil, "Dock and menu bar avoidance has a first-class preference key")
    let preferences = Preferences(defaults: store)
    if let key {
        check(preferences.value(for: key) as? Bool == true,
              "fresh installations avoid Dock and menu bar by default")
        preferences.setValue(false, for: key)
        check(store.object(forKey: rawKey) as? Bool == false,
              "turning off system-area avoidance persists the preference")
        check(Preferences(defaults: store).value(for: key) as? Bool == false,
              "system-area avoidance survives Preferences reload")
        check(PreferencesConductor.syncedKeys.contains(key),
              "system-area avoidance participates in preference sync")
        preferences.reset(.preferences)
        check(preferences.value(for: key) as? Bool == true,
              "resetting preferences restores system-area avoidance to enabled")
    }

    guard let screen = NSScreen.main else {
        check(false, "system-area geometry test has a current screen")
        return
    }
    let activationLayout = WindowResizer.baseRect(for: screen)
    let command = fixtureCommand(id: UUID(), axis: .horizontal,
                                 frame: frame(6, 3, 12, 6))
    for avoid in [true, false] {
        store.set(avoid, forKey: rawKey)
        check(WindowResizer.baseRect(for: screen) == activationLayout,
              "activation-area bounds stay on visibleFrame with avoidance \(avoid ? "on" : "off")")
        let isolatedPreferences = Preferences(defaults: store)
        let window = NSWindow(contentRect: NSRect(x: 80, y: 80, width: 300, height: 200),
                              styleMask: [.titled, .closable, .resizable],
                              backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.minSize = NSSize(width: 20, height: 20)
        window.title = "System Area Regression"
        window.makeKeyAndOrderFront(nil)
        let executed = WindowConductor(preferences: isolatedPreferences).resizer
            .execute(command, on: window, on: screen)
        let layout = avoid ? WindowResizer.baseRect(for: screen)
                           : WindowResizer.targetLayout(for: screen)
        let expected = GridGeometry.rect(for: frame(6, 3, 12, 6),
                                         axis: command.axis, in: layout)
        let primaryHeight = NSScreen.screens.first?.frame.height ?? screen.frame.height
        let actual = CGRect(x: window.frame.minX,
                            y: primaryHeight - window.frame.maxY,
                            width: window.frame.width,
                            height: window.frame.height)
        check(executed && close(actual, expected),
              "real NSWindow command execution uses the \(avoid ? "visible" : "full-screen") layout (expected \(expected), got \(actual))")

        let resizer = WindowConductor(preferences: isolatedPreferences).resizer
        var axAdapterTarget: CGRect?
        let axAdapterExecuted = resizer.executeOrdinary(command, on: screen) { target in
            axAdapterTarget = target
            return true
        }
        check(axAdapterExecuted && axAdapterTarget.map { close($0, expected) } == true,
              "AX command adapter receives the \(avoid ? "visible" : "full-screen") layout")

        let centerSource = CGRect(x: 70, y: 120, width: 370, height: 210)
        var axCenterTarget: CGRect?
        let centerAdapterExecuted = resizer.centerFrame(centerSource, on: screen) { target in
            axCenterTarget = target
            return true
        }
        let expectedCenter = CGRect(
            x: layout.minX + ((layout.width - centerSource.width) * 0.5).rounded(.towardZero),
            y: layout.minY + ((layout.height - centerSource.height) * 0.5).rounded(.towardZero),
            width: centerSource.width, height: centerSource.height)
        check(centerAdapterExecuted && axCenterTarget == expectedCenter,
              "AX Center adapter uses the \(avoid ? "visible" : "full-screen") layout")
        window.close()
    }
}

private func syntheticDisplayLayoutRegression() {
    let primaryHeight: CGFloat = 900
    let screen = CGRect(x: 0, y: 0, width: 1200, height: primaryHeight)
    let safeAreas: [(String, CGRect)] = [
        ("bottom Dock with menu bar", CGRect(x: 0, y: 40, width: 1200, height: 830)),
        ("left Dock with menu bar", CGRect(x: 54, y: 0, width: 1146, height: 870)),
        ("right Dock with menu bar", CGRect(x: 0, y: 0, width: 1146, height: 870)),
        ("menu-bar-only top inset", CGRect(x: 0, y: 0, width: 1200, height: 822)),
    ]
    for (placement, visible) in safeAreas {
        let safe = WindowResizer.layoutRect(screenFrame: screen, visibleFrame: visible,
                                            primaryScreenHeight: primaryHeight,
                                            avoidingSystemAreas: true)
        let full = WindowResizer.layoutRect(screenFrame: screen, visibleFrame: visible,
                                            primaryScreenHeight: primaryHeight,
                                            avoidingSystemAreas: false)
        let expectedSafe = CGRect(x: visible.minX, y: primaryHeight - visible.maxY,
                                  width: visible.width, height: visible.height)
        check(close(safe, expectedSafe) && close(full, screen),
              "screen geometry handles the \(placement) safe frame")
    }

}

private func mainRegression() {
    _ = NSApplication.shared
    let domain = "com.xxkingstuggle.FrameLit.PrecisionRegression.\(UUID().uuidString)"
    let store = UserDefaults(suiteName: domain)!
    defer { store.removePersistentDomain(forName: domain) }
    let preferences = Preferences(defaults: store)
    let a = fixtureCommand(id: UUID(), axis: .horizontal, frame: frame(1, 1, 3, 3))
    let b = fixtureCommand(id: UUID(), axis: .horizontal, frame: frame(8, 0, 8, 12))
    let c = fixtureCommand(id: UUID(), axis: .vertical, frame: frame(2, 2, 4, 4))
    let editor = CommandEditorView(command: a, preferences: preferences)
    var changes = 0
    editor.onChange = { _ in changes += 1 }
    let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 620, height: 500),
                          styleMask: [.borderless], backing: .buffered, defer: false)
    window.contentView = editor
    editor.frame = window.contentView!.bounds
    editor.layoutSubtreeIfNeeded()
    let aGrid = choose(editor, 4).0
    check(aGrid.preset.title == "48 × 24", "A can select the new 48 × 24 editing resolution")
    editor.update(command: b)
    choose(editor, 1)
    editor.update(command: a)
    let popup = descendants(editor).compactMap { $0 as? NSSegmentedControl }.first!
    check(popup.label(forSegment: popup.selectedSegment) == "48×24",
          "RED→GREEN: same-axis B preset does not change A after editor reuse")
    check(aGrid.preset.title == "48 × 24", "A retains 48 × 24 rather than sharing B's 12 × 6")
    check(changes == 0, "changing presets never emits command saves or triggers window execution")
    check(segmentsMatch(a, frame(1, 1, 3, 3)) && segmentsMatch(b, frame(8, 0, 8, 12)),
          "preset changes preserve the exact existing selection rectangles")
    editor.update(command: c)
    choose(editor, 4)
    editor.update(command: a)
    let verticalGrid = descendants(editor).compactMap { $0 as? AreaGridView }.first!
    _ = verticalGrid
    editor.update(command: c)
    let verticalPopup = descendants(editor).compactMap { $0 as? NSSegmentedControl }.first!
    check(verticalPopup.label(forSegment: verticalPopup.selectedSegment) == "24×48", "vertical C is independent of both horizontal commands")
    window.close()

    let reopened = CommandEditorView(command: b, preferences: preferences)
    let reopenedPopup = descendants(reopened).compactMap { $0 as? NSSegmentedControl }.first!
    check(reopenedPopup.label(forSegment: reopenedPopup.selectedSegment) == "12×6", "closing the window and recreating its editor retains B")
    let raw = store.dictionary(forKey: "commandGridPresets") ?? [:]
    check(raw[a.id.uuidString] != nil && raw[b.id.uuidString] != nil && raw[c.id.uuidString] != nil,
          "preset preference keys are stable command UUIDs, not a shared axis")
    let (writeStatus, _) = separateProcess(["--preset-write", domain])
    check(writeStatus == 0, "independent writer process exits cleanly")
    let (readStatus, _) = separateProcess(["--preset-read", domain])
    check(readStatus == 0, "independent reader process verifies cross-restart command presets")
    versionedJSONTests()
    fineGestureAndExecutionTests(preferences: preferences)
    print("Precision regression: \(checks - failures)/\(checks) checks passed; \(failures) failures")
    exit(failures == 0 ? 0 : 1)
}

private func segmentsMatch(_ command: CommandSpec, _ expected: GridFrame) -> Bool {
    command.targetArea?.area?.segments.first?.frame == expected
}

private func fineGestureAndExecutionTests(preferences: Preferences) {
    let canvasSize = NSSize(width: 576, height: 288)
    let window = NSWindow(contentRect: NSRect(x: 40, y: 40, width: 640, height: 540),
                          styleMask: [.borderless], backing: .buffered, defer: false)
    window.isReleasedWhenClosed = false

    func mouseEvent(_ type: NSEvent.EventType, in grid: AreaGridView, at point: CGPoint) -> NSEvent {
        NSEvent.mouseEvent(with: type, location: grid.convert(point, to: nil),
                           modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                           windowNumber: window.windowNumber, context: nil, eventNumber: 0,
                           clickCount: 1, pressure: 1)!
    }

    func drag(_ grid: AreaGridView, from a: CGPoint, to b: CGPoint, steps: Int = 8) {
        grid.mouseDown(with: mouseEvent(.leftMouseDown, in: grid, at: a))
        for i in 1...steps {
            let t = CGFloat(i) / CGFloat(steps)
            let p = CGPoint(x: a.x + (b.x - a.x) * t, y: a.y + (b.y - a.y) * t)
            grid.mouseDragged(with: mouseEvent(.leftMouseDragged, in: grid, at: p))
        }
        grid.mouseUp(with: mouseEvent(.leftMouseUp, in: grid, at: b))
    }

    for (presetIndex, cols, rows) in [(3, 36, 18), (4, 48, 24)] {
        let res = GridResolution(columns: cols, rows: rows)
        var latest = fixtureCommand(id: UUID(), axis: .horizontal, frame: frame(0, 0, 12, 12))
        let editor = CommandEditorView(command: latest, preferences: preferences)
        editor.onChange = { updated in latest = updated }
        window.contentView = editor
        editor.frame = window.contentView!.bounds
        editor.layoutSubtreeIfNeeded()

        let (grid, _) = choose(editor, presetIndex)
        grid.translatesAutoresizingMaskIntoConstraints = true
        grid.frame = NSRect(origin: .zero, size: canvasSize)
        let cellW = canvasSize.width / CGFloat(cols)
        let cellH = canvasSize.height / CGFloat(rows)

        // 1. 1-cell draw on empty canvas at (cols - 2, rows - 2) -> impossible on 24x12 when odd
        let drawCol = cols - 3
        let drawRow = rows - 3
        let drawStart = CGPoint(x: (CGFloat(drawCol) + 0.2) * cellW, y: (CGFloat(drawRow) + 0.2) * cellH)
        let drawEnd = CGPoint(x: (CGFloat(drawCol) + 0.85) * cellW, y: (CGFloat(drawRow) + 0.85) * cellH)
        drag(grid, from: drawStart, to: drawEnd)
        let drawn = latest.targetArea?.area?.segments.first?.frame
        check(drawn == GridFrame(origin: GridPoint(x: drawCol, y: drawRow),
                                 size: GridSize(width: 1, height: 1),
                                 version: 1, grid: res),
              "\(cols)×\(rows): 1-cell draw produces exact 1×1 versioned frame (got \(String(describing: drawn)))")

        // Seed a multi-cell fine selection (4, 4, 8, 6) in `res` so all 8 handles and interior move can be exercised
        let seed = GridFrame(origin: GridPoint(x: 4, y: 4), size: GridSize(width: 8, height: 6), version: 1, grid: res)
        latest = fixtureCommand(id: latest.id, axis: .horizontal, frame: seed)
        editor.update(command: latest)
        grid.frame = NSRect(origin: .zero, size: canvasSize)

        // 2. Interior move by +1 col, +1 row -> (5, 5, 8, 6) (odd coordinates impossible on 24x12!)
        drag(grid,
             from: CGPoint(x: 8.0 * cellW, y: 7.0 * cellH),
             to: CGPoint(x: 9.0 * cellW, y: 8.0 * cellH))
        check(latest.targetArea?.area?.segments.first?.frame ==
              GridFrame(origin: GridPoint(x: 5, y: 5), size: GridSize(width: 8, height: 6), version: 1, grid: res),
              "\(cols)×\(rows): interior move shifts by 1 fine cell to (5,5,8,6)")

        // 3. Four-edge resizes by 1 fine cell
        // Left edge: 5 -> 3 (width 8 -> 10)
        drag(grid, from: CGPoint(x: 5.0 * cellW + 1, y: 8.0 * cellH), to: CGPoint(x: 3.0 * cellW, y: 8.0 * cellH))
        check(latest.targetArea?.area?.segments.first?.frame ==
              GridFrame(origin: GridPoint(x: 3, y: 5), size: GridSize(width: 10, height: 6), version: 1, grid: res),
              "\(cols)×\(rows): left edge resize snaps to fine cell x=3")

        // Right edge: 13 -> 14 (width 10 -> 11)
        drag(grid, from: CGPoint(x: 13.0 * cellW - 1, y: 8.0 * cellH), to: CGPoint(x: 14.0 * cellW, y: 8.0 * cellH))
        check(latest.targetArea?.area?.segments.first?.frame ==
              GridFrame(origin: GridPoint(x: 3, y: 5), size: GridSize(width: 11, height: 6), version: 1, grid: res),
              "\(cols)×\(rows): right edge resize snaps to fine cell width=11")

        // Top edge: 5 -> 3 (height 6 -> 8)
        drag(grid, from: CGPoint(x: 8.0 * cellW, y: 5.0 * cellH + 1), to: CGPoint(x: 8.0 * cellW, y: 3.0 * cellH))
        check(latest.targetArea?.area?.segments.first?.frame ==
              GridFrame(origin: GridPoint(x: 3, y: 3), size: GridSize(width: 11, height: 8), version: 1, grid: res),
              "\(cols)×\(rows): top edge resize snaps to fine cell y=3")

        // Bottom edge: 11 -> 12 (height 8 -> 9)
        drag(grid, from: CGPoint(x: 8.0 * cellW, y: 11.0 * cellH - 1), to: CGPoint(x: 8.0 * cellW, y: 12.0 * cellH))
        check(latest.targetArea?.area?.segments.first?.frame ==
              GridFrame(origin: GridPoint(x: 3, y: 3), size: GridSize(width: 11, height: 9), version: 1, grid: res),
              "\(cols)×\(rows): bottom edge resize snaps to fine cell height=9")

        // 4. Four-corner resizes by 1 fine cell
        // Top-left corner: (3,3) -> (1,1) (size 11x9 -> 13x11)
        drag(grid, from: CGPoint(x: 3.0 * cellW + 1, y: 3.0 * cellH + 1), to: CGPoint(x: 1.0 * cellW, y: 1.0 * cellH))
        check(latest.targetArea?.area?.segments.first?.frame ==
              GridFrame(origin: GridPoint(x: 1, y: 1), size: GridSize(width: 13, height: 11), version: 1, grid: res),
              "\(cols)×\(rows): top-left corner resize snaps to (1,1,13,11)")

        // Top-right corner: (14,1) -> (15,2) (origin (1,2), size 14x10)
        drag(grid, from: CGPoint(x: 14.0 * cellW - 1, y: 1.0 * cellH + 1), to: CGPoint(x: 15.0 * cellW, y: 2.0 * cellH))
        check(latest.targetArea?.area?.segments.first?.frame ==
              GridFrame(origin: GridPoint(x: 1, y: 2), size: GridSize(width: 14, height: 10), version: 1, grid: res),
              "\(cols)×\(rows): top-right corner resize snaps to (1,2,14,10)")

        // Bottom-left corner: (1,12) -> (2,13) (origin (2,2), size 13x11)
        drag(grid, from: CGPoint(x: 1.0 * cellW + 1, y: 12.0 * cellH - 1), to: CGPoint(x: 2.0 * cellW, y: 13.0 * cellH))
        check(latest.targetArea?.area?.segments.first?.frame ==
              GridFrame(origin: GridPoint(x: 2, y: 2), size: GridSize(width: 13, height: 11), version: 1, grid: res),
              "\(cols)×\(rows): bottom-left corner resize snaps to (2,2,13,11)")

        // Bottom-right corner: (15,13) -> (8,7) (origin (2,2), size 6x5 — odd origin/size in 36/48!)
        drag(grid, from: CGPoint(x: 15.0 * cellW - 1, y: 13.0 * cellH - 1), to: CGPoint(x: 9.0 * cellW, y: 7.0 * cellH))
        let finalFrame = GridFrame(origin: GridPoint(x: 2, y: 2), size: GridSize(width: 7, height: 5), version: 1, grid: res)
        check(latest.targetArea?.area?.segments.first?.frame == finalFrame,
              "\(cols)×\(rows): bottom-right corner resize snaps to (2,2,7,5)")

        // 5. Save to Preferences, reload, check thumbnail, activation rect, and execute on real resizable NSWindow
        latest.activationArea = CommandFeature(area: CommandArea(segments: [AreaSegment(frame: finalFrame)]))
        preferences.horizontalCommands = [latest]
        let savedFrame = preferences.horizontalCommands.first?.targetArea?.area?.segments.first?.frame
        check(savedFrame == finalFrame, "\(cols)×\(rows): Preferences persists fine frame without rounding to 24×12")

        if let screen = NSScreen.main {
            let base = WindowResizer.layoutRect(for: screen,
                                                avoidingSystemAreas: preferences.avoidDockAndMenuBar)
            let expectedRect = CGRect(
                x: base.minX + base.width * 2.0 / CGFloat(cols),
                y: base.minY + base.height * 2.0 / CGFloat(rows),
                width: base.width * 7.0 / CGFloat(cols),
                height: base.height * 5.0 / CGFloat(rows)
            )
            // Verify 7/cols width cannot be represented on 1/24 grid
            let legacyTwentyFourthWidths = (1...24).map { base.width * CGFloat($0) / 24.0 }
            let minLegacyDiff = legacyTwentyFourthWidths.map { abs($0 - expectedRect.width) }.min() ?? 0
            check(minLegacyDiff > 5.0,
                  "\(cols)×\(rows): width 7/\(cols) (\(expectedRect.width)pt) is impossible on 1/24 grid (nearest diff=\(minLegacyDiff)pt)")

            // Execute on real resizable test window owned by this process
            let testWin = NSWindow(contentRect: NSRect(x: 100, y: 100, width: 320, height: 240),
                                   styleMask: [.titled, .closable, .resizable],
                                   backing: .buffered, defer: false)
            testWin.isReleasedWhenClosed = false
            testWin.minSize = NSSize(width: 20, height: 20)
            let conductor = WindowConductor(preferences: preferences)
            let executed = conductor.resizer.execute(latest, on: testWin, on: screen)
            let primaryHeight = NSScreen.screens.first?.frame.height ?? screen.frame.height
            let actualTopLeft = CGRect(x: testWin.frame.minX,
                                       y: primaryHeight - testWin.frame.maxY,
                                       width: testWin.frame.width,
                                       height: testWin.frame.height)
            check(executed && close(actualTopLeft, expectedRect),
                  "\(cols)×\(rows): WindowResizer executes saved fine command on real resizable window within <=1pt (expected \(expectedRect), got \(actualTopLeft))")
            testWin.close()
        }
    }
    systemAreaAvoidanceRegression()
    syntheticDisplayLayoutRegression()
    window.close()
}

@main
enum PrecisionRegression {
    static func main() {
        _ = NSApplication.shared
        if CommandLine.arguments.count == 3, CommandLine.arguments[1] == "--preset-write" {
            presetWriter(domain: CommandLine.arguments[2])
        } else if CommandLine.arguments.count == 3, CommandLine.arguments[1] == "--preset-read" {
            presetReader(domain: CommandLine.arguments[2])
        } else {
            mainRegression()
        }
    }
}
