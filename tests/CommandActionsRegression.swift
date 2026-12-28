import AppKit
import Foundation

private final class CommandActionsTestDelegate: SettingsWindowDelegate {
    var changeCount = 0
    func preferencesDidChange() { changeCount += 1 }
    func resetDefaults(_ scope: Preferences.ResetScope) {}
}

@main
enum CommandActionsRegression {
    static func descendants(_ view: NSView) -> [NSView] {
        [view] + view.subviews.flatMap(descendants)
    }

    static func pump(_ seconds: TimeInterval = 0.08) {
        RunLoop.current.run(until: Date().addingTimeInterval(seconds))
    }

    static func check(_ condition: Bool, _ message: String, failures: inout [String]) {
        print("\(condition ? "PASS" : "FAIL") \(message)")
        if !condition { failures.append(message) }
    }

    static func customCommand(_ name: String, axis: CommandAxis = .horizontal) -> CommandSpec {
        CommandSpec(axis: axis,
                    category: .custom,
                    name: name,
                    targetArea: CommandFeature(available: true, enabled: true, area: CommandArea()),
                    activationArea: CommandFeature(available: true, enabled: true, area: CommandArea()),
                    keyboardShortcut: CommandShortcutFeature(available: true, enabled: false),
                    visibleInGreenButtonMenu: CommandFeature(available: true, enabled: true),
                    visibleInMenuBar: CommandFeature(available: true, enabled: true))
    }

    static func add(_ command: CommandSpec, to preferences: Preferences) {
        preferences.horizontalCommands.append(command)
        preferences.saveCommands()
    }

    static func row(for command: CommandSpec, in root: NSView) -> NSView? {
        descendants(root).first(where: {
            $0.identifier?.rawValue == "command.row.context"
                && descendants($0).compactMap({ $0 as? ClickableView })
                    .contains(where: { $0.command?.id == command.id })
        })
    }

    static func clickSheetButton(_ title: String, in sheet: NSWindow?, failures: inout [String]) {
        guard let sheet else {
            check(false, "confirmation sheet is attached to Settings", failures: &failures)
            return
        }
        sheet.contentView?.layoutSubtreeIfNeeded()
        let buttons = descendants(sheet.contentView ?? NSView()).compactMap { $0 as? NSButton }
        guard let button = buttons.first(where: { $0.title == title }) else {
            check(false, "confirmation sheet exposes “\(title)”", failures: &failures)
            return
        }
        button.performClick(nil)
        pump()
    }

    static func requestSegmentRemoval(_ index: Int, in grid: AreaGridView,
                                      sheetWindow: NSWindow? = nil,
                                      failures: inout [String]) -> NSWindow? {
        let frames = grid.displayFrames
        guard frames.indices.contains(index) else {
            check(false, "target area exposes the requested segment", failures: &failures)
            return nil
        }
        let geometry = GridEditorGeometry(size: grid.bounds.size, preset: grid.preset)
        let rect = geometry.rect(for: frames[index])
        let point = grid.convert(CGPoint(x: rect.midX, y: rect.midY), to: nil)
        let event = NSEvent.mouseEvent(with: .rightMouseDown, location: point,
                                       modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                       windowNumber: grid.window?.windowNumber ?? 0,
                                       context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!
        guard let menu = grid.menu(for: event), let item = menu.items.first,
              let action = item.action else {
            check(false, "right-clicking a target segment exposes its remove action", failures: &failures)
            return nil
        }
        check(NSApp.sendAction(action, to: item.target, from: item),
              "segment context-menu action is connected", failures: &failures)
        pump()
        return (sheetWindow ?? grid.window)?.attachedSheet
    }

    private static func makeDivider() -> CommandSpec {
        CommandSpec(axis: .horizontal, category: .divider)
    }

    private static func rowBackground(for command: CommandSpec, in root: NSView) -> ClickableView? {
        guard let row = row(for: command, in: root) else { return nil }
        return descendants(row).compactMap { $0 as? ClickableView }
            .first(where: { $0.command?.id == command.id })
    }

    private static func exerciseCommandRowDragging(failures: inout [String]) {
        let domain = "com.xxkingstuggle.FrameLit.CommandReorderRegression.\(UUID().uuidString)"
        let store = UserDefaults(suiteName: domain)!
        defer { store.removePersistentDomain(forName: domain) }

        let a = customCommand("A Drag")
        let dividerOne = makeDivider()
        let b = customCommand("B Drag")
        let dividerTwo = makeDivider()
        let c = customCommand("C Drag")
        let initial = [a, dividerOne, b, dividerTwo, c]
        let initialPreferences = Preferences(defaults: store)
        initialPreferences.horizontalCommands = initial
        initialPreferences.setValue(true, for: .horizontalExpanded)
        initialPreferences.saveCommands()
        var notificationCount = 0
        var deleteCount = 0
        var commandChangeCount = 0
        var rowClickCount = 0

        func buildSection() -> (NSWindow, CommandListSectionView) {
            let loaded = Preferences(defaults: store)
            loaded.setValue(true, for: .horizontalExpanded)
            let section = CommandListSectionView(axis: .horizontal,
                                                 commands: loaded.horizontalCommands,
                                                 preferences: loaded)
            section.onReorder = { command, destination in
                guard let index = loaded.horizontalCommands.firstIndex(where: { $0.id == command.id }),
                      loaded.horizontalCommands.indices.contains(destination), index != destination else { return }
                let moved = loaded.horizontalCommands.remove(at: index)
                loaded.horizontalCommands.insert(moved, at: min(destination, loaded.horizontalCommands.count))
                loaded.saveCommands()
                notificationCount += 1
            }
            section.onDelete = { _ in deleteCount += 1 }
            section.onCommandChange = { _ in commandChangeCount += 1 }
            section.onSelect = { _ in rowClickCount += 1 }
            let window = NSWindow(contentRect: NSRect(x: -3800, y: -3800, width: 520, height: 230),
                                  styleMask: [.titled], backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            let splitContent = NSView(frame: NSRect(x: 0, y: 0, width: 520, height: 230))
            section.frame = NSRect(x: 0, y: 0, width: 260, height: 230)
            splitContent.addSubview(section)
            let editorPane = NSView(frame: NSRect(x: 260, y: 0, width: 260, height: 230))
            editorPane.identifier = NSUserInterfaceItemIdentifier("command.editor.pane")
            splitContent.addSubview(editorPane)
            window.contentView = splitContent
            window.makeKeyAndOrderFront(nil)
            window.contentView?.layoutSubtreeIfNeeded()
            pump()
            return (window, section)
        }

        func order() -> [UUID] { Preferences(defaults: store).horizontalCommands.map(\.id) }

        func drag(_ command: CommandSpec, to target: CommandSpec,
                  in window: NSWindow, section: CommandListSectionView,
                  releaseAt customReleasePoint: CGPoint? = nil,
                  label: String, failures: inout [String]) {
            guard let sourceView = rowBackground(for: command, in: section),
                  let targetView = rowBackground(for: target, in: section),
                  sourceView.window === window, targetView.window === window else {
                check(false, "\(label): source and destination rows are visible to AppKit",
                      failures: &failures)
                return
            }
            section.layoutSubtreeIfNeeded()
            let startLocal = CGPoint(x: 3, y: sourceView.bounds.midY)
            let start = sourceView.convert(startLocal, to: nil)
            let end = customReleasePoint
                ?? targetView.convert(CGPoint(x: 3, y: targetView.bounds.midY), to: nil)
            let clicksBefore = rowClickCount
            check(sourceView.hitTest(startLocal) === sourceView,
                  "\(label): mouse-down starts in the row's non-button drag handle",
                  failures: &failures)
            func event(_ type: NSEvent.EventType, _ point: CGPoint) -> NSEvent {
                NSEvent.mouseEvent(with: type, location: point, modifierFlags: [],
                                   timestamp: ProcessInfo.processInfo.systemUptime,
                                   windowNumber: window.windowNumber, context: nil,
                                   eventNumber: 0, clickCount: 1, pressure: 1)!
            }
            sourceView.mouseDown(with: event(.leftMouseDown, start))
            sourceView.mouseDragged(with: event(.leftMouseDragged,
                                                CGPoint(x: (start.x + end.x) / 2,
                                                        y: (start.y + end.y) / 2)))
            sourceView.mouseDragged(with: event(.leftMouseDragged, end))
            sourceView.mouseUp(with: event(.leftMouseUp, end))
            pump(0.24)
            let expectedClicks = command.isDivider ? 0 : 1
            check(rowClickCount == clicksBefore + expectedClicks,
                  "\(label): only command rows select on mouse-down",
                  failures: &failures)
        }

        var (window, section) = buildSection()
        drag(a, to: c, in: window, section: section,
             label: "ordinary command moves across three rows and two dividers",
             failures: &failures)
        check(order() == [dividerOne.id, b.id, dividerTwo.id, c.id, a.id],
              "dragging an ordinary command down inserts it at the destination and persists adjacent order",
              failures: &failures)
        window.close()

        (window, section) = buildSection()
        drag(dividerOne, to: c, in: window, section: section,
             label: "divider moves down across ordinary rows",
             failures: &failures)
        check(order() == [b.id, dividerTwo.id, c.id, dividerOne.id, a.id],
              "dragging a divider down preserves every intervening row and persists order",
              failures: &failures)
        window.close()

        (window, section) = buildSection()
        drag(dividerOne, to: b, in: window, section: section,
             label: "divider moves up across ordinary rows",
             failures: &failures)
        check(order() == [dividerOne.id, b.id, dividerTwo.id, c.id, a.id],
              "dragging a divider up restores its destination order",
              failures: &failures)
        window.close()

        (window, section) = buildSection()
        drag(b, to: dividerOne, in: window, section: section,
             label: "ordinary command moves up",
             failures: &failures)
        check(order() == [b.id, dividerOne.id, dividerTwo.id, c.id, a.id],
              "dragging an ordinary command up persists its new position",
              failures: &failures)
        check(notificationCount == 4,
              "each multi-row drag persists and notifies once after its final drop",
              failures: &failures)
        check(Preferences(defaults: store).horizontalCommands.map(\.id)
                == [b.id, dividerOne.id, dividerTwo.id, c.id, a.id],
              "reordered rows reload in the saved order from a fresh Preferences instance",
              failures: &failures)

        let unchanged = order()
        section.filterCommands(matching: "Drag")
        check(!section.canMove(b, by: 1),
              "reorder menu is disabled while search filtering hides intervening rows",
              failures: &failures)
        drag(b, to: c, in: window, section: section,
             label: "filtered rows cannot be dragged into a partial-list order",
             failures: &failures)
        check(order() == unchanged, "search-filtered drag leaves persisted order unchanged", failures: &failures)
        section.filterCommands(matching: "")

        let visibleRow = row(for: b, in: section)
        let controls = visibleRow.map { descendants($0).compactMap { $0 as? NSButton } } ?? []
        let remove = controls.first { $0.action.map(NSStringFromSelector) == "removeCommand" }
        let menuBar = controls.first { $0.identifier?.rawValue == "menuBar" }
        check(remove != nil && menuBar != nil, "command row retains delete and menu-bar controls",
              failures: &failures)
        if let remove, let menuBar {
            let removeHitPoint = section.convert(remove.convert(CGPoint(x: remove.bounds.midX,
                                                                        y: remove.bounds.midY), to: nil), from: nil)
            let menuPoint = section.convert(menuBar.convert(CGPoint(x: menuBar.bounds.midX,
                                                                    y: menuBar.bounds.midY), to: nil), from: nil)
            let deleteHit = section.hitTest(removeHitPoint)
            let menuBarHit = section.hitTest(menuPoint)
            let deleteAction = (deleteHit as? NSButton)?.action.map(NSStringFromSelector)
            let menuBarIdentifier = (menuBarHit as? NSButton)?.identifier?.rawValue
            check(deleteAction == "removeCommand" && menuBarIdentifier == "menuBar",
                  "delete and visibility buttons keep their native hit targets",
                  failures: &failures)
            if let sourceView = rowBackground(for: b, in: section) {
                let buttonPoint = menuBar.convert(CGPoint(x: menuBar.bounds.midX,
                                                          y: menuBar.bounds.midY), to: nil)
                drag(b, to: b, in: window, section: section, releaseAt: buttonPoint,
                     label: "drag passes over menu-bar visibility control",
                     failures: &failures)
                check(order() == unchanged && sourceView.command?.visibleInMenuBar?.enabled == true,
                      "dragging over a visibility button neither reorders nor toggles it",
                      failures: &failures)
                let removeWinPoint = remove.convert(CGPoint(x: remove.bounds.midX,
                                                            y: remove.bounds.midY), to: nil)
                drag(b, to: b, in: window, section: section, releaseAt: removeWinPoint,
                     label: "drag passes over delete control",
                     failures: &failures)
                check(order() == unchanged && deleteCount == 0,
                      "dragging over delete neither removes the row nor changes order",
                      failures: &failures)

                let outsidePoint = section.convert(
                    CGPoint(x: section.bounds.maxX + 24, y: section.bounds.midY), to: nil)
                drag(b, to: b, in: window, section: section, releaseAt: outsidePoint,
                     label: "drag released over the right-side editor pane",
                     failures: &failures)
                check(order() == unchanged && deleteCount == 0,
                      "release over the editor pane cannot reorder or delete a command",
                      failures: &failures)
            }
        }
        check(deleteCount == 0 && commandChangeCount == 0,
              "row dragging never invokes delete or visibility actions", failures: &failures)

        if let expand = descendants(section).compactMap({ $0 as? NSButton })
            .first(where: { $0.action.map(NSStringFromSelector) == "toggleExpanded" }),
           let action = expand.action {
            _ = NSApp.sendAction(action, to: expand.target, from: expand)
            check(!section.canMove(b, by: 1), "reorder menu is disabled while its section is collapsed",
                  failures: &failures)
            check(!section.canBeginReorder(b), "collapsed section rejects command-row drag gestures",
                  failures: &failures)
        } else {
            check(false, "command section exposes its collapse control for drag regression", failures: &failures)
        }
        check(order() == unchanged, "collapsing the section never changes saved command order", failures: &failures)
        window.close()
    }

    private static func exerciseCommandListAutoscroll(failures: inout [String]) {
        let domain = "com.xxkingstuggle.FrameLit.CommandAutoscrollRegression.\(UUID().uuidString)"
        let store = UserDefaults(suiteName: domain)!
        defer { store.removePersistentDomain(forName: domain) }

        let commands = (0..<32).map { index -> CommandSpec in
            index.isMultiple(of: 5) ? makeDivider() : customCommand("Scroll row \(index)")
        }
        let preferences = Preferences(defaults: store)
        preferences.horizontalCommands = commands
        preferences.setValue(true, for: .horizontalExpanded)
        preferences.saveCommands()
        var moveNotifications = 0

        let section = CommandListSectionView(axis: .horizontal,
                                             commands: commands,
                                             preferences: preferences)
        section.onReorder = { command, destination in
            guard let index = preferences.horizontalCommands.firstIndex(where: { $0.id == command.id }),
                  preferences.horizontalCommands.indices.contains(destination), index != destination else { return }
            let moved = preferences.horizontalCommands.remove(at: index)
            preferences.horizontalCommands.insert(moved, at: min(destination, preferences.horizontalCommands.count))
            preferences.saveCommands()
            moveNotifications += 1
        }
        section.frame = NSRect(x: 0, y: 0, width: 520, height: 42 + CGFloat(commands.count * 30))
        let scrollView = NSScrollView(frame: NSRect(x: 0, y: 0, width: 520, height: 170))
        scrollView.hasVerticalScroller = true
        scrollView.autohidesScrollers = false
        scrollView.documentView = section
        let window = NSWindow(contentRect: NSRect(x: -3800, y: -3800, width: 520, height: 170),
                              styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = scrollView
        window.makeKeyAndOrderFront(nil)
        window.contentView?.layoutSubtreeIfNeeded()
        section.layoutSubtreeIfNeeded()
        pump()

        guard let source = rowBackground(for: commands[30], in: section) else {
            check(false, "long command list exposes its lower divider drag source", failures: &failures)
            window.close()
            return
        }
        let clipView = scrollView.contentView
        let maxOrigin = max(0, section.bounds.height - clipView.bounds.height)
        clipView.scroll(to: NSPoint(x: clipView.bounds.origin.x, y: maxOrigin))
        scrollView.reflectScrolledClipView(clipView)
        pump()
        let originBefore = clipView.bounds.origin.y
        let sourceWasVisible = !source.visibleRect.isEmpty
        let start = source.convert(CGPoint(x: 3, y: source.bounds.midY), to: nil)
        let edge = clipView.convert(CGPoint(x: clipView.bounds.midX,
                                            y: clipView.bounds.maxY - 2), to: nil)
        func event(_ type: NSEvent.EventType, _ point: CGPoint) -> NSEvent {
            NSEvent.mouseEvent(with: type, location: point, modifierFlags: [],
                               timestamp: ProcessInfo.processInfo.systemUptime,
                               windowNumber: window.windowNumber, context: nil,
                               eventNumber: 0, clickCount: 1, pressure: 1)!
        }
        source.mouseDown(with: event(.leftMouseDown, start))
        for _ in 0..<48 {
            source.mouseDragged(with: event(.leftMouseDragged, edge))
        }
        let originAfter = clipView.bounds.origin.y
        check(sourceWasVisible,
              "lower divider is visible as a drag source in the real scroll view",
              failures: &failures)
        check(originBefore > 0 && originAfter < originBefore,
              "dragging a lower divider to the top edge autoscrolls the real clip view (\(originBefore) → \(originAfter))",
              failures: &failures)
        guard let firstRow = rowBackground(for: commands[0], in: section) else {
            check(false, "top command remains available after edge autoscroll", failures: &failures)
            source.mouseUp(with: event(.leftMouseUp, edge))
            window.close()
            return
        }
        let dropPoint = firstRow.convert(CGPoint(x: 3, y: firstRow.bounds.midY), to: nil)
        source.mouseDragged(with: event(.leftMouseDragged, dropPoint))
        source.mouseUp(with: event(.leftMouseUp, dropPoint))
        pump(0.24)
        let reloadedOrder = Preferences(defaults: store).horizontalCommands.map(\.id)
        check(reloadedOrder.first == commands[30].id,
              "edge autoscroll lets the lower divider drop on the first row and persists across model reload",
              failures: &failures)
        check(moveNotifications == 1,
              "long drag saves the complete destination order once (got \(moveNotifications))",
              failures: &failures)
        window.close()
    }

    private static func exerciseLiveRowDragPresentation(failures: inout [String]) {
        let domain = "com.xxkingstuggle.FrameLit.LiveCommandDragRegression.\(UUID().uuidString)"
        let store = UserDefaults(suiteName: domain)!
        defer { store.removePersistentDomain(forName: domain) }

        let a = customCommand("Live drag A")
        let b = customCommand("Live drag B")
        let divider = makeDivider()
        let c = customCommand("Live drag C")
        let commands = [a, b, divider, c]
        let preferences = Preferences(defaults: store)
        preferences.horizontalCommands = commands
        preferences.setValue(true, for: .horizontalExpanded)
        preferences.saveCommands()

        let section = CommandListSectionView(axis: .horizontal,
                                             commands: commands,
                                             preferences: preferences)
        var reorderCallbackCount = 0
        section.onReorder = { command, destination in
            guard let index = preferences.horizontalCommands.firstIndex(where: { $0.id == command.id }),
                  preferences.horizontalCommands.indices.contains(destination), index != destination else { return }
            let moved = preferences.horizontalCommands.remove(at: index)
            preferences.horizontalCommands.insert(moved, at: min(destination, preferences.horizontalCommands.count))
            preferences.saveCommands()
            reorderCallbackCount += 1
        }
        section.frame = NSRect(x: 0, y: 0, width: 260, height: 230)
        let root = NSView(frame: NSRect(x: 0, y: 0, width: 520, height: 230))
        root.wantsLayer = true
        root.layer?.backgroundColor = NSColor.windowBackgroundColor.cgColor
        root.addSubview(section)
        root.addSubview(NSView(frame: NSRect(x: 260, y: 0, width: 260, height: 230)))
        let window = NSWindow(contentRect: NSRect(x: -3800, y: -3800, width: 520, height: 230),
                              styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = root
        window.makeKeyAndOrderFront(nil)
        root.layoutSubtreeIfNeeded()
        section.layoutSubtreeIfNeeded()
        pump()

        guard let source = rowBackground(for: a, in: section),
              let sourceRow = row(for: a, in: section),
              let neighborRow = row(for: b, in: section),
              let target = rowBackground(for: c, in: section) else {
            check(false, "live drag regression exposes source, neighbor, and target rows", failures: &failures)
            window.close()
            return
        }
        func event(_ type: NSEvent.EventType, _ point: CGPoint) -> NSEvent {
            NSEvent.mouseEvent(with: type, location: point, modifierFlags: [],
                               timestamp: ProcessInfo.processInfo.systemUptime,
                               windowNumber: window.windowNumber, context: nil,
                               eventNumber: 0, clickCount: 1, pressure: 1)!
        }
        func frameInSection(_ view: NSView) -> CGRect {
            section.convert(view.bounds, from: view)
        }
        func preview() -> NSImageView? {
            descendants(root).compactMap { $0 as? NSImageView }
                .first(where: { $0.identifier?.rawValue == "command.row.drag-preview" })
        }
        func placeholder() -> NSView? {
            descendants(root).first(where: {
                $0.identifier?.rawValue == "command.row.drag-placeholder"
            })
        }
        func saveInProgressScreenshot() -> Bool {
            guard let bitmap = root.bitmapImageRepForCachingDisplay(in: root.bounds) else { return false }
            window.displayIfNeeded()
            root.displayIfNeeded()
            root.cacheDisplay(in: root.bounds, to: bitmap)
            guard let png = bitmap.representation(using: .png, properties: [:]) else { return false }
            let buildDir = ProcessInfo.processInfo.environment["BUILD_DIR"] ?? "build"
            let directory = URL(fileURLWithPath: buildDir, isDirectory: true)
                .appendingPathComponent("live-drag", isDirectory: true)
            let artifact = directory.appendingPathComponent("live-command-drag-in-progress.png")
            do {
                try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
                try png.write(to: artifact, options: .atomic)
                print("ARTIFACT \(artifact.path)")
                return true
            } catch {
                print("ARTIFACT ERROR \(error.localizedDescription)")
                return false
            }
        }
        let originalOrder = Preferences(defaults: store).horizontalCommands.map(\.id)
        let neighborFrameBefore = frameInSection(neighborRow)
        let sourceFrameInRoot = root.convert(sourceRow.convert(sourceRow.bounds, to: nil), from: nil)
        let start = source.convert(CGPoint(x: 3, y: source.bounds.midY), to: nil)
        let end = target.convert(CGPoint(x: 3, y: target.bounds.midY), to: nil)
        let intermediate = CGPoint(x: (start.x + end.x) / 2,
                                   y: (start.y + end.y) / 2)

        source.mouseDown(with: event(.leftMouseDown, start))
        source.mouseDragged(with: event(.leftMouseDragged, intermediate))
        let previewFrameAfterFirstMove = preview()?.frame
        pump(0.06)
        let screenshotWritten = saveInProgressScreenshot()
        source.mouseDragged(with: event(.leftMouseDragged, end))
        let previewFrameAfterSecondMove = preview()?.frame
        pump(0.06)
        let neighborFrameDuring = frameInSection(neighborRow)
        check(previewFrameAfterFirstMove != nil && previewFrameAfterSecondMove != nil,
              "crossing the drag threshold creates a whole-row snapshot",
              failures: &failures)
        if let firstFrame = previewFrameAfterFirstMove,
           let secondFrame = previewFrameAfterSecondMove {
            check(firstFrame.origin != secondFrame.origin,
                  "drag snapshot follows successive mouse positions before release",
                  failures: &failures)
            check(firstFrame.origin != sourceFrameInRoot.origin,
                  "drag snapshot visibly leaves the source row position",
                  failures: &failures)
        } else {
            check(false, "drag snapshot exposes frames during the gesture", failures: &failures)
            check(false, "drag snapshot visibly leaves the source row position", failures: &failures)
        }
        check(neighborFrameDuring.origin != neighborFrameBefore.origin,
              "neighbor rows dynamically make room for the dragged row",
              failures: &failures)
        check(placeholder().map { $0.frame.width > 0 && $0.frame.height > 0 } == true,
              "live drag keeps a visible row-sized placeholder in the stack",
              failures: &failures)
        check(Preferences(defaults: store).horizontalCommands.map(\.id) == originalOrder,
              "live preview does not persist intermediate drag positions",
              failures: &failures)
        check(reorderCallbackCount == 0,
              "dragging does not invoke the persistent reorder callback before release",
              failures: &failures)
        check(screenshotWritten,
              "live drag view hierarchy screenshot is written to the ignored build directory",
              failures: &failures)

        let cancelSelector = NSSelectorFromString("cancelOperation:")
        if source.responds(to: cancelSelector) {
            source.perform(cancelSelector, with: nil)
        } else {
            let outside = section.convert(CGPoint(x: section.bounds.maxX + 24,
                                                  y: section.bounds.midY), to: nil)
            source.mouseUp(with: event(.leftMouseUp, outside))
        }
        check(preview() == nil, "cancelling a drag removes its floating row snapshot",
              failures: &failures)
        check(Preferences(defaults: store).horizontalCommands.map(\.id) == originalOrder,
              "cancelling a drag leaves the saved order unchanged",
              failures: &failures)
        check(reorderCallbackCount == 0,
              "cancelling a drag never invokes the persistent reorder callback",
              failures: &failures)
        if let restoredNeighbor = row(for: b, in: section) {
            check(frameInSection(restoredNeighbor).origin == neighborFrameBefore.origin,
                  "cancelling a drag restores the original row layout",
                  failures: &failures)
        } else {
            check(false, "cancelled drag restores its neighbor row", failures: &failures)
        }

        source.mouseDown(with: event(.leftMouseDown, start))
        source.mouseDragged(with: event(.leftMouseDragged, intermediate))
        section.filterCommands(matching: "no matching command")
        source.mouseUp(with: event(.leftMouseUp, intermediate))
        check(preview() == nil
                && Preferences(defaults: store).horizontalCommands.map(\.id) == originalOrder
                && reorderCallbackCount == 0,
              "changing search during a drag cancels the visual session without saving",
              failures: &failures)
        section.filterCommands(matching: "")

        source.mouseDown(with: event(.leftMouseDown, start))
        source.mouseDragged(with: event(.leftMouseDragged, intermediate))
        if let expand = descendants(section).compactMap({ $0 as? NSButton })
            .first(where: { $0.action.map(NSStringFromSelector) == "toggleExpanded" }),
           let action = expand.action {
            _ = NSApp.sendAction(action, to: expand.target, from: expand)
        } else {
            check(false, "command section exposes its collapse control during live drag",
                  failures: &failures)
        }
        source.mouseUp(with: event(.leftMouseUp, intermediate))
        check(preview() == nil
                && Preferences(defaults: store).horizontalCommands.map(\.id) == originalOrder
                && reorderCallbackCount == 0,
              "collapsing the section during a drag cancels without saving",
              failures: &failures)
        if let expand = descendants(section).compactMap({ $0 as? NSButton })
            .first(where: { $0.action.map(NSStringFromSelector) == "toggleExpanded" }),
           let action = expand.action {
            _ = NSApp.sendAction(action, to: expand.target, from: expand)
        }

        source.mouseDown(with: event(.leftMouseDown, start))
        source.mouseDragged(with: event(.leftMouseDragged, intermediate))
        section.removeFromSuperview()
        root.addSubview(section)
        root.layoutSubtreeIfNeeded()
        source.mouseUp(with: event(.leftMouseUp, intermediate))
        check(preview() == nil
                && Preferences(defaults: store).horizontalCommands.map(\.id) == originalOrder
                && reorderCallbackCount == 0,
              "removing the list during a drag clears its snapshot without saving",
              failures: &failures)

        section.layoutSubtreeIfNeeded()
        let landingPoint = target.convert(CGPoint(x: 3, y: target.bounds.maxY - 2), to: nil)
        source.mouseDown(with: event(.leftMouseDown, start))
        source.mouseDragged(with: event(.leftMouseDragged, landingPoint))
        source.mouseUp(with: event(.leftMouseUp, landingPoint))
        if !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            pump(0.04)
            check(preview() != nil,
                  "drop keeps the floating row visible during its landing animation",
                  failures: &failures)
            check(Preferences(defaults: store).horizontalCommands.map(\.id) == originalOrder
                    && reorderCallbackCount == 0,
                  "landing animation does not persist before the final drop completes",
                  failures: &failures)
        }
        pump(0.24)
        check(Preferences(defaults: store).horizontalCommands.map(\.id)
                == [b.id, divider.id, c.id, a.id],
              "dropping the dragged row commits one final order",
              failures: &failures)
        check(reorderCallbackCount == 1,
              "drop invokes one atomic reorder callback",
              failures: &failures)
        check(preview() == nil, "committing a drag removes its floating row snapshot",
              failures: &failures)
        window.close()
    }

    private static func exercisePreferenceControls(viewModel: SettingsViewModel,
                                                   preferences: Preferences,
                                                   store: UserDefaults,
                                                   delegate: CommandActionsTestDelegate,
                                                   failures: inout [String]) {
        let boolKeys: [PreferenceKey] = [
            .launchAtLogin,
            .hideDockIcon,
            .autoCenterOnFocus,
            .hideMenuBarIcon,
            .fitTightlyToScreenEdges,
            .avoidDockAndMenuBar,
        ]
        let notificationsBefore = delegate.changeCount
        for key in boolKeys {
            let oldValue = (preferences.value(for: key) as? Bool) ?? false
            viewModel.setBoolPreference(!oldValue, for: key)
            let reloaded = (Preferences(defaults: store).value(for: key) as? Bool) ?? false
            check(reloaded == !oldValue, "preference \(key.rawValue) saves a changed boolean value", failures: &failures)
        }
        let oldPadding = preferences.paddingAroundWindows
        let nextPadding = oldPadding < 30 ? oldPadding + 4 : 0
        viewModel.setPaddingAroundWindows(nextPadding)
        check(Preferences(defaults: store).paddingAroundWindows == nextPadding,
              "paddingAroundWindows stepper action persists updated spacing", failures: &failures)
        check(delegate.changeCount == notificationsBefore + boolKeys.count + 1,
              "all preference mutations notify runtime after saving", failures: &failures)
    }

    static func main() {
        _ = NSApplication.shared
        NSApp.setActivationPolicy(.accessory)
        NSApp.finishLaunching()

        let domain = "com.xxkingstuggle.FrameLit.CommandActionsRegression.\(UUID().uuidString)"
        let store = UserDefaults(suiteName: domain)!
        defer { store.removePersistentDomain(forName: domain) }

        let preferences = Preferences(defaults: store)
        preferences.hideRemoveCommandDialog = false
        let delegate = CommandActionsTestDelegate()
        let controller = SettingsWindowController(preferences: preferences, delegate: delegate)
        let window = controller.window!
        let viewModel = controller.viewModel
        window.setFrameOrigin(NSPoint(x: -4000, y: -4000))
        window.makeKeyAndOrderFront(nil)
        pump(0.10)
        let root = window.contentView!
        root.layoutSubtreeIfNeeded()

        var failures: [String] = []
        exerciseCommandRowDragging(failures: &failures)
        exerciseCommandListAutoscroll(failures: &failures)
        exerciseLiveRowDragPresentation(failures: &failures)

        // 1. Delete confirmation sheet -> confirm
        let confirmed = customCommand("Delete confirmation regression")
        add(confirmed, to: preferences)
        viewModel.selectCommand(confirmed)
        pump(0.05)
        viewModel.requestDeleteCommand(confirmed)
        pump(0.05)
        clickSheetButton(Localization.string("command:list:section.delete.sheet.primary.title"),
                         in: window.attachedSheet, failures: &failures)
        check(!Preferences(defaults: store).horizontalCommands.contains { $0.id == confirmed.id },
              "confirming deletion removes and persists a custom command", failures: &failures)
        let nextSelectedID = Preferences(defaults: store).horizontalCommands.first { !$0.isDivider }?.id
            ?? Preferences(defaults: store).verticalCommands.first { !$0.isDivider }?.id
        check(viewModel.selectedCommand?.id == nextSelectedID,
              "confirmed deletion moves selection to a surviving command", failures: &failures)
        check(delegate.changeCount == 1, "confirmed deletion notifies runtime exactly once", failures: &failures)

        // 2. Delete confirmation sheet -> cancel
        let cancelled = customCommand("Delete cancellation regression")
        add(cancelled, to: preferences)
        viewModel.selectCommand(cancelled)
        pump(0.05)
        viewModel.requestDeleteCommand(cancelled)
        pump(0.05)
        clickSheetButton(Localization.string("core:sheet:button.cancel"),
                         in: window.attachedSheet, failures: &failures)
        check(Preferences(defaults: store).horizontalCommands.contains { $0.id == cancelled.id },
              "cancelling deletion preserves the command", failures: &failures)
        check(delegate.changeCount == 1, "cancel does not notify runtime", failures: &failures)

        // 3. Delete confirmation sheet -> Don't ask again
        let dontAsk = customCommand("Delete dont ask regression")
        add(dontAsk, to: preferences)
        viewModel.selectCommand(dontAsk)
        pump(0.05)
        viewModel.requestDeleteCommand(dontAsk)
        pump(0.05)
        clickSheetButton(Localization.string("core:sheet:button.dontAsk"),
                         in: window.attachedSheet, failures: &failures)
        check(Preferences(defaults: store).hideRemoveCommandDialog,
              "Don't ask again persists its preference", failures: &failures)
        check(!Preferences(defaults: store).horizontalCommands.contains { $0.id == dontAsk.id },
              "Don't ask again also deletes and persists the command", failures: &failures)
        check(delegate.changeCount == 2, "Don't ask deletion notifies runtime exactly once", failures: &failures)

        // 4. Area segment removal on embedded stage AreaGridView and EnlargedGridWindowController
        var segmented = customCommand("Area segment removal regression")
        let frames = [
            GridFrame(origin: GridPoint(x: 1, y: 1), size: GridSize(width: 5, height: 4)),
            GridFrame(origin: GridPoint(x: 15, y: 1), size: GridSize(width: 5, height: 4)),
        ]
        segmented.targetArea = CommandFeature(available: true,
                                              area: CommandArea(segments: frames.map { AreaSegment(frame: $0) }))
        preferences.hideRemoveSegmentDialog = false
        add(segmented, to: preferences)
        viewModel.selectCommand(segmented)
        pump(0.06)
        root.layoutSubtreeIfNeeded()

        let stageGrid = viewModel.stageGridView
        if let sheet = requestSegmentRemoval(0, in: stageGrid, sheetWindow: window, failures: &failures) {
            clickSheetButton(Localization.string("core:sheet:button.cancel"), in: sheet, failures: &failures)
            let afterCancel = Preferences(defaults: store).horizontalCommands
                .first(where: { $0.id == segmented.id })?.targetArea?.area?.segments.count
            check(afterCancel == 2, "cancelling segment removal preserves every area", failures: &failures)
            check(delegate.changeCount == 2, "cancelled segment removal does not notify runtime", failures: &failures)
        }

        root.layoutSubtreeIfNeeded()
        if let sheet = requestSegmentRemoval(1, in: stageGrid, sheetWindow: window, failures: &failures) {
            clickSheetButton(Localization.string("area:grid:segment.remove.sheet.primary.title"),
                             in: sheet, failures: &failures)
            let afterConfirm = Preferences(defaults: store).horizontalCommands
                .first(where: { $0.id == segmented.id })?.targetArea?.area?.segments.count
            check(afterConfirm == 1, "confirming removal persists only the selected segment", failures: &failures)
            check(delegate.changeCount == 3, "confirmed segment removal notifies runtime exactly once", failures: &failures)
        }

        viewModel.openEnlargedGridEditor()
        pump(0.08)
        if let enlargedWindow = viewModel.enlargedEditorController?.window,
           let enlargedGrid = viewModel.enlargedEditorController?.grid {
            enlargedWindow.setFrameOrigin(NSPoint(x: -3600, y: -3600))
            enlargedWindow.contentView?.layoutSubtreeIfNeeded()
            if let sheet = requestSegmentRemoval(0, in: enlargedGrid, sheetWindow: window, failures: &failures) {
                clickSheetButton(Localization.string("core:sheet:button.dontAsk"),
                                 in: sheet, failures: &failures)
                let afterDontAsk = Preferences(defaults: store).horizontalCommands
                    .first(where: { $0.id == segmented.id })?.targetArea?.area?.segments.count
                check(preferences.hideRemoveSegmentDialog,
                      "Don't ask again persists the segment-removal preference", failures: &failures)
                check(afterDontAsk == 0,
                      "Don't ask again removes and persists a segment from the enlarged editor", failures: &failures)
                check(delegate.changeCount == 4,
                      "enlarged-editor segment removal notifies runtime exactly once", failures: &failures)
            } else {
                check(false, "enlarged editor attaches segment-removal sheet", failures: &failures)
            }
        } else {
            check(false, "enlarged grid editor opens with an interactive AreaGridView", failures: &failures)
        }
        viewModel.closeEnlargedGridEditor()

        // 5. Move Up / Move Down & atomic moveCommands reorder
        let firstToSort = customCommand("Sort first regression")
        let secondToSort = customCommand("Sort second regression")
        add(firstToSort, to: preferences)
        add(secondToSort, to: preferences)
        check(viewModel.canMove(secondToSort, by: -1),
              "command reorder Move Up is enabled for an available neighbor", failures: &failures)
        viewModel.moveCommand(secondToSort, by: -1)
        var order = Preferences(defaults: store).horizontalCommands
        let firstPosition = order.firstIndex(where: { $0.id == firstToSort.id })
        let secondPosition = order.firstIndex(where: { $0.id == secondToSort.id })
        check(firstPosition != nil && secondPosition == firstPosition! - 1,
              "Move Up reorders and persists the selected command", failures: &failures)
        check(delegate.changeCount == 5, "Move Up notifies runtime exactly once", failures: &failures)

        viewModel.moveCommand(secondToSort, by: 1)
        order = Preferences(defaults: store).horizontalCommands
        let restoredFirstPosition = order.firstIndex(where: { $0.id == firstToSort.id })
        let restoredSecondPosition = order.firstIndex(where: { $0.id == secondToSort.id })
        check(restoredFirstPosition != nil && restoredSecondPosition == restoredFirstPosition! + 1,
              "Move Down reorders and persists the selected command", failures: &failures)
        check(delegate.changeCount == 6, "Move Down notifies runtime exactly once", failures: &failures)

        // 6. Drawing an additional target segment in empty space on stageGridView
        var drawable = customCommand("Add target segment regression")
        let existingFrame = GridFrame(origin: GridPoint(x: 1, y: 1),
                                      size: GridSize(width: 4, height: 3))
        let existingSegment = AreaSegment(frame: existingFrame)
        drawable.targetArea = CommandFeature(available: true,
                                             area: CommandArea(segments: [existingSegment]))
        add(drawable, to: preferences)
        viewModel.selectCommand(drawable)
        pump(0.06)
        root.layoutSubtreeIfNeeded()
        do {
            let geometry = GridEditorGeometry(size: stageGrid.bounds.size, preset: stageGrid.preset)
            let startRect = geometry.tileRect(col: 10, row: 6)
            let endRect = geometry.tileRect(col: 13, row: 8)
            let start = CGPoint(x: startRect.midX, y: startRect.midY)
            let end = CGPoint(x: endRect.midX, y: endRect.midY)
            func event(_ type: NSEvent.EventType, _ point: CGPoint) -> NSEvent {
                NSEvent.mouseEvent(with: type, location: stageGrid.convert(point, to: nil),
                                   modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                   windowNumber: window.windowNumber, context: nil, eventNumber: 0,
                                   clickCount: 1, pressure: 1)!
            }
            stageGrid.mouseDown(with: event(.leftMouseDown, start))
            stageGrid.mouseDragged(with: event(.leftMouseDragged, end))
            stageGrid.mouseUp(with: event(.leftMouseUp, end))
            pump()
            let saved = Preferences(defaults: store).horizontalCommands
                .first(where: { $0.id == drawable.id })?.targetArea?.area?.segments ?? []
            check(saved.count == 2, "drawing in empty space adds a second target segment", failures: &failures)
            check(saved.last?.id == existingSegment.id && saved.last?.frame == existingFrame,
                  "drawing another segment preserves the existing area", failures: &failures)
            check(saved.first?.frame == geometry.frame(origin: GridPoint(x: 10, y: 6),
                                                       size: GridSize(width: 4, height: 3),
                                                       in: stageGrid.preset),
                  "new segment uses the drawn grid cells", failures: &failures)
            check(delegate.changeCount == 7, "adding a target segment notifies runtime exactly once", failures: &failures)
        }

        // 7. Cross-axis vs same-axis shortcut recording
        let shortcutOwner = customCommand("Shortcut owner regression")
        var conflictingShortcut = customCommand("Cross-axis shortcut regression", axis: .vertical)
        let shortcut = KeyboardShortcutSpec(carbonKeyCode: 16, carbonModifiers: 6144)
        var ownerFeature = shortcutOwner.keyboardShortcut ?? CommandShortcutFeature()
        ownerFeature.enabled = true
        ownerFeature.shortcut = shortcut
        var persistedOwner = shortcutOwner
        persistedOwner.keyboardShortcut = ownerFeature
        conflictingShortcut.keyboardShortcut = CommandShortcutFeature(available: true,
                                                                      enabled: true,
                                                                      shortcut: nil)
        add(persistedOwner, to: preferences)
        preferences.verticalCommands.append(conflictingShortcut)
        preferences.saveCommands()

        viewModel.selectCommand(conflictingShortcut)
        viewModel.beginShortcutRecording()
        let crossAxisAccepted = viewModel.recordShortcut(shortcut, for: conflictingShortcut)
        let savedVertical = Preferences(defaults: store).verticalCommands
            .first(where: { $0.id == conflictingShortcut.id })
        check(crossAxisAccepted
                && savedVertical?.keyboardShortcut?.enabled == true
                && savedVertical?.keyboardShortcut?.shortcut == shortcut,
              "the same shortcut can be assigned across horizontal and vertical lists", failures: &failures)
        check(delegate.changeCount == 8,
              "cross-axis shortcut assignment notifies runtime exactly once", failures: &failures)

        var sameAxisDuplicate = customCommand("Same-axis shortcut duplicate regression", axis: .vertical)
        sameAxisDuplicate.keyboardShortcut = CommandShortcutFeature(available: true,
                                                                    enabled: true,
                                                                    shortcut: nil)
        preferences.verticalCommands.append(sameAxisDuplicate)
        preferences.saveCommands()
        viewModel.selectCommand(sameAxisDuplicate)
        viewModel.beginShortcutRecording()
        let duplicateAccepted = viewModel.recordShortcut(shortcut, for: sameAxisDuplicate)
        let savedDuplicate = Preferences(defaults: store).verticalCommands
            .first(where: { $0.id == sameAxisDuplicate.id })
        check(!duplicateAccepted
                && savedDuplicate?.keyboardShortcut?.enabled == true
                && savedDuplicate?.keyboardShortcut?.shortcut == nil,
              "same-axis duplicate shortcut is rejected before persistence", failures: &failures)
        check(viewModel.shortcutTakenCommandID == sameAxisDuplicate.id,
              "same-axis duplicate shortcut conflict is surfaced in viewModel", failures: &failures)
        check(delegate.changeCount == 8,
              "rejected same-axis duplicate shortcut does not notify runtime", failures: &failures)

        // 8. Add Command, rename, preserve legacy fields on menuBar toggle, Add Divider & delete divider
        let added = viewModel.addCommand(kind: .command, to: .horizontal)
        check(added.category == .custom && added.isRemovable == true,
              "Add Command persists a new editable command", failures: &failures)
        check(added.activationArea == nil,
              "new commands do not initialize the retired activation-area feature", failures: &failures)
        check(viewModel.selectedCommand?.id == added.id,
              "Add Command automatically selects the new custom command", failures: &failures)
        check(delegate.changeCount == 9, "adding a command notifies runtime exactly once", failures: &failures)

        viewModel.renameCommand(added, to: "Name edit regression")
        let renamed = Preferences(defaults: store).horizontalCommands.first { $0.id == added.id }
        check(renamed?.name == "Name edit regression",
              "editing a command name persists the new title", failures: &failures)
        check(delegate.changeCount == 10, "editing a command name notifies runtime once", failures: &failures)

        if let idx = preferences.horizontalCommands.firstIndex(where: { $0.id == added.id }) {
            var legacySeed = preferences.horizontalCommands[idx]
            legacySeed.visibleInGreenButtonMenu = CommandFeature(available: true, enabled: true)
            legacySeed.activationArea = CommandFeature(available: true, enabled: true, area: CommandArea())
            preferences.horizontalCommands[idx] = legacySeed
            preferences.saveCommands()
        }
        viewModel.toggleMenuBarVisibility(for: added)
        let afterVis = Preferences(defaults: store).horizontalCommands.first { $0.id == added.id }
        check(afterVis?.visibleInMenuBar?.enabled == false
                && afterVis?.visibleInGreenButtonMenu?.enabled == true
                && afterVis?.activationArea != nil,
              "menu-bar visibility persists while legacy green-menu and activation-area data stay intact", failures: &failures)
        check(delegate.changeCount == 11,
              "menu-bar visibility change notifies runtime once", failures: &failures)

        let selectionBeforeDivider = viewModel.selectedCommand?.id
        let addedDivider = viewModel.addCommand(kind: .divider, to: .horizontal)
        check(addedDivider.isDivider && Preferences(defaults: store).horizontalCommands.last?.isDivider == true,
              "Add Divider persists a divider row", failures: &failures)
        check(viewModel.selectedCommand?.id == selectionBeforeDivider,
              "Add Divider preserves the selected command", failures: &failures)
        check(delegate.changeCount == 12, "adding a divider notifies runtime once", failures: &failures)

        preferences.hideRemoveCommandDialog = false
        viewModel.requestDeleteCommand(addedDivider)
        pump(0.05)
        clickSheetButton(Localization.string("command:list:section.delete.sheet.primary.title"),
                         in: window.attachedSheet, failures: &failures)
        check(!Preferences(defaults: store).horizontalCommands.contains { $0.id == addedDivider.id },
              "confirming divider deletion removes the divider row", failures: &failures)
        check(delegate.changeCount == 13, "divider deletion notifies runtime once", failures: &failures)

        // 9. Search filtering & atomic list moveCommands
        viewModel.searchQuery = "Name edit regression"
        let filteredMatches = viewModel.filteredCommands(for: .horizontal)
        check(filteredMatches.count == 1 && filteredMatches.first?.id == added.id,
              "sidebar search isolates renamed command", failures: &failures)
        let orderDuringFilter = Preferences(defaults: store).horizontalCommands.map(\.id)
        viewModel.moveCommands(in: .horizontal, fromOffsets: IndexSet(integer: 0), toOffset: 2)
        check(Preferences(defaults: store).horizontalCommands.map(\.id) == orderDuringFilter,
              "moveCommands ignores drag reorder while search query is active", failures: &failures)
        viewModel.searchQuery = ""

        let atomicDragFirst = customCommand("Atomic drag first")
        let atomicDragSecond = customCommand("Atomic drag second")
        preferences.horizontalCommands.append(contentsOf: [atomicDragFirst, atomicDragSecond])
        preferences.saveCommands()
        if let srcIdx = preferences.horizontalCommands.firstIndex(where: { $0.id == atomicDragFirst.id }),
           let dstIdx = preferences.horizontalCommands.firstIndex(where: { $0.id == atomicDragSecond.id }) {
            let notificationsBeforeMove = delegate.changeCount
            viewModel.moveCommands(in: .horizontal, fromOffsets: IndexSet(integer: srcIdx), toOffset: dstIdx + 1)
            let reloadedIDs = Preferences(defaults: store).horizontalCommands.map(\.id)
            let firstPos = reloadedIDs.firstIndex(of: atomicDragFirst.id)
            let secondPos = reloadedIDs.firstIndex(of: atomicDragSecond.id)
            check(secondPos != nil && firstPos == secondPos! + 1,
                  "Sidebar List moveCommands persists its final command order", failures: &failures)
            check(delegate.changeCount == notificationsBeforeMove + 1,
                  "Sidebar List moveCommands saves and notifies once", failures: &failures)
        }

        // 10. Preferences pane controls
        viewModel.selectPane(.preferences)
        pump(0.05)
        exercisePreferenceControls(viewModel: viewModel, preferences: preferences,
                                   store: store, delegate: delegate, failures: &failures)

        window.orderOut(nil)
        window.close()

        verifyShortcutRecorderLifecycleAndRollback(failures: &failures)

        print("Command action regression: \(failures.count) failures")
        if !failures.isEmpty {
            store.removePersistentDomain(forName: domain)
            exit(1)
        }
    }

    /// Verifies special command protection, shortcut enabling without fabricating colliding hotkeys,
    /// F12 extended key recording, one-click clear, and conflict rollback preserving previous shortcut.
    private static func verifyShortcutRecorderLifecycleAndRollback(failures: inout [String]) {
        let isolatedDomain = "com.xxkingstuggle.FrameLit.Wave2Actions.\(UUID().uuidString)"
        let isolatedStore = UserDefaults(suiteName: isolatedDomain)!
        isolatedStore.removePersistentDomain(forName: isolatedDomain)
        defer { isolatedStore.removePersistentDomain(forName: isolatedDomain) }

        let first = customCommand("Wave2 First")
        var second = customCommand("Wave2 Second")
        second.keyboardShortcut = CommandShortcutFeature(available: true, enabled: false, shortcut: nil)
        let special = CommandSpec(axis: .horizontal, category: .special, name: "Center", specialType: .center)
        let prefs = Preferences(defaults: isolatedStore)
        prefs.horizontalCommands = [first, second, special]
        prefs.saveCommands()

        let isolatedDelegate = CommandActionsTestDelegate()
        let controller = SettingsWindowController(preferences: prefs, delegate: isolatedDelegate)
        let win = controller.window!
        let vm = controller.viewModel
        win.setFrameOrigin(NSPoint(x: -4000, y: -4000))
        win.orderFront(nil)
        pump(0.05)

        // Special commands cannot be deleted
        prefs.hideRemoveCommandDialog = true
        vm.requestDeleteCommand(special)
        check(Preferences(defaults: isolatedStore).horizontalCommands.contains { $0.id == special.id },
              "special commands are protected from deletion", failures: &failures)

        // Enabling a shortcut with nil binding enters recording without injecting a conflicting hotkey
        vm.selectCommand(second)
        vm.setShortcutEnabled(true, for: second)
        let afterToggle = Preferences(defaults: isolatedStore).horizontalCommands.first { $0.id == second.id }
        check(afterToggle?.keyboardShortcut?.enabled == true
                && afterToggle?.keyboardShortcut?.shortcut == nil
                && vm.isRecordingShortcut,
              "enabling a shortcut without an existing binding enters recording without fabricating a hotkey",
              failures: &failures)

        // Record extended key (⌃⌥F12 -> keyCode 111, modifiers 6144)
        let f12Spec = KeyboardShortcutSpec(carbonKeyCode: 111, carbonModifiers: 6144)
        let f12Accepted = vm.recordShortcut(f12Spec, for: second)
        let recorded = Preferences(defaults: isolatedStore).horizontalCommands
            .first { $0.id == second.id }?.keyboardShortcut?.shortcut
        check(f12Accepted && recorded == f12Spec && !vm.isRecordingShortcut,
              "recording an extended key persists and exits recording state",
              failures: &failures)

        // One-click clear removes shortcut binding and disables toggle
        _ = vm.recordShortcut(nil, for: second)
        let afterClear = Preferences(defaults: isolatedStore).horizontalCommands.first { $0.id == second.id }
        check(afterClear?.keyboardShortcut?.shortcut == nil
                && afterClear?.keyboardShortcut?.enabled == false,
              "one-click clear removes the shortcut binding and disables the toggle",
              failures: &failures)

        // Conflict rejection must preserve an existing valid shortcut after re-clicking and pressing Escape
        let takenShortcut = KeyboardShortcutSpec(carbonKeyCode: 16, carbonModifiers: 6144)
        let originalShortcut = KeyboardShortcutSpec(carbonKeyCode: 123, carbonModifiers: 6144)
        var updatedFirst = first
        updatedFirst.keyboardShortcut = CommandShortcutFeature(available: true, enabled: true, shortcut: takenShortcut)
        var updatedSecond = second
        updatedSecond.keyboardShortcut = CommandShortcutFeature(available: true, enabled: true, shortcut: originalShortcut)
        prefs.horizontalCommands = [updatedFirst, updatedSecond]
        prefs.saveCommands()

        vm.selectCommand(updatedSecond)
        vm.beginShortcutRecording()
        let conflictAccepted = vm.recordShortcut(takenShortcut, for: updatedSecond)
        let showsTakenError = (vm.shortcutTakenCommandID == updatedSecond.id)
        vm.beginShortcutRecording()
        let clearedTakenErrorOnReclick = (vm.shortcutTakenCommandID == nil && vm.isRecordingShortcut)
        vm.cancelShortcutRecording()
        let persistedAfterCancel = Preferences(defaults: isolatedStore).horizontalCommands
            .first { $0.id == updatedSecond.id }?.keyboardShortcut?.shortcut
        check(!conflictAccepted
                && showsTakenError
                && clearedTakenErrorOnReclick
                && vm.selectedCommand?.keyboardShortcut?.shortcut == originalShortcut
                && persistedAfterCancel == originalShortcut
                && persistedAfterCancel.map(ShortcutFieldView.describe) == "⌃⌥←",
              "conflict rejection preserves the original shortcut after re-clicking and pressing Escape",
              failures: &failures)

        win.orderOut(nil)
        win.close()
    }
}
