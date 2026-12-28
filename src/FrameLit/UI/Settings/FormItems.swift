// FormItems.swift
// FrameLit

import AppKit
import Foundation

// MARK: - Base

class FormItem {
    var id = UUID()
    var title: String
    var subtitle: String?
    var help: String?
    /// Leading indentation, in points.
    var gutter: CGFloat = 0

    init(title: String, subtitle: String? = nil, help: String? = nil, gutter: CGFloat = 0) {
        self.title = title
        self.subtitle = subtitle
        self.help = help
        self.gutter = gutter
    }
}

struct StepperConfiguration {
    var unit: String = ""
    var min: Double
    var max: Double
    var step: Double
    /// Text shown at the extremes; the shipping app uses "min"/"max" captions.
    var displayMin: String = Localization.string("form:item.stepper.min.title")
    var displayMax: String = Localization.string("form:item.stepper.max.title")
}

// MARK: - Concrete rows

final class FormItemToggle: FormItem {
    var preferenceKey: PreferenceKey?
    var value: Bool

    init(title: String, subtitle: String? = nil, key: PreferenceKey?, value: Bool) {
        self.preferenceKey = key
        self.value = value
        super.init(title: title, subtitle: subtitle)
    }
}

final class FormItemStepper: FormItem {
    var preferenceKey: PreferenceKey?
    var value: Double
    var configuration: StepperConfiguration

    init(title: String, key: PreferenceKey?, value: Double, configuration: StepperConfiguration) {
        self.preferenceKey = key
        self.value = value
        self.configuration = configuration
        super.init(title: title)
    }
}

final class FormItemPicker: FormItem {
    var preferenceKey: PreferenceKey?
    var options: [(title: String, value: String)]
    var selection: String

    init(title: String, subtitle: String? = nil, key: PreferenceKey?,
         options: [(title: String, value: String)], selection: String) {
        self.preferenceKey = key
        self.options = options
        self.selection = selection
        super.init(title: title, subtitle: subtitle)
    }
}

/// Leading colour swatch that opens the shared colour panel (`ColorPanelManager`).
final class FormItemColorPicker: FormItem {
    var preferenceKey: PreferenceKey?
    var color: NSColor
    var colorEnabled: Bool

    init(title: String, key: PreferenceKey?, color: NSColor, colorEnabled: Bool = true) {
        self.preferenceKey = key
        self.color = color
        self.colorEnabled = colorEnabled
        super.init(title: title)
    }
}

/// Colour plus numeric width row (used for outline controls).
final class FormItemColorStepper: FormItem {
    var colorKey: PreferenceKey?
    var widthKey: PreferenceKey?
    var color: NSColor
    var width: Double
    var colorEnabled: Bool
    var configuration: StepperConfiguration

    init(title: String,
         colorKey: PreferenceKey?, widthKey: PreferenceKey?,
         color: NSColor, width: Double,
         colorEnabled: Bool = true,
         configuration: StepperConfiguration) {
        self.colorKey = colorKey
        self.widthKey = widthKey
        self.color = color
        self.width = width
        self.colorEnabled = colorEnabled
        self.configuration = configuration
        super.init(title: title)
    }
}

/// Collapsible group of form rows.
final class FormItemDisclosure: FormItem {
    var items: [FormItem]
    var isExpanded: Bool

    init(title: String, items: [FormItem], isExpanded: Bool = true) {
        self.items = items
        self.isExpanded = isExpanded
        super.init(title: title)
    }
}

/// One application row in the ignore list.
struct BlacklistItem {
    var bundleIdentifier: String
    var displayName: String
    var icon: NSImage?
    var included: Bool
}
