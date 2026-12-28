// Submenus.swift
// FrameLit

import AppKit
import Foundation

/// Application menu.
final class AppSubmenu: NSMenu {

    init(delegate: AppDelegate) {
        super.init(title: Localization.string("menu:app.title"))
        autoenablesItems = false

        addItem(make(Localization.string("menu:item.about.title"),
                     #selector(AppDelegate.showAbout), delegate))
        addItem(.separator())
        addItem(make(Localization.string("menu:item.settings.title"),
                     #selector(AppDelegate.showSettings), delegate, key: ","))
        addItem(.separator())
        addItem(NSMenuItem(title: Localization.string("menu:item.hide.title"),
                           action: #selector(NSApplication.hide(_:)),
                           keyEquivalent: "h"))
        let hideOthers = NSMenuItem(title: Localization.string("menu:item.hideOthers.title"),
                                    action: #selector(NSApplication.hideOtherApplications(_:)),
                                    keyEquivalent: "h")
        hideOthers.keyEquivalentModifierMask = [.command, .option]
        addItem(hideOthers)
        addItem(NSMenuItem(title: Localization.string("menu:item.showAll.title"),
                           action: #selector(NSApplication.unhideAllApplications(_:)),
                           keyEquivalent: ""))
        addItem(.separator())
        addItem(NSMenuItem(title: Localization.string("menu:item.quit.title"),
                           action: #selector(NSApplication.terminate(_:)),
                           keyEquivalent: "q"))
    }

    required init(coder: NSCoder) { fatalError("init(coder:) is not used") }

    /// Mirrors `AppSubmenu.showAbout`.
    @objc func showAbout(_ sender: Any?) {
        NSApp.sendAction(#selector(AppDelegate.showAbout), to: nil, from: sender)
    }

    /// Mirrors `AppSubmenu.showSettings`.
    @objc func showSettings(_ sender: Any?) {
        NSApp.sendAction(#selector(AppDelegate.showSettings), to: nil, from: sender)
    }

    private func make(_ title: String, _ action: Selector,
                      _ target: AnyObject, key: String = "") -> NSMenuItem {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: key)
        item.target = target
        return item
    }
}

/// File menu.
final class FileSubmenu: NSMenu {

    private weak var appDelegate: AppDelegate?

    init(delegate: AppDelegate) {
        self.appDelegate = delegate
        super.init(title: Localization.string("menu:file.title"))
        autoenablesItems = false

        let newCommand = NSMenuItem(title: Localization.string("menu:item.newCommand.title"),
                                    action: #selector(FileSubmenu.newCommand(_:)),
                                    keyEquivalent: "n")
        newCommand.target = self
        addItem(newCommand)
        addItem(.separator())
        addItem(NSMenuItem(title: Localization.string("menu:item.close.title"),
                           action: #selector(NSWindow.performClose(_:)),
                           keyEquivalent: "w"))
    }

    required init(coder: NSCoder) { fatalError("init(coder:) is not used") }

    /// Mirrors `FileSubmenu.newCommand`.
    @objc func newCommand(_ sender: Any?) {
        appDelegate?.showSettings()
    }
}

/// Edit menu using stock responder-chain actions.
final class EditSubmenu: NSMenu {
    init() {
        super.init(title: Localization.string("menu:edit.title"))
        addItem(NSMenuItem(title: Localization.string("menu:item.undo.title"), action: Selector(("undo:")), keyEquivalent: "z"))
        addItem(NSMenuItem(title: Localization.string("menu:item.redo.title"), action: Selector(("redo:")), keyEquivalent: "Z"))
        addItem(.separator())
        addItem(NSMenuItem(title: Localization.string("menu:item.cut.title"), action: #selector(NSText.cut(_:)), keyEquivalent: "x"))
        addItem(NSMenuItem(title: Localization.string("menu:item.copy.title"), action: #selector(NSText.copy(_:)), keyEquivalent: "c"))
        addItem(NSMenuItem(title: Localization.string("menu:item.paste.title"), action: #selector(NSText.paste(_:)), keyEquivalent: "v"))
        let pasted = NSMenuItem(title: Localization.string("menu:item.pasteAndMatchStyle.title"),
                                action: #selector(NSTextView.pasteAsPlainText(_:)),
                                keyEquivalent: "V")
        pasted.keyEquivalentModifierMask = [.command, .option, .shift]
        addItem(pasted)
        addItem(NSMenuItem(title: Localization.string("menu:item.delete.title"), action: #selector(NSText.delete(_:)), keyEquivalent: ""))
        addItem(.separator())
        addItem(NSMenuItem(title: Localization.string("menu:item.selectAll.title"),
                           action: #selector(NSText.selectAll(_:)),
                           keyEquivalent: "a"))
    }

    required init(coder: NSCoder) { fatalError("init(coder:) is not used") }
}

/// View menu placeholder hook.
final class ViewSubmenu: NSMenu {

    init() {
        super.init(title: Localization.string("menu:view.title"))
        autoenablesItems = false
    }

    required init(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override func update() {
        super.update()
    }

    /// Mirrors `ViewSubmenu.menuWillOpen:`. The shipping body rebuilds the menu
    /// from live state; with no items defined there is nothing to rebuild, so
    /// the hook stays for parity.
    func refresh() {}
}

/// Help menu.
final class HelpSubmenu: NSMenu {

    init(delegate: AppDelegate) {
        super.init(title: Localization.string("menu:help.title"))
        autoenablesItems = false

        let help = NSMenuItem(title: Localization.string("menu:item.frameLitHelp.title"),
                              action: #selector(HelpSubmenu.openHelp(_:)),
                              keyEquivalent: "")
        help.target = self
        addItem(help)

        let support = NSMenuItem(title: Localization.string("menu:item.contactSupport.title"),
                                 action: #selector(HelpSubmenu.openSupport(_:)),
                                 keyEquivalent: "")
        support.target = self
        addItem(support)
    }

    required init(coder: NSCoder) { fatalError("init(coder:) is not used") }

    /// Mirrors `HelpSubmenu.openHelp`.
    @objc func openHelp(_ sender: Any?) {
        if let url = AppProperties.helpURL { NSWorkspace.shared.open(url) }
    }

    /// Mirrors `HelpSubmenu.openSupport`.
    @objc func openSupport(_ sender: Any?) {
        if let url = AppProperties.supportURL { NSWorkspace.shared.open(url) }
    }
}
