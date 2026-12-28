// AccessibilityManager.swift
// FrameLit

import AppKit
import ApplicationServices
import Foundation

final class AccessibilityManager {
    static let accessibilityChangeNotification = Notification.Name("com.apple.accessibility.api")

    /// Published flag, mirroring `assistiveDeviceSupportAllowed`.
    private(set) var assistiveDeviceSupportAllowed: Bool = false

    /// Mirrors `AXManager.watchTimer`.
    private var watchTimer: Timer?
    private var distributedObserver: NSObjectProtocol?
    private let trustChecker: () -> Bool

    /// Fallback poll cadence while untrusted; stops immediately once trusted.
    private static let pollInterval: TimeInterval = 2.0

    /// Fires whenever the flag changes.
    var onChange: ((Bool) -> Void)?

    var isPollingActive: Bool {
        watchTimer != nil
    }

    init(trustChecker: @escaping () -> Bool = { AXIsProcessTrusted() }) {
        self.trustChecker = trustChecker
        assistiveDeviceSupportAllowed = trustChecker()
        startWatching()
    }

    deinit {
        stopWatching()
    }

    // MARK: Polling

    func startWatching() {
        if distributedObserver == nil {
            distributedObserver = DistributedNotificationCenter.default().addObserver(
                forName: Self.accessibilityChangeNotification,
                object: nil,
                queue: .main) { [weak self] _ in
                    // macOS posts the distributed notification slightly before TCC state flushes.
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { [weak self] in
                        self?.checkAccessibilityStatus()
                    }
                }
        }
        checkAccessibilityStatus()
        updatePollingTimer()
    }

    func stopWatching() {
        stopPollingTimer()
        if let distributedObserver {
            DistributedNotificationCenter.default().removeObserver(distributedObserver)
            self.distributedObserver = nil
        }
    }

    private func updatePollingTimer() {
        if assistiveDeviceSupportAllowed {
            stopPollingTimer()
            return
        }
        guard watchTimer == nil else { return }
        let timer = Timer.scheduledTimer(withTimeInterval: Self.pollInterval,
                                         repeats: true) { [weak self] _ in
            self?.checkAccessibilityStatus()
        }
        timer.tolerance = 0.5
        watchTimer = timer
    }

    private func stopPollingTimer() {
        watchTimer?.invalidate()
        watchTimer = nil
    }

    /// Mirrors `AXManager.checkAccessibilityStatus`.
    @discardableResult
    func checkAccessibilityStatus() -> Bool {
        let granted = trustChecker()
        setAssistiveDeviceSupportAllowed(granted)
        updatePollingTimer()
        return granted
    }

    private func setAssistiveDeviceSupportAllowed(_ value: Bool) {
        guard value != assistiveDeviceSupportAllowed else { return }
        assistiveDeviceSupportAllowed = value
        onChange?(value)
    }

    // MARK: Prompting

    /// Mirrors `AXManager.displaySystemAuthorizationScreen`.
    func displaySystemAuthorizationScreen() {
        let options = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
        _ = AXIsProcessTrustedWithOptions(options)
    }

    /// Mirrors `AXManager.openSystemAccessibilityPrefPane:`.
    func openSystemAccessibilityPrefPane() {
        let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")!
        NSWorkspace.shared.open(url)
    }
}
