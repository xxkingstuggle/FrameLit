import AppKit
import Foundation

private final class StatusMenuTestHandler: StatusMenuActionHandler {
    let blacklist = UserBlacklist()
    func execute(_ command: CommandSpec) {}
    func showAbout() {}
    func showAuthorization() {}
    func showSettings() {}
    func openHelp() {}
    func openDiagnosticLog() {}
}

/// Regression for the 0.1.2 crash: hovering a status-menu row recursed through
/// `MenuItemView.updateAppearance()` until the main-thread stack overflowed
/// (EXC_BAD_ACCESS / SIGSEGV, "Thread stack size exceeded due to excessive recursion").
///
/// The real view code runs in a CHILD process (this same executable with `--child`),
/// so a pre-fix stack overflow kills only that child. The parent reports it as a test
/// failure instead of crashing, and never touches the installed app.
@main
enum HoverRegression {
    static let hoverIterations = 20_000

    static func main() {
        if CommandLine.arguments.contains("--child") {
            runChild()
        } else {
            runParent()
        }
    }

    // MARK: Parent

    static func runParent() {
        var failures = 0
        func check(_ condition: Bool, _ message: String) {
            print("\(condition ? "PASS" : "FAIL") \(message)")
            if !condition { failures += 1 }
        }

        let child = Process()
        child.executableURL = URL(fileURLWithPath: CommandLine.arguments[0])
        child.arguments = ["--child"]
        let pipe = Pipe()
        child.standardOutput = pipe
        child.standardError = FileHandle.nullDevice
        do { try child.run() } catch {
            check(false, "hover child process launches (\(error))")
            exit(1)
        }
        // Watchdog: a hung child must fail the test, not hang `make check`.
        let watchdog = DispatchWorkItem { if child.isRunning { child.terminate() } }
        DispatchQueue.global().asyncAfter(deadline: .now() + 120, execute: watchdog)

        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        child.waitUntilExit()
        watchdog.cancel()
        let output = String(decoding: data, as: UTF8.self)
        print(output, terminator: output.hasSuffix("\n") || output.isEmpty ? "" : "\n")

        let crashed = child.terminationReason == .uncaughtSignal
        if crashed {
            print("CRASH child terminated by signal \(child.terminationStatus) "
                  + "(11 = SIGSEGV, stack overflow from unbounded recursion)")
        }
        check(!crashed, "hovering menu rows does not crash the process (no unbounded recursion)")
        check(child.terminationReason == .exit && child.terminationStatus == 0,
              "hover child exits cleanly (reason=\(child.terminationReason.rawValue) status=\(child.terminationStatus))")
        check(output.contains("CHILD-DONE"), "hover child ran all checks to completion")
        print("Hover regression: \(failures) failures")
        exit(failures == 0 ? 0 : 1)
    }

    // MARK: Child

    static func enterExit(_ type: NSEvent.EventType) -> NSEvent {
        NSEvent.enterExitEvent(with: type, location: .zero, modifierFlags: [],
                               timestamp: ProcessInfo.processInfo.systemUptime,
                               windowNumber: 0, context: nil, eventNumber: 0,
                               trackingNumber: 0, userData: nil)!
    }

    static func runChild() {
        _ = NSApplication.shared
        var failures = 0
        func check(_ condition: Bool, _ message: String) {
            print("\(condition ? "PASS" : "FAIL") \(message)")
            if !condition { failures += 1 }
        }
        func model(highlighted: Bool = false) -> FrameLitMenuItem {
            FrameLitMenuItem(title: "Row", icon: nil, highlighted: highlighted,
                           category: .custom, action: nil)
        }
        setvbuf(stdout, nil, _IOLBF, 0)

        // Real view: single hover enter / exit.
        let view = MenuItemView(item: model(), shortcut: nil)
        check(!view.showsHighlight, "row starts without highlight")
        view.mouseEntered(with: enterExit(.mouseEntered))
        check(view.showsHighlight, "mouseEntered highlights the row")
        check(view.layer?.backgroundColor != nil, "highlighted row has a background")
        view.mouseExited(with: enterExit(.mouseExited))
        check(!view.showsHighlight, "mouseExited clears the highlight")
        check(view.layer?.backgroundColor == nil, "unhighlighted row has no background")

        // A row that is highlighted by its model stays highlighted after hover ends.
        let pinned = MenuItemView(item: model(highlighted: true), shortcut: nil)
        pinned.mouseEntered(with: enterExit(.mouseEntered))
        pinned.mouseExited(with: enterExit(.mouseExited))
        check(pinned.showsHighlight, "model-highlighted row keeps its highlight after hover ends")

        // Hover stress through the real menu builder, as the status menu uses it.
        let menu = NSMenu()
        let commands = (0..<12).map { i in
            CommandSpec(axis: .horizontal, category: .custom, name: "row\(i)")
        }
        MenuBuilder.install(commands: commands, into: menu,
                            visibility: { _ in true }, icon: { _ in nil },
                            shortcut: { _ in nil }, target: nil, action: #selector(NSObject.description))
        let rows = menu.items.compactMap { $0.view as? MenuItemView }
        check(rows.isEmpty, "menu builder installs no per-row visual-effect or custom interaction views")
        let nativeRows = menu.items.filter { !$0.isSeparatorItem }
        check(nativeRows.count == commands.count, "menu builder produces every native command row")
        check(nativeRows.allSatisfy { $0.view == nil && $0.target == nil && $0.action == #selector(NSObject.description) },
              "native rows retain targets and actions for mouse and keyboard execution")
        check(menu.items.allSatisfy { !($0.view is NSVisualEffectView) }, "native menu owns its material without row vibrancy")
        guard !nativeRows.isEmpty else { Foundation.exit(1) }
        let enter = enterExit(.mouseEntered), exit = enterExit(.mouseExited)
        let legacyRow = MenuItemView(item: model(), shortcut: nil)
        for _ in 0..<hoverIterations {
            legacyRow.mouseEntered(with: enter)
            legacyRow.mouseExited(with: exit)
        }
        check(!legacyRow.showsHighlight, "after \(hoverIterations) enter/exit pairs no legacy content row is stuck highlighted")
        check(nativeRows.allSatisfy { !$0.isHighlighted && $0.isEnabled && ($0.representedObject as? CommandSpec) != nil },
              "native rows preserve enabled state, command payload, and unhighlighted rest state")

        // Verify visibility filtering, separator collapsing, shortcut equivalents, and template icons
        let mixedMenu = NSMenu()
        let visibleCmd = CommandSpec(
            axis: .horizontal, category: .custom, name: "Left Half",
            targetArea: CommandFeature(area: CommandArea(segments: [
                AreaSegment(frame: GridFrame(origin: GridPoint(x: 0, y: 0), size: GridSize(width: 12, height: 12)))
            ])),
            keyboardShortcut: CommandShortcutFeature(available: true, enabled: true,
                                                     shortcut: KeyboardShortcutSpec(carbonKeyCode: 123, carbonModifiers: 6144)),
            visibleInMenuBar: CommandFeature(available: true, enabled: true)
        )
        let hiddenCmd = CommandSpec(
            axis: .horizontal, category: .custom, name: "Hidden",
            visibleInMenuBar: CommandFeature(available: true, enabled: false)
        )
        let divCmd = CommandSpec(axis: .horizontal, category: .divider)
        var hiddenDivider = divCmd
        hiddenDivider.visibleInMenuBar = CommandFeature(available: true, enabled: false)
        let secondVisibleCmd = CommandSpec(axis: .horizontal, category: .custom, name: "Second Visible")
        MenuBuilder.install(
            commands: [divCmd, visibleCmd, hiddenDivider, hiddenCmd, secondVisibleCmd, divCmd],
            into: mixedMenu,
            visibility: { $0.visibleInMenuBar?.enabled ?? true },
            icon: { _ in NSImage(size: NSSize(width: 15, height: 10)) },
            shortcut: { _ in "⌃⌥←" },
            target: nil,
            action: #selector(NSObject.description)
        )
        check(mixedMenu.items.count == 2 && mixedMenu.items.allSatisfy { !$0.isSeparatorItem },
              "menu builder filters hidden rows and dividers before collapsing separators")
        check(mixedMenu.items.first?.keyEquivalent == String(UnicodeScalar(NSLeftArrowFunctionKey)!)
              && mixedMenu.items.first?.keyEquivalentModifierMask.contains([.control, .option]) == true
              && mixedMenu.items.first?.image != nil,
              "menu builder preserves keyboard shortcut equivalents and aligned icon column")

        let suite = "com.xxkingstuggle.FrameLit.StatusMenuRegression.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defaults.removePersistentDomain(forName: suite)
        defer { defaults.removePersistentDomain(forName: suite) }
        let preferences = Preferences(defaults: defaults)
        let alpha = CommandSpec(axis: .horizontal, category: .custom, name: "Alpha",
                                visibleInMenuBar: CommandFeature(available: true, enabled: true))
        let beta = CommandSpec(axis: .horizontal, category: .custom, name: "Beta",
                               visibleInMenuBar: CommandFeature(available: true, enabled: true))
        var screenAxis = CommandAxis.horizontal
        let statusMenu = StatusMenu(preferences: preferences, appDelegate: StatusMenuTestHandler(),
                                    currentAxis: { screenAxis })
        preferences.horizontalCommands = [alpha, beta]
        preferences.verticalCommands = []
        statusMenu.rebuild()
        let initialNames = statusMenu.items.compactMap { ($0.representedObject as? CommandSpec)?.displayName }
        check(initialNames == ["Alpha", "Beta"],
              "status menu initially reflects commands from the settings preference model")

        var renamedBeta = beta
        renamedBeta.name = "Beta edited"
        renamedBeta.keyboardShortcut = CommandShortcutFeature(
            available: true, enabled: true,
            shortcut: KeyboardShortcutSpec(carbonKeyCode: 1, carbonModifiers: 6144))
        preferences.horizontalCommands = [renamedBeta, alpha]
        let vertical = CommandSpec(axis: .vertical, category: .custom, name: "Portrait command",
                                   visibleInMenuBar: CommandFeature(available: true, enabled: true))
        preferences.verticalCommands = [vertical]
        preferences.saveCommands()
        statusMenu.menuNeedsUpdate(statusMenu)
        let updatedItems = statusMenu.items.filter { $0.representedObject is CommandSpec }
        let updatedCommands = updatedItems.compactMap { $0.representedObject as? CommandSpec }
        check(updatedCommands.map(\.displayName) == ["Beta edited", "Alpha"],
              "the landscape menu only shows horizontal commands in the edited order")
        check(updatedItems.first?.keyEquivalent == "s"
              && updatedItems.first?.keyEquivalentModifierMask.contains([.control, .option]) == true,
              "menu-needs-update reflects the edited global shortcut")

        screenAxis = .vertical
        statusMenu.menuNeedsUpdate(statusMenu)
        let portraitNames = statusMenu.items.compactMap { ($0.representedObject as? CommandSpec)?.displayName }
        check(portraitNames == ["Portrait command"],
              "the portrait menu shows vertical commands even with the settings section collapsed")

        var hiddenBeta = renamedBeta
        hiddenBeta.visibleInMenuBar?.enabled = false
        preferences.horizontalCommands = [hiddenBeta]
        preferences.saveCommands()
        screenAxis = .horizontal
        statusMenu.menuNeedsUpdate(statusMenu)
        check(!statusMenu.items.contains { $0.representedObject is CommandSpec }
              && !zip(statusMenu.items, statusMenu.items.dropFirst()).contains { $0.0.isSeparatorItem && $0.1.isSeparatorItem },
              "hidden and deleted landscape commands leave no rows or extra separators")

        print("CHILD-DONE failures=\(failures)")
        Foundation.exit(failures == 0 ? 0 : 1)
    }
}
