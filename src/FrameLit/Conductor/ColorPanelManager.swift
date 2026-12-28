// ColorPanelManager.swift
// FrameLit

import AppKit
import Foundation

final class ColorPanelManager: NSObject {

    /// Which preference the colour panel is currently editing.
    enum Picker: Equatable {
        case targetBackground
        case targetOutline

        var preferenceKey: PreferenceKey {
            switch self {
            case .targetBackground:     return .targetAreaBackgroundColor
            case .targetOutline:        return .targetAreaOutlineColor
            }
        }

        var title: String {
            switch self {
            case .targetBackground:
                return Localization.string("preferences:content.section.targetAreas.item.targetAreaAppearance.title")
            case .targetOutline:
                return Localization.string("preferences:content.section.targetAreas.item.targetAreaOutline.title")
            }
        }
    }

    private let preferences: Preferences
    private let panel: NSColorPanel
    private let presentPanel: (NSColorPanel) -> Void
    private(set) var currentPicker: Picker?
    private var onColorChange: ((Picker, NSColor) -> Void)?

    init(preferences: Preferences,
         panel: NSColorPanel = .shared,
         presentPanel: ((NSColorPanel) -> Void)? = nil) {
        self.preferences = preferences
        self.panel = panel
        self.presentPanel = presentPanel ?? { $0.orderFront(nil) }
        super.init()

        panel.delegate = self
        panel.setTarget(self)
        panel.setAction(#selector(colorChanged(_:)))
        panel.isContinuous = true
    }

    deinit {
        if panel.delegate === self {
            panel.delegate = nil
            panel.setTarget(nil)
            panel.setAction(nil)
        }
    }

    // MARK: Presenting

    /// Show the panel for one colour slot. Mirrors the shipping app, which points
    /// `currentPicker` at the slot and then orders the shared panel front.
    func show(_ picker: Picker,
              current: NSColor,
              onChange: @escaping (Picker, NSColor) -> Void) {
        currentPicker = picker
        onColorChange = onChange

        panel.color = current
        panel.title = picker.title
        presentPanel(panel)
    }

    func dismiss() {
        currentPicker = nil
        onColorChange = nil
        panel.close()
    }

    // MARK: Actions

    @objc func colorChanged(_ sender: NSColorPanel) {
        guard let picker = currentPicker else { return }
        let color = sender.color
        preferences.setColorHex(color.hexRGBA, for: picker.preferenceKey)
        onColorChange?(picker, color)
    }
}

extension ColorPanelManager: NSWindowDelegate {
    func windowWillClose(_ notification: Notification) {
        // The shipping app clears the picker here so a closed settings window
        // stops receiving colours.
        currentPicker = nil
        onColorChange = nil
    }
}

extension Preferences {
    /// Generic write used by the colour panel; the typed setters cover the same
    /// keys but the picker addresses them dynamically.
    func setColorHex(_ hex: String, for key: PreferenceKey) {
        switch key {
        case .targetAreaBackgroundColor:     targetAreaBackgroundColor = NSColor(hex: hex) ?? .clear
        case .targetAreaOutlineColor:        targetAreaOutlineColor = NSColor(hex: hex) ?? .clear
        default: break
        }
    }
}
