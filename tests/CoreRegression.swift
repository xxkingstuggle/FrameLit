import AppKit
import ApplicationServices
import Foundation

@main
enum CoreRegression {
    private static var passed = 0
    private static var failures = 0

    static func main() {
        check("eligible focused window is accepted") {
            FocusObserver.isEligibleTarget(appIsSupported: true,
                                           appPID: 42,
                                           windowPID: 42,
                                           hasValidFrame: true,
                                           isResizeable: true)
        }
        check("unsupported app cannot supply a fallback target") {
            !FocusObserver.isEligibleTarget(appIsSupported: false,
                                            appPID: 42,
                                            windowPID: 42,
                                            hasValidFrame: true,
                                            isResizeable: true)
        }
        check("window from another app is rejected") {
            !FocusObserver.isEligibleTarget(appIsSupported: true,
                                            appPID: 42,
                                            windowPID: 43,
                                            hasValidFrame: true,
                                            isResizeable: true)
        }
        check("missing process identity is rejected") {
            !FocusObserver.isEligibleTarget(appIsSupported: true,
                                            appPID: 42,
                                            windowPID: nil,
                                            hasValidFrame: true,
                                            isResizeable: true)
        }
        check("zero-frame window is rejected") {
            !FocusObserver.isEligibleTarget(appIsSupported: true,
                                            appPID: 42,
                                            windowPID: 42,
                                            hasValidFrame: false,
                                            isResizeable: true)
        }
        check("non-resizeable window is rejected") {
            !FocusObserver.isEligibleTarget(appIsSupported: true,
                                            appPID: 42,
                                            windowPID: 42,
                                            hasValidFrame: true,
                                            isResizeable: false)
        }

        let horizontal = CommandSpec(axis: .horizontal, category: .custom, name: "h")
        let vertical = CommandSpec(axis: .vertical, category: .custom, name: "v")
        check("landscape selects horizontal shortcuts") {
            HotKeyCenter.axis(isPortrait: false) == .horizontal
                && HotKeyCenter.commands(for: .horizontal,
                                         horizontal: [horizontal],
                                         vertical: [vertical]).map(\.name) == ["h"]
        }
        check("portrait selects vertical shortcuts") {
            HotKeyCenter.axis(isPortrait: true) == .vertical
                && HotKeyCenter.commands(for: .vertical,
                                         horizontal: [horizontal],
                                         vertical: [vertical]).map(\.name) == ["v"]
        }
        check("suspended shortcut set is not registered") {
            !HotKeyCenter.shouldRegister(suspended: true, commandCount: 2)
        }
        check("nonempty active shortcut set is registered") {
            HotKeyCenter.shouldRegister(suspended: false, commandCount: 2)
        }
        check("own app in foreground suspends shortcuts") {
            HotKeyCenter.shouldSuspend(frontmostPID: 42, ownPID: 42)
        }
        check("unsupported third-party app does not suspend shortcuts") {
            !HotKeyCenter.shouldSuspend(frontmostPID: 43, ownPID: 42)
        }

        // Wave 1: AX timeout, screen matching, restore clamping, state bounds, zero-idle polling, corrupt backup.
        check("AXElement configures bounded default messaging timeout") {
            let element = AXElement(handle: AXUIElementCreateApplication(getpid()))
            return AXElement.defaultMessagingTimeout == 0.75 && element.messagingTimeout == 0.75
        }
        check("selectScreenIndex prefers center screen and falls back to largest overlap") {
            let leftScreen = CGRect(x: 0, y: 0, width: 1440, height: 900)
            let rightScreen = CGRect(x: 1440, y: 0, width: 1920, height: 1080)
            let centeredOnRight = CGRect(x: 1600, y: 100, width: 800, height: 600)
            let straddlingMostlyLeft = CGRect(x: 900, y: 100, width: 700, height: 400)
            let offCenterMostlyRight = CGRect(x: 1380, y: -400, width: 600, height: 500)
            return WindowResizer.selectScreenIndex(for: centeredOnRight, screenFrames: [leftScreen, rightScreen]) == 1
                && WindowResizer.selectScreenIndex(for: straddlingMostlyLeft, screenFrames: [leftScreen, rightScreen]) == 0
                && WindowResizer.selectScreenIndex(for: offCenterMostlyRight, screenFrames: [leftScreen, rightScreen]) == 1
                && WindowResizer.selectScreenIndex(for: .zero, screenFrames: [leftScreen, rightScreen]) == nil
        }
        check("clampedRestoreFrame preserves visible multi-display frames and clamps disconnected ones") {
            let primary = CGRect(x: 0, y: 25, width: 1440, height: 875)
            let secondary = CGRect(x: 1440, y: 0, width: 1920, height: 1080)
            let onSecondary = CGRect(x: 1600, y: 120, width: 900, height: 600)
            let intact = WindowResizer.clampedRestoreFrame(onSecondary,
                                                           connectedLayouts: [primary, secondary],
                                                           fallbackLayout: primary)
            let disconnected = CGRect(x: 3200, y: 400, width: 2000, height: 1200)
            let clamped = WindowResizer.clampedRestoreFrame(disconnected,
                                                            connectedLayouts: [primary],
                                                            fallbackLayout: primary)
            return intact == onSecondary
                && primary.contains(clamped)
                && clamped.width <= primary.width
                && clamped.height <= primary.height
        }
        check("WindowConductor prunes stale entries, drops terminated PIDs, and enforces tracked bound") {
            let domain = "com.xxkingstuggle.FrameLit.CoreConductor.\(UUID().uuidString)"
            let defaults = UserDefaults(suiteName: domain)!
            defer { defaults.removePersistentDomain(forName: domain) }
            let prefs = Preferences(defaults: defaults)
            var alivePIDs: Set<pid_t> = [1001, 1002, 1003, 1004]
            let conductor = WindowConductor(
                preferences: prefs,
                raiseWindow: { _ in true },
                raisePinnedWindow: { window in window.pid.map(alivePIDs.contains) ?? false },
                isWindowAlive: { window in window.pid.map(alivePIDs.contains) ?? false },
                maxTrackedWindows: 3)
            let w1 = AXWindow(handle: AXUIElementCreateApplication(1001))
            let w2 = AXWindow(handle: AXUIElementCreateApplication(1002))
            let w3 = AXWindow(handle: AXUIElementCreateApplication(1003))
            let w4 = AXWindow(handle: AXUIElementCreateApplication(1004))
            conductor.rememberOriginalFrame(for: w1, current: CGRect(x: 10, y: 10, width: 200, height: 200))
            conductor.rememberOriginalFrame(for: w2, current: CGRect(x: 20, y: 20, width: 200, height: 200))
            conductor.rememberOriginalFrame(for: w3, current: CGRect(x: 30, y: 30, width: 200, height: 200))
            _ = conductor.toggleStayOnTop(for: w2)
            conductor.rememberOriginalFrame(for: w4, current: CGRect(x: 40, y: 40, width: 200, height: 200))
            let boundedOk = conductor.trackedWindowCount == 3 && conductor.originalFrame(for: w1) == nil && conductor.originalFrame(for: w2) != nil
            alivePIDs.remove(1002)
            conductor.maintainStayOnTop()
            let prunedPinned = conductor.stayOnTopCount == 0 && conductor.originalFrame(for: w2) == nil
            let droppedByPID = conductor.forgetWindows(forPID: 1003) == 1 && conductor.originalFrame(for: w3) == nil
            alivePIDs.remove(1004)
            let prunedStale = conductor.pruneStaleWindows() == 1 && conductor.trackedWindowCount == 0
            return boundedOk && prunedPinned && droppedByPID && prunedStale
        }
        check("AccessibilityManager stops polling immediately once trusted") {
            var granted = false
            let manager = AccessibilityManager(trustChecker: { granted })
            let activeWhileUntrusted = !manager.assistiveDeviceSupportAllowed && manager.isPollingActive
            granted = true
            let becameTrusted = manager.checkAccessibilityStatus()
            let idleWhileTrusted = manager.assistiveDeviceSupportAllowed && !manager.isPollingActive
            manager.stopWatching()
            return activeWhileUntrusted && becameTrusted && idleWhileTrusted
        }
        check("AppWatcher tracks workspace KVO state cleanly across enable toggles and release") {
            weak var weakWatcher: AppWatcher?
            var toggledCleanly = false
            autoreleasepool {
                let watcher = AppWatcher()
                weakWatcher = watcher
                let initialOff = !watcher.isObservingWorkspace
                watcher.isEnabled = true
                let enabledOn = watcher.isObservingWorkspace
                watcher.isEnabled = false
                let disabledOff = !watcher.isObservingWorkspace && watcher.watchedApps.count == 0
                toggledCleanly = initialOff && enabledOn && disabledOff
            }
            return toggledCleanly && weakWatcher == nil
        }
        check("HotKeyCenter switches active registration axis via refreshAxisForCurrentScreen") {
            var axis: CommandAxis = .horizontal
            var registeredAxes: [CommandAxis] = []
            let center = HotKeyCenter(
                registrationAttempt: { _, candidateAxis in
                    registeredAxes.append(candidateAxis)
                    return true
                },
                currentAxisProvider: { axis })
            let hCmd = CommandSpec(axis: .horizontal, category: .custom, name: "H",
                                   keyboardShortcut: CommandShortcutFeature(
                                       shortcut: KeyboardShortcutSpec(carbonKeyCode: 0, carbonModifiers: 6144)))
            let vCmd = CommandSpec(axis: .vertical, category: .custom, name: "V",
                                   keyboardShortcut: CommandShortcutFeature(
                                       shortcut: KeyboardShortcutSpec(carbonKeyCode: 1, carbonModifiers: 6144)))
            center.register(horizontal: [hCmd], vertical: [vCmd])
            let startedHorizontal = center.activeAxis == .horizontal && registeredAxes == [.horizontal]
            axis = .vertical
            center.refreshAxisForCurrentScreen()
            return startedHorizontal && center.activeAxis == .vertical && registeredAxes == [.horizontal, .vertical]
        }
        check("Preferences backs up corrupt command JSON before falling back to bundled defaults") {
            let domain = "com.xxkingstuggle.FrameLit.CoreCorrupt.\(UUID().uuidString)"
            let defaults = UserDefaults(suiteName: domain)!
            defer { defaults.removePersistentDomain(forName: domain) }
            let corruptPayload = Data("{not-valid-json".utf8)
            let key = PreferenceKey.horizontalCommands.rawValue
            defaults.set(corruptPayload, forKey: key)
            let loaded = Preferences.loadCommands(axis: .horizontal, from: defaults)
            let backup = defaults.data(forKey: "\(key).corruptBackup")
            let fallbackExpected = CommandMigration.removingDisplayMovement(
                from: CommandDefaults.bundled(axis: .horizontal))
            // A subsequent decode failure must not overwrite the first backup.
            defaults.set(Data("{second-corrupt".utf8), forKey: key)
            _ = Preferences.loadCommands(axis: .horizontal, from: defaults)
            let backupPreserved = defaults.data(forKey: "\(key).corruptBackup") == corruptPayload
            return loaded == fallbackExpected && backup == corruptPayload && backupPreserved
        }
        check("ShortcutFieldView and StatusMenu map punctuation, function, navigation, and keypad keys") {
            let f12 = KeyboardShortcutSpec(carbonKeyCode: 111, carbonModifiers: 6144)
            let bracket = KeyboardShortcutSpec(carbonKeyCode: 33, carbonModifiers: 256)
            let num1 = KeyboardShortcutSpec(carbonKeyCode: 83, carbonModifiers: 256)
            let forwardDelete = KeyboardShortcutSpec(carbonKeyCode: 117, carbonModifiers: 256)
            let tokensOk = ShortcutFieldView.keyCapTokens(for: f12) == ["⌃", "⌥", "F12"]
                && ShortcutFieldView.describe(f12) == "⌃⌥F12"
                && ShortcutFieldView.describe(bracket) == "⌘["
                && ShortcutFieldView.keyCapTokens(for: num1) == ["⌘", "Num 1"]
                && ShortcutFieldView.describe(forwardDelete) == "⌘⌦"
            let menuEquivOk = StatusMenu.appKitEquivalents(for: f12).0 == String(UnicodeScalar(NSF12FunctionKey)!)
                && StatusMenu.appKitEquivalents(for: bracket).0 == "["
                && StatusMenu.appKitEquivalents(for: num1).0 == "1"
                && StatusMenu.appKitEquivalents(for: forwardDelete).0 == String(UnicodeScalar(NSDeleteFunctionKey)!)
            return tokensOk && menuEquivOk
        }
        check("ShortcutFieldView keyCapLayout never drops trailing primary keycap before or after layout") {
            let dense = KeyboardShortcutSpec(carbonKeyCode: 83, carbonModifiers: 256 | 512 | 2048 | 4096)
            let preLayout = ShortcutFieldView.keyCapLayout(
                for: dense,
                in: NSRect(x: 0, y: 0, width: 220, height: 32),
                showsClearButton: true,
                clearButtonMinX: nil)
            let narrow = ShortcutFieldView.keyCapLayout(
                for: dense,
                in: NSRect(x: 0, y: 0, width: 150, height: 32),
                showsClearButton: true,
                clearButtonMinX: 128)
            return preLayout.frames.count == 5
                && preLayout.frames.first?.minX == 6
                && (preLayout.frames.last?.maxX ?? 999) <= 220 - 27
                && narrow.frames.count == 5
                && narrow.frames.first?.minX == 6
                && (narrow.frames.last?.maxX ?? 999) <= 123
        }
        check("shortcut layout followed by manual drag never snaps back and Restore returns to F0") {
            guard let screen = NSScreen.main ?? NSScreen.screens.first else { return false }
            let domain = "com.xxkingstuggle.FrameLit.CoreNoSnapBack.\(UUID().uuidString)"
            let defaults = UserDefaults(suiteName: domain)!
            defer { defaults.removePersistentDomain(forName: domain) }
            let prefs = Preferences(defaults: defaults)
            let layout = WindowResizer.layoutRect(for: screen,
                                                  avoidingSystemAreas: prefs.avoidDockAndMenuBar)
            let initialFrame = CGRect(x: layout.minX + 80,
                                      y: layout.minY + 60,
                                      width: min(640, layout.width * 0.5),
                                      height: min(440, layout.height * 0.5))
            var currentFrame = initialFrame
            var writtenFrames: [CGRect] = []
            let conductor = WindowConductor(
                preferences: prefs,
                raiseWindow: { _ in true },
                raisePinnedWindow: { _ in true },
                isWindowAlive: { _ in true })
            let resizer = WindowResizer(
                preferences: prefs,
                windowConductor: conductor,
                readFrame: { _ in currentFrame },
                writeFrame: { _, rect in
                    writtenFrames.append(rect)
                    currentFrame = rect
                    return true
                })
            let window = AXWindow(handle: AXUIElementCreateApplication(2001))
            let leftHalf = CommandSpec(
                axis: .horizontal, category: .custom, name: "Left Half",
                targetArea: CommandFeature(area: CommandArea(segments: [
                    AreaSegment(frame: GridFrame(origin: GridPoint(x: 0, y: 0),
                                                 size: GridSize(width: 6, height: 12)))
                ])))
            let expandedOk = resizer.execute(leftHalf, on: window, on: screen)
            let expandedFrame = currentFrame
            let recordedBeforeDrag = conductor.originalFrame(for: window) == initialFrame
                && conductor.isExpandedFrame(expandedFrame, for: window)
                && expandedFrame != initialFrame
            let writesAfterExpand = writtenFrames.count

            // Simulate user manually dragging the window elsewhere on screen.
            let draggedFrame = CGRect(x: layout.minX + 220,
                                      y: layout.minY + 140,
                                      width: expandedFrame.width,
                                      height: expandedFrame.height)
            currentFrame = draggedFrame
            let blacklist = UserBlacklist(initial: [])
            let focusObserver = FocusObserver(filter: ApplicationFilter(userBlacklist: blacklist),
                                              userBlacklist: blacklist)
            _ = conductor.toggleStayOnTop(for: window)
            conductor.maintainStayOnTop()
            focusObserver.refresh()
            let stayedAtDragged = currentFrame == draggedFrame
                && writtenFrames.count == writesAfterExpand
                && !conductor.isExpandedFrame(draggedFrame, for: window)
                && conductor.originalFrame(for: window) == initialFrame

            // Subsequent Restore must still return precisely to F0.
            let restoreCommand = CommandSpec(axis: .horizontal, category: .special, specialType: .restore)
            let restoredOk = resizer.execute(restoreCommand, on: window, on: screen)
            return expandedOk && recordedBeforeDrag && stayedAtDragged && restoredOk && currentFrame == initialFrame
        }

        check("WindowResizer.autoCenter uses writeOrigin only, honors safe area, clamps tall windows, skips centered, and records Restore") {
            guard let screen = NSScreen.main ?? NSScreen.screens.first else { return false }
            let domain = "com.xxkingstuggle.FrameLit.CoreAutoCenter.\(UUID().uuidString)"
            let defaults = UserDefaults(suiteName: domain)!
            defer { defaults.removePersistentDomain(forName: domain) }
            let prefs = Preferences(defaults: defaults)
            let visibleLayout = WindowResizer.layoutRect(for: screen, avoidingSystemAreas: true)
            let fullLayout = WindowResizer.layoutRect(for: screen, avoidingSystemAreas: false)
            let initial = CGRect(x: visibleLayout.minX + 20, y: visibleLayout.minY + 30, width: 640, height: 420)
            var currentRect = initial
            var writeFrameCalls = 0
            var writtenOrigins: [CGPoint] = []
            let conductor = WindowConductor(preferences: prefs,
                                            raiseWindow: { _ in true },
                                            raisePinnedWindow: { _ in true },
                                            isWindowAlive: { _ in true })
            let resizer = WindowResizer(
                preferences: prefs,
                windowConductor: conductor,
                readFrame: { _ in currentRect },
                writeFrame: { _, rect in
                    writeFrameCalls += 1
                    currentRect = rect
                    return true
                },
                writeOrigin: { _, origin in
                    writtenOrigins.append(origin)
                    currentRect = CGRect(origin: origin, size: currentRect.size)
                    return true
                })
            let window = AXWindow(handle: AXUIElementCreateApplication(3001))
            let expectedVisible = WindowResizer.autoCenteredOrigin(for: initial, in: visibleLayout)
            let didCenter = resizer.autoCenter(window, on: screen)
            let centeredSizePreserved = currentRect.size == initial.size && currentRect.origin == expectedVisible
            let originOnly = writeFrameCalls == 0 && writtenOrigins.count == 1
            let repeatSkipped = !resizer.autoCenter(window, on: screen) && writtenOrigins.count == 1
            let originalRemembered = conductor.originalFrame(for: window) == initial

            // Near-center within 1pt tolerance must be skipped.
            currentRect = CGRect(x: expectedVisible.x + 1.0, y: expectedVisible.y - 1.0, width: initial.width, height: initial.height)
            let toleranceSkipped = !resizer.autoCenter(window, on: screen) && writtenOrigins.count == 1

            // Tall window clamps top edge >= layout.minY.
            let tallRect = CGRect(x: visibleLayout.minX + 10, y: visibleLayout.minY + 40,
                                  width: 500, height: visibleLayout.height + 200)
            let tallOrigin = WindowResizer.autoCenteredOrigin(for: tallRect, in: visibleLayout)
            let tallClamped = tallOrigin.y == visibleLayout.minY

            // Full-screen mode honors avoidDockAndMenuBar == false.
            prefs.avoidDockAndMenuBar = false
            let fullOrigin = WindowResizer.autoCenteredOrigin(for: initial, in: fullLayout)
            currentRect = initial
            let didCenterFull = resizer.autoCenter(window, on: screen)
            let fullHonored = (didCenterFull && currentRect.origin == fullOrigin)
                || (!didCenterFull && WindowResizer.isAlreadyCentered(initial, targetOrigin: fullOrigin))

            // Restore returns to pre-centered frame via writeFrame.
            let restored = resizer.restore(window, on: screen)
            let restoreOk = restored && currentRect == initial && writeFrameCalls == 1

            return didCenter && centeredSizePreserved && originOnly && repeatSkipped
                && originalRemembered && toleranceSkipped && tallClamped && fullHonored && restoreOk
        }

        check("AXWindow.hasMatchingElevatedWindowLayer excludes elevated overlays without rejecting normal layer-0 windows") {
            let targetFrame = CGRect(x: 100, y: 120, width: 640, height: 80)
            let normalLayerEntry: [String: Any] = [
                kCGWindowOwnerPID as String: NSNumber(value: 7001),
                kCGWindowLayer as String: NSNumber(value: 0),
                kCGWindowBounds as String: targetFrame.dictionaryRepresentation as NSDictionary,
            ]
            let lyricOverlayEntry: [String: Any] = [
                kCGWindowOwnerPID as String: NSNumber(value: 7001),
                kCGWindowLayer as String: NSNumber(value: 1000),
                kCGWindowBounds as String: targetFrame.dictionaryRepresentation as NSDictionary,
            ]
            let islandOverlayEntry: [String: Any] = [
                kCGWindowOwnerPID as String: NSNumber(value: 7002),
                kCGWindowLayer as String: NSNumber(value: 27),
                kCGWindowBounds as String: targetFrame.dictionaryRepresentation as NSDictionary,
            ]
            let otherBounds = CGRect(x: 500, y: 500, width: 1280, height: 800)
            let normalAllowed = !AXWindow.hasMatchingElevatedWindowLayer(
                pid: 7001, windowFrame: targetFrame, windowInfoList: [normalLayerEntry])
            let lyricExcluded = AXWindow.hasMatchingElevatedWindowLayer(
                pid: 7001, windowFrame: targetFrame, windowInfoList: [normalLayerEntry, lyricOverlayEntry])
            let islandExcluded = AXWindow.hasMatchingElevatedWindowLayer(
                pid: 7002, windowFrame: targetFrame, windowInfoList: [islandOverlayEntry])
            let wrongPIDAllowed = !AXWindow.hasMatchingElevatedWindowLayer(
                pid: 7001, windowFrame: targetFrame, windowInfoList: [islandOverlayEntry])
            let wrongBoundsAllowed = !AXWindow.hasMatchingElevatedWindowLayer(
                pid: 7001, windowFrame: otherBounds, windowInfoList: [lyricOverlayEntry])
            return normalAllowed && lyricExcluded && islandExcluded && wrongPIDAllowed && wrongBoundsAllowed
        }

        check("AutoCenterConductor handles focus transitions, exclusions, suppression, reopen, and mouse-drag deferral") {
            let domain = "com.xxkingstuggle.FrameLit.CoreAutoCenterConductor.\(UUID().uuidString)"
            let defaults = UserDefaults(suiteName: domain)!
            defer { defaults.removePersistentDomain(forName: domain) }
            let prefs = Preferences(defaults: defaults)

            let w1 = AXWindow(handle: AXUIElementCreateApplication(4001))
            let w2 = AXWindow(handle: AXUIElementCreateApplication(4002))
            let wDialog = AXWindow(handle: AXUIElementCreateApplication(4003))
            let wMin = AXWindow(handle: AXUIElementCreateApplication(4004))
            let wCustomChrome = AXWindow(handle: AXUIElementCreateApplication(4005))
            let wTiny = AXWindow(handle: AXUIElementCreateApplication(4006))

            var snapshots: [AXWindow: AutoCenterConductor.WindowSnapshot] = [
                w1: .init(pid: 4001, rect: CGRect(x: 40, y: 60, width: 600, height: 400),
                          isResizeable: true, isEligibleWindowKind: true, isMinimized: false),
                w2: .init(pid: 4001, rect: CGRect(x: 100, y: 80, width: 600, height: 400),
                          isResizeable: true, isEligibleWindowKind: true, isMinimized: false),
                wDialog: .init(pid: 4001, rect: CGRect(x: 20, y: 20, width: 400, height: 240),
                               isResizeable: true, isEligibleWindowKind: false, isMinimized: false),
                wMin: .init(pid: 4001, rect: CGRect(x: 20, y: 20, width: 400, height: 240),
                            isResizeable: true, isEligibleWindowKind: true, isMinimized: true),
                wCustomChrome: .init(pid: 4001, rect: CGRect(x: 20, y: 20, width: 960, height: 843),
                                     isResizeable: true, isEligibleWindowKind: true, isMinimized: false),
                wTiny: .init(pid: 4001, rect: CGRect(x: 20, y: 20, width: 100, height: 60),
                             isResizeable: true, isEligibleWindowKind: true, isMinimized: false),
            ]
            var clock: TimeInterval = 10.0
            var mouseDown = false
            var pointer = CGPoint(x: 200, y: 200)
            var currentTarget = AutoCenterConductor.FocusedTarget(appPID: 4001, appIsSupported: true, window: w1)
            var centeredWindows: [AXWindow] = []
            var pendingPoll: (() -> Void)?
            var pendingSettle: (() -> Void)?
            var pendingStageVerify: (() -> Void)?

            let conductor = AutoCenterConductor(
                preferences: prefs,
                isLeftMouseButtonDown: { mouseDown },
                currentPointerLocation: { pointer },
                now: { clock },
                readWindowAttributes: { snapshots[$0]! },
                currentFocusedTarget: { currentTarget },
                performCenter: { window in
                    centeredWindows.append(window)
                    return true
                },
                scheduleMousePoll: { work in pendingPoll = work },
                scheduleAfterMouseUpSettle: { work in pendingSettle = work },
                scheduleStageVerify: { work in pendingStageVerify = work })

            // Seed initial focus must not move the active window.
            conductor.seedInitialFocus(appPID: 4001, window: w1)
            let seedQuiet = centeredWindows.isEmpty

            // Off by default: switching W1 -> W2 does nothing.
            currentTarget = .init(appPID: 4001, appIsSupported: true, window: w2)
            conductor.handleFocusUpdate(appPID: 4001, appIsSupported: true, window: w2)
            let disabledQuiet = centeredWindows.isEmpty

            // Enable auto-center: intra-app switch W1 -> W2 centers W2 once; repeat W2 is ignored.
            prefs.autoCenterOnFocus = true
            conductor.handlePreferenceChanged()
            currentTarget = .init(appPID: 4001, appIsSupported: true, window: w2)
            conductor.handleFocusUpdate(appPID: 4001, appIsSupported: true, window: w2)
            conductor.handleFocusUpdate(appPID: 4001, appIsSupported: true, window: w2)
            let intraAppOk = centeredWindows == [w2]
            pendingStageVerify = nil

            // Ineligible sheets/modals, minimized, and tiny windows are ignored without clearing W2.
            for rejected in [wDialog, wMin, wTiny] {
                currentTarget = .init(appPID: 4001, appIsSupported: true, window: rejected)
                conductor.handleFocusUpdate(appPID: 4001, appIsSupported: true, window: rejected)
            }
            currentTarget = .init(appPID: 4001, appIsSupported: true, window: w2)
            conductor.handleFocusUpdate(appPID: 4001, appIsSupported: true, window: w2)
            let exclusionsOk = centeredWindows == [w2]

            // Custom-chrome non-modal AXDialog/AXUnknown main windows (e.g. FlClash) auto-center.
            currentTarget = .init(appPID: 4001, appIsSupported: true, window: wCustomChrome)
            conductor.handleFocusUpdate(appPID: 4001, appIsSupported: true, window: wCustomChrome)
            let customChromeOk = centeredWindows == [w2, wCustomChrome]
            pendingStageVerify = nil

            // Closing/hiding a window (window == nil) in the SAME active app clears lastStandardWindow
            // so reopening the exact same AXWindow handle (e.g. Electron hide/show) re-centers it.
            currentTarget = .init(appPID: 4001, appIsSupported: true, window: nil)
            conductor.handleFocusUpdate(appPID: 4001, appIsSupported: true, window: nil)
            currentTarget = .init(appPID: 4001, appIsSupported: true, window: wCustomChrome)
            conductor.handleFocusUpdate(appPID: 4001, appIsSupported: true, window: wCustomChrome)
            let reopenSameHandleOk = centeredWindows == [w2, wCustomChrome, wCustomChrome]
            pendingStageVerify = nil

            // Minimizing the tracked lastStandardWindow clears it so restoring from Dock re-centers it.
            snapshots[wCustomChrome] = .init(pid: 4001, rect: CGRect(x: 20, y: 20, width: 960, height: 843),
                                             isResizeable: true, isEligibleWindowKind: true, isMinimized: true)
            conductor.handleFocusUpdate(appPID: 4001, appIsSupported: true, window: wCustomChrome)
            snapshots[wCustomChrome] = .init(pid: 4001, rect: CGRect(x: 20, y: 20, width: 960, height: 843),
                                             isResizeable: true, isEligibleWindowKind: true, isMinimized: false)
            conductor.handleFocusUpdate(appPID: 4001, appIsSupported: true, window: wCustomChrome)
            let minimizeRestoreOk = centeredWindows == [w2, wCustomChrome, wCustomChrome, wCustomChrome]
            pendingStageVerify = nil

            // Explicit command suppression blocks immediate re-center on W1 within suppression window.
            conductor.noteExplicitCommandExecuted(on: w1)
            clock = 10.1
            currentTarget = .init(appPID: 9999, appIsSupported: false, window: nil)
            conductor.handleFocusUpdate(appPID: 9999, appIsSupported: false, window: nil)
            currentTarget = .init(appPID: 4001, appIsSupported: true, window: w1)
            conductor.handleFocusUpdate(appPID: 4001, appIsSupported: true, window: w1)
            let suppressedOk = centeredWindows == [w2, wCustomChrome, wCustomChrome, wCustomChrome]

            // Unsupported app clears lastStandardWindow; returning to W2 re-centers after expiry.
            clock = 11.0
            currentTarget = .init(appPID: 9999, appIsSupported: false, window: nil)
            conductor.handleFocusUpdate(appPID: 9999, appIsSupported: false, window: nil)
            currentTarget = .init(appPID: 4001, appIsSupported: true, window: w2)
            conductor.handleFocusUpdate(appPID: 4001, appIsSupported: true, window: w2)
            let returnFromUnsupportedOk = centeredWindows == [w2, wCustomChrome, wCustomChrome, wCustomChrome, w2]
            pendingStageVerify = nil

            // Click-to-focus with mouse down: Stage Manager shifted minX, pointer barely moved (<=12pt) -> STILL centers!
            mouseDown = true
            pointer = CGPoint(x: 200, y: 200)
            currentTarget = .init(appPID: 4001, appIsSupported: true, window: w1)
            conductor.handleFocusUpdate(appPID: 4001, appIsSupported: true, window: w1)
            let deferredBeforeUp = centeredWindows.count == 5 && pendingPoll != nil
            snapshots[w1] = .init(pid: 4001, rect: CGRect(x: 221, y: 33, width: 600, height: 400),
                                  isResizeable: true, isEligibleWindowKind: true, isMinimized: false)
            pointer = CGPoint(x: 204, y: 203)
            mouseDown = false
            let runPoll = pendingPoll; pendingPoll = nil; runPoll?()
            let deferredBeforeSettle = centeredWindows.count == 5 && pendingSettle != nil
            let runSettle = pendingSettle; pendingSettle = nil; runSettle?()
            let stageClickCentered = centeredWindows.count == 6 && centeredWindows.last == w1
            // Chained Pass 2 (+260ms) and Pass 3 (+520ms) re-center if Stage Manager / Electron shifted bounds.
            let runVerify2 = pendingStageVerify; pendingStageVerify = nil; runVerify2?()
            let stagePass2Ok = centeredWindows.count == 7 && centeredWindows.last == w1 && pendingStageVerify != nil
            let runVerify3 = pendingStageVerify; pendingStageVerify = nil; runVerify3?()
            let stagePass3Ok = centeredWindows.count == 8 && centeredWindows.last == w1 && pendingStageVerify == nil

            // Real manual user drag (pointer moved >12pt AND frame moved) skips centering.
            mouseDown = true
            pointer = CGPoint(x: 300, y: 300)
            currentTarget = .init(appPID: 4001, appIsSupported: true, window: w2)
            conductor.handleFocusUpdate(appPID: 4001, appIsSupported: true, window: w2)
            pointer = CGPoint(x: 360, y: 300)
            snapshots[w2] = .init(pid: 4001, rect: CGRect(x: 160, y: 80, width: 600, height: 400),
                                  isResizeable: true, isEligibleWindowKind: true, isMinimized: false)
            mouseDown = false
            let runDragPoll = pendingPoll; pendingPoll = nil; runDragPoll?()
            let runDragSettle = pendingSettle; pendingSettle = nil; runDragSettle?()
            let dragSkipped = centeredWindows.count == 8

            // Resize/zoom (width/height changed >2pt) skips centering even without pointer travel.
            mouseDown = true
            pointer = CGPoint(x: 400, y: 400)
            currentTarget = .init(appPID: 4001, appIsSupported: true, window: w1)
            conductor.handleFocusUpdate(appPID: 4001, appIsSupported: true, window: w1)
            snapshots[w1] = .init(pid: 4001, rect: CGRect(x: 221, y: 33, width: 720, height: 400),
                                  isResizeable: true, isEligibleWindowKind: true, isMinimized: false)
            mouseDown = false
            let runResizePoll = pendingPoll; pendingPoll = nil; runResizePoll?()
            let runResizeSettle = pendingSettle; pendingSettle = nil; runResizeSettle?()
            let resizeSkipped = centeredWindows.count == 8

            // Returning from own app clears lastStandardWindow so clicking back to W1 centers it.
            conductor.noteOwnApplicationBecameActive()
            currentTarget = .init(appPID: 4001, appIsSupported: true, window: w1)
            conductor.handleFocusUpdate(appPID: 4001, appIsSupported: true, window: w1)
            let returnFromOwnAppOk = centeredWindows.count == 9 && centeredWindows.last == w1

            return seedQuiet && disabledQuiet && intraAppOk && exclusionsOk && customChromeOk
                && reopenSameHandleOk && minimizeRestoreOk && suppressedOk && returnFromUnsupportedOk
                && deferredBeforeUp && deferredBeforeSettle && stageClickCentered
                && stagePass2Ok && stagePass3Ok && dragSkipped && resizeSkipped
                && returnFromOwnAppOk
        }

        check("AutoCenterConductor ignores pre-seed startup updates and brackets explicit command execution") {
            let domain = "com.xxkingstuggle.FrameLit.CoreAutoCenterArm.\(UUID().uuidString)"
            let defaults = UserDefaults(suiteName: domain)!
            defer { defaults.removePersistentDomain(forName: domain) }
            let prefs = Preferences(defaults: defaults)
            prefs.autoCenterOnFocus = true

            let w1 = AXWindow(handle: AXUIElementCreateApplication(5001))
            let w2 = AXWindow(handle: AXUIElementCreateApplication(5002))
            let snapshots: [AXWindow: AutoCenterConductor.WindowSnapshot] = [
                w1: .init(pid: 5001, rect: CGRect(x: 40, y: 60, width: 600, height: 400),
                          isResizeable: true, isEligibleWindowKind: true, isMinimized: false),
                w2: .init(pid: 5001, rect: CGRect(x: 120, y: 90, width: 600, height: 400),
                          isResizeable: true, isEligibleWindowKind: true, isMinimized: false),
            ]
            var clock: TimeInterval = 20.0
            var centered: [AXWindow] = []
            let conductor = AutoCenterConductor(
                preferences: prefs,
                initiallyArmed: false,
                isLeftMouseButtonDown: { false },
                currentPointerLocation: { .zero },
                now: { clock },
                readWindowAttributes: { snapshots[$0]! },
                currentFocusedTarget: { .init(appPID: 5001, appIsSupported: true, window: w1) },
                performCenter: { window in
                    centered.append(window)
                    return true
                },
                scheduleMousePoll: { $0() },
                scheduleAfterMouseUpSettle: { $0() },
                scheduleStageVerify: { _ in })

            conductor.handleFocusUpdate(appPID: 5001, appIsSupported: true, window: w1)
            let preSeedIgnored = !conductor.isArmed && centered.isEmpty

            conductor.seedInitialFocus(appPID: 5001, window: w1)
            let armedWithoutMoving = conductor.isArmed && centered.isEmpty

            conductor.handleFocusUpdate(appPID: 5001, appIsSupported: true, window: w2)
            let movesAfterArm = centered == [w2]

            conductor.beginExplicitCommand()
            conductor.handleFocusUpdate(appPID: 5001, appIsSupported: true, window: w1)
            let blockedDuringCommand = centered == [w2]

            conductor.endExplicitCommand(appliedTo: w1)
            clock = 20.1
            conductor.handleFocusUpdate(appPID: 9999, appIsSupported: false, window: nil)
            conductor.handleFocusUpdate(appPID: 5001, appIsSupported: true, window: w1)
            let suppressedAfterCommand = centered == [w2]

            return preSeedIgnored && armedWithoutMoving && movesAfterArm
                && blockedDuringCommand && suppressedAfterCommand
        }

        if failures > 0 {
            fputs("\(failures) core regression checks failed\n", stderr)
            exit(1)
        }
        print("\(passed)/\(passed) core regression checks passed")
    }

    private static func check(_ name: String, _ assertion: () -> Bool) {
        if assertion() {
            passed += 1
            print("ok   \(name)")
        } else {
            failures += 1
            fputs("FAIL \(name)\n", stderr)
        }
    }
}
