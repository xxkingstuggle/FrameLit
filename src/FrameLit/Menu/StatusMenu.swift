// StatusMenu.swift
// FrameLit

import AppKit
import Foundation

protocol StatusMenuActionHandler: AnyObject {
    var blacklist: UserBlacklist { get }
    func execute(_ command: CommandSpec)
    func showAbout()
    func showAuthorization()
    func showSettings()
    func openHelp()
    func openDiagnosticLog()
    func toggleAutoCenterFocusedWindow()
}

extension StatusMenuActionHandler {
    func toggleAutoCenterFocusedWindow() {}
}

final class StatusMenu: NSMenu {

    private let preferences: Preferences
    private let appDelegate: StatusMenuActionHandler
    private let currentAxis: () -> CommandAxis

    /// Supplied by the caller and installed on the status button. The shipping
    /// app resolves it through `NSImage(named:)`; the extracted catalog calls
    /// this rendition `status-bar`.
    var statusImageName = "status-bar"

    private(set) var statusItem: NSStatusItem?

    init(preferences: Preferences, appDelegate: StatusMenuActionHandler,
         currentAxis: @escaping () -> CommandAxis = {
             let pointer = NSEvent.mouseLocation
             let screen = NSScreen.screens.first { $0.frame.contains(pointer) } ?? NSScreen.main
             return HotKeyCenter.axis(isPortrait: screen?.isInPortrait ?? false)
         }) {
        self.preferences = preferences
        self.appDelegate = appDelegate
        self.currentAxis = currentAxis
        super.init(title: "FrameLit")
        delegate = self
        autoenablesItems = false
    }

    required init(coder: NSCoder) {
        fatalError("init(coder:) is not used")
    }

    // MARK: Installation

    func install() {
        guard Self.shouldInstall(statusItemExists: statusItem != nil,
                                 hideMenuBarIcon: preferences.hideMenuBarIcon) else { return }
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        item.button?.image = NSImage(named: statusImageName)
            ?? NSImage(systemSymbolName: "rectangle.split.2x1", accessibilityDescription: "FrameLit")
        item.menu = self
        statusItem = item
        rebuild()
    }

    /// A settings refresh can happen for any preference, so installation must
    /// be idempotent while the menu-bar item is already present.
    static func shouldInstall(statusItemExists: Bool, hideMenuBarIcon: Bool) -> Bool {
        !statusItemExists && !hideMenuBarIcon
    }

    func uninstall() {
        if let statusItem {
            NSStatusBar.system.removeStatusItem(statusItem)
        }
        statusItem = nil
    }

    /// Recreate every item. The shipping app builds its menu from
    /// `MenuBuilder.Menu` values on each open; doing it eagerly keeps the state
    /// in `NSMenu` consistent for accessibility clients.
    func rebuild() {
        removeAllItems()

        addItem(makeMenuItem(title: Localization.string("menu:item.about.title"),
                             action: #selector(showAbout)))
        addItem(.separator())

        if !AXPermission.isGranted {
            addItem(makeMenuItem(title: Localization.string("menu:item.authorize.title"),
                                 action: #selector(showAuthorization)))
            addItem(.separator())
        }

        let previousCount = numberOfItems
        addCommandItems(axis: currentAxis())
        if numberOfItems > previousCount { addItem(.separator()) }

        // Three blacklist variants, all named in the localisation table:
        //   menu:item.blacklist.available.title    "Ignore \u201c%@\u201c"
        //   menu:item.blacklist.user.title         "\u2713 Ignore \u201c%@\u201c"
        //   menu:item.blacklist.notSupported.title "\u201c%@\u201c not supported"
        // and one authorisation variant:
        //   menu:item.notAuthorized.title          "Not Authorized to Control Your Windows"
        if let frontmost = NSWorkspace.shared.frontmostApplication,
           let name = frontmost.localizedName,
           frontmost.bundleIdentifier != Bundle.main.bundleIdentifier {
            addItem(blacklistItem(for: frontmost, name: name))
            addItem(.separator())
        }

        let autoCenterItem = makeMenuItem(
            title: Localization.string("menu:item.autoCenterOnFocus.title"),
            action: #selector(toggleAutoCenterFocusedWindow))
        autoCenterItem.state = preferences.autoCenterOnFocus ? .on : .off
        addItem(autoCenterItem)
        addItem(.separator())

        // When the app runs as an accessory with no Dock menu, this row is the
        // only route to the settings window; the table names that role
        // separately as menu:item.viewPreferences.title.
        addItem(makeMenuItem(title: Localization.string("menu:item.settings.title"),
                             action: #selector(showSettings), keyEquivalent: ","))
        addItem(makeMenuItem(title: Localization.string("menu:item.viewPreferences.title"),
                             action: #selector(showSettings)))
        addItem(makeMenuItem(title: Localization.string("menu:item.help.title"),
                             action: #selector(openHelp)))
        let diagnosticItem = makeMenuItem(title: Localization.string("menu:item.openDiagnosticLog.title"),
                                          action: #selector(openDiagnosticLog))
        diagnosticItem.toolTip = Localization.format("menu:item.openDiagnosticLog.tooltip",
                                                     DiagnosticLog.shared.sessionID)
        addItem(diagnosticItem)
        addItem(.separator())
        addItem(makeMenuItem(title: Localization.string("menu:item.quit.title"),
                             action: #selector(quit), keyEquivalent: "q"))
    }

    private func addCommandItems(axis: CommandAxis) {
        let commands = axis == .horizontal ? preferences.horizontalCommands : preferences.verticalCommands

        // Rows are vibrancy views, not stock items: see MenuBuilder.swift and
        // the `MenuBuilder.MenuItemView` type in the shipping binary.
        MenuBuilder.install(
            commands: commands,
            into: self,
            visibility: { $0.visibleInMenuBar?.enabled ?? true },
            icon: { [weak self] in self?.image(for: $0) },
            shortcut: { command in
                guard let shortcut = command.keyboardShortcut?.shortcut,
                      command.keyboardShortcut?.enabled == true else { return nil }
                return ShortcutFieldView.describe(shortcut)
            },
            target: self,
            action: #selector(runCommand(_:)))
    }

    private func blacklistItem(for app: NSRunningApplication, name: String) -> NSMenuItem {
        let isListed = appDelegate.blacklist.contains(app)

        // A factory-blacklisted or non-authorised app cannot be ignored, so the
        // item becomes a disabled explanation rather than a toggle.
        if !AXPermission.isGranted {
            let item = makeMenuItem(title: Localization.string("menu:item.notAuthorized.title"),
                                    action: nil)
            item.isEnabled = false
            return item
        }
        if FactoryBlacklist.containsApplication(app) {
            let item = makeMenuItem(
                title: Localization.format("menu:item.blacklist.notSupported.title", name),
                action: nil)
            item.isEnabled = false
            return item
        }

        let title = isListed
            ? Localization.format("menu:item.blacklist.user.title", name)
            : Localization.format("menu:item.blacklist.available.title", name)
        let item = makeMenuItem(title: title, action: #selector(toggleBlacklist(_:)))
        item.representedObject = app
        return item
    }

    private func makeMenuItem(title: String, action: Selector?,
                              keyEquivalent: String = "") -> NSMenuItem {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: keyEquivalent)
        item.target = self
        return item
    }

    /// Map a Carbon key code to an AppKit key equivalent so the menu shows the
    /// same glyphs as the shipping app.
    static func appKitEquivalents(for shortcut: KeyboardShortcutSpec) -> (String, NSEvent.ModifierFlags) {
        let mask = CarbonModifiers.toFlags(shortcut.carbonModifiers)

        let key: String
        switch shortcut.carbonKeyCode {
        case 123: key = String(UnicodeScalar(NSLeftArrowFunctionKey)!)
        case 124: key = String(UnicodeScalar(NSRightArrowFunctionKey)!)
        case 125: key = String(UnicodeScalar(NSDownArrowFunctionKey)!)
        case 126: key = String(UnicodeScalar(NSUpArrowFunctionKey)!)
        case 115: key = String(UnicodeScalar(NSHomeFunctionKey)!)
        case 116: key = String(UnicodeScalar(NSPageUpFunctionKey)!)
        case 117: key = String(UnicodeScalar(NSDeleteFunctionKey)!)
        case 119: key = String(UnicodeScalar(NSEndFunctionKey)!)
        case 121: key = String(UnicodeScalar(NSPageDownFunctionKey)!)
        case 114: key = String(UnicodeScalar(NSHelpFunctionKey)!)
        case 122: key = String(UnicodeScalar(NSF1FunctionKey)!)
        case 120: key = String(UnicodeScalar(NSF2FunctionKey)!)
        case 99:  key = String(UnicodeScalar(NSF3FunctionKey)!)
        case 118: key = String(UnicodeScalar(NSF4FunctionKey)!)
        case 96:  key = String(UnicodeScalar(NSF5FunctionKey)!)
        case 97:  key = String(UnicodeScalar(NSF6FunctionKey)!)
        case 98:  key = String(UnicodeScalar(NSF7FunctionKey)!)
        case 100: key = String(UnicodeScalar(NSF8FunctionKey)!)
        case 101: key = String(UnicodeScalar(NSF9FunctionKey)!)
        case 109: key = String(UnicodeScalar(NSF10FunctionKey)!)
        case 103: key = String(UnicodeScalar(NSF11FunctionKey)!)
        case 111: key = String(UnicodeScalar(NSF12FunctionKey)!)
        case 105: key = String(UnicodeScalar(NSF13FunctionKey)!)
        case 107: key = String(UnicodeScalar(NSF14FunctionKey)!)
        case 113: key = String(UnicodeScalar(NSF15FunctionKey)!)
        case 106: key = String(UnicodeScalar(NSF16FunctionKey)!)
        case 64:  key = String(UnicodeScalar(NSF17FunctionKey)!)
        case 79:  key = String(UnicodeScalar(NSF18FunctionKey)!)
        case 80:  key = String(UnicodeScalar(NSF19FunctionKey)!)
        case 90:  key = String(UnicodeScalar(NSF20FunctionKey)!)
        case 36:  key = "\r"
        case 76:  key = "\u{3}"
        case 48:  key = "\t"
        case 51:  key = "\u{8}"
        case 53:  key = "\u{1b}"
        default:
            let map: [Int: String] = [
                0: "a", 1: "s", 2: "d", 3: "f", 4: "h", 5: "g", 6: "z", 7: "x",
                8: "c", 9: "v", 10: "§", 11: "b", 12: "q", 13: "w", 14: "e", 15: "r",
                16: "y", 17: "t", 18: "1", 19: "2", 20: "3", 21: "4", 22: "6",
                23: "5", 24: "=", 25: "9", 26: "7", 27: "-", 28: "8", 29: "0",
                30: "]", 31: "o", 32: "u", 33: "[", 34: "i", 35: "p", 37: "l",
                38: "j", 39: "'", 40: "k", 41: ";", 42: "\\", 43: ",", 44: "/",
                45: "n", 46: "m", 47: ".", 49: " ", 50: "`",
                65: ".", 67: "*", 69: "+", 75: "/", 78: "-", 81: "=",
                82: "0", 83: "1", 84: "2", 85: "3", 86: "4", 87: "5",
                88: "6", 89: "7", 91: "8", 92: "9",
            ]
            key = map[shortcut.carbonKeyCode] ?? ""
        }
        return (key, mask)
    }

    /// The command icon, when the shipped bundle has one.
    ///
    /// Only these renditions exist in Assets.car (listed from the catalog):
    /// about, center, help, ignore, quit, restore, settings, stay-on-top — each
    /// in a horizontal and a vertical
    /// variant. The plain directional commands (left/right/up/down, the four
    /// corners, thirds and two-thirds) have **no** icon; the shipping menu shows
    /// them as text rows. Inventing names here would silently yield nil.
    private func image(for command: CommandSpec) -> NSImage? {
        let base: String?
        switch command.specialType {
        case .nextDisplay, .previousDisplay: base = nil
        case .center:           base = "center"
        case .restore:          base = "restore"
        case .stayOnTop:        base = "stay-on-top"
        case .settings:         base = "settings"
        case .none:
            guard let segments = command.targetArea?.area?.segments, !segments.isEmpty else {
                base = nil
                break
            }
            let size = NSSize(width: 15, height: 10)
            let image = NSImage(size: size, flipped: true) { rect in
                let frameRect = rect.insetBy(dx: 0.75, dy: 0.75)
                NSColor.black.withAlphaComponent(0.45).setStroke()
                let border = NSBezierPath(roundedRect: frameRect, xRadius: 1.8, yRadius: 1.8)
                border.lineWidth = 1.0
                border.stroke()
                let inner = frameRect.insetBy(dx: 1.5, dy: 1.5)
                NSColor.black.withAlphaComponent(0.9).setFill()
                for segment in segments {
                    let f = segment.frame
                    let res = f.resolution(for: command.axis)
                    let cols = CGFloat(max(1, res.columns))
                    let rows = CGFloat(max(1, res.rows))
                    let segRect = NSRect(
                        x: inner.minX + (CGFloat(f.origin.x) / cols) * inner.width,
                        y: inner.minY + (CGFloat(f.origin.y) / rows) * inner.height,
                        width: max(2, (CGFloat(f.size.width) / cols) * inner.width),
                        height: max(2, (CGFloat(f.size.height) / rows) * inner.height)
                    )
                    segRect.fill()
                }
                return true
            }
            image.isTemplate = true
            return image
        }
        guard let base else { return nil }
        let suffix = command.axis == .horizontal ? "horizontal" : "vertical"
        let assetImage = NSImage(named: "\(base)-\(suffix)")
        assetImage?.isTemplate = true
        return assetImage
    }

    // MARK: Actions

    @objc private func runCommand(_ sender: NSMenuItem) {
        guard let command = sender.representedObject as? CommandSpec else { return }
        appDelegate.execute(command)
    }

    @objc private func toggleBlacklist(_ sender: NSMenuItem) {
        guard let app = sender.representedObject as? NSRunningApplication else { return }
        appDelegate.blacklist.toggle(app)
        rebuild()
    }

    @objc private func showAbout() { appDelegate.showAbout() }
    @objc private func showAuthorization() { appDelegate.showAuthorization() }
    @objc private func showSettings() { appDelegate.showSettings() }
    @objc private func openHelp() { appDelegate.openHelp() }
    @objc private func openDiagnosticLog() { appDelegate.openDiagnosticLog() }
    @objc private func toggleAutoCenterFocusedWindow() { appDelegate.toggleAutoCenterFocusedWindow() }
    @objc private func quit() { NSApp.terminate(nil) }
}

extension StatusMenu: NSMenuDelegate {
    func menuNeedsUpdate(_ menu: NSMenu) {
        rebuild()
    }
}
