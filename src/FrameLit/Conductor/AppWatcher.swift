// AppWatcher.swift
// FrameLit

import AppKit
import Foundation

protocol AppWatcherDelegate: AnyObject {
    /// Called whenever the active application changes or a watched application terminates.
    func applicationDidSwitch(to pid: pid_t, runningApplication: NSRunningApplication?)
}

final class AppWatcher: NSObject {

    weak var delegate: AppWatcherDelegate?

    private(set) var watchedApps = NSMutableSet()

    private(set) var currentAppPid: pid_t = 0

    /// Enables or disables workspace application tracking:
    ///
    ///   on  -> observe `NSWorkspace.runningApplications` (`.new | .initial`),
    ///          then run `applicationDidSwitch` once
    ///   off -> remove that observation and `stopWatchingAllApps`
    ///
    /// Observing the array picks up applications launched after startup.
    var isEnabled = false {
        didSet {
            guard isEnabled != oldValue else { return }
            if isEnabled {
                startObservingWorkspace()
            } else {
                stopObservingWorkspace()
            }
        }
    }

    let workspace = NSWorkspace.shared
    private(set) var isObservingWorkspace = false

    /// KVO context, distinct from any inherited one.
    private static var observationContext = 0

    deinit {
        stopObservingWorkspace()
    }

    private func startObservingWorkspace() {
        guard !isObservingWorkspace else { return }
        isObservingWorkspace = true
        workspace.addObserver(self, forKeyPath: "runningApplications",
                              options: [.new, .initial],
                              context: &Self.observationContext)
        applicationDidSwitch()
    }

    private func stopObservingWorkspace() {
        if isObservingWorkspace {
            workspace.removeObserver(self, forKeyPath: "runningApplications",
                                     context: &Self.observationContext)
            isObservingWorkspace = false
        }
        stopWatchingAllApps()
    }

    // MARK: Watching

    func startWatching(_ app: NSRunningApplication) {
        guard !watchedApps.contains(app) else { return }
        app.addObserver(self, forKeyPath: "isActive",
                        options: [.new], context: &Self.observationContext)
        app.addObserver(self, forKeyPath: "isTerminated",
                        options: [.new], context: &Self.observationContext)
        watchedApps.add(app)
    }

    func stopWatching(_ app: NSRunningApplication) {
        guard watchedApps.contains(app) else { return }
        app.removeObserver(self, forKeyPath: "isTerminated",
                           context: &Self.observationContext)
        app.removeObserver(self, forKeyPath: "isActive",
                           context: &Self.observationContext)
        watchedApps.remove(app)
    }

    func stopWatchingAllApps() {
        for case let app as NSRunningApplication in watchedApps.allObjects {
            app.removeObserver(self, forKeyPath: "isTerminated",
                               context: &Self.observationContext)
            app.removeObserver(self, forKeyPath: "isActive",
                               context: &Self.observationContext)
        }
        watchedApps.removeAllObjects()
    }

    // MARK: KVO

    override func observeValue(forKeyPath keyPath: String?,
                               of object: Any?,
                               change: [NSKeyValueChangeKey: Any]?,
                               context: UnsafeMutableRawPointer?) {
        guard context == &Self.observationContext else {
            super.observeValue(forKeyPath: keyPath, of: object, change: change, context: context)
            return
        }
        if !Thread.isMainThread {
            let observedObject = object as AnyObject?
            DispatchQueue.main.async { [weak self] in
                self?.handleObservation(keyPath: keyPath, object: observedObject)
            }
            return
        }
        handleObservation(keyPath: keyPath, object: object as AnyObject?)
    }

    private func handleObservation(keyPath: String?, object: AnyObject?) {
        guard isObservingWorkspace else { return }
        if keyPath == "runningApplications" {
            let liveApps = workspace.runningApplications
            let liveSet = Set(liveApps)
            for case let watched as NSRunningApplication in watchedApps.allObjects
            where watched.isTerminated || !liveSet.contains(watched) {
                stopWatching(watched)
            }
            for app in liveApps where !app.isTerminated {
                startWatching(app)
            }
            applicationDidSwitch()
            return
        }
        // Both `isActive` and `isTerminated` land here; either can change who is
        // frontmost, so both re-run the switch check.
        guard keyPath == "isActive" || keyPath == "isTerminated" else { return }
        guard let app = object as? NSRunningApplication else { return }
        if app.isTerminated {
            // Stop observing a dead application before dropping it.
            stopWatching(app)
        }
        applicationDidSwitch()
    }

    /// Reads `NSWorkspace.shared.frontmostApplication`, compares its pid against
    /// `currentAppPid`, and notifies the delegate on a change.
    func applicationDidSwitch() {
        let active = NSWorkspace.shared.frontmostApplication
        // 0 means "nothing is frontmost", which is a real state — the last app
        // quitting produces it, and it is the case notifications would miss.
        let pid = active?.processIdentifier ?? 0
        guard pid != currentAppPid else { return }
        currentAppPid = pid
        delegate?.applicationDidSwitch(to: pid, runningApplication: active)
    }
}
