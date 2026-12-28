// main.swift
// FrameLit

import AppKit
import Foundation

// First, so the log can report how the previous session ended. Disk work runs off the main thread.
DiagnosticLog.shared.startSession()

let application = NSApplication.shared
let delegate = AppDelegate()
application.delegate = delegate
let preferencesDefaults = UserDefaults(suiteName: Preferences.activeSuiteName) ?? .standard
application.setActivationPolicy(DockIconActivationPolicy.policy(
    hideDockIcon: DockIconActivationPolicy.hideDockIconPreference(from: preferencesDefaults)))

MainMenuBuilder.install(delegate: delegate)

application.run()
