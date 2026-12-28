// ModalSheet.swift
// FrameLit

import AppKit
import Foundation

final class ModalSheet {

    struct Action {
        var title: String
        var isDefault: Bool = false
        var handler: () -> Void
    }

    var title: String
    var subtitle: String
    var primary: Action?
    var secondary: Action?
    var cancel: Action?
    /// Show a Cancel button even when no explicit cancel action was supplied.
    var displayCancel = false
    /// Show "Don't ask again", which the caller maps onto a preference.
    var displayDontAsk = false
    /// Close the sheet after a button press; off for sheets that stay open.
    var autoDismiss = true

    /// Called with the "Don't ask again" choice, if it was shown.
    var onDontAsk: (() -> Void)?

    init(title: String, subtitle: String) {
        self.title = title
        self.subtitle = subtitle
    }

    /// Present the sheet over a window and run the chosen action.
    func present(in window: NSWindow?) {
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = subtitle
        alert.alertStyle = .warning

        // Button order follows AppKit convention: the default action first.
        if let primary { alert.addButton(withTitle: primary.title) }
        if let secondary { alert.addButton(withTitle: secondary.title) }
        if let cancel { alert.addButton(withTitle: cancel.title) }
        else if displayCancel { alert.addButton(withTitle: Localization.string("core:sheet:button.cancel")) }
        if displayDontAsk {
            alert.addButton(withTitle: Localization.string("core:sheet:button.dontAsk"))
        }

        // A pending NSAlert retains its completion until the user responds.
        // Keep the locally-created sheet alive for that interval, otherwise
        // its action closures disappear before the confirmation is clicked.
        let handler: (NSApplication.ModalResponse) -> Void = { [self] response in
            let index = response.rawValue - NSApplication.ModalResponse.alertFirstButtonReturn.rawValue
            var slot = 0

            if index == slot, let action = self.primary {
                self.run(action); return
            }
            if self.primary != nil { slot += 1 }
            if index == slot, let action = self.secondary {
                self.run(action); return
            }
            if self.secondary != nil { slot += 1 }
            if index == slot, let action = self.cancel {
                self.run(action); return
            }
            if self.cancel != nil || self.displayCancel { slot += 1 }
            if index == slot, self.displayDontAsk {
                self.onDontAsk?()
            }
        }

        if let window {
            alert.beginSheetModal(for: window, completionHandler: handler)
        } else {
            handler(alert.runModal())
        }
    }

    private func run(_ action: Action) {
        if autoDismiss { /* the sheet closes itself */ }
        action.handler()
    }

    // MARK: Ready-made sheets

    /// "Remove Command" / "Divider" — `command:list:section.delete.sheet.*`.
    static func removeCommand(isDivider: Bool,
                              onRemove: @escaping () -> Void,
                              onDontAsk: @escaping () -> Void) -> ModalSheet {
        let titleKey = isDivider
            ? "command:list:section.delete.sheet.title.divider"
            : "command:list:section.delete.sheet.title.command"
        let subtitleKey = isDivider
            ? "command:list:section.delete.sheet.subtitle.divider"
            : "command:list:section.delete.sheet.subtitle.command"
        let sheet = ModalSheet(title: Localization.string(titleKey),
                               subtitle: Localization.string(subtitleKey))
        sheet.primary = Action(title: Localization.string("command:list:section.delete.sheet.primary.title"),
                               isDefault: true, handler: onRemove)
        sheet.cancel = Action(title: Localization.string("core:sheet:button.cancel")) {}
        sheet.displayDontAsk = true
        sheet.onDontAsk = onDontAsk
        return sheet
    }

    /// Remove one target-area segment from the command editor.
    static func removeSegment(onRemove: @escaping () -> Void,
                              onDontAsk: @escaping () -> Void) -> ModalSheet {
        let sheet = ModalSheet(
            title: Localization.string("area:grid:segment.remove.targetSheet.title"),
            subtitle: Localization.string("area:grid:segment.remove.targetSheet.subtitle"))
        sheet.primary = Action(title: Localization.string("area:grid:segment.remove.sheet.primary.title"),
                               isDefault: true, handler: onRemove)
        sheet.cancel = Action(title: Localization.string("core:sheet:button.cancel")) {}
        sheet.displayDontAsk = true
        sheet.onDontAsk = onDontAsk
        return sheet
    }

    /// "Incomplete Command" — `command:content.sheet.leave.*`.
    ///
    /// Shown when the user leaves a command that has no size or position yet.
    /// "Edit" goes back, "Discard" drops the command.
    static func incompleteCommand(onEdit: @escaping () -> Void,
                                  onDiscard: @escaping () -> Void) -> ModalSheet {
        let sheet = ModalSheet(
            title: Localization.string("command:content.sheet.leave.title"),
            subtitle: Localization.string("command:content.sheet.leave.subtitle"))
        sheet.primary = Action(title: Localization.string("command:content.sheet.leave.primary.title"),
                               isDefault: true, handler: onDiscard)
        sheet.cancel = Action(title: Localization.string("command:content.sheet.leave.cancel.title"),
                              handler: onEdit)
        return sheet
    }
}
