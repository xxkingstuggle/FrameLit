// main.swift
// FrameLit

import AppKit
import Foundation

let mainAppBundleIdentifier = "com.xxkingstuggle.FrameLit"
let killLauncherNotification = "FrameLitKillLauncher"

final class LauncherDelegate: NSObject, NSApplicationDelegate {

    func applicationWillFinishLaunching(_ notification: Notification) {
        // The helper must not outlive the app it starts.
        DistributedNotificationCenter.default().addObserver(
            self,
            selector: #selector(handleKill(_:)),
            name: NSNotification.Name(killLauncherNotification),
            object: nil)
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        launchMainApp()
        // If the main app is already running, this helper has done its job.
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) {
            if !Self.isMainAppRunning() {
                // Give the launch a moment; the login item can fire before the
                // session is ready for LaunchServices, then always exit so the
                // helper never lingers even if the kill notification was missed.
                DispatchQueue.main.asyncAfter(deadline: .now() + 4.0) {
                    NSApp.terminate(nil)
                }
            } else {
                NSApp.terminate(nil)
            }
        }
    }

    @objc private func handleKill(_ note: Notification) {
        NSApp.terminate(nil)
    }

    private func launchMainApp() {
        guard let url = NSWorkspace.shared.urlForApplication(
            withBundleIdentifier: mainAppBundleIdentifier) else { return }
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.activates = false
        configuration.arguments = ["--launched-at-login"]
        NSWorkspace.shared.openApplication(at: url, configuration: configuration) { _, _ in }
    }

    private static func isMainAppRunning() -> Bool {
        !NSRunningApplication.runningApplications(
            withBundleIdentifier: mainAppBundleIdentifier).isEmpty
    }
}

let application = NSApplication.shared
let delegate = LauncherDelegate()
application.delegate = delegate
application.setActivationPolicy(.accessory)
application.run()
