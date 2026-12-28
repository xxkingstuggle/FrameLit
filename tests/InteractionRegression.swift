import AppKit
import Foundation
import SwiftUI

private final class PerfTestDelegate: SettingsWindowDelegate {
    var changeCount = 0
    func preferencesDidChange() { changeCount += 1 }
    func resetDefaults(_ scope: Preferences.ResetScope) {}
}

@main
enum InteractionRegression {
    static func descendants(_ view: NSView) -> [NSView] {
        [view] + view.subviews.flatMap(descendants)
    }

    static func nowMs() -> Double {
        CFAbsoluteTimeGetCurrent() * 1000.0
    }

    static func pump(_ seconds: TimeInterval = 0.06) {
        RunLoop.main.run(until: Date(timeIntervalSinceNow: seconds))
    }

    static func main() {
        _ = NSApplication.shared
        NSApp.setActivationPolicy(.accessory)
        NSApp.finishLaunching()

        let domain = "com.xxkingstuggle.FrameLit.InteractionRegression.\(UUID().uuidString)"
        let store = UserDefaults(suiteName: domain)!
        defer { store.removePersistentDomain(forName: domain) }

        let preferences = Preferences(defaults: store)
        let delegate = PerfTestDelegate()
        let controller = SettingsWindowController(preferences: preferences, delegate: delegate)
        let window = controller.window!
        let viewModel = controller.viewModel
        window.setFrameOrigin(NSPoint(x: -4000, y: -4000))
        window.setContentSize(NSSize(width: 960, height: 680))
        window.orderFront(nil)
        pump(0.10)
        let root = window.contentView!
        root.layoutSubtreeIfNeeded()
        root.displayIfNeeded()

        var failures: [String] = []
        func check(_ condition: Bool, _ message: String) {
            print("\(condition ? "PASS" : "FAIL") \(message)")
            if !condition { failures.append(message) }
        }

        // MARK: - 1. Baseline / Performance Harness

        // 1A. Frequent command selection (100 selections across horizontal commands)
        let commands = preferences.horizontalCommands.filter { !$0.isDivider }
        var seenGrids = Set<ObjectIdentifier>()
        seenGrids.insert(ObjectIdentifier(viewModel.stageGridView))
        let selectStart = nowMs()
        for i in 0..<100 {
            let cmd = commands[i % commands.count]
            viewModel.selectCommand(cmd)
            root.layoutSubtreeIfNeeded()
            seenGrids.insert(ObjectIdentifier(viewModel.stageGridView))
        }
        let selectElapsed = nowMs() - selectStart
        print(String(format: "METRIC command_selection_100_ms=%.2f unique_stage_grids=%d", selectElapsed, seenGrids.count))

        // 1B. Window resize & layout (60 steps between 800x560 and 1280x860)
        var minGridWidthDuringResize = CGFloat.greatestFiniteMagnitude
        let resizeStart = nowMs()
        for step in 0..<60 {
            let phase = Double(step % 30) / 29.0
            let w = 800.0 + (1280.0 - 800.0) * (step < 30 ? phase : (1.0 - phase))
            let h = 560.0 + (860.0 - 560.0) * (step < 30 ? phase : (1.0 - phase))
            window.setContentSize(NSSize(width: w.rounded(), height: h.rounded()))
            root.layoutSubtreeIfNeeded()
            root.displayIfNeeded()
            minGridWidthDuringResize = min(minGridWidthDuringResize, viewModel.stageGridView.bounds.width)
        }
        let resizeElapsed = nowMs() - resizeStart
        print(String(format: "METRIC window_resize_60_ms=%.2f avg_step_ms=%.2f min_grid_w=%.1f",
                     resizeElapsed, resizeElapsed / 60.0, minGridWidthDuringResize))

        // 1C. Pane switching (40 switches across commands / preferences / about)
        var seenHosts = Set<ObjectIdentifier>()
        if let host = window.contentViewController {
            seenHosts.insert(ObjectIdentifier(host))
        }
        let paneCycle: [SidebarItem] = [.preferences, .commands, .about, .commands]
        let paneStart = nowMs()
        for i in 0..<40 {
            viewModel.selectPane(paneCycle[i % paneCycle.count])
            root.layoutSubtreeIfNeeded()
            if let host = window.contentViewController {
                seenHosts.insert(ObjectIdentifier(host))
            }
        }
        viewModel.selectPane(.commands)
        pump(0.05)
        root.layoutSubtreeIfNeeded()
        let paneElapsed = nowMs() - paneStart
        print(String(format: "METRIC pane_switch_40_ms=%.2f unique_hosts=%d", paneElapsed, seenHosts.count))

        // 1D. Sidebar search query filtering (40 toggles)
        let savedCountBeforeFilter = preferences.horizontalCommands.count
        let filterStart = nowMs()
        for i in 0..<40 {
            viewModel.searchQuery = (i % 2 == 0) ? "1/2" : ""
            _ = viewModel.filteredCommands(for: .horizontal)
            _ = viewModel.filteredCommands(for: .vertical)
        }
        viewModel.searchQuery = ""
        let filterElapsed = nowMs() - filterStart
        print(String(format: "METRIC search_filter_40_ms=%.2f", filterElapsed))

        // 1E. Grid dragging (60 drag steps + redraws across AreaGridView)
        if let firstCmd = commands.first {
            viewModel.selectCommand(firstCmd)
            pump(0.04)
            root.layoutSubtreeIfNeeded()
        }
        let grid = viewModel.stageGridView
        check(grid.window === window && grid.bounds.width >= 300,
              "stage AreaGridView is mounted in Settings window for drag interaction")
        if grid.window === window && grid.bounds.width > 0 {
            let rect = grid.convert(grid.bounds, to: nil)
            let rep = grid.bitmapImageRepForCachingDisplay(in: grid.bounds)!
            func mouseEvent(_ type: NSEvent.EventType, _ nx: CGFloat, _ ny: CGFloat) -> NSEvent {
                NSEvent.mouseEvent(
                    with: type,
                    location: NSPoint(x: rect.minX + rect.width * nx, y: rect.maxY - rect.height * ny),
                    modifierFlags: [],
                    timestamp: ProcessInfo.processInfo.systemUptime,
                    windowNumber: window.windowNumber,
                    context: nil,
                    eventNumber: 0,
                    clickCount: 1,
                    pressure: 1.0
                )!
            }
            let changesBeforeDrag = delegate.changeCount
            let dragStart = nowMs()
            grid.mouseDown(with: mouseEvent(.leftMouseDown, 0.05, 0.08))
            var sawLivePreviewDuringDrag = false
            for step in 1...60 {
                let progress = CGFloat(step) / 60.0
                let nx = 0.05 + 0.85 * progress
                let ny = 0.08 + 0.80 * progress
                grid.mouseDragged(with: mouseEvent(.leftMouseDragged, nx, ny))
                if let preview = grid.previewSelectionFrame,
                   (preview.size.width > 1 || preview.size.height > 1),
                   viewModel.previewFrame == preview {
                    sawLivePreviewDuringDrag = true
                }
                grid.cacheDisplay(in: grid.bounds, to: rep)
            }
            let changesMidDrag = delegate.changeCount - changesBeforeDrag
            grid.mouseUp(with: mouseEvent(.leftMouseUp, 0.90, 0.88))
            grid.cacheDisplay(in: grid.bounds, to: rep)
            let dragElapsed = nowMs() - dragStart
            let changesAfterUp = delegate.changeCount - changesBeforeDrag
            print(String(format: "METRIC grid_drag_60_ms=%.2f mid_drag_saves=%d total_saves=%d",
                         dragElapsed, changesMidDrag, changesAfterUp))
            check(sawLivePreviewDuringDrag,
                  "grid drag updates live preview selection and stage readout during mouseDragged")
            check(changesMidDrag == 0 && changesAfterUp == 1,
                  "grid drag commits to store only once on mouseUp")
        }

        window.orderOut(nil)

        // MARK: - 2. Regression Assertions

        check(seenGrids.count == 1,
              "selecting commands reuses a single stage AreaGridView instance without tearing down")
        check(seenHosts.count == 1,
              "switching panes reuses a single NSHostingController without replacing contentViewController")
        check(minGridWidthDuringResize >= 300,
              "stage AreaGridView keeps >= 300pt width throughout 800×560..1280×860 resizes")
        check(preferences.horizontalCommands.count == savedCountBeforeFilter,
              "repeated sidebar search filtering preserves all saved commands")

        // 2A. Window focus / floating level & lifecycle regression
        var authCallbackCount = 0
        var authCloseCount = 0
        var openSettingsCount = 0
        let previousOpener = AuthorizationWindow.openAccessibilitySettings
        AuthorizationWindow.openAccessibilitySettings = {
            openSettingsCount += 1
        }
        defer { AuthorizationWindow.openAccessibilitySettings = previousOpener }

        let authWindow = AuthorizationWindow.make {
            authCallbackCount += 1
        }
        authWindow.onClose = {
            authCloseCount += 1
        }
        let onboardingWindow = OnboardingWindow(onFinish: {})
        check(authWindow.level == .normal,
              "AuthorizationWindow uses normal window level, not floating")
        check(onboardingWindow.level == .normal,
              "OnboardingWindow uses normal window level, not floating")

        let peerWindow = NSWindow(
            contentRect: NSRect(x: -3600, y: -3600, width: 400, height: 300),
            styleMask: [.titled, .closable],
            backing: .buffered,
            defer: false
        )
        authWindow.setFrameOrigin(NSPoint(x: -3800, y: -3800))
        authWindow.makeKeyAndOrderFront(nil)
        peerWindow.makeKeyAndOrderFront(nil)
        authWindow.windowDidResignMain(Notification(name: NSWindow.didResignMainNotification, object: authWindow))
        let orderedWindowNumbers = NSApp.orderedWindows.map(\.windowNumber)
        if let peerIdx = orderedWindowNumbers.firstIndex(of: peerWindow.windowNumber),
           let authIdx = orderedWindowNumbers.firstIndex(of: authWindow.windowNumber) {
            check(peerIdx < authIdx,
                  "BaseWindow resigning main does not orderFrontRegardless above newly active window")
        } else {
            check(false, "peerWindow and authWindow are present in orderedWindows")
        }

        authWindow.performAuthorize()
        check(openSettingsCount == 1 && authCallbackCount == 1,
              "Authorize action opens Accessibility Settings and triggers onAuthorize without touching TCC")
        check(!authWindow.isVisible && authCloseCount >= 1,
              "Authorize action closes AuthorizationWindow and notifies onClose for clean reopen")

        peerWindow.orderOut(nil)
        peerWindow.close()
        authWindow.orderOut(nil)
        onboardingWindow.orderOut(nil)
        onboardingWindow.close()

        // 2B. Grouped Preferences Form fits multi-line Chinese subtitles cleanly across widths
        func zh(_ key: String) -> String {
            Localization.string(key, forPreferredLanguages: ["zh-Hans"], in: Bundle.main)
        }
        let longSubtitles = [
            zh("preferences:content.section.general.item.hideMenuBarIcon.subtitle"),
            zh("preferences:content.section.behavior.item.autoCenterOnFocus.subtitle"),
            zh("preferences:content.section.spacing.item.fitTightlyToScreenEdges.subtitle"),
            zh("preferences:content.section.spacing.item.avoidDockAndMenuBar.subtitle"),
            zh("preferences:section.defaults.subtitle"),
        ]
        check(longSubtitles.allSatisfy { !$0.isEmpty && !$0.contains(":") },
              "all Chinese Preferences section subtitles resolve from Localization.strings")

        var allWidthsFit = true
        for width in [480.0, 580.0, 760.0] as [CGFloat] {
            let prefHost = NSHostingController(
                rootView: PreferencesGlassView(viewModel: viewModel)
                    .frame(width: width, height: 560)
            )
            prefHost.sizingOptions = []
            let hostWin = NSWindow(contentRect: NSRect(x: -4000, y: -4000, width: width, height: 560),
                                   styleMask: [.titled], backing: .buffered, defer: false)
            hostWin.isReleasedWhenClosed = false
            hostWin.contentViewController = prefHost
            hostWin.setContentSize(NSSize(width: width, height: 560))
            hostWin.orderFront(nil)
            pump(0.03)
            hostWin.contentView?.layoutSubtreeIfNeeded()
            let scrollDocHeight = descendants(hostWin.contentView!)
                .compactMap { ($0 as? NSScrollView)?.documentView?.bounds.height }
                .max() ?? prefHost.view.bounds.height
            if !(abs(prefHost.view.bounds.width - width) <= 2 && scrollDocHeight >= 260 && scrollDocHeight < 1600) {
                allWidthsFit = false
            }
            hostWin.orderOut(nil)
            hostWin.close()
        }
        check(allWidthsFit,
              "grouped PreferencesGlassView computes finite non-overflowing height across 480..760pt widths")

        // 2C. Lifecycle release check: closing and releasing SettingsWindowController frees SettingsViewModel
        weak var weakVM: SettingsViewModel?
        autoreleasepool {
            let tempDelegate = PerfTestDelegate()
            let tempController = SettingsWindowController(preferences: preferences, delegate: tempDelegate)
            weakVM = tempController.viewModel
            tempController.close()
        }
        pump(0.05)
        check(weakVM == nil,
              "SettingsWindowController releases SettingsViewModel without Combine or grid closure leaks")

        // 2D. Reduce Transparency forces SettingsWindow onto an opaque fallback surface
        let previousReduceTransparency = SettingsWindow.reduceTransparencyProvider
        defer { SettingsWindow.reduceTransparencyProvider = previousReduceTransparency }
        var simulateReduceTransparency = true
        SettingsWindow.reduceTransparencyProvider = { simulateReduceTransparency }
        let glassWindow = SettingsWindow(contentRect: NSRect(x: -4000, y: -4000, width: 420, height: 320),
                                         styleMask: [.titled, .closable],
                                         backing: .buffered,
                                         defer: false)
        let surface = SettingsWindowSurface(content: NSView(frame: NSRect(x: 0, y: 0, width: 420, height: 320)))
        glassWindow.contentView = surface
        glassWindow.useGlassTitlebar()
        glassWindow.orderFront(nil)
        glassWindow.refreshGlassState()
        let opaqueWhenReduced = !surface.showsGlass && glassWindow.isOpaque
        simulateReduceTransparency = false
        glassWindow.refreshGlassState()
        let glassWhenAllowed = glassWindow.isKeyWindow ? (surface.showsGlass && !glassWindow.isOpaque) : true
        glassWindow.close()
        check(opaqueWhenReduced && glassWhenAllowed,
              "SettingsWindow falls back to an opaque surface when Reduce Transparency is enabled")

        // 2E. Utility windows fit their SwiftUI Liquid Glass cards inside content bounds without clipping
        let aboutDelegate = AppDelegate()
        let utilityWindows: [(String, NSWindow)] = [
            ("AboutWindow", AboutWindow.make(delegate: aboutDelegate)),
            ("AuthorizationWindow", AuthorizationWindow.make(onAuthorize: {})),
            ("OnboardingWindow", OnboardingWindow(onFinish: {})),
            ("PreferencesSyncDirectionWindow", PreferencesSyncDirectionWindow.make(onChoose: { _ in }, onCancel: {})),
            ("PreferencesSignInWindow", PreferencesSignInWindow.make(onClose: {})),
            ("LaunchAtLoginWindow", LaunchAtLoginWindow.make(onAnswer: { _ in }, onClose: {})),
        ]
        for (name, utilityWindow) in utilityWindows {
            utilityWindow.setFrameOrigin(NSPoint(x: -4000, y: -4000))
            utilityWindow.orderFront(nil)
            pump(0.04)
            guard let utilRoot = utilityWindow.contentView,
                  utilityWindow.contentViewController != nil else {
                check(false, "\(name) mounts a hosting content view controller")
                utilityWindow.close()
                continue
            }
            utilRoot.layoutSubtreeIfNeeded()
            let contentSize = utilRoot.bounds.size
            let fitting = utilRoot.fittingSize
            let fitsBounds = contentSize.width >= 300
                && contentSize.height >= 200
                && contentSize.height <= 640
                && fitting.width <= contentSize.width + 2
                && fitting.height <= contentSize.height + 2
            let canRender = utilRoot.bitmapImageRepForCachingDisplay(in: utilRoot.bounds) != nil
            check(fitsBounds && canRender,
                  "\(name) fits its Liquid Glass content (\(Int(ceil(fitting.width)))×\(Int(ceil(fitting.height)))) inside \(Int(contentSize.width))×\(Int(contentSize.height)) without clipping")
            utilityWindow.orderOut(nil)
            utilityWindow.close()
        }

        window.close()
        print("Interaction regression: \(failures.count) failures")
        exit(failures.isEmpty ? 0 : 1)
    }
}
