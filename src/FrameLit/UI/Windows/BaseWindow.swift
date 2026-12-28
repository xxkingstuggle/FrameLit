// BaseWindow.swift
// FrameLit

import AppKit
import Foundation

class BaseWindow: NSWindow {

    /// Called when the window closes so the owner can drop its reference and
    /// let the app fall back to `.accessory`.
    var onClose: (() -> Void)?

    /// Called when the window lands on a different display.
    var onScreenChange: (() -> Void)?

    /// Tracks how many times `windowDidResignMain` fired without stealing focus.
    private(set) var resignMainCount = 0

    override var level: NSWindow.Level {
        get { super.level }
        set {
            // Auxiliary app windows (Authorization, Onboarding, About, etc.) must
            // behave like standard macOS windows so they never float above System
            // Settings or other apps when the user switches away.
            super.level = (newValue == .floating) ? .normal : newValue
        }
    }

    override init(contentRect: NSRect,
                  styleMask style: NSWindow.StyleMask,
                  backing backingStoreType: NSWindow.BackingStoreType,
                  defer flag: Bool) {
        super.init(contentRect: contentRect,
                   styleMask: style,
                   backing: backingStoreType,
                   defer: flag)
        super.level = .normal
        delegate = self
        isReleasedWhenClosed = false
    }

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }

    /// Escape closes the panel, matching the shipping `keyDown:` handler.
    override func keyDown(with event: NSEvent) {
        if event.keyCode == 53 { // Escape
            performClose(nil)
            return
        }
        super.keyDown(with: event)
    }

    override func cancelOperation(_ sender: Any?) {
        performClose(nil)
    }
}

extension BaseWindow: NSWindowDelegate {

    func windowDidResignMain(_ notification: Notification) {
        // Do not call NSApp.activate or orderFrontRegardless here: forcing
        // activation when resigning main steals focus back from System Settings
        // and any other window or application the user switches to.
        resignMainCount += 1
    }

    func windowWillClose(_ notification: Notification) {
        onClose?()
    }

    func windowDidChangeScreen(_ notification: Notification) {
        onScreenChange?()
    }

    func windowShouldClose(_ sender: NSWindow) -> Bool {
        true
    }
}

extension NSTextField {
    /// Multi-line wrapped label for localized Markdown copy inside fixed-width
    /// auxiliary windows so centered text never clips horizontally or vertically.
    static func wrappedMarkdownLabel(_ text: String,
                                     font: NSFont = .systemFont(ofSize: 13),
                                     maxWidth: CGFloat) -> NSTextField {
        let field = NSTextField(labelWithAttributedString: Markdown.attributed(text, font: font))
        field.alignment = .center
        field.usesSingleLineMode = false
        field.cell?.wraps = true
        field.cell?.isScrollable = false
        field.lineBreakMode = .byWordWrapping
        field.maximumNumberOfLines = 0
        field.preferredMaxLayoutWidth = maxWidth
        field.setContentCompressionResistancePriority(.required, for: .vertical)
        field.translatesAutoresizingMaskIntoConstraints = false
        return field
    }
}
