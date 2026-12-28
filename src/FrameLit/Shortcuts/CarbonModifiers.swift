// CarbonModifiers.swift
// FrameLit

import AppKit
import Foundation

enum CarbonModifiers {

    static let control: Int = 0x1000
    static let option: Int = 0x0800
    static let shift: Int = 0x0200
    static let command: Int = 0x0100

    /// AppKit flags → Carbon modifier mask.
    static func from(flags: NSEvent.ModifierFlags) -> Int {
        var carbon = 0
        let raw = flags.rawValue

        if raw & 0x040000 != 0 { carbon |= control }
        if raw & 0x080000 != 0 { carbon |= option }
        if raw & 0x020000 != 0 { carbon |= shift }
        if raw & 0x100000 != 0 { carbon |= command }
        return carbon
    }

    /// Carbon mask → AppKit flags, for menu key equivalents.
    static func toFlags(_ carbon: Int) -> NSEvent.ModifierFlags {
        var flags: NSEvent.ModifierFlags = []
        if carbon & control != 0 { flags.insert(.control) }
        if carbon & option != 0 { flags.insert(.option) }
        if carbon & shift != 0 { flags.insert(.shift) }
        if carbon & command != 0 { flags.insert(.command) }
        return flags
    }

    /// Modifier glyphs in the system's order.
    static func glyphs(_ carbon: Int) -> String {
        var text = ""
        if carbon & control != 0 { text += "⌃" }
        if carbon & option != 0 { text += "⌥" }
        if carbon & shift != 0 { text += "⇧" }
        if carbon & command != 0 { text += "⌘" }
        return text
    }
}
