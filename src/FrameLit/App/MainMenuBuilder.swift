// MainMenuBuilder.swift
// FrameLit

import AppKit
import Foundation

enum MainMenuBuilder {

    static func install(delegate: AppDelegate) {
        let mainMenu = NSMenu()

        // The shipping app owns one submenu class per menu
        // (AppSubmenu, FileSubmenu, EditSubmenu, ViewSubmenu, HelpSubmenu).
        mainMenu.addItem(submenuItem(Localization.string("menu:app.title"),
                                     menu: AppSubmenu(delegate: delegate)))
        mainMenu.addItem(submenuItem(Localization.string("menu:file.title"),
                                     menu: FileSubmenu(delegate: delegate)))
        mainMenu.addItem(submenuItem(Localization.string("menu:edit.title"), menu: EditSubmenu()))
        mainMenu.addItem(submenuItem(Localization.string("menu:view.title"), menu: ViewSubmenu()))
        mainMenu.addItem(windowMenuItem())
        mainMenu.addItem(submenuItem(Localization.string("menu:help.title"),
                                     menu: HelpSubmenu(delegate: delegate)))

        NSApp.mainMenu = mainMenu
    }

    private static func item(_ title: String,
                             action: Selector,
                             key: String = "",
                             modifiers: NSEvent.ModifierFlags = .command,
                             target: AnyObject? = nil) -> NSMenuItem {
        let menuItem = NSMenuItem(title: title, action: action, keyEquivalent: key)
        menuItem.keyEquivalentModifierMask = modifiers
        menuItem.target = target
        return menuItem
    }

    private static func submenuItem(_ title: String, menu: NSMenu) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
        item.submenu = menu
        return item
    }

    // MARK: Menus

    private static func appMenuItem() -> NSMenuItem {
        let menu = NSMenu(title: Localization.string("menu:app.title"))
        menu.addItem(item(Localization.string("menu:item.about.title"),
                          action: #selector(AppMenuActions.showAbout)))
        menu.addItem(.separator())
        menu.addItem(item(Localization.string("menu:item.settings.title"),
                          action: #selector(AppMenuActions.showSettings), key: ","))
        menu.addItem(.separator())
        menu.addItem(item(Localization.string("menu:item.hide.title"), action: #selector(NSApplication.hide(_:)), key: "h"))
        menu.addItem(item(Localization.string("menu:item.hideOthers.title"),
                          action: #selector(NSApplication.hideOtherApplications(_:)),
                          key: "h", modifiers: [.command, .option]))
        menu.addItem(item(Localization.string("menu:item.showAll.title"), action: #selector(NSApplication.unhideAllApplications(_:))))
        menu.addItem(.separator())
        menu.addItem(item(Localization.string("menu:item.quit.title"),
                          action: #selector(NSApplication.terminate(_:)), key: "q"))
        return submenuItem(Localization.string("menu:app.title"), menu: menu)
    }

    private static func fileMenuItem() -> NSMenuItem {
        let menu = NSMenu(title: Localization.string("menu:file.title"))
        menu.addItem(item(Localization.string("menu:item.newCommand.title"), action: #selector(FileMenuActions.newCommand), key: "n"))
        menu.addItem(.separator())
        menu.addItem(item(Localization.string("menu:item.close.title"), action: #selector(NSWindow.performClose(_:)), key: "w"))
        return submenuItem(Localization.string("menu:file.title"), menu: menu)
    }

    private static func editMenuItem() -> NSMenuItem {
        let menu = NSMenu(title: Localization.string("menu:edit.title"))
        menu.addItem(item(Localization.string("menu:item.undo.title"), action: Selector(("undo:")), key: "z"))
        menu.addItem(item(Localization.string("menu:item.redo.title"), action: Selector(("redo:")), key: "Z"))
        menu.addItem(.separator())
        menu.addItem(item(Localization.string("menu:item.cut.title"), action: #selector(NSText.cut(_:)), key: "x"))
        menu.addItem(item(Localization.string("menu:item.copy.title"), action: #selector(NSText.copy(_:)), key: "c"))
        menu.addItem(item(Localization.string("menu:item.paste.title"), action: #selector(NSText.paste(_:)), key: "v"))
        menu.addItem(item(Localization.string("menu:item.pasteAndMatchStyle.title"),
                          action: #selector(NSTextView.pasteAsPlainText(_:)),
                          key: "V", modifiers: [.command, .option, .shift]))
        menu.addItem(item(Localization.string("menu:item.delete.title"), action: #selector(NSText.delete(_:))))
        menu.addItem(.separator())
        menu.addItem(item(Localization.string("menu:item.selectAll.title"), action: #selector(NSText.selectAll(_:)), key: "a"))
        return submenuItem(Localization.string("menu:edit.title"), menu: menu)
    }

    private static func viewMenuItem() -> NSMenuItem {
        // Empty in the shipping build: the storyboard's ViewSubmenu has a title
        // and an NSMenuItems reference that resolves to no entries.
        let title = Localization.string("menu:view.title")
        return submenuItem(title, menu: NSMenu(title: title))
    }

    private static func windowMenuItem() -> NSMenuItem {
        let title = Localization.string("menu:window.title")
        let menu = NSMenu(title: title)
        menu.addItem(item(Localization.string("menu:item.minimize.title"), action: #selector(NSWindow.performMiniaturize(_:)), key: "m"))
        let item = submenuItem(title, menu: menu)
        NSApp.windowsMenu = menu
        return item
    }

    private static func helpMenuItem() -> NSMenuItem {
        let menu = NSMenu(title: Localization.string("menu:help.title"))
        menu.addItem(item(Localization.string("menu:item.frameLitHelp.title"), action: #selector(HelpMenuActions.openHelp)))
        menu.addItem(item(Localization.string("menu:item.contactSupport.title"), action: #selector(HelpMenuActions.openSupport)))
        let item = submenuItem(Localization.string("menu:help.title"), menu: menu)
        NSApp.helpMenu = menu
        return item
    }
}

// MARK: - Actions

/// Menu actions are dispatched to the app delegate through the responder chain.
@objc protocol AppMenuActions {
    func showAbout()
    func showSettings()
}

@objc protocol FileMenuActions {
    func newCommand()
}

@objc protocol HelpMenuActions {
    func openHelp()
    func openSupport()
}

extension AppDelegate: AppMenuActions, FileMenuActions, HelpMenuActions {
    func openSupport() {
        if let url = AppProperties.supportURL {
            NSWorkspace.shared.open(url)
        }
    }

    @objc func newCommand() {
        showSettings()
    }
}
