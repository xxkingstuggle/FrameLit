// PreferencesConductor.swift
// FrameLit

import AppKit
import Foundation

final class PreferencesConductor {

    private let preferences: Preferences
    private let localStore: UserDefaults
    private let localDomainName: String
    private let remoteStore: NSUbiquitousKeyValueStore
    private let synchronizeRemote: () -> Bool
    private let hasICloudAccount: () -> Bool
    private let recordSyncFailure: (String) -> Void

    private var signInWindow: NSWindow?
    private var syncDirectionWindow: NSWindow?
    private var observer: NSObjectProtocol?
    private var syncStarted = false

    /// The runtime must reconfigure shortcuts, menus and Dock visibility after a pull.
    var onRemotePreferencesChanged: (() -> Void)?
    var onSyncUnavailable: ((String) -> Void)?

    /// Keys that participate in synchronisation, in the shipping app's order.
    static let syncedKeys: [PreferenceKey] = [
        .launchAtLogin, .hideMenuBarIcon, .hideDockIcon, .autoCenterOnFocus,
        .targetAreaAppearance, .targetAreaOutlineWidth,
        .targetAreaOutlineColor, .targetAreaBackgroundColor,
        .paddingAroundWindows, .fitTightlyToScreenEdges, .avoidDockAndMenuBar,
        .preferencesSync, .horizontalCommands, .horizontalExpanded,
        .verticalCommands, .verticalExpanded, .commandGridPresets, .hideRemoveCommandDialog,
        .hideRemoveSegmentDialog, .lastPreferenceSync,
    ]

    init(preferences: Preferences,
         localStore: UserDefaults,
         localDomainName: String = Preferences.activeSuiteName,
         remoteStore: NSUbiquitousKeyValueStore = .default,
         synchronizeRemote: (() -> Bool)? = nil,
         hasICloudAccount: (() -> Bool)? = nil,
         recordSyncFailure: ((String) -> Void)? = nil) {
        self.preferences = preferences
        self.localStore = localStore
        self.localDomainName = localDomainName
        self.remoteStore = remoteStore
        self.synchronizeRemote = synchronizeRemote ?? { remoteStore.synchronize() }
        self.hasICloudAccount = hasICloudAccount ?? { FileManager.default.ubiquityIdentityToken != nil }
        self.recordSyncFailure = recordSyncFailure ?? { reason in
            DiagnosticLog.shared.log(.error, .preferences,
                                     reason == "quota" ? "sync-quota-exceeded" : "sync-unavailable",
                                     ["reason": reason])
        }
    }

    // MARK: Lifecycle

    /// Called when the `preferencesSync` preference turns on.
    ///
    /// Registers the external-change observer first, then calls
    /// `NSUbiquitousKeyValueStore.synchronize()`. When `synchronize()` fails
    /// (for example without the iCloud entitlement), sync is disabled and
    /// reported before checking whether an iCloud account is signed in.
    func startSync() {
        guard !syncStarted else { return }
        observeRemoteChanges()
        guard synchronizeRemote() else {
            NSLog("[error] This app was not built with the proper entitlement requests.")
            failSync(reason: "entitlement")
            return
        }

        syncStarted = true
        // Only now does the account matter.
        guard hasICloudAccount() else {
            showSignIn()
            return
        }

        let remoteKeys = remoteStore.dictionaryRepresentation.keys
            .filter { $0 != NSUbiquitousKeyValueStoreChangeReasonKey }
        let relevant = remoteKeys.filter { key in
            PreferencesConductor.syncedKeys.contains { $0.rawValue == key }
        }

        if relevant.isEmpty {
            NSLog("Remote store was empty. Moving all data from local store to the remote.")
            pushLocalToRemote()
        } else {
            NSLog("Following keys found in remote store: %@.",
                  relevant.sorted().joined(separator: ", "))
            showSyncDirection()
        }

        // Observer is already registered at the top of startSync before synchronize().
        guard syncStarted else { return }
        localStore.set(Date().timeIntervalSince1970,
                       forKey: PreferenceKey.lastPreferenceSync.rawValue)
    }

    func stopSync() {
        if let observer {
            NotificationCenter.default.removeObserver(observer)
        }
        observer = nil
        syncStarted = false
    }

    // MARK: Direction

    private func pushLocalToRemote() {
        var moved: [String] = []
        for key in PreferencesConductor.syncedKeys {
            guard let value = localStore.object(forKey: key.rawValue) else { continue }
            remoteStore.set(value, forKey: key.rawValue)
            moved.append(key.rawValue)
        }
        guard synchronizeRemote() else {
            failSync(reason: "entitlement")
            return
        }
        if !moved.isEmpty {
            NSLog("Data moved to remote store: %@", moved.joined(separator: ", "))
        }
    }

    private func pullRemoteToLocal() {
        var moved: [String] = []
        for key in PreferencesConductor.syncedKeys {
            guard let value = remoteStore.object(forKey: key.rawValue) else { continue }
            localStore.set(value, forKey: key.rawValue)
            moved.append(key.rawValue)
        }
        if !moved.isEmpty {
            NSLog("Data moved to local store: %@", moved.joined(separator: ", "))
        }
        preferences.reloadCommandLists()
        preferences.objectWillChange.send()
        onRemotePreferencesChanged?()
    }

    // MARK: Remote changes

    private func observeRemoteChanges() {
        guard observer == nil else { return }
        observer = NotificationCenter.default.addObserver(
            forName: NSUbiquitousKeyValueStore.didChangeExternallyNotification,
            object: remoteStore,
            queue: .main) { [weak self] note in
                self?.handleRemoteChange(note)
            }
    }

    private func handleRemoteChange(_ note: Notification) {
        // Guard against stale notifications arriving after sync is disabled.
        guard preferences.preferencesSync else { return }
        guard note.userInfo != nil else { return }

        let reason = note.userInfo?[NSUbiquitousKeyValueStoreChangeReasonKey] as? Int ?? -1
        switch reason {
        case NSUbiquitousKeyValueStoreServerChange,
             NSUbiquitousKeyValueStoreInitialSyncChange:
            let keys = note.userInfo?[NSUbiquitousKeyValueStoreChangedKeysKey] as? [String] ?? []
            NSLog("UKVS values on server changed. Updated preferences keys are: %@.",
                  keys.joined(separator: ", "))
            pullRemoteToLocal()
            localStore.set(Date().timeIntervalSince1970,
                           forKey: PreferenceKey.lastPreferenceSync.rawValue)
        case NSUbiquitousKeyValueStoreQuotaViolationChange:
            NSLog("UKVS quota exceeded (1MB).")
            failSync(reason: "quota")
        case NSUbiquitousKeyValueStoreAccountChange:
            // Re-evaluate: the account may have been added or removed.
            stopSync()
            startSync()
        default:
            NSLog("Unknown NSUbiquitousKeyValueStoreChangeReason %ld", reason)
        }
    }

    // MARK: Reset

    /// "All local preferences cleared." — used by the reset sheet.
    func clearLocal() {
        localStore.removePersistentDomain(forName: localDomainName)
        NSLog("All local preferences cleared.")
    }

    /// "All remote preferences cleared."
    func clearRemote() {
        for key in PreferencesConductor.syncedKeys {
            remoteStore.removeObject(forKey: key.rawValue)
        }
        guard synchronizeRemote() else {
            failSync(reason: "entitlement")
            return
        }
        NSLog("All remote preferences cleared.")
    }

    private func failSync(reason: String) {
        recordSyncFailure(reason)
        preferences.preferencesSync = false
        onSyncUnavailable?(reason)
        stopSync()
    }

    // MARK: Windows

    private func showSignIn() {
        if signInWindow == nil {
            signInWindow = PreferencesSignInWindow.make { [weak self] in
                self?.signInWindow = nil
            }
        }
        signInWindow?.center()
        signInWindow?.makeKeyAndOrderFront(nil)
    }

    private func showSyncDirection() {
        guard syncDirectionWindow == nil else { return }
        let window = PreferencesSyncDirectionWindow.make(
            onChoose: { [weak self] direction in
                guard let self else { return }
                switch direction {
                case .fromICloud:    self.pullRemoteToLocal()
                case .fromThisMac:   self.pushLocalToRemote()
                }
                self.syncDirectionWindow?.orderOut(nil)
                self.syncDirectionWindow = nil
            },
            onCancel: { [weak self] in
                self?.syncDirectionWindow?.orderOut(nil)
                self?.syncDirectionWindow = nil
            })
        syncDirectionWindow = window
        window.center()
        window.makeKeyAndOrderFront(nil)
    }
}
