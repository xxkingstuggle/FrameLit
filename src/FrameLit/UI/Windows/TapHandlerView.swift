// TapHandlerView.swift
// FrameLit

import AppKit
import Foundation

final class TapHandlerView: NSView {

    /// Called on press.
    var onMouseDown: (() -> Void)?
    /// Called on release.
    var onMouseUp: (() -> Void)?
    /// Called when the pointer enters or leaves, for the row highlight.
    var onHoverChange: ((Bool) -> Void)?

    private var isHovered = false {
        didSet { onHoverChange?(isHovered) }
    }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        addTrackingArea(NSTrackingArea(rect: .zero,
                                       options: [.mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect],
                                       owner: self))
    }

    required init?(coder: NSCoder) {
        super.init(coder: coder)
        wantsLayer = true
    }

    override func mouseDown(with event: NSEvent) {
        onMouseDown?()
    }

    override func mouseUp(with event: NSEvent) {
        onMouseUp?()
    }

    override func mouseEntered(with event: NSEvent) {
        isHovered = true
    }

    override func mouseExited(with event: NSEvent) {
        isHovered = false
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        // Only intercept clicks inside the bounds.
        bounds.contains(convert(point, from: superview)) ? self : nil
    }
}
