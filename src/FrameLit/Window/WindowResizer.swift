// WindowResizer.swift
// FrameLit

import AppKit
import CoreGraphics
import Foundation
import os

private let log = Logger(subsystem: "com.xxkingstuggle.FrameLit", category: "resizer")

/// Applies command geometry to foreign windows.
final class WindowResizer {

    private let preferences: Preferences
    private let windowConductor: WindowConductor
    private let readFrame: (AXWindow) -> CGRect
    private let writeFrame: (AXWindow, CGRect) -> Bool
    private let writeOrigin: (AXWindow, CGPoint) -> Bool

    /// Set while a resize or move write is in flight so re-entrant callbacks
    /// cannot interleave with the size -> origin -> size write sequence.
    private(set) var isCrawling = false

    /// Duration of one step. The shipping code's `1.0` constant
    /// (`0x3ff0000000000000`) is the upper bound it passes to the animation.
    private static let crawlStepDuration: TimeInterval = 1.0

    init(preferences: Preferences,
         windowConductor: WindowConductor,
         readFrame: ((AXWindow) -> CGRect)? = nil,
         writeFrame: ((AXWindow, CGRect) -> Bool)? = nil,
         writeOrigin: ((AXWindow, CGPoint) -> Bool)? = nil) {
        self.preferences = preferences
        self.windowConductor = windowConductor
        self.readFrame = readFrame ?? { $0.frame }
        self.writeFrame = writeFrame ?? { $0.setFrame($1) }
        self.writeOrigin = writeOrigin ?? { $0.setPosition($1) }
    }

    // MARK: Screen selection

    /// The screen a window belongs to, falling back to the main screen.
    static func screen(for window: AXWindow) -> NSScreen? {
        screen(forFrame: window.frame)
    }

    static func screen(forFrame frame: CGRect) -> NSScreen? {
        guard frame != .zero else { return NSScreen.main }
        // Accessibility rects are top-left origin; NSScreen rects are
        // bottom-left origin. Convert before comparing.
        let screens = NSScreen.screens
        let primaryHeight = screens.first?.frame.height ?? 0
        let flipped = CGRect(x: frame.minX,
                             y: primaryHeight - frame.maxY,
                             width: frame.width,
                             height: frame.height)
        if let index = selectScreenIndex(for: flipped, screenFrames: screens.map(\.frame)) {
            return screens[index]
        }
        return NSScreen.main
    }

    /// Pure display selection: prefers the display containing the window center,
    /// otherwise chooses the display with the largest intersection area.
    static func selectScreenIndex(for flippedWindowFrame: CGRect,
                                  screenFrames: [CGRect]) -> Int? {
        guard flippedWindowFrame != .zero, !screenFrames.isEmpty else { return nil }
        let centre = CGPoint(x: flippedWindowFrame.midX, y: flippedWindowFrame.midY)
        if let containingIndex = screenFrames.firstIndex(where: { NSMouseInRect(centre, $0, false) }) {
            return containingIndex
        }
        var bestIndex: Int?
        var bestArea: CGFloat = 0
        for (index, candidate) in screenFrames.enumerated() {
            let overlap = candidate.intersection(flippedWindowFrame)
            guard !overlap.isNull, !overlap.isEmpty else { continue }
            let area = overlap.width * overlap.height
            if area > bestArea {
                bestArea = area
                bestIndex = index
            }
        }
        return bestIndex
    }

    /// Keep a restore frame intact when it remains visible on any connected
    /// display; clamp it into `fallbackLayout` if its original display was
    /// disconnected so the window is never stranded off-screen.
    static func clampedRestoreFrame(_ original: CGRect,
                                    connectedLayouts: [CGRect],
                                    fallbackLayout: CGRect) -> CGRect {
        let originalArea = max(1, original.width * original.height)
        let center = CGPoint(x: original.midX, y: original.midY)
        let visibleOnConnectedScreen = connectedLayouts.contains { layout in
            if layout.contains(center) { return true }
            let overlap = layout.intersection(original)
            guard !overlap.isNull, !overlap.isEmpty else { return false }
            return (overlap.width * overlap.height) / originalArea >= 0.25
        }
        if visibleOnConnectedScreen {
            return original
        }
        let clampedWidth = min(max(1, original.width), fallbackLayout.width)
        let clampedHeight = min(max(1, original.height), fallbackLayout.height)
        let maxX = max(fallbackLayout.minX, fallbackLayout.maxX - clampedWidth)
        let maxY = max(fallbackLayout.minY, fallbackLayout.maxY - clampedHeight)
        let clampedX = min(max(original.minX, fallbackLayout.minX), maxX)
        let clampedY = min(max(original.minY, fallbackLayout.minY), maxY)
        return CGRect(x: clampedX, y: clampedY, width: clampedWidth, height: clampedHeight)
    }

    /// The display's unreserved full frame in accessibility coordinates.
    static func fullScreenLayout(for screen: NSScreen) -> CGRect {
        let primaryHeight = NSScreen.screens.first?.frame.height ?? 0
        return layoutRect(screenFrame: screen.frame,
                          visibleFrame: screen.frame,
                          primaryScreenHeight: primaryHeight,
                          avoidingSystemAreas: false)
    }

    /// Select the actual adjustment rectangle for a screen. Both AX and
    /// in-process NSWindow commands use this same preference-aware path.
    static func layoutRect(for screen: NSScreen,
                           avoidingSystemAreas: Bool) -> CGRect {
        let primaryHeight = NSScreen.screens.first?.frame.height ?? screen.frame.height
        return layoutRect(screenFrame: screen.frame,
                          visibleFrame: screen.visibleFrame,
                          primaryScreenHeight: primaryHeight,
                          avoidingSystemAreas: avoidingSystemAreas)
    }

    /// Converts one display's chosen AppKit frame to accessibility's
    /// top-left coordinate system. Keeping selection and conversion together
    /// makes Dock positions and vertically offset displays use the same math.
    static func layoutRect(screenFrame: CGRect,
                           visibleFrame: CGRect,
                           primaryScreenHeight: CGFloat,
                           avoidingSystemAreas: Bool) -> CGRect {
        let selected = avoidingSystemAreas ? visibleFrame : screenFrame
        return CGRect(x: selected.minX,
                      y: primaryScreenHeight - selected.maxY,
                      width: selected.width,
                      height: selected.height)
    }

    /// The unreserved display frame, retained for callers that explicitly need
    /// the full screen extent. User-facing window commands use `commandLayout`.
    static func targetLayout(for screen: NSScreen) -> CGRect {
        fullScreenLayout(for: screen)
    }

    /// Visible screen rectangle used as the baseline for available-area layout.
    static func baseRect(for screen: NSScreen) -> CGRect {
        layoutRect(for: screen, avoidingSystemAreas: true)
    }

    private func commandLayout(for screen: NSScreen) -> CGRect {
        Self.layoutRect(for: screen,
                        avoidingSystemAreas: preferences.avoidDockAndMenuBar)
    }

    /// Shared ordinary-command path for both AppKit and Accessibility window
    /// adapters. Tests can capture the requested rect here without needing
    /// Accessibility permission from the test runner.
    @discardableResult
    func executeOrdinary(_ command: CommandSpec, on screen: NSScreen,
                         applyingFrame: (CGRect) -> Bool) -> Bool {
        guard let target = targetRect(for: command, in: commandLayout(for: screen)) else {
            return false
        }
        return applyingFrame(target)
    }

    // MARK: Command execution

    /// Compute the target screen rectangle for a command inside `base`.
    func targetRect(for command: CommandSpec, in base: CGRect) -> CGRect? {
        guard command.isSpecial == false,
              let area = command.targetArea?.area,
              let raw = GridGeometry.rect(for: area, axis: command.axis, in: base) else {
            return nil
        }
        return GridGeometry.applyingWindowPadding(
            raw,
            padding: CGFloat(preferences.paddingAroundWindows),
            fitTightly: preferences.fitTightlyToScreenEdges,
            screen: base)
    }

    /// Execute a command against an in-process resizable `NSWindow`.
    @discardableResult
    func execute(_ command: CommandSpec, on window: NSWindow, on screen: NSScreen? = nil) -> Bool {
        guard let targetScreen = screen ?? window.screen ?? NSScreen.main else { return false }
        return executeOrdinary(command, on: targetScreen) { target in
            let primaryHeight = NSScreen.screens.first?.frame.height ?? targetScreen.frame.height
            let appKitRect = NSRect(x: target.minX.rounded(),
                                    y: (primaryHeight - target.maxY).rounded(),
                                    width: target.width.rounded(),
                                    height: target.height.rounded())
            window.setFrame(appKitRect, display: true)
            return true
        }
    }

    /// Execute a command against a window.
    @discardableResult
    func execute(_ command: CommandSpec, on window: AXWindow, on screen: NSScreen? = nil) -> Bool {
        guard command.isSpecial == false else {
            return executeSpecial(command, on: window, screen: screen)
        }
        guard let screen = screen ?? Self.screen(forFrame: readFrame(window)) else { return false }
        return executeOrdinary(command, on: screen) { [self] target in
            apply(target, to: window)
        }
    }

    /// Apply a rectangle, maintaining the original/expanded caches.
    @discardableResult
    func apply(_ target: CGRect, to window: AXWindow) -> Bool {
        // Drop commands arriving while a resize write is already in flight.
        guard !isCrawling else { return false }

        let previousFrame = readFrame(window)

        // Bracket the AX write sequence so re-entrant callbacks are ignored.
        isCrawling = true
        defer { isCrawling = false }
        guard writeFrame(window, target) else { return false }

        // Only re-baseline Restore once the AX write is accepted so a rejected
        // move cannot discard the previous valid Restore frame.
        if previousFrame != .zero {
            windowConductor.rememberOriginalFrame(for: window, current: previousFrame)
        }

        // The AX calls accepted the requested writes. This is not a read-back
        // assertion that the window manager ultimately displayed this frame.
        windowConductor.recordExpandedFrame(target, for: window)
        return true
    }



    // MARK: Special commands

    private func executeSpecial(_ command: CommandSpec, on window: AXWindow,
                                screen: NSScreen? = nil) -> Bool {
        guard let type = command.specialType else { return false }
        switch type {
        case .nextDisplay, .previousDisplay:
            return false
        case .center:
            guard let screen = screen ?? Self.screen(forFrame: readFrame(window)) else { return false }
            return center(window, on: screen)
        case .restore:
            return restore(window, on: screen)
        case .stayOnTop:
            return toggleStayOnTop(window)
        case .settings:
            return false
        }
    }

    /// Restore the window to the frame it had before it was first expanded.
    ///
    /// Mirrors the shipping log lines: if the remembered frame fits the current
    /// screen it is applied in one step, otherwise the window is first shrunk to
    /// the remembered *size* at the origin, then moved.
    @discardableResult
    func restore(_ window: AXWindow, on screen: NSScreen? = nil) -> Bool {
        // Read `originalFrames` without removing the entry so repeated Restore
        // calls return to the same frame.
        guard let original = windowConductor.originalFrame(for: window) else {
            return false
        }
        guard let screen = screen ?? Self.screen(forFrame: readFrame(window)) else { return false }
        let fallbackLayout = commandLayout(for: screen)
        let connectedLayouts = NSScreen.screens.map { commandLayout(for: $0) }
        let destination = Self.clampedRestoreFrame(original,
                                                   connectedLayouts: connectedLayouts,
                                                   fallbackLayout: fallbackLayout)

        let fitsScreen = fallbackLayout.contains(destination)
        // `setFrame` writes size, origin, then size. That ordering also handles
        // an off-screen restore without claiming success if any AX write fails.
        guard writeFrame(window, destination) else { return false }
        if fitsScreen {
            NSLog("Restored window fits screen, resizing in place.")
        } else {
            NSLog("Restored window would not fit screen, doing two-step resize.")
        }
        return true
    }

    /// Centre the window while keeping its current size:
    ///
    ///     x = layout.minX + floor((layout.width  - frame.width)  * 0.5)
    ///     y = layout.minY + floor((layout.height - frame.height) * 0.5)
    ///
    /// `layout` follows the Dock/menu-bar preference.
    @discardableResult
    func center(_ window: AXWindow, on screen: NSScreen) -> Bool {
        let current = readFrame(window)
        return centerFrame(current, on: screen) { [self] target in
            if apply(target, to: window) {
                return true
            }
            guard !isCrawling, current != .zero else { return false }
            isCrawling = true
            defer { isCrawling = false }
            guard writeOrigin(window, target.origin) else { return false }
            windowConductor.rememberOriginalFrame(for: window, current: current)
            windowConductor.recordExpandedFrame(target, for: window)
            return true
        }
    }

    /// Preference-aware centering shared with tests that capture the AX
    /// adapter's intended frame without invoking a real AX write.
    @discardableResult
    func centerFrame(_ frame: CGRect, on screen: NSScreen,
                     applyingFrame: (CGRect) -> Bool) -> Bool {
        let layout = commandLayout(for: screen)
        let target = CGRect(
            x: layout.minX + ((layout.width - frame.width) * 0.5).rounded(.towardZero),
            y: layout.minY + ((layout.height - frame.height) * 0.5).rounded(.towardZero),
            width: frame.width,
            height: frame.height)
        return applyingFrame(target)
    }

    static func autoCenteredOrigin(for frame: CGRect, in layout: CGRect) -> CGPoint {
        let x = layout.minX + ((layout.width - frame.width) * 0.5).rounded(.towardZero)
        let rawY = layout.minY + ((layout.height - frame.height) * 0.5).rounded(.towardZero)
        let y = max(layout.minY, rawY)
        return CGPoint(x: x, y: y)
    }

    static func isAlreadyCentered(_ frame: CGRect,
                                  targetOrigin: CGPoint,
                                  tolerance: CGFloat = 1.0) -> Bool {
        abs(frame.minX - targetOrigin.x) <= tolerance
            && abs(frame.minY - targetOrigin.y) <= tolerance
    }

    @discardableResult
    func autoCenter(_ window: AXWindow, on screen: NSScreen? = nil) -> Bool {
        guard !isCrawling else { return false }
        let currentFrame = readFrame(window)
        guard currentFrame.width > 0, currentFrame.height > 0 else { return false }
        guard let targetScreen = screen ?? Self.screen(forFrame: currentFrame) else { return false }
        let layout = commandLayout(for: targetScreen)
        let targetOrigin = Self.autoCenteredOrigin(for: currentFrame, in: layout)
        guard !Self.isAlreadyCentered(currentFrame, targetOrigin: targetOrigin) else { return false }

        isCrawling = true
        defer { isCrawling = false }
        guard writeOrigin(window, targetOrigin) else { return false }

        windowConductor.rememberOriginalFrame(for: window, current: currentFrame)
        windowConductor.recordExpandedFrame(CGRect(origin: targetOrigin, size: currentFrame.size),
                                            for: window)
        return true
    }

    // MARK: Stay on top

    /// Toggle whether a window floats above normal windows.
    ///
    /// The accessibility API has no window-level attribute, so this is done via
    /// `NSWindow`-level manipulation on the owning app is not possible either.
    /// The reconstruction therefore drives the window's `AXRaise` plus an
    /// `NSWindow.Level` style hint exposed through `AXSubrole`. This is the one
    /// place where the shipping app's mechanism could not be reproduced from
    /// static evidence; it is flagged as reconstructed.
    @discardableResult
    func toggleStayOnTop(_ window: AXWindow) -> Bool {
        windowConductor.toggleStayOnTop(for: window)
    }
}
