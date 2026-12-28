import AppKit
import Foundation
import SwiftUI

private final class SettingsTestDelegate: SettingsWindowDelegate {
    private(set) var preferencesChangeCount = 0
    private(set) var commandNameChangeCount = 0
    private(set) var resetScopes: [Preferences.ResetScope] = []

    func preferencesDidChange() { preferencesChangeCount += 1 }
    func commandNameDidChange() { commandNameChangeCount += 1 }
    func resetDefaults(_ scope: Preferences.ResetScope) { resetScopes.append(scope) }
}

@main
enum SettingsUIRegression {
    static func descendants(_ view: NSView) -> [NSView] {
        [view] + view.subviews.flatMap(descendants)
    }

    static func pump(_ seconds: TimeInterval = 0.08) {
        RunLoop.main.run(until: Date(timeIntervalSinceNow: seconds))
    }

    static func main() {
        _ = NSApplication.shared
        NSApp.setActivationPolicy(.accessory)
        NSApp.finishLaunching()

        let domain = "com.xxkingstuggle.FrameLit.UIRegression.\(UUID().uuidString)"
        let store = UserDefaults(suiteName: domain)!
        defer { store.removePersistentDomain(forName: domain) }

        let previousReduceTransparency = SettingsWindow.reduceTransparencyProvider
        SettingsWindow.reduceTransparencyProvider = { false }
        defer { SettingsWindow.reduceTransparencyProvider = previousReduceTransparency }

        let preferences = Preferences(defaults: store)
        let delegate = SettingsTestDelegate()
        let controller = SettingsWindowController(preferences: preferences, delegate: delegate)
        let window = controller.window!
        let viewModel = controller.viewModel
        let initialContentSize = window.contentView?.frame.size ?? .zero

        window.setFrameOrigin(NSPoint(x: -4000, y: -4000))
        window.orderFront(nil)
        pump(0.10)
        let root = window.contentView!
        root.layoutSubtreeIfNeeded()

        var failures: [String] = []
        func check(_ condition: Bool, _ message: String) {
            print("\(condition ? "PASS" : "FAIL") \(message)")
            if !condition { failures.append(message) }
        }

        let effectiveMin = window.contentMinSize.width > 0 ? window.contentMinSize : window.minSize
        let clampedResize = controller.windowWillResize(window, to: NSSize(width: 600, height: 420))
        check(abs(initialContentSize.width - 920) <= 1 && abs(initialContentSize.height - 660) <= 1
              && effectiveMin.width >= 800 - 1 && effectiveMin.height >= 560 - 1
              && clampedResize == NSSize(width: 800, height: 560),
              "settings window opens at 920×660 with 800×560 minimum size (got content=\(initialContentSize), min=\(effectiveMin))")
        check(window.toolbarStyle == .unified && window.titlebarAppearsTransparent,
              "settings window uses unified transparent Liquid Glass titlebar")
        check(window.contentViewController === controller.hostingController,
              "SettingsWindowController mounts NSHostingController<FrameLitRootView>")
        check(viewModel.selectedCommand != nil && viewModel.selectedCommand?.isDivider == false,
              "settings opens with an active non-divider command selected")

        check(AboutLinks.websiteURL.absoluteString == "https://myzjx.com"
              && AboutLinks.productURL.absoluteString == "https://myzjx.com/software/framelit/"
              && AboutLinks.githubURL.absoluteString == "https://github.com/xxkingstuggle"
              && AboutLinks.shortVersionString() == "0.3.0",
              "sidebar and about attribution links resolve v0.3.0, @xxkingstuggle, and myzjx.com")

        // Verify Reduce Transparency fallback vs native Liquid Glass window state
        if let settingsWindow = window as? SettingsWindow {
            SettingsWindow.reduceTransparencyProvider = { true }
            settingsWindow.refreshGlassState()
            check(viewModel.reduceTransparencyOverride && settingsWindow.isOpaque,
                  "Reduce Transparency switches SettingsWindow and root view to opaque fallback")

            SettingsWindow.reduceTransparencyProvider = { false }
            settingsWindow.refreshGlassState()
            check(!viewModel.reduceTransparencyOverride,
                  "disabling Reduce Transparency restores Liquid Glass window backing")
        } else {
            check(false, "controller window is a SettingsWindow")
        }

        // Verify NavigationSplitView two-column layout and embedded AreaGridView stage
        let splitViews = descendants(root).compactMap { $0 as? NSSplitView }
        let stageGrid = viewModel.stageGridView
        let stageInRoot = stageGrid.convert(stageGrid.bounds, to: root)
        if let split = splitViews.first, split.arrangedSubviews.count >= 2 {
            let sidebarView = split.arrangedSubviews[0]
            let sidebarCol = sidebarView.convert(sidebarView.bounds, to: root)
            check(sidebarCol.width >= 200 && sidebarCol.minX < stageInRoot.minX && sidebarCol.maxX <= stageInRoot.minX + 4,
                  "NavigationSplitView keeps floating Liquid Glass sidebar column left of detail stage (sidebar=\(sidebarCol), stage=\(stageInRoot))")
        } else {
            check(false, "NavigationSplitView mounts two split columns in Settings window (splits=\(splitViews.count), stage=\(stageInRoot))")
        }
        check(stageGrid.window === window && stageGrid.bounds.width >= 300 && stageGrid.bounds.height >= 140,
              "embedded AreaGridView stage fills Liquid Glass detail width (\(Int(stageGrid.bounds.width))×\(Int(stageGrid.bounds.height)))")

        // Clicking/selecting a divider leaves the selected command in place
        if let divider = preferences.horizontalCommands.first(where: { $0.isDivider }) {
            let beforeID = viewModel.selectedCommand?.id
            viewModel.selectCommand(divider)
            check(viewModel.selectedCommand?.id == beforeID,
                  "selecting a divider leaves the active command selection intact")
        } else {
            check(false, "bundled horizontal commands contain a divider")
        }

        // Drive the real embedded stage AreaGridView with local AppKit mouse events
        let firstCommand = preferences.horizontalCommands.first { !$0.isDivider }!
        viewModel.selectCommand(firstCommand)
        pump(0.05)
        root.layoutSubtreeIfNeeded()
        do {
            let original = preferences.horizontalCommands.first { $0.id == firstCommand.id }?.targetArea?.area
            func mouse(_ type: NSEvent.EventType, _ x: CGFloat, _ y: CGFloat) -> NSEvent {
                let inWin = stageGrid.convert(stageGrid.bounds, to: nil)
                return NSEvent.mouseEvent(
                    with: type,
                    location: NSPoint(x: inWin.minX + stageGrid.bounds.width * x,
                                      y: inWin.maxY - stageGrid.bounds.height * y),
                    modifierFlags: [],
                    timestamp: ProcessInfo.processInfo.systemUptime,
                    windowNumber: window.windowNumber,
                    context: nil,
                    eventNumber: 0,
                    clickCount: 1,
                    pressure: 1
                )!
            }
            stageGrid.mouseDown(with: mouse(.leftMouseDown, 0.72, 0.25))
            stageGrid.mouseDragged(with: mouse(.leftMouseDragged, 0.80, 0.42))
            stageGrid.mouseDragged(with: mouse(.leftMouseDragged, 0.91, 0.65))
            stageGrid.mouseUp(with: mouse(.leftMouseUp, 0.91, 0.65))
            let edited = preferences.horizontalCommands.first { $0.id == firstCommand.id }?.targetArea?.area
            check(edited != original, "grid editing changes the selected command")
            check(edited?.segments.first?.frame.origin == GridPoint(x: 17, y: 3),
                  "grid edits map screen top-left to command top-left")
            let reloaded = Preferences(defaults: store).horizontalCommands.first { $0.id == firstCommand.id }?.targetArea?.area
            check(reloaded == edited && edited != original,
                  "grid edits survive preference reload")

            let previous = edited
            stageGrid.mouseDown(with: mouse(.leftMouseDown, 0.80, 0.40))
            stageGrid.mouseDragged(with: mouse(.leftMouseDragged, 0.65, 0.55))
            stageGrid.mouseDragged(with: mouse(.leftMouseDragged, 0.50, 0.70))
            stageGrid.mouseUp(with: mouse(.leftMouseUp, 0.50, 0.70))
            check(preferences.horizontalCommands.first { $0.id == firstCommand.id }?.targetArea?.area != previous,
                  "a drag starting inside the selected region can replace it")
        }

        // Menu bar visibility toggle updates and restores cleanly
        do {
            let cmd = viewModel.selectedCommand!
            let initial = cmd.visibleInMenuBar?.enabled ?? true
            viewModel.toggleMenuBarVisibility(for: cmd)
            check(preferences.horizontalCommands.first { $0.id == cmd.id }?.visibleInMenuBar?.enabled == !initial,
                  "visibility toggle updates the selected command")
            viewModel.toggleMenuBarVisibility(for: viewModel.selectedCommand!)
            check(preferences.horizontalCommands.first { $0.id == cmd.id }?.visibleInMenuBar?.enabled == initial,
                  "repeated visibility toggle restores original state")
        }

        // Live command rename + sidebar search filtering
        do {
            let target = viewModel.selectedCommand!
            viewModel.renameCommand(target, to: "回归测试命令")
            check(preferences.horizontalCommands.first { $0.id == target.id }?.name == "回归测试命令",
                  "renaming commits immediately to Preferences without Return")
            check(delegate.commandNameChangeCount > 0,
                  "a committed command name notifies the menu-specific runtime path")
            check(viewModel.selectedCommand?.displayName == "回归测试命令",
                  "renaming refreshes the active command view model")

            let countBeforeSearch = preferences.horizontalCommands.count
            viewModel.searchQuery = "回归测试命令"
            let matches = viewModel.filteredCommands(for: .horizontal)
            check(matches.count == 1 && matches.first?.displayName == "回归测试命令",
                  "sidebar search filters commands by edited display name")

            viewModel.searchQuery = "zzzz_unmatched_query_999"
            check(!viewModel.hasAnySearchMatch,
                  "unmatched search query exposes empty search state")

            viewModel.searchQuery = ""
            check(preferences.horizontalCommands.count == countBeforeSearch
                  && viewModel.filteredCommands(for: .horizontal).count == countBeforeSearch,
                  "clearing search restores all commands without mutating saved data")
        }

        // Grid density segmented preset switching
        do {
            let target = viewModel.selectedCommand!
            let savedBefore = preferences.horizontalCommands.first { $0.id == target.id }?.targetArea
            let coarse = GridPreset(axis: .horizontal, divisor: 4)
            viewModel.setPreset(coarse, for: target)
            check(stageGrid.preset == coarse && preferences.gridPreset(for: target) == coarse,
                  "segmented density picker updates stage grid preset and remembers it per command")
            check(preferences.horizontalCommands.first { $0.id == target.id }?.targetArea == savedBefore,
                  "changing grid density preset does not rewrite saved coordinates")
            viewModel.setPreset(GridPreset.finest(for: .horizontal), for: target)
        }

        // Pane switching: Preferences & About
        let commandPaneWidth = window.frame.width
        viewModel.selectPane(.preferences)
        pump(0.06)
        root.layoutSubtreeIfNeeded()
        check(abs(window.frame.width - commandPaneWidth) <= 1 && viewModel.activePane() == .preferences,
              "switching to preferences preserves exact window width")

        // Verify grouped Form preferences persist and contain no retired overlay/green-button settings
        let changesBeforeAutoCenter = delegate.preferencesChangeCount
        let initialAutoCenter = preferences.autoCenterOnFocus
        viewModel.toggleAutoCenterOnFocus()
        check(Preferences(defaults: store).autoCenterOnFocus == !initialAutoCenter
              && delegate.preferencesChangeCount == changesBeforeAutoCenter + 1,
              "toolbar/settings auto-center toggle persists immediately and notifies delegate")
        viewModel.toggleAutoCenterOnFocus()

        viewModel.setPaddingAroundWindows(12)
        viewModel.setBoolPreference(false, for: .fitTightlyToScreenEdges)
        check(Int(Preferences(defaults: store).paddingAroundWindows) == 12
              && Preferences(defaults: store).fitTightlyToScreenEdges == false,
              "grouped Form preference mutations persist immediately")

        check(!descendants(root).contains {
            ["targetAreaAppearance", "targetAreaOutlineColor", "targetAreaOutlineWidth"].contains($0.identifier?.rawValue ?? "")
        }, "preferences pane contains no retired target-overlay controls")

        viewModel.selectPane(.about)
        pump(0.06)
        root.layoutSubtreeIfNeeded()
        check(abs(window.frame.width - commandPaneWidth) <= 1 && viewModel.activePane() == .about,
              "switching to about preserves exact window width")

        let zhAuthor = Localization.string("about:window.text.author", forPreferredLanguages: ["zh-Hans"], in: .main)
        let enAuthor = Localization.string("about:window.text.author", forPreferredLanguages: ["en"], in: .main)
        check(zhAuthor == "由 Xin (@xxkingstuggle) 设计与开发"
              && enAuthor.contains("Xin (@xxkingstuggle)"),
              "about pane renders anonymized Xin (@xxkingstuggle) attribution in zh-Hans and en")

        viewModel.selectPane(.commands)
        pump(0.06)
        root.layoutSubtreeIfNeeded()
        check(viewModel.selectedCommand != nil && stageGrid.window === window,
              "switching back to commands restores command selection and interactive grid stage")

        // Multi-size responsive layout checks
        for size in [NSSize(width: 800, height: 560), NSSize(width: 920, height: 660), NSSize(width: 1120, height: 760)] {
            window.setContentSize(size)
            viewModel.selectPane(.commands)
            pump(0.05)
            root.layoutSubtreeIfNeeded()
            check(stageGrid.bounds.width >= 300,
                  "grid stage remains usable (\(Int(stageGrid.bounds.width))pt) at \(Int(size.width))×\(Int(size.height))")

            let widthBeforeSwitch = window.frame.width
            viewModel.selectPane(.preferences)
            pump(0.04)
            root.layoutSubtreeIfNeeded()
            check(abs(window.frame.width - widthBeforeSwitch) <= 1,
                  "pane switch preserves frame width at \(Int(size.width))×\(Int(size.height))")
        }

        viewModel.selectPane(.commands)
        pump(0.04)

        // BrandIcon asset Light/Dark verification
        if let brand = NSImage(named: "BrandIcon") {
            func tileBrightness(_ name: NSAppearance.Name) -> CGFloat {
                var brightness: CGFloat = -1
                NSAppearance(named: name)!.performAsCurrentDrawingAppearance {
                    let render = NSImage(size: NSSize(width: 128, height: 128))
                    render.lockFocus()
                    brand.draw(in: NSRect(x: 0, y: 0, width: 128, height: 128))
                    render.unlockFocus()
                    if let data = render.tiffRepresentation, let bitmap = NSBitmapImageRep(data: data),
                       let color = bitmap.colorAt(x: bitmap.pixelsWide * 19 / 128, y: bitmap.pixelsHigh / 2)?.usingColorSpace(.sRGB) {
                        brightness = (color.redComponent + color.greenComponent + color.blueComponent) / 3
                    }
                }
                return brightness
            }
            let light = tileBrightness(.aqua), dark = tileBrightness(.darkAqua)
            check(light > 0.7 && dark >= 0 && dark < 0.4,
                  "same brand asset resolves white and charcoal tiles for light/dark appearance (\(light), \(dark))")
            check(tileBrightness(.aqua) > 0.7,
                  "switching brand asset back to light appearance restores white tile")
        } else {
            check(false, "appearance-aware BrandIcon asset loads from compiled catalog")
        }

        captureUIShots(window: window, viewModel: viewModel, preferences: preferences)
        window.orderOut(nil)
        window.close()

        print("UI regression: \(failures.count) failures")
        exit(failures.isEmpty ? 0 : 1)
    }

    private static func saveSnapshot(_ view: NSView, appearance: NSAppearance, to path: String) {
        view.appearance = appearance
        view.window?.appearance = appearance
        pump(0.05)
        view.layoutSubtreeIfNeeded()
        view.displayIfNeeded()
        guard let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return }
        view.cacheDisplay(in: view.bounds, to: rep)
        let url = URL(fileURLWithPath: path)
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        if let png = rep.representation(using: .png, properties: [:]) {
            try? png.write(to: url)
        }
    }

    private static func captureUIShots(window: NSWindow,
                                       viewModel: SettingsViewModel,
                                       preferences: Preferences) {
        let buildDir = ProcessInfo.processInfo.environment["BUILD_DIR"] ?? "build"
        let dir = "\(buildDir)/ui-shots"
        let aqua = NSAppearance(named: .aqua)!
        let dark = NSAppearance(named: .darkAqua)!
        window.setContentSize(NSSize(width: 920, height: 660))
        guard let frameView = window.contentView?.superview ?? window.contentView else { return }

        preferences.reset(.all)
        viewModel.syncStageGridWithSelection()

        for (tag, app) in [("light", aqua), ("dark", dark)] {
            viewModel.selectPane(.commands)
            saveSnapshot(frameView, appearance: app, to: "\(dir)/settings-commands-\(tag).png")

            viewModel.selectPane(.preferences)
            saveSnapshot(frameView, appearance: app, to: "\(dir)/settings-preferences-\(tag).png")

            viewModel.selectPane(.about)
            saveSnapshot(frameView, appearance: app, to: "\(dir)/settings-about-\(tag).png")

            renderMenuPreview(preferences: preferences, appearance: app, hoveredRow: nil,
                              to: "\(dir)/menu-\(tag).png")
            renderMenuPreview(preferences: preferences, appearance: app, hoveredRow: 1,
                              to: "\(dir)/menu-hover-\(tag).png")
        }
        window.appearance = nil
        window.contentView?.appearance = nil
        viewModel.selectPane(.commands)
    }

    private static func renderMenuPreview(preferences: Preferences,
                                          appearance: NSAppearance,
                                          hoveredRow: Int?,
                                          to path: String) {
        let menu = NSMenu()
        MenuBuilder.install(
            commands: Array(preferences.horizontalCommands.prefix(10)),
            into: menu,
            visibility: { $0.visibleInMenuBar?.enabled ?? true },
            icon: { cmd in
                guard let seg = cmd.targetArea?.area?.segments.first else { return nil }
                let img = NSImage(size: NSSize(width: 15, height: 10), flipped: true) { r in
                    let box = r.insetBy(dx: 0.75, dy: 0.75)
                    NSColor.labelColor.withAlphaComponent(0.45).setStroke()
                    NSBezierPath(roundedRect: box, xRadius: 1.8, yRadius: 1.8).stroke()
                    let inner = box.insetBy(dx: 1.5, dy: 1.5)
                    let res = seg.frame.resolution(for: cmd.axis)
                    let f = seg.frame
                    NSColor.labelColor.withAlphaComponent(0.9).setFill()
                    NSRect(x: inner.minX + CGFloat(f.origin.x) / CGFloat(res.columns) * inner.width,
                           y: inner.minY + CGFloat(f.origin.y) / CGFloat(res.rows) * inner.height,
                           width: max(2, CGFloat(f.size.width) / CGFloat(res.columns) * inner.width),
                           height: max(2, CGFloat(f.size.height) / CGFloat(res.rows) * inner.height)).fill()
                    return true
                }
                return img
            },
            shortcut: { cmd in
                cmd.keyboardShortcut?.shortcut.map(ShortcutFieldView.describe)
            },
            target: nil,
            action: #selector(NSObject.description)
        )
        let host = NSView(frame: NSRect(x: 0, y: 0, width: 256, height: 280))
        host.wantsLayer = true
        let isDark = appearance.name == .darkAqua
        host.layer?.cornerRadius = 10
        host.layer?.backgroundColor = (isDark
            ? NSColor(calibratedWhite: 0.17, alpha: 0.96)
            : NSColor(calibratedWhite: 0.96, alpha: 0.98)).cgColor
        host.layer?.borderWidth = 0.5
        host.layer?.borderColor = NSColor.separatorColor.cgColor

        let stack = NSStackView()
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 2
        stack.edgeInsets = NSEdgeInsets(top: 6, left: 6, bottom: 6, right: 6)
        stack.translatesAutoresizingMaskIntoConstraints = false

        var cmdIdx = 0
        for item in menu.items {
            if item.isSeparatorItem {
                let sep = NSBox()
                sep.boxType = .separator
                sep.translatesAutoresizingMaskIntoConstraints = false
                stack.addArrangedSubview(sep)
                sep.widthAnchor.constraint(equalTo: stack.widthAnchor, constant: -12).isActive = true
                continue
            }
            let cmd = item.representedObject as? CommandSpec
            let shortcut = cmd?.keyboardShortcut?.shortcut.map(ShortcutFieldView.describe)
            let rowModel = FrameLitMenuItem(title: item.title,
                                            icon: item.image,
                                            highlighted: hoveredRow == cmdIdx,
                                            category: cmd?.category ?? .custom,
                                            action: nil)
            let rowView = MenuItemView(item: rowModel, shortcut: shortcut)
            if hoveredRow == cmdIdx {
                let enter = NSEvent.enterExitEvent(
                    with: .mouseEntered, location: .zero, modifierFlags: [],
                    timestamp: ProcessInfo.processInfo.systemUptime,
                    windowNumber: 0, context: nil, eventNumber: 0,
                    trackingNumber: 0, userData: nil)!
                rowView.mouseEntered(with: enter)
            }
            rowView.layer?.cornerRadius = 5
            stack.addArrangedSubview(rowView)
            rowView.widthAnchor.constraint(equalTo: stack.widthAnchor, constant: -12).isActive = true
            cmdIdx += 1
        }
        host.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: host.leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: host.trailingAnchor),
            stack.topAnchor.constraint(equalTo: host.topAnchor),
        ])
        let win = NSWindow(contentRect: host.bounds, styleMask: [.borderless], backing: .buffered, defer: false)
        win.isReleasedWhenClosed = false
        win.contentView = host
        saveSnapshot(host, appearance: appearance, to: path)
        win.close()
    }
}
