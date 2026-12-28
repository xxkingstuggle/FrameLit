// AXWindow.swift
// FrameLit

import AppKit
import ApplicationServices
import CoreGraphics
import Foundation
import os

private let log = Logger(subsystem: "com.xxkingstuggle.FrameLit", category: "window")

/// Error surfaced when an accessibility attribute write fails.
struct AccessibilityFailure: Error, CustomStringConvertible {
    let code: Int32
    let operation: String
    var description: String { "AX \(operation) failed with \(code)" }
}

// MARK: - Raw element

/// A retained accessibility element. Mirrors the shipping `AXElement` wrapper:
/// it keeps the `AXUIElementRef` and exposes typed attribute access.
class AXElement {
    /// Bounds each cross-process accessibility IPC call so a hung target app
    /// cannot freeze FrameLit's main thread for macOS's multi-second default.
    static let defaultMessagingTimeout: Float = 0.75

    let handle: AXUIElement
    let messagingTimeout: Float

    required init(handle: AXUIElement) {
        self.handle = handle
        self.messagingTimeout = Self.defaultMessagingTimeout
        AXUIElementSetMessagingTimeout(handle, Self.defaultMessagingTimeout)
    }

    func copyAttribute(_ key: String) -> CFTypeRef? {
        var value: CFTypeRef?
        let result = AXUIElementCopyAttributeValue(handle, key as CFString, &value)
        guard result == .success else { return nil }
        return value
    }

    @discardableResult
    func setAttribute(_ key: String, _ value: CFTypeRef) -> Bool {
        AXUIElementSetAttributeValue(handle, key as CFString, value) == .success
    }

    /// Perform a named accessibility action (`AXPress`, `AXRaise`, …).
    @discardableResult
    func performActionNamed(_ action: String) -> Bool {
        AXUIElementPerformAction(handle, action as CFString) == .success
    }

    func string(_ key: String) -> String? {
        copyAttribute(key) as? String
    }

    func bool(_ key: String) -> Bool? {
        (copyAttribute(key) as? NSNumber)?.boolValue
    }

    func isAttributeEnabled(_ key: String) -> Bool {
        bool(key) ?? false
    }

    func element(_ key: String) -> AXElement? {
        guard let raw = copyAttribute(key) else { return nil }
        // CFTypeRef bridging: only accept values that really are AXUIElement.
        guard CFGetTypeID(raw) == AXUIElementGetTypeID() else { return nil }
        return AXElement(handle: raw as! AXUIElement)
    }

    func elements(_ key: String) -> [AXElement] {
        guard let raw = copyAttribute(key) as? [AXUIElement] else { return [] }
        return raw.map(AXElement.init(handle:))
    }

    var role: String? { string(kAXRoleAttribute) }
    var subrole: String? { string(kAXSubroleAttribute) }
    var title: String? { string(kAXTitleAttribute) }
    var pid: pid_t? {
        var value: pid_t = 0
        return AXUIElementGetPid(handle, &value) == .success ? value : nil
    }

    var application: AXElement? {
        if let pid {
            return AXElement(handle: AXUIElementCreateApplication(pid))
        }
        return element(kAXParentAttribute) ?? element(kAXWindowAttribute)
    }
    var parent: AXElement? { element(kAXParentAttribute) }
    /// The element's window, as a resizable handle.
    var window: AXWindow? {
        guard let element = element(kAXWindowAttribute) else { return nil }
        return AXWindow(handle: element.handle)
    }

    /// Same as `window`, spelled for call sites that read better that way.
    var containingWindow: AXWindow? { window }

    /// Wraps this element as a positioned element so its frame can be read.
    var positioned: AXPositionedElement { AXPositionedElement(handle: handle) }

    /// Mirrors `AXElement.isEnhancedUserInterfaceEnabled`.
    var isEnhancedUserInterfaceEnabled: Bool {
        // The attribute lives on the application element, not the window.
        (application ?? self).isAttributeEnabled("AXEnhancedUserInterface")
    }

    @discardableResult
    func setEnhancedUserInterfaceEnabled(_ value: Bool) -> Bool {
        (application ?? self).setAttribute("AXEnhancedUserInterface", value as CFBoolean)
    }
}

// MARK: - Positioned element

/// A window-like element whose `frame` can be read and written.
///
/// Mirrors `AXPositionedElement`. Coordinates use the accessibility (top-left
/// origin, y increasing downwards) space, which is also what CGWindowBounds and
/// `NSScreen.frame` use once flipped.
class AXPositionedElement: AXElement {

    var origin: CGPoint {
        get {
            guard let raw = copyAttribute(kAXPositionAttribute),
                  CFGetTypeID(raw) == AXValueGetTypeID() else { return .zero }
            var point = CGPoint.zero
            AXValueGetValue(raw as! AXValue, .cgPoint, &point)
            return point
        }
        set { _ = writeOrigin(newValue) }
    }

    var size: CGSize {
        get {
            guard let raw = copyAttribute(kAXSizeAttribute),
                  CFGetTypeID(raw) == AXValueGetTypeID() else { return .zero }
            var size = CGSize.zero
            AXValueGetValue(raw as! AXValue, .cgSize, &size)
            return size
        }
        set { _ = writeSize(newValue) }
    }

    var frame: CGRect {
        get { CGRect(origin: origin, size: size) }
        set { setFrame(newValue) }
    }

    var center: CGPoint {
        CGPoint(x: frame.midX, y: frame.midY)
    }

    /// Write a frame with the shipping app's two-step ordering.
    ///
    /// Size is written first, then position, then size again so a window
    /// clamped during the first write settles on the requested dimensions
    /// once it has moved.
    @discardableResult
    func setFrame(_ rect: CGRect, animated: Bool = false) -> Bool {
        _ = animated
        let app = application
        let enhanced = app?.isEnhancedUserInterfaceEnabled ?? false
        var allWritesAccepted = true
        if enhanced {
            log.debug("AXEnhancedUserInterface was enabled, will disable before resizing.")
            allWritesAccepted = app?.setEnhancedUserInterfaceEnabled(false) ?? false
        }

        // AXUIElementSetAttributeValue reports whether the target accepted each
        // request. It does not verify the final frame, so preserve the write
        // ordering but attempt all three writes and aggregate their statuses.
        let firstSizeAccepted = writeSize(rect.size)
        let originAccepted = writeOrigin(rect.origin)
        let finalSizeAccepted = writeSize(rect.size)
        let frameWritesAccepted = firstSizeAccepted && originAccepted && finalSizeAccepted
        allWritesAccepted = allWritesAccepted && frameWritesAccepted

        if enhanced {
            log.debug("AXEnhancedUserInterface was enabled, restoring after resizing.")
            let restoreAccepted = app?.setEnhancedUserInterfaceEnabled(true) ?? false
            allWritesAccepted = allWritesAccepted && restoreAccepted
        }

        return allWritesAccepted
    }

    @discardableResult
    func setPosition(_ point: CGPoint) -> Bool {
        if writeOrigin(point) { return true }
        guard let app = application, app.isEnhancedUserInterfaceEnabled else {
            return false
        }
        log.debug("AXEnhancedUserInterface was enabled, will disable before repositioning.")
        _ = app.setEnhancedUserInterfaceEnabled(false)
        let originAccepted = writeOrigin(point)
        log.debug("AXEnhancedUserInterface was enabled, restoring after repositioning.")
        _ = app.setEnhancedUserInterfaceEnabled(true)
        return originAccepted
    }

    private func writeOrigin(_ point: CGPoint) -> Bool {
        var point = point
        guard let value = AXValueCreate(.cgPoint, &point) else { return false }
        return setAttribute(kAXPositionAttribute, value)
    }

    private func writeSize(_ size: CGSize) -> Bool {
        var size = size
        guard let value = AXValueCreate(.cgSize, &size) else { return false }
        return setAttribute(kAXSizeAttribute, value)
    }
}

// MARK: - Window

/// A window belonging to another application that FrameLit can manage.
///
/// In addition to the positioned-element API it reports whether the window is
/// an eligible target.
final class AXWindow: AXPositionedElement {

    /// Mirrors `AXWindow.isFullScreen`.
    var isFullScreen: Bool { isAttributeEnabled("AXFullScreen") }

    var isMinimized: Bool { bool(kAXMinimizedAttribute) ?? false }

    var isModal: Bool { bool(kAXModalAttribute) ?? false }

    var isStandardWindow: Bool { subrole == (kAXStandardWindowSubrole as String) }

    private static let excludedAutoCenterSubroles: Set<String> = [
        kAXFloatingWindowSubrole as String,
        kAXSystemFloatingWindowSubrole as String,
        kAXSystemDialogSubrole as String,
        "AXSheet",
        "AXDrawer",
        "AXDesktop",
    ]

    /// True when `CGWindowListCopyWindowInfo` positively identifies an on-screen
    /// window owned by `pid` at a non-normal window layer (`kCGWindowLayer != 0`,
    /// such as desktop lyrics, dynamic-island widgets, floating panels, or HUDs)
    /// matching `windowFrame`. Normal app windows sit at layer 0.
    static func hasMatchingElevatedWindowLayer(pid: pid_t?,
                                               windowFrame: CGRect,
                                               windowInfoList: [[String: Any]]? = nil,
                                               tolerance: CGFloat = 3.0) -> Bool {
        guard let pid, windowFrame.width > 0, windowFrame.height > 0 else { return false }
        let list = windowInfoList ?? (CGWindowListCopyWindowInfo(
            [.optionOnScreenOnly, .excludeDesktopElements],
            kCGNullWindowID) as? [[String: Any]] ?? [])
        for entry in list {
            guard let ownerPID = (entry[kCGWindowOwnerPID as String] as? NSNumber)?.int32Value,
                  ownerPID == pid,
                  let layer = (entry[kCGWindowLayer as String] as? NSNumber)?.intValue,
                  layer != 0,
                  let boundsDict = entry[kCGWindowBounds as String] as? NSDictionary,
                  let bounds = CGRect(dictionaryRepresentation: boundsDict) else {
                continue
            }
            if abs(bounds.minX - windowFrame.minX) <= tolerance
                && abs(bounds.minY - windowFrame.minY) <= tolerance
                && abs(bounds.width - windowFrame.width) <= tolerance
                && abs(bounds.height - windowFrame.height) <= tolerance {
                return true
            }
        }
        return false
    }

    /// Accepts standard and custom-chrome main windows (including Flutter/Electron
    /// windows that report AXDialog or AXUnknown) while excluding sheets, drawers,
    /// floating panels/HUDs, desktop scroll areas, and modal alert dialogs.
    var isAutoCenterEligibleWindowKind: Bool {
        guard role == (kAXWindowRole as String), !isModal else { return false }
        if let subrole, Self.excludedAutoCenterSubroles.contains(subrole) {
            return false
        }
        return true
    }

    var isPositionSettable: Bool {
        var settable = DarwinBoolean(false)
        let result = AXUIElementIsAttributeSettable(handle, kAXPositionAttribute as CFString, &settable)
        return result == .success && settable.boolValue
    }

    /// Mirrors `AXWindow.isResizeable`.
    ///
    /// A full-screen window is not resizeable. `hasResizeableException` widens
    /// that: some app/window combinations must never be tiled even though they
    /// are not full screen.
    var isResizeable: Bool { !isFullScreen && !hasResizeableException }

    /// True when the window belongs to an application that manages its own
    /// geometry and should not be resized:
    ///
    ///   bundle id starts with "com.adobe." / "com.macromedia." / "com.hnc.Discord"
    ///   OR the app is iTunes and the window title is exactly "iTunes"
    ///
    /// Checked per window after `FactoryBlacklist` has allowed the app.
    var hasResizeableException: Bool {
        guard let pid, let app = NSRunningApplication(processIdentifier: pid),
              let bundleID = app.bundleIdentifier else { return false }

        let blockedPrefixes = ["com.adobe.", "com.macromedia.", "com.hnc.Discord"]
        if blockedPrefixes.contains(where: { bundleID.hasPrefix($0) }) { return true }
        if bundleID == "com.apple.iTunes" { return title == "iTunes" }
        return false
    }

    /// Mirrors `AXWindow.minimizeButton` / `zoomButton`.
    var minimizeButton: AXElement? { element(kAXMinimizeButtonAttribute) }
    var zoomButton: AXElement? { element(kAXZoomButtonAttribute) }
    var fullScreenButton: AXElement? { element("AXFullScreenButton") }

    /// Mirrors `AXWindow.bringToFront` — raises the window and activates its app.
    @discardableResult
    func bringToFront() -> Bool {
        let raised = performActionNamed(kAXRaiseAction)
        app?.activate()
        return raised
    }

    private var app: NSRunningApplication? {
        guard let pid else { return nil }
        return NSRunningApplication(processIdentifier: pid)
    }

    /// Rect of an arbitrary element in accessibility coordinates. Used for the
    /// traffic-light buttons, which are positioned elements too.
    var frameRect: CGRect {
        AXPositionedElement(handle: handle).frame
    }

    func perform(_ action: String) {
        performActionNamed(action)
    }
}

/// Wraps a raw `AXUIElement` in `AXWindow` when its role is `AXWindow`, or
/// `AXElement` otherwise; returns nil when the handle exposes no role.
enum AXFactory {

    /// Role to class mapping, mirroring the table `AXFactory.initialize` builds.
    private static func classForRole(_ role: String?) -> AXElement.Type {
        switch role {
        case "AXWindow": return AXWindow.self
        default:         return AXElement.self
        }
    }

    static func element(withHandle handle: AXUIElement) -> AXElement? {
        let probe = AXElement(handle: handle)
        // No role means the handle is not usable as an element.
        guard let role = probe.role else { return nil }
        let cls = classForRole(role)
        return cls.init(handle: handle)
    }
}

/// System-wide element queries. Mirrors `AXSystemElement`.
enum AXSystemElement {
    static func focusedApplication() -> AXElement? {
        let system = AXElement(handle: AXUIElementCreateSystemWide())
        return system.element(kAXFocusedApplicationAttribute)
    }

    static func focusedWindow() -> AXWindow? {
        guard let app = focusedApplication(),
              let raw = app.copyAttribute(kAXFocusedWindowAttribute),
              CFGetTypeID(raw) == AXUIElementGetTypeID() else { return nil }
        return AXWindow(handle: raw as! AXUIElement)
    }

    /// The topmost window under a point, searching the system-wide element's
    /// hit-test. Mirrors `AXSystemElement.elementAtPoint:`.
    static func element(at point: CGPoint) -> AXElement? {
        let system = AXElement(handle: AXUIElementCreateSystemWide())
        var copy: AXUIElement?
        let result = AXUIElementCopyElementAtPosition(system.handle,
                                                      Float(point.x),
                                                      Float(point.y),
                                                      &copy)
        guard result == .success, let copy else { return nil }
        return AXElement(handle: copy)
    }
}

// MARK: - Screen adjacency

extension NSScreen {
    /// True when the display is taller than it is wide, selecting vertical commands.
    var isInPortrait: Bool {
        frame.height > frame.width
    }

}

// MARK: - Permission

/// Mirrors the ObjC `AXManager` class: reports whether the process may control
/// other applications, and can open the system pane that grants it.
enum AXPermission {

    static var isGranted: Bool {
        let trusted = AXIsProcessTrusted()
        DiagnosticLog.shared.noteAccessibilityTrust(trusted)
        return trusted
    }

    /// Polls until permission is granted, or the timeout expires.
    /// The shipping app runs a repeating timer (`AXManager.watchTimer`) for this.
    static func requestIfNeeded() {
        guard !isGranted else { return }
        let options = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
        _ = AXIsProcessTrustedWithOptions(options)
    }

    static func openAccessibilityPreferences() {
        // Mirrors `AXManager.openSystemAccessibilityPrefPane:`
        let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")!
        NSWorkspace.shared.open(url)
    }
}
