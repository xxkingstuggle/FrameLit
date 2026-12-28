// FocusObserver.swift
// FrameLit

import AppKit
import Foundation
import os

private let log = Logger(subsystem: "com.xxkingstuggle.FrameLit", category: "focus")

final class FocusObserver {

    private let filter: ApplicationFilter
    private let userBlacklist: UserBlacklist
    private var workspaceObservers: [NSObjectProtocol] = []
    private var defaultObservers: [NSObjectProtocol] = []
    private var axObserver: AXObserver?
    private var observedAppPID: pid_t?
    private var observedAppElement: AXUIElement?
    private var pendingAXRefresh = false
    private var activationRefreshGeneration: UInt64 = 0

    private(set) var activeApplication: NSRunningApplication?
    private(set) var targetWindow: AXWindow?
    private(set) var currentAppSupported = false

    /// Tracks whether the frontmost application currently exposes a focused
    /// eligible window. Separate from `currentAppSupported`, which checks
    /// whether the application itself is allowed.
    private(set) var isWindowFocused = false

    var enabled = true

    /// Fires whenever the target window changes.
    var onChange: ((AXWindow?) -> Void)?

    /// KVO-based watcher for transitions `NSWorkspace` notifications can miss,
    /// chiefly the last application quitting when nothing replaces it.
    private let watcher = AppWatcher()

    init(filter: ApplicationFilter, userBlacklist: UserBlacklist) {
        self.filter = filter
        self.userBlacklist = userBlacklist
        startObserving()
        watcher.delegate = self
        // Enabling starts running-applications observation and seeds the active app.
        watcher.isEnabled = true
    }

    deinit {
        teardownWindowObserver()
        let workspaceCenter = NSWorkspace.shared.notificationCenter
        workspaceObservers.forEach(workspaceCenter.removeObserver)
        defaultObservers.forEach(NotificationCenter.default.removeObserver)
        watcher.isEnabled = false
    }

    // MARK: Observation

    private func startObserving() {
        let center = NSWorkspace.shared.notificationCenter
        let refreshHandler: (Notification) -> Void = { [weak self] _ in
            self?.refresh()
        }
        let activationHandler: (Notification) -> Void = { [weak self] _ in
            self?.schedulePostActivationRefreshes()
        }
        workspaceObservers.append(center.addObserver(
            forName: NSWorkspace.didLaunchApplicationNotification,
            object: nil,
            queue: .main,
            using: activationHandler))
        workspaceObservers.append(center.addObserver(
            forName: NSWorkspace.didUnhideApplicationNotification,
            object: nil,
            queue: .main,
            using: activationHandler))
        workspaceObservers.append(center.addObserver(
            forName: NSWorkspace.didHideApplicationNotification,
            object: nil,
            queue: .main,
            using: refreshHandler))
        workspaceObservers.append(center.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification,
            object: nil,
            queue: .main,
            using: activationHandler))
        workspaceObservers.append(center.addObserver(
            forName: NSWorkspace.didDeactivateApplicationNotification,
            object: nil,
            queue: .main,
            using: refreshHandler))
        workspaceObservers.append(center.addObserver(
            forName: NSWorkspace.activeSpaceDidChangeNotification,
            object: nil,
            queue: .main,
            using: activationHandler))
        let blacklistObserver = NotificationCenter.default.addObserver(
            forName: UserBlacklist.didChangeNotification, object: nil, queue: .main,
            using: { [weak self] _ in self?.refresh() })
        defaultObservers.append(blacklistObserver)
        refresh()
    }

    func schedulePostActivationRefreshes() {
        activationRefreshGeneration &+= 1
        let generation = activationRefreshGeneration
        refresh()
        for delay in [0.08, 0.24] {
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
                guard let self, self.activationRefreshGeneration == generation else { return }
                self.refresh()
            }
        }
        // Progressive discovery checks for cold-launched apps (e.g. Electron)
        // that take longer to instantiate their first window; skipped once found.
        for delay in [0.50, 0.90, 1.50, 2.30, 3.30, 4.50, 6.00] {
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
                guard let self,
                      self.activationRefreshGeneration == generation,
                      self.currentAppSupported,
                      self.targetWindow == nil else { return }
                self.refresh()
            }
        }
    }

    /// Re-read the frontmost application and its focused window.
    func refresh() {
        let app = NSWorkspace.shared.frontmostApplication
        activeApplication = app

        let supported = enabled && filter.isSupported(app)
        if supported != currentAppSupported {
            currentAppSupported = supported
            log.debug("Current app supported: \(supported, privacy: .public)")
        }
        log.debug("App enabled: \(supported, privacy: .public)")

        guard supported, AXPermission.isGranted else {
            teardownWindowObserver()
            targetWindow = nil
            isWindowFocused = false
            log.debug("TargetWindow: nil")
            onChange?(nil)
            return
        }

        updateWindowObserver(for: app?.processIdentifier)

        let window = Self.focusedWindow(for: app?.processIdentifier)
        if let window, Self.isEligibleTarget(
            appIsSupported: supported,
            appPID: app?.processIdentifier,
            windowPID: window.pid,
            hasValidFrame: window.frame != .zero,
            isResizeable: window.isResizeable) {
            targetWindow = window
            isWindowFocused = true
            log.debug("TargetWindow updated, resizeable: true")
            onChange?(window)
        } else {
            targetWindow = nil
            isWindowFocused = false
            log.debug("TargetWindow: nil")
            onChange?(nil)
        }
    }

    private static let observedAXNotifications: [String] = [
        kAXFocusedWindowChangedNotification as String,
        kAXMainWindowChangedNotification as String,
        kAXWindowCreatedNotification as String,
        kAXUIElementDestroyedNotification as String,
        kAXWindowMiniaturizedNotification as String,
        kAXWindowDeminiaturizedNotification as String,
        kAXApplicationHiddenNotification as String,
        kAXApplicationShownNotification as String,
    ]

    private func updateWindowObserver(for pid: pid_t?) {
        guard observedAppPID != pid else { return }
        teardownWindowObserver()
        guard let pid else { return }

        var observer: AXObserver?
        let callback: AXObserverCallback = { _, _, _, refcon in
            guard let refcon else { return }
            let instance = Unmanaged<FocusObserver>.fromOpaque(refcon).takeUnretainedValue()
            instance.scheduleAXFocusRefresh()
        }
        guard AXObserverCreate(pid, callback, &observer) == .success, let observer else {
            return
        }

        let appElement = AXUIElementCreateApplication(pid)
        let refcon = Unmanaged.passUnretained(self).toOpaque()
        var anySucceeded = false
        var focusedStatus: AXError = .failure
        var createdStatus: AXError = .failure
        for name in Self.observedAXNotifications {
            let status = AXObserverAddNotification(observer, appElement, name as CFString, refcon)
            if status == .success { anySucceeded = true }
            if name == (kAXFocusedWindowChangedNotification as String) { focusedStatus = status }
            if name == (kAXWindowCreatedNotification as String) { createdStatus = status }
        }
        guard anySucceeded else { return }

        CFRunLoopAddSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(observer), .commonModes)
        axObserver = observer
        observedAppElement = appElement
        observedAppPID = (focusedStatus == .success && createdStatus == .success) ? pid : nil
    }

    private func teardownWindowObserver() {
        if let observer = axObserver {
            if let appElement = observedAppElement {
                for name in Self.observedAXNotifications {
                    AXObserverRemoveNotification(observer, appElement, name as CFString)
                }
            }
            CFRunLoopRemoveSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(observer), .commonModes)
        }
        axObserver = nil
        observedAppPID = nil
        observedAppElement = nil
    }

    private func scheduleAXFocusRefresh() {
        guard !pendingAXRefresh else { return }
        pendingAXRefresh = true
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.pendingAXRefresh = false
            self.schedulePostActivationRefreshes()
        }
    }

    private static func focusedWindow(for pid: pid_t?) -> AXWindow? {
        if let pid {
            let appElement = AXElement(handle: AXUIElementCreateApplication(pid))
            for attr in [kAXFocusedWindowAttribute, kAXMainWindowAttribute] {
                if let win = appElement.element(attr) {
                    let candidate = AXWindow(handle: win.handle)
                    if !candidate.isMinimized {
                        return candidate
                    }
                }
            }
            if let sysWin = AXSystemElement.focusedWindow(),
               sysWin.pid == pid,
               !sysWin.isMinimized {
                return sysWin
            }
            for element in appElement.elements(kAXWindowsAttribute).prefix(6) {
                let candidate = AXWindow(handle: element.handle)
                let candidateFrame = candidate.frame
                let size = candidateFrame.size
                if candidate.isAutoCenterEligibleWindowKind
                    && !candidate.isMinimized
                    && size.width >= AutoCenterConductor.minimumAutoCenterWidth
                    && size.height >= AutoCenterConductor.minimumAutoCenterHeight
                    && !AXWindow.hasMatchingElevatedWindowLayer(pid: pid, windowFrame: candidateFrame) {
                    return candidate
                }
            }
            return nil
        }
        if let sysWin = AXSystemElement.focusedWindow(), !sysWin.isMinimized {
            return sysWin
        }
        return nil
    }

    /// The window a command should act on.
    ///
    /// Prefers the tracked focus, then the accessibility focused window, but
    /// only while the frontmost app and candidate window remain eligible.
    func currentTarget(for app: NSRunningApplication? = nil) -> AXWindow? {
        let frontmost = NSWorkspace.shared.frontmostApplication
        let targetApp = app ?? frontmost
        guard let targetApp,
              frontmost?.processIdentifier == targetApp.processIdentifier,
              enabled,
              filter.isSupported(targetApp) else { return nil }

        if let targetWindow, Self.isEligibleTarget(
            appIsSupported: true,
            appPID: targetApp.processIdentifier,
            windowPID: targetWindow.pid,
            hasValidFrame: targetWindow.frame != .zero,
            isResizeable: targetWindow.isResizeable) {
            return targetWindow
        }

        if let window = AXSystemElement.focusedWindow(), Self.isEligibleTarget(
            appIsSupported: true,
            appPID: targetApp.processIdentifier,
            windowPID: window.pid,
            hasValidFrame: window.frame != .zero,
            isResizeable: window.isResizeable) {
            return window
        }
        return nil
    }

    /// Pure target policy shared by focus refresh and command dispatch. Keeping
    /// the app, process, geometry, and resizeability checks in one place avoids
    /// a fallback path accidentally admitting a rejected AX window.
    static func isEligibleTarget(appIsSupported: Bool,
                                 appPID: pid_t?,
                                 windowPID: pid_t?,
                                 hasValidFrame: Bool,
                                 isResizeable: Bool) -> Bool {
        guard appIsSupported, hasValidFrame, isResizeable,
              let appPID, let windowPID else { return false }
        return appPID == windowPID
    }
}

// MARK: - AppWatcherDelegate

extension FocusObserver: AppWatcherDelegate {
    func applicationDidSwitch(to pid: pid_t, runningApplication: NSRunningApplication?) {
        // The watcher exists for the case notifications miss: nothing is
        // frontmost any more, so the tracked window must be dropped.
        if runningApplication == nil {
            teardownWindowObserver()
            activeApplication = nil
            currentAppSupported = false
            targetWindow = nil
            isWindowFocused = false
            onChange?(nil)
            return
        }
        schedulePostActivationRefreshes()
    }
}
