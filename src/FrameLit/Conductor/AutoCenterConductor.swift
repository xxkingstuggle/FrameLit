// AutoCenterConductor.swift
// FrameLit

import AppKit
import CoreGraphics
import Foundation

final class AutoCenterConductor {

    struct WindowSnapshot {
        let pid: pid_t?
        let rect: CGRect
        let isResizeable: Bool
        let isEligibleWindowKind: Bool
        let isMinimized: Bool
    }

    struct FocusedTarget {
        let appPID: pid_t?
        let appIsSupported: Bool
        let window: AXWindow?
    }

    static let minimumAutoCenterWidth: CGFloat = 120
    static let minimumAutoCenterHeight: CGFloat = 80
    static let explicitCommandSuppressionInterval: TimeInterval = 0.35
    static let dragPointerTravelThreshold: CGFloat = 12.0
    static let maxMouseDownPollAttempts = 240

    private let preferences: Preferences
    private let isLeftMouseButtonDown: () -> Bool
    private let currentPointerLocation: () -> CGPoint
    private let now: () -> TimeInterval
    private let readWindowAttributes: (AXWindow) -> WindowSnapshot
    private let currentFocusedTarget: () -> FocusedTarget
    private let performCenter: (AXWindow) -> Bool
    private let scheduleMousePoll: (@escaping () -> Void) -> Void
    private let scheduleAfterMouseUpSettle: (@escaping () -> Void) -> Void
    private let scheduleStageVerify: (@escaping () -> Void) -> Void

    private(set) var isArmed: Bool
    private var isExecutingExplicitCommand = false
    private var wasEnabled: Bool
    private var lastActiveAppPID: pid_t?
    private var lastStandardWindow: AXWindow?
    private var pendingFocusWindow: AXWindow?
    private var focusSessionGeneration: UInt64 = 0
    private var stageVerifyGeneration: UInt64 = 0
    private var suppressedWindow: (window: AXWindow, deadline: TimeInterval)?

    init(preferences: Preferences,
         initiallyArmed: Bool = true,
         isLeftMouseButtonDown: @escaping () -> Bool = {
             CGEventSource.buttonState(.combinedSessionState, button: .left)
                 || (NSEvent.pressedMouseButtons & 1) != 0
         },
         currentPointerLocation: @escaping () -> CGPoint = { NSEvent.mouseLocation },
         now: @escaping () -> TimeInterval = { ProcessInfo.processInfo.systemUptime },
         readWindowAttributes: ((AXWindow) -> WindowSnapshot)? = nil,
         currentFocusedTarget: @escaping () -> FocusedTarget,
         performCenter: @escaping (AXWindow) -> Bool,
         scheduleMousePoll: @escaping (@escaping () -> Void) -> Void = { work in
             DispatchQueue.main.asyncAfter(deadline: .now() + 0.025, execute: work)
         },
         scheduleAfterMouseUpSettle: @escaping (@escaping () -> Void) -> Void = { work in
             DispatchQueue.main.asyncAfter(deadline: .now() + 0.04, execute: work)
         },
         scheduleStageVerify: @escaping (@escaping () -> Void) -> Void = { work in
             DispatchQueue.main.asyncAfter(deadline: .now() + 0.26, execute: work)
         }) {
        self.preferences = preferences
        self.isArmed = initiallyArmed
        self.wasEnabled = preferences.autoCenterOnFocus
        self.isLeftMouseButtonDown = isLeftMouseButtonDown
        self.currentPointerLocation = currentPointerLocation
        self.now = now
        self.readWindowAttributes = readWindowAttributes ?? { window in
            let windowPID = window.pid
            let rect = window.frame
            let eligibleKind = window.isAutoCenterEligibleWindowKind
                && !AXWindow.hasMatchingElevatedWindowLayer(pid: windowPID, windowFrame: rect)
            return WindowSnapshot(pid: windowPID,
                                  rect: rect,
                                  isResizeable: window.isResizeable,
                                  isEligibleWindowKind: eligibleKind,
                                  isMinimized: window.isMinimized)
        }
        self.currentFocusedTarget = currentFocusedTarget
        self.performCenter = performCenter
        self.scheduleMousePoll = scheduleMousePoll
        self.scheduleAfterMouseUpSettle = scheduleAfterMouseUpSettle
        self.scheduleStageVerify = scheduleStageVerify
    }

    deinit {
        cancelPendingSessions()
    }

    static func isEligibleForAutoCenter(appIsSupported: Bool,
                                        appPID: pid_t?,
                                        windowPID: pid_t?,
                                        windowSize: CGSize,
                                        isResizeable: Bool,
                                        isEligibleWindowKind: Bool,
                                        isMinimized: Bool) -> Bool {
        guard appIsSupported,
              let appPID,
              let windowPID,
              appPID == windowPID,
              isResizeable,
              isEligibleWindowKind,
              !isMinimized,
              windowSize.width >= minimumAutoCenterWidth,
              windowSize.height >= minimumAutoCenterHeight else {
            return false
        }
        return true
    }

    static func didChangeDuringMouseInteraction(initial: CGRect,
                                                current: CGRect,
                                                tolerance: CGFloat = 2.0) -> Bool {
        abs(current.minX - initial.minX) > tolerance
            || abs(current.minY - initial.minY) > tolerance
            || abs(current.width - initial.width) > tolerance
            || abs(current.height - initial.height) > tolerance
    }

    static func shouldSkipAfterMouseInteraction(initial: CGRect,
                                                current: CGRect,
                                                maxPointerTravel: CGFloat,
                                                rectTolerance: CGFloat = 2.0,
                                                pointerThreshold: CGFloat = dragPointerTravelThreshold) -> Bool {
        let resized = abs(current.width - initial.width) > rectTolerance
            || abs(current.height - initial.height) > rectTolerance
        if resized { return true }
        let moved = didChangeDuringMouseInteraction(initial: initial,
                                                    current: current,
                                                    tolerance: rectTolerance)
        return moved && maxPointerTravel > pointerThreshold
    }

    func seedInitialFocus(appPID: pid_t?, window: AXWindow?) {
        lastActiveAppPID = appPID
        lastStandardWindow = window
        isArmed = true
    }

    func noteOwnApplicationBecameActive() {
        cancelPendingSessions()
        lastActiveAppPID = ProcessInfo.processInfo.processIdentifier
        lastStandardWindow = nil
    }

    func beginExplicitCommand() {
        isExecutingExplicitCommand = true
        cancelPendingSessions()
    }

    func endExplicitCommand(appliedTo window: AXWindow?) {
        isExecutingExplicitCommand = false
        if let window {
            noteExplicitCommandExecuted(on: window)
        }
    }

    func noteExplicitCommandExecuted(on window: AXWindow) {
        cancelPendingSessions()
        lastStandardWindow = window
        suppressedWindow = (window, now() + Self.explicitCommandSuppressionInterval)
    }

    func handleFocusUpdate(appPID: pid_t?, appIsSupported: Bool, window: AXWindow?) {
        guard isArmed, !isExecutingExplicitCommand else { return }
        if let pending = pendingFocusWindow, pending != window {
            cancelPendingSessions()
        }

        if appPID != lastActiveAppPID {
            lastActiveAppPID = appPID
        }
        if !appIsSupported || window == nil {
            lastStandardWindow = nil
            cancelPendingSessions()
            return
        }

        guard preferences.autoCenterOnFocus else {
            cancelPendingSessions()
            return
        }
        guard let window else { return }

        let snapshot = readWindowAttributes(window)
        if snapshot.isMinimized, window == lastStandardWindow {
            lastStandardWindow = nil
            cancelPendingSessions()
            return
        }
        guard Self.isEligibleForAutoCenter(appIsSupported: appIsSupported,
                                           appPID: appPID,
                                           windowPID: snapshot.pid,
                                           windowSize: snapshot.rect.size,
                                           isResizeable: snapshot.isResizeable,
                                           isEligibleWindowKind: snapshot.isEligibleWindowKind,
                                           isMinimized: snapshot.isMinimized) else {
            return
        }

        guard window != lastStandardWindow, window != pendingFocusWindow else { return }

        if let suppressed = suppressedWindow,
           suppressed.window == window,
           now() < suppressed.deadline {
            lastStandardWindow = window
            return
        }

        if isLeftMouseButtonDown() {
            startMouseReleaseSession(window: window, initialRect: snapshot.rect)
        } else {
            cancelPendingSessions()
            lastStandardWindow = window
            centerAndScheduleStageVerify(window)
        }
    }

    func centerCurrentTargetImmediately() {
        guard preferences.autoCenterOnFocus else { return }
        cancelPendingSessions()
        let current = currentFocusedTarget()
        guard let window = current.window else { return }
        let snapshot = readWindowAttributes(window)
        guard Self.isEligibleForAutoCenter(appIsSupported: current.appIsSupported,
                                           appPID: current.appPID,
                                           windowPID: snapshot.pid,
                                           windowSize: snapshot.rect.size,
                                           isResizeable: snapshot.isResizeable,
                                           isEligibleWindowKind: snapshot.isEligibleWindowKind,
                                           isMinimized: snapshot.isMinimized) else {
            return
        }
        lastActiveAppPID = current.appPID
        lastStandardWindow = window
        centerAndScheduleStageVerify(window)
    }

    func handlePreferenceChanged() {
        let enabled = preferences.autoCenterOnFocus
        if !enabled {
            cancelPendingSessions()
            suppressedWindow = nil
            lastStandardWindow = nil
        } else if !wasEnabled && enabled {
            lastStandardWindow = nil
            pendingFocusWindow = nil
        }
        wasEnabled = enabled
    }

    func stop() {
        cancelPendingSessions()
        suppressedWindow = nil
    }

    private func startMouseReleaseSession(window: AXWindow, initialRect: CGRect) {
        cancelPendingSessions()
        pendingFocusWindow = window
        focusSessionGeneration &+= 1
        let generation = focusSessionGeneration
        let startPointer = currentPointerLocation()
        var maxTravel: CGFloat = 0
        var attempts = 0

        func poll() {
            guard self.focusSessionGeneration == generation,
                  self.preferences.autoCenterOnFocus else {
                return
            }
            let pt = self.currentPointerLocation()
            maxTravel = max(maxTravel, hypot(pt.x - startPointer.x, pt.y - startPointer.y))

            if self.isLeftMouseButtonDown() && attempts < Self.maxMouseDownPollAttempts {
                attempts += 1
                self.scheduleMousePoll(poll)
                return
            }

            if self.isLeftMouseButtonDown() {
                self.pendingFocusWindow = nil
                return
            }

            self.pendingFocusWindow = nil
            self.scheduleAfterMouseUpSettle { [weak self] in
                guard let self,
                      self.focusSessionGeneration == generation,
                      self.preferences.autoCenterOnFocus,
                      !self.isLeftMouseButtonDown() else {
                    return
                }
                let finalPt = self.currentPointerLocation()
                maxTravel = max(maxTravel, hypot(finalPt.x - startPointer.x, finalPt.y - startPointer.y))
                let current = self.currentFocusedTarget()
                guard current.window == window else { return }
                let afterSnapshot = self.readWindowAttributes(window)
                guard Self.isEligibleForAutoCenter(appIsSupported: current.appIsSupported,
                                                   appPID: current.appPID,
                                                   windowPID: afterSnapshot.pid,
                                                   windowSize: afterSnapshot.rect.size,
                                                   isResizeable: afterSnapshot.isResizeable,
                                                   isEligibleWindowKind: afterSnapshot.isEligibleWindowKind,
                                                   isMinimized: afterSnapshot.isMinimized) else {
                    return
                }
                self.lastStandardWindow = window
                guard !Self.shouldSkipAfterMouseInteraction(initial: initialRect,
                                                            current: afterSnapshot.rect,
                                                            maxPointerTravel: maxTravel) else {
                    return
                }
                self.centerAndScheduleStageVerify(window)
            }
        }

        scheduleMousePoll(poll)
    }

    private func centerAndScheduleStageVerify(_ window: AXWindow) {
        centerIfNeeded(window)
        stageVerifyGeneration &+= 1
        let verifyGen = stageVerifyGeneration
        func scheduleVerificationPass(remainingPasses: Int) {
            guard remainingPasses > 0 else { return }
            scheduleStageVerify { [weak self] in
                guard let self,
                      self.stageVerifyGeneration == verifyGen,
                      self.preferences.autoCenterOnFocus,
                      !self.isExecutingExplicitCommand,
                      !self.isLeftMouseButtonDown() else {
                    return
                }
                let current = self.currentFocusedTarget()
                guard current.window == window else { return }
                let snapshot = self.readWindowAttributes(window)
                guard Self.isEligibleForAutoCenter(appIsSupported: current.appIsSupported,
                                                   appPID: current.appPID,
                                                   windowPID: snapshot.pid,
                                                   windowSize: snapshot.rect.size,
                                                   isResizeable: snapshot.isResizeable,
                                                   isEligibleWindowKind: snapshot.isEligibleWindowKind,
                                                   isMinimized: snapshot.isMinimized) else {
                    return
                }
                self.centerIfNeeded(window)
                scheduleVerificationPass(remainingPasses: remainingPasses - 1)
            }
        }
        // Pass 2 (~260ms) catches Stage Manager stage-in animation; Pass 3 (~520ms)
        // catches delayed Electron ready-to-show bounds restoration.
        scheduleVerificationPass(remainingPasses: 2)
    }

    private func cancelPendingSessions() {
        focusSessionGeneration &+= 1
        stageVerifyGeneration &+= 1
        pendingFocusWindow = nil
    }

    private func centerIfNeeded(_ window: AXWindow) {
        if performCenter(window) {
            DiagnosticLog.shared.log(.info, .command, "auto-center-end", ["result": "ok"],
                                     rateKey: "auto-center", minInterval: 1)
        }
    }
}
