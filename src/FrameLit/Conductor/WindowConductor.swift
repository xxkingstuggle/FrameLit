// WindowConductor.swift
// FrameLit

import AppKit
import Foundation

final class WindowConductor {
    static let defaultMaxTrackedWindows = 256

    /// Frame the window had before it was first expanded, keyed by window.
    private var originalFrames: [AXWindow: CGRect] = [:]

    /// Last frame this conductor wrote, keyed by window. Used to tell a
    /// FrameLit-driven resize apart from a user drag.
    private var expandedFrames: [AXWindow: CGRect] = [:]

    /// Windows currently pinned above others.
    private var stayOnTopWindows: Set<AXWindow> = []
    private var trackedOrder: [AXWindow] = []
    private let maxTrackedWindows: Int
    private let raiseWindow: (AXWindow) -> Bool
    private let raisePinnedWindow: (AXWindow) -> Bool
    private let isWindowAlive: (AXWindow) -> Bool

    private(set) lazy var resizer = WindowResizer(preferences: preferences, windowConductor: self)

    let preferences: Preferences

    init(preferences: Preferences,
         raiseWindow: ((AXWindow) -> Bool)? = nil,
         raisePinnedWindow: ((AXWindow) -> Bool)? = nil,
         isWindowAlive: ((AXWindow) -> Bool)? = nil,
         maxTrackedWindows: Int = WindowConductor.defaultMaxTrackedWindows) {
        self.preferences = preferences
        self.raiseWindow = raiseWindow ?? { $0.bringToFront() }
        self.raisePinnedWindow = raisePinnedWindow ?? { $0.performActionNamed(kAXRaiseAction) }
        self.isWindowAlive = isWindowAlive ?? { window in
            guard let pid = window.pid,
                  let app = NSRunningApplication(processIdentifier: pid),
                  !app.isTerminated else { return false }
            return window.role != nil
        }
        self.maxTrackedWindows = max(1, maxTrackedWindows)
    }

    var trackedWindowCount: Int {
        Set(originalFrames.keys).union(expandedFrames.keys).count
    }

    var stayOnTopCount: Int {
        stayOnTopWindows.count
    }

    // MARK: Original frames

    /// Record the frame Restore should return to.
    ///
    /// Re-baselines Restore to the window's frame at the moment of each
    /// command execution so Restore returns to the immediately preceding frame.
    func rememberOriginalFrame(for window: AXWindow, current: CGRect) {
        originalFrames[window] = current
        touchTrackedWindow(window)
    }

    func originalFrame(for window: AXWindow) -> CGRect? {
        originalFrames[window]
    }

    /// Drop remembered state for windows that no longer exist.
    func forget(window: AXWindow) {
        originalFrames.removeValue(forKey: window)
        expandedFrames.removeValue(forKey: window)
        stayOnTopWindows.remove(window)
        trackedOrder.removeAll { $0 == window }
    }

    /// Remove remembered frames and pinned entries whose owning process or window
    /// is no longer valid.
    @discardableResult
    func pruneStaleWindows() -> Int {
        let candidates = Set(originalFrames.keys)
            .union(expandedFrames.keys)
            .union(stayOnTopWindows)
        var removed = 0
        for window in candidates where !isWindowAlive(window) {
            forget(window: window)
            removed += 1
        }
        return removed
    }

    /// Drop remembered frames and pinned windows belonging to a terminated PID
    /// without triggering cross-process accessibility IPC.
    @discardableResult
    func forgetWindows(forPID pid: pid_t) -> Int {
        let candidates = Set(originalFrames.keys)
            .union(expandedFrames.keys)
            .union(stayOnTopWindows)
        var removed = 0
        for window in candidates where window.pid == pid {
            forget(window: window)
            removed += 1
        }
        return removed
    }

    // MARK: Expanded frames

    func recordExpandedFrame(_ frame: CGRect, for window: AXWindow) {
        expandedFrames[window] = frame
        touchTrackedWindow(window)
    }

    /// True when `frame` equals the last frame FrameLit itself wrote — i.e. the
    /// window has not been moved by the user since.
    func isExpandedFrame(_ frame: CGRect, for window: AXWindow) -> Bool {
        guard let recorded = expandedFrames[window] else { return false }
        return recorded.equalTo(frame)
    }

    // MARK: Stay on top

    /// Pinned windows are re-raised on focus changes because macOS
    /// Accessibility exposes no cross-process window-level attribute.
    @discardableResult
    func toggleStayOnTop(for window: AXWindow) -> Bool {
        if stayOnTopWindows.contains(window) {
            stayOnTopWindows.remove(window)
            return true
        }
        guard raiseWindow(window) else { return false }
        stayOnTopWindows.insert(window)
        return true
    }

    func isStayOnTop(_ window: AXWindow) -> Bool {
        stayOnTopWindows.contains(window)
    }

    /// Re-raise pinned windows. Called when the frontmost application changes.
    func maintainStayOnTop() {
        guard !stayOnTopWindows.isEmpty else { return }
        for window in Array(stayOnTopWindows) {
            guard isWindowAlive(window), raisePinnedWindow(window) else {
                forget(window: window)
                continue
            }
        }
    }

    private func touchTrackedWindow(_ window: AXWindow) {
        trackedOrder.removeAll { $0 == window }
        trackedOrder.append(window)
        guard trackedOrder.count > maxTrackedWindows else { return }

        let otherDead = trackedOrder.dropLast().filter { !isWindowAlive($0) }
        for dead in otherDead {
            forget(window: dead)
        }
        while trackedOrder.count > maxTrackedWindows {
            if let index = trackedOrder.dropLast().firstIndex(where: { !stayOnTopWindows.contains($0) }) {
                let evicted = trackedOrder.remove(at: index)
                originalFrames.removeValue(forKey: evicted)
                expandedFrames.removeValue(forKey: evicted)
            } else {
                let evicted = trackedOrder.removeFirst()
                originalFrames.removeValue(forKey: evicted)
                expandedFrames.removeValue(forKey: evicted)
            }
        }
    }
}

// MARK: - Hashable

extension AXElement: Hashable {
    public static func == (lhs: AXElement, rhs: AXElement) -> Bool {
        CFEqual(lhs.handle, rhs.handle)
    }

    public func hash(into hasher: inout Hasher) {
        hasher.combine(CFHash(handle))
    }
}

private extension CGRect {
    func equalTo(_ other: CGRect) -> Bool {
        abs(minX - other.minX) < 0.5 &&
        abs(minY - other.minY) < 0.5 &&
        abs(width - other.width) < 0.5 &&
        abs(height - other.height) < 0.5
    }
}
