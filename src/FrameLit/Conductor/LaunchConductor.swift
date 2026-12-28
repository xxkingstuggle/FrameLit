// LaunchConductor.swift
// FrameLit

import AppKit
import Foundation
import os
import ServiceManagement

private let log = Logger(subsystem: "com.xxkingstuggle.FrameLit", category: "launch")

final class LaunchConductor {

    private let preferences: Preferences
    private let launchDefaults: UserDefaults
    private let launchDefaultsDomainName: String
    private let terminateLegacyLauncher: (() -> Void)?
    private var launchAtLoginWindow: LaunchAtLoginWindow?
    private let injectedLoginItemIsRegistered: (() -> Bool)?
    private let injectedLoginItemUpdate: (((Bool) throws -> Void))?
    private let recordLoginItemFailure: (Error, Bool) -> Void
    var onLoginItemUpdateFailure: ((Bool, Error) -> Void)?

    /// Mirrors `LaunchConductor.launchCounterThreshold`.
    static let launchCounterThreshold = 5

    init(preferences: Preferences,
         defaults: UserDefaults? = nil,
         defaultsDomainName: String = Preferences.activeSuiteName,
         terminateLegacyLauncher: (() -> Void)? = nil,
         isLoginItemRegistered: (() -> Bool)? = nil,
         updateLoginItem: (((Bool) throws -> Void))? = nil,
         recordLoginItemFailure: ((Error, Bool) -> Void)? = nil) {
        self.preferences = preferences
        self.launchDefaults = defaults
            ?? UserDefaults(suiteName: Preferences.activeSuiteName)
            ?? .standard
        self.launchDefaultsDomainName = defaultsDomainName
        self.terminateLegacyLauncher = terminateLegacyLauncher
        self.injectedLoginItemIsRegistered = isLoginItemRegistered
        self.injectedLoginItemUpdate = updateLoginItem
        self.recordLoginItemFailure = recordLoginItemFailure ?? { error, wanted in
            DiagnosticLog.shared.log(.error, .settings, "login-item-update-failed",
                                     ["error": DiagnosticLog.describe(error), "wanted": String(wanted)])
        }
    }

    // MARK: Launch bookkeeping

    func handleLaunch() {
        if let terminateLegacyLauncher {
            terminateLegacyLauncher()
        } else {
            killLauncherIfRunning()
        }

        let count = Self.incrementLaunchCount(in: launchDefaults)
        log.debug("This is the \(count). the app has launched.")

        if !Preferences.isUsingIsolatedSuite {
            applyLoginItemPreference()
        }

        // Offer the login item after a few launches, matching
        // "This is the %ld. the app has launched." against the threshold.
        if count == Self.launchCounterThreshold, offerLaunchAtLoginIfNeeded() {
            return
        }
    }

    /// Show "Stay Organized" when the preference has never been answered.
    /// Returns true when the window was presented.
    @discardableResult
    func offerLaunchAtLoginIfNeeded() -> Bool {
        guard launchAtLoginWindow == nil else { return false }
        guard Self.shouldOfferLaunchAtLogin(defaults: launchDefaults,
                                            domainName: launchDefaultsDomainName) else {
            return false
        }

        let window = LaunchAtLoginWindow.make(
            onAnswer: { [weak self] answer in
                guard let self else { return }
                switch answer {
                case .addToLoginItems:
                    self.preferences.launchAtLogin = true
                    self.applyLoginItemPreference()
                case .dontAsk:
                    self.preferences.launchAtLogin = false
                }
                self.launchAtLoginWindow?.orderOut(nil)
                self.launchAtLoginWindow = nil
            },
            onClose: { [weak self] in
                self?.launchAtLoginWindow = nil
            })
        launchAtLoginWindow = window
        window.center()
        window.makeKeyAndOrderFront(nil)
        return true
    }

    /// Whether the user has explicitly answered the login-item prompt.
    ///
    /// Kept separate from `object(forKey:)` so the decision can be exercised
    /// against a temporary defaults domain without presenting a real window.
    static func shouldOfferLaunchAtLogin(defaults: UserDefaults?, domainName: String) -> Bool {
        defaults?.persistentDomain(forName: domainName)?[PreferenceKey.launchAtLogin.rawValue] == nil
    }

    /// Increment the app-owned launch counter in its preference domain. Kept
    /// injectable so reset and prompt-threshold behavior can be tested without
    /// changing the user's global defaults.
    @discardableResult
    static func incrementLaunchCount(in defaults: UserDefaults) -> Int {
        let count = defaults.integer(forKey: PreferenceKey.launchCounter.rawValue) + 1
        defaults.set(count, forKey: PreferenceKey.launchCounter.rawValue)
        return count
    }

    /// Mirrors "Killing previous instance of launcher."
    private func killLauncherIfRunning() {
        let launcherID = "com.xxkingstuggle.FrameLit.launcher"
        let running = NSRunningApplication.runningApplications(withBundleIdentifier: launcherID)
        guard !running.isEmpty else { return }
        log.debug("Killing previous instance of launcher.")
        running.forEach { $0.terminate() }
    }

    // MARK: Login item

    func applyLoginItemPreference() {
        if let isRegistered = injectedLoginItemIsRegistered,
           let update = injectedLoginItemUpdate {
            reconcileLoginItem(wanted: preferences.launchAtLogin,
                               registered: isRegistered(), update: update)
            return
        }
        if #available(macOS 13.0, *) {
            log.debug("Using new (macOS >= 14) launch on login flow.")
            migrateLegacyLoginItem()
            applyServiceManagement()
        } else {
            log.debug("Using old (macOS < 14) launch on login flow.")
        }
    }

    /// Detect a login item registered with the pre-macOS-13 plist list.
    /// There is no public API to remove entries from that list, so migration
    /// only records intent once when the user has not answered yet.
    private func migrateLegacyLoginItem() {
        guard !Preferences.isUsingIsolatedSuite else { return }
        let legacySuite = "com.apple.loginitems"
        guard let legacy = UserDefaults(suiteName: legacySuite) else {
            NSLog("Was trying to migrate the launch on login but the items were missing.")
            return
        }
        let list = legacy.stringArray(forKey: "com.apple.loginitems.list") ?? []
        let defaults = UserDefaults(suiteName: Preferences.activeSuiteName) ?? .standard
        _ = Self.migrateLegacyLoginItem(list,
                                        preferences: preferences,
                                        defaults: defaults,
                                        domainName: Preferences.activeSuiteName)
    }

    /// Import the old login-item intent once. The deprecated list is read-only:
    /// ServiceManagement has no public API for deleting another app's legacy
    /// entry, so do not claim it was removed or let it override a later opt-out.
    @discardableResult
    static func migrateLegacyLoginItem(_ identifiers: [String],
                                       preferences: Preferences,
                                       defaults: UserDefaults,
                                       domainName: String) -> Bool {
        let migrationKey = PreferenceKey.legacyLoginItemMigrationComplete.rawValue
        guard !defaults.bool(forKey: migrationKey) else { return false }

        let present = containsLegacyLoginItem(identifiers)
        if present {
            let persistentValues = defaults.persistentDomain(forName: domainName)
            let hasExplicitChoice = persistentValues?[PreferenceKey.launchAtLogin.rawValue] != nil
            if !hasExplicitChoice {
                preferences.launchAtLogin = true
            }
            NSLog("Found a legacy FrameLift login item. The public ServiceManagement API cannot remove that entry; the FrameLit login-item preference was migrated only when the user had not answered it.")
        } else {
            NSLog("Was trying to migrate the launch on login but the items were missing.")
        }
        defaults.set(true, forKey: migrationKey)
        return present
    }

    static func containsLegacyLoginItem(_ identifiers: [String]) -> Bool {
        let legacyIDs = [AppIdentity.legacyBundleIdentifier,
                         "\(AppIdentity.legacyBundleIdentifier).launcher"]
        return identifiers.contains { identifier in
            legacyIDs.contains { identifier.contains($0) }
        }
    }

    @available(macOS 13.0, *)
    private func applyServiceManagement() {
        let service = SMAppService.mainApp
        reconcileLoginItem(wanted: preferences.launchAtLogin,
                           registered: service.status == .enabled) { wanted in
            if wanted {
                try service.register()
            } else {
                try service.unregister()
            }
        }
    }

    private func reconcileLoginItem(wanted: Bool,
                                    registered: Bool,
                                    update: (Bool) throws -> Void) {
        guard wanted != registered else { return }
        do {
            try update(wanted)
            log.debug("Service manager login item for [\(Bundle.main.bundleIdentifier ?? "?", privacy: .public)] \(wanted ? "registered" : "unregistered", privacy: .public).")
        } catch {
            log.error("Login item update failed: \(error.localizedDescription, privacy: .public)")
            recordLoginItemFailure(error, wanted)
            preferences.launchAtLogin = registered
            onLoginItemUpdateFailure?(wanted, error)
        }
    }
}
