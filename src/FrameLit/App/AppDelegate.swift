// AppDelegate.swift
// FrameLit

import AppKit
import Carbon
import Foundation
import os

private let log = Logger(subsystem: "com.xxkingstuggle.FrameLit", category: "app")

enum DockIconActivationPolicy {
    static func hideDockIconPreference(from defaults: UserDefaults) -> Bool {
        defaults.object(forKey: PreferenceKey.hideDockIcon.rawValue) as? Bool ?? true
    }

    static func policy(hideDockIcon: Bool) -> NSApplication.ActivationPolicy {
        hideDockIcon ? .accessory : .regular
    }

    static func apply(hideDockIcon: Bool,
                      setActivationPolicy: (NSApplication.ActivationPolicy) -> Void) {
        setActivationPolicy(policy(hideDockIcon: hideDockIcon))
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate, SettingsWindowDelegate {

    private(set) lazy var preferences = Preferences(ubiquitousStore: .default)
    private(set) lazy var userBlacklist: UserBlacklist = {
        let blacklist = UserBlacklist(initial: preferences.storedUserBlacklist)
        blacklist.delegate = self
        return blacklist
    }()
    private(set) lazy var blacklist = userBlacklist
    private(set) lazy var applicationFilter = ApplicationFilter(userBlacklist: userBlacklist)

    private(set) lazy var focusObserver = FocusObserver(filter: applicationFilter,
                                                        userBlacklist: userBlacklist)
    private(set) lazy var windowConductor = WindowConductor(preferences: preferences)
    private(set) lazy var autoCenterConductor: AutoCenterConductor = {
        AutoCenterConductor(
            preferences: preferences,
            initiallyArmed: false,
            currentFocusedTarget: { [weak self] in
                guard let self else {
                    return .init(appPID: nil, appIsSupported: false, window: nil)
                }
                return .init(appPID: self.focusObserver.activeApplication?.processIdentifier,
                             appIsSupported: self.focusObserver.currentAppSupported,
                             window: self.focusObserver.targetWindow)
            },
            performCenter: { [weak self] window in
                self?.windowConductor.resizer.autoCenter(window) ?? false
            })
    }()
    private(set) lazy var shortcuts: HotKeyCenter = {
        let center = HotKeyCenter(currentAxisProvider: { [weak self] in
            if let target = self?.focusObserver.targetWindow,
               let screen = WindowResizer.screen(for: target) {
                return HotKeyCenter.axis(isPortrait: screen.isInPortrait)
            }
            let pointer = NSEvent.mouseLocation
            let screen = NSScreen.screens.first { $0.frame.contains(pointer) }
                ?? NSScreen.main
                ?? NSScreen.screens.first
            return HotKeyCenter.axis(isPortrait: screen?.isInPortrait ?? false)
        })
        center.onRegistrationFailures = { [weak self] commands in
            self?.showShortcutRegistrationFailure(commands)
        }
        return center
    }()
    private(set) lazy var statusMenu = StatusMenu(preferences: preferences, appDelegate: self)
    private(set) lazy var launchConductor: LaunchConductor = {
        let conductor = LaunchConductor(preferences: preferences)
        conductor.onLoginItemUpdateFailure = { [weak self] _, error in
            self?.showLoginItemUpdateFailure(error)
        }
        return conductor
    }()
    private(set) lazy var onboardingConductor = OnboardingConductor(preferences: preferences)
    private(set) lazy var reviewConductor = ReviewConductor(preferences: preferences)
    /// Owns the application context graph; constructed before any preference is read.
    private(set) lazy var applicationContext = ApplicationContext(preferences: preferences)

    private(set) lazy var colorPanelManager = ColorPanelManager(preferences: preferences)
    private(set) lazy var preferencesConductor: PreferencesConductor = {
        let conductor = PreferencesConductor(
            preferences: preferences,
            localStore: UserDefaults(suiteName: Preferences.activeSuiteName) ?? .standard,
            localDomainName: Preferences.activeSuiteName)
        conductor.onRemotePreferencesChanged = { [weak self] in
            self?.preferencesDidChange()
        }
        conductor.onSyncUnavailable = { [weak self] reason in
            self?.showSyncUnavailable(reason: reason)
        }
        return conductor
    }()

    private var settingsWindowController: SettingsWindowController?
    private var aboutWindow: NSWindow?
    private var authorizationWindow: NSWindow?
    private var accessibilityPermissionWasGranted = false
    private var accessibilityChangeObserver: NSObjectProtocol?
    private var terminatedAppObserver: NSObjectProtocol?

    deinit {
        if let accessibilityChangeObserver {
            DistributedNotificationCenter.default().removeObserver(accessibilityChangeObserver)
        }
        if let terminatedAppObserver {
            NSWorkspace.shared.notificationCenter.removeObserver(terminatedAppObserver)
        }
    }

    // MARK: Lifecycle

    func applicationDidFinishLaunching(_ notification: Notification) {
        // Construct the application context first, then register default
        // preferences before reading any stored configuration.
        _ = applicationContext
        log.debug("Application did finish launching.")
        accessibilityPermissionWasGranted = AXPermission.isGranted
        DiagnosticLog.shared.log(.info, .lifecycle, "launch-finished",
                                 ["accessibility": accessibilityPermissionWasGranted ? "trusted" : "untrusted"])

        // Everything below reads preferences, so defaults must be in place first.
        preferences.registerDefaults()
        applyDockIconPreference()

        shortcuts.onTrigger = { [weak self] command, axis in
            log.debug("Shortcut fired: \(command.id.uuidString, privacy: .public) (\(axis.rawValue, privacy: .public))")
            self?.execute(command)
        }

        focusObserver.onChange = { [weak self] _ in
            guard let self else { return }
            self.windowConductor.maintainStayOnTop()
            let frontmostPID = self.focusObserver.activeApplication?.processIdentifier
            let ownPID = ProcessInfo.processInfo.processIdentifier
            self.shortcuts.setSuspended(HotKeyCenter.shouldSuspend(
                frontmostPID: frontmostPID,
                ownPID: ownPID))
            self.shortcuts.refreshAxisForCurrentScreen()
            self.autoCenterConductor.handleFocusUpdate(
                appPID: frontmostPID,
                appIsSupported: self.focusObserver.currentAppSupported,
                window: self.focusObserver.targetWindow)
        }

        accessibilityChangeObserver = DistributedNotificationCenter.default().addObserver(
            forName: AccessibilityManager.accessibilityChangeNotification,
            object: nil,
            queue: .main) { [weak self] _ in
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { [weak self] in
                    self?.refreshAfterAccessibilityPermissionChange()
                }
            }

        terminatedAppObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didTerminateApplicationNotification,
            object: nil,
            queue: .main) { [weak self] notification in
                guard let app = notification.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication else {
                    return
                }
                self?.windowConductor.forgetWindows(forPID: app.processIdentifier)
            }

        Self.migratePreferencesBeforeShortcutRegistration(
            preferences: preferences,
            defaults: UserDefaults(suiteName: Preferences.activeSuiteName) ?? .standard) { [weak self] in
                self?.reloadShortcuts()
            }

        focusObserver.refresh()
        autoCenterConductor.seedInitialFocus(
            appPID: focusObserver.activeApplication?.processIdentifier,
            window: focusObserver.targetWindow)

        statusMenu.install()
        if !preferences.hideMenuBarIcon {
            statusMenu.rebuild()
        }

        launchConductor.handleLaunch()

        if preferences.preferencesSync {
            preferencesConductor.startSync()
        } else {
            // Turning sync off drops the observer rather than leaving it idle.
            preferencesConductor.stopSync()
        }

        // Defer the welcome window until launch setup has finished.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self] in
            self?.onboardingConductor.startIfNeeded()
        }

        if AXPermission.isGranted == false {
            showAuthorization()
        }

        // Verification hook: lets a build be launched straight into a window
        // without synthesising input events, which is how the reconstruction is
        // compared against the original. Documented in docs/VERIFICATION.md.
        // Open the settings window by itself on a fresh install, or when the
        // settingsWindowAutoOpen flag asks for it. `settingsOpened` is what
        // records that this has happened, so the window is not forced open on
        // every subsequent launch.
        let settingsOpened = UserDefaults(suiteName: Preferences.activeSuiteName)?
            .bool(forKey: PreferenceKey.settingsOpened.rawValue) ?? false
        let appleEvent = Self.currentOpenAppleEventInfo()
        let isLoginItem = Self.isLoginItemLaunch(appleEventPropData: appleEvent?.propData)
        let isInteractiveAppleEvent = Self.isInteractiveLaunchAppleEvent(
            eventClass: appleEvent?.eventClass,
            eventID: appleEvent?.eventID,
            propData: appleEvent?.propData)
        if Self.shouldOpenSettingsOnLaunch(
            autoOpenFlag: Foggles.isEnabled("settingsWindowAutoOpen"),
            settingsOpened: settingsOpened,
            freshStart: preferences.freshStart,
            hideMenuBarIcon: preferences.hideMenuBarIcon,
            isLoginItem: isLoginItem,
            isInteractiveAppleEvent: isInteractiveAppleEvent,
            environment: ProcessInfo.processInfo.environment) {
            showSettings()
        }
        if ProcessInfo.processInfo.environment["FRAMELIT_OPEN_ABOUT"] == "1" {
            showAbout()
        }
        // Run one command by its localisation key, for side-by-side geometry
        // verification without synthesising keystrokes.
        if let key = ProcessInfo.processInfo.environment["FRAMELIT_RUN_COMMAND"] {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { [weak self] in
                guard let self else { return }
                let all = self.preferences.horizontalCommands + self.preferences.verticalCommands
                if let command = all.first(where: { $0.name == key }) {
                    NSLog("Running command %@ from launch hook", key)
                    // Target a specific window by app name when the harness
                    // asks for one, so verification does not depend on focus.
                    if let targetName = ProcessInfo.processInfo.environment["FRAMELIT_TARGET_APP"],
                       let app = NSWorkspace.shared.runningApplications.first(where: {
                           $0.localizedName == targetName
                       }) {
                        let axApp = AXElement(handle: AXUIElementCreateApplication(app.processIdentifier))
                        if let raw = axApp.copyAttribute(kAXMainWindowAttribute),
                           CFGetTypeID(raw) == AXUIElementGetTypeID() {
                            let window = AXWindow(handle: raw as! AXUIElement)
                            log.debug("Executing launch-hook command \(command.id.uuidString, privacy: .public)")
                            self.windowConductor.resizer.execute(command, on: window)
                            return
                        }
                        log.debug("Launch-hook target app had no main window")
                    }
                    self.execute(command)
                } else {
                    log.debug("Launch hook found no matching command")
                }
            }
        }
    }

    /// Applies stored shortcut migration immediately before the runtime loads
    /// commands into Carbon. The ordering is part of the app's launch contract.
    static func migratePreferencesBeforeShortcutRegistration(
        preferences: Preferences,
        defaults: UserDefaults,
        registerShortcuts: () -> Void
    ) {
        PreferenceMigration.migrateIfNeeded(preferences: preferences, defaults: defaults)
        registerShortcuts()
    }

    static let launchedAtLoginArgument = "--launched-at-login"

    static func currentOpenAppleEventInfo() -> (eventClass: AEEventClass, eventID: AEEventID, propData: OSType?)? {
        guard let event = NSAppleEventManager.shared().currentAppleEvent else { return nil }
        let propData = event.paramDescriptor(forKeyword: AEKeyword(keyAEPropData))?.enumCodeValue
        return (event.eventClass, event.eventID, propData)
    }

    static func isLoginItemLaunch(
        arguments: [String] = CommandLine.arguments,
        appleEventPropData: OSType? = currentOpenAppleEventInfo()?.propData
    ) -> Bool {
        arguments.contains(launchedAtLoginArgument)
            || appleEventPropData == OSType(keyAELaunchedAsLogInItem)
    }

    static func isInteractiveLaunchAppleEvent(
        eventClass: AEEventClass?,
        eventID: AEEventID?,
        propData: OSType?
    ) -> Bool {
        guard eventClass == AEEventClass(kCoreEventClass),
              eventID == AEEventID(kAEOpenApplication) || eventID == AEEventID(kAEReopenApplication) else {
            return false
        }
        return propData != OSType(keyAELaunchedAsLogInItem)
    }

    static func shouldOpenSettingsOnLaunch(
        autoOpenFlag: Bool,
        settingsOpened: Bool,
        freshStart: Bool,
        hideMenuBarIcon: Bool,
        isLoginItem: Bool,
        isInteractiveAppleEvent: Bool,
        environment: [String: String]
    ) -> Bool {
        if autoOpenFlag || (!settingsOpened && freshStart) || environment["FRAMELIT_OPEN_SETTINGS"] == "1" {
            return true
        }
        if environment["FRAMELIT_RUN_COMMAND"] != nil || environment["FRAMELIT_OPEN_ABOUT"] == "1" {
            return false
        }
        if isLoginItem {
            return false
        }
        return isInteractiveAppleEvent || hideMenuBarIcon
    }

    /// Always open or raise the settings window when the user reopens the app
    /// from Finder, Applications, Launchpad, Spotlight, or the Dock.
    func applicationShouldHandleReopen(_ sender: NSApplication,
                                       hasVisibleWindows flag: Bool) -> Bool {
        applyDockIconPreference()
        if Self.shouldOpenSettingsOnReopen(hideMenuBarIcon: preferences.hideMenuBarIcon,
                                           hasVisibleWindows: flag) {
            showSettings()
            return true
        }
        return flag
    }

    static func shouldOpenSettingsOnReopen(hideMenuBarIcon: Bool,
                                           hasVisibleWindows: Bool) -> Bool {
        _ = hideMenuBarIcon
        _ = hasVisibleWindows
        return true
    }

    static func presentWindow(_ window: NSWindow?,
                              activateApp: () -> Void = {
                                  NSRunningApplication.current.unhide()
                                  NSApp.unhide(nil)
                                  NSApp.activate()
                              }) {
        activateApp()
        if let window, window.isMiniaturized {
            window.deminiaturize(nil)
        }
        window?.makeKeyAndOrderFront(nil)
        window?.orderFrontRegardless()
    }

    /// Shared special-command route used by shortcut and menu entry points.
    /// Returns true once Settings has been handled.
    static func routeSettingsCommand(_ command: CommandSpec,
                                     showSettings: () -> Void) -> Bool {
        guard command.isSpecial, command.specialType == .settings else { return false }
        showSettings()
        return true
    }

    func applicationWillTerminate(_ notification: Notification) {
        DiagnosticLog.shared.log(.info, .lifecycle, "terminate-begin")
        if let accessibilityChangeObserver {
            DistributedNotificationCenter.default().removeObserver(accessibilityChangeObserver)
            self.accessibilityChangeObserver = nil
        }
        if let terminatedAppObserver {
            NSWorkspace.shared.notificationCenter.removeObserver(terminatedAppObserver)
            self.terminatedAppObserver = nil
        }
        shortcuts.unregisterAll()
        autoCenterConductor.stop()
        statusMenu.uninstall()
        preferencesConductor.stopSync()
        preferences.saveCommands()
        DiagnosticLog.shared.endSession()
    }

    func applicationSupportsSecureRestorableState(_ app: NSApplication) -> Bool {
        true
    }

    func applicationDidBecomeActive(_ notification: Notification) {
        autoCenterConductor.noteOwnApplicationBecameActive()
        refreshAfterAccessibilityPermissionChange()
    }

    func applicationDidResignActive(_ notification: Notification) {
        focusObserver.schedulePostActivationRefreshes()
    }

    private func refreshAfterAccessibilityPermissionChange() {
        let wasGranted = accessibilityPermissionWasGranted
        let isGranted = AXPermission.isGranted
        accessibilityPermissionWasGranted = isGranted
        Self.resumeFeaturesAfterAccessibilityGrant(previouslyGranted: wasGranted,
                                                    currentlyGranted: isGranted) { [weak self] in
            guard let self else { return }
            self.focusObserver.refresh()
            self.preferencesDidChange()
        }
    }

    /// Testable lifecycle decision used when returning from System Settings.
    /// It does not mutate preferences; the supplied refresh owns that work.
    static func resumeFeaturesAfterAccessibilityGrant(previouslyGranted: Bool,
                                                       currentlyGranted: Bool,
                                                       refreshRuntime: () -> Void) {
        guard !previouslyGranted, currentlyGranted else { return }
        refreshRuntime()
    }

    /// Preferences reset clears the persisted blacklist as well as the running
    /// model. Refresh focus immediately so the just-unblocked app can become a
    /// target without requiring a restart or an app switch.
    static func restoreBlacklistAfterPreferencesReset(_ identifiers: [String],
                                                       into blacklist: UserBlacklist,
                                                       refreshFocus: () -> Void) {
        blacklist.restore(identifiers)
        refreshFocus()
    }

    // MARK: Command execution

    func execute(_ command: CommandSpec) {
        // Sanitized identity only: UUID + enum values, never the (user-editable) name or the window title.
        let identity = ["id": command.id.uuidString, "category": command.category.rawValue,
                        "special": command.specialType?.rawValue ?? "none", "axis": command.axis.rawValue]
        let diagnostics = DiagnosticLog.shared
        diagnostics.log(.info, .command, "command-begin", identity)
        if Self.routeSettingsCommand(command, showSettings: showSettings) {
            diagnostics.log(.info, .command, "command-end", identity.merging(["result": "ok"]) { $1 })
            return
        }
        guard AXPermission.isGranted else {
            NSLog("Execute refused: accessibility not granted")
            diagnostics.log(.warning, .command, "command-refused", identity.merging(["reason": "accessibility-untrusted"]) { $1 })
            showAuthorization()
            return
        }
        autoCenterConductor.beginExplicitCommand()
        var appliedWindow: AXWindow?
        defer { autoCenterConductor.endExplicitCommand(appliedTo: appliedWindow) }
        focusObserver.refresh()
        guard let window = focusObserver.currentTarget() else {
            NSLog("Execute: no target window")
            diagnostics.log(.warning, .command, "command-error", identity.merging(["reason": "no-target-window"]) { $1 })
            return
        }
        log.debug("Execute command \(command.id.uuidString, privacy: .public)")
        guard windowConductor.resizer.execute(command, on: window) else {
            NSLog("Execute failed: the command or AX window write was not accepted")
            diagnostics.log(.error, .command, "command-error", identity.merging(["reason": "ax-write-rejected"]) { $1 })
            return
        }
        appliedWindow = window
        diagnostics.log(.info, .command, "command-end", identity.merging(["result": "ok"]) { $1 })

        if AppProperties.reviewEnabled {
            reviewConductor.recordCommandApplied()
        }
    }

    func reloadShortcuts() {
        shortcuts.register(horizontal: preferences.horizontalCommands,
                           vertical: preferences.verticalCommands)
    }

    // MARK: Windows

    func showSettings() {
        applyDockIconPreference()
        DiagnosticLog.shared.log(.info, .settings, "settings-open",
                                 ["created": String(settingsWindowController == nil)])
        if settingsWindowController == nil {
            settingsWindowController = SettingsWindowController(preferences: preferences,
                                                                delegate: self)
        }
        settingsWindowController?.showWindow(nil)
        UserDefaults(suiteName: Preferences.activeSuiteName)?
            .set(true, forKey: PreferenceKey.settingsOpened.rawValue)
        Self.presentWindow(settingsWindowController?.window)
    }

    func settingsDidClose() {
        DiagnosticLog.shared.log(.info, .settings, "settings-close")
        settingsWindowController = nil
        applyDockIconPreference()
    }

    func showAbout() {
        applyDockIconPreference()
        if aboutWindow == nil {
            let window = AboutWindow.make(delegate: self)
            window.onClose = { [weak self] in
                self?.aboutWindow = nil
            }
            aboutWindow = window
        }
        aboutWindow?.center()
        Self.presentWindow(aboutWindow)
    }

    func showAuthorization() {
        applyDockIconPreference()
        DiagnosticLog.shared.log(.info, .settings, "authorization-window-open",
                                 ["accessibility": AXPermission.isGranted ? "trusted" : "untrusted"],
                                 rateKey: "authorization-window-open", minInterval: 5)
        if authorizationWindow == nil {
            let window = AuthorizationWindow.make { [weak self] in
                self?.authorizationWindow = nil
                self?.refreshAfterAccessibilityPermissionChange()
            }
            window.onClose = { [weak self] in
                self?.authorizationWindow = nil
            }
            authorizationWindow = window
        }
        authorizationWindow?.center()
        Self.presentWindow(authorizationWindow)
    }

    private func showSyncUnavailable(reason: String) {
        let messageKey = reason == "quota"
            ? "runtime:syncUnavailable.message.quota"
            : "runtime:syncUnavailable.message.entitlement"
        showRuntimeAlert(title: "runtime:syncUnavailable.title",
                         message: Localization.string(messageKey))
    }

    private func showLoginItemUpdateFailure(_ error: Error) {
        let message = String(format: Localization.string("runtime:loginItemUpdateFailed.message"),
                             error.localizedDescription)
        showRuntimeAlert(title: "runtime:loginItemUpdateFailed.title", message: message)
    }

    private func showShortcutRegistrationFailure(_ commands: [CommandSpec]) {
        let names = commands.map(\.displayName).joined(separator: ", ")
        let message = String(format: Localization.string("runtime:shortcutUnavailable.message"), names)
        showRuntimeAlert(title: "runtime:shortcutUnavailable.title", message: message)
    }

    private func showRuntimeAlert(title: String, message: String) {
        DispatchQueue.main.async {
            let alert = NSAlert()
            alert.messageText = Localization.string(title)
            alert.informativeText = message
            alert.addButton(withTitle: Localization.string("runtime:alert.button.ok"))
            if let parent = NSApp.keyWindow {
                alert.beginSheetModal(for: parent)
            } else {
                alert.runModal()
            }
        }
    }

    /// Reveal the diagnostic log folder in Finder (the active log file when it exists).
    func openDiagnosticLog() {
        let diagnostics = DiagnosticLog.shared
        diagnostics.log(.info, .menu, "open-diagnostic-log")
        diagnostics.flush(timeout: 1)
        let file = diagnostics.activeFileURL
        if FileManager.default.fileExists(atPath: file.path) {
            NSWorkspace.shared.activateFileViewerSelecting([file])
        } else {
            try? FileManager.default.createDirectory(at: diagnostics.directoryURL,
                                                     withIntermediateDirectories: true,
                                                     attributes: [.posixPermissions: 0o700])
            NSWorkspace.shared.open(diagnostics.directoryURL)
        }
    }

    func openHelp() {
        if let url = AppProperties.helpURL {
            NSWorkspace.shared.open(url)
        }
    }

    // MARK: Settings actions

    func preferencesDidChange() {
        // Event only; preference names and values are never logged.
        DiagnosticLog.shared.log(.info, .preferences, "preferences-changed",
                                 rateKey: "preferences-changed", minInterval: 2)
        reloadShortcuts()
        preferences.saveCommands()
        applyDockIconPreference()
        autoCenterConductor.handlePreferenceChanged()

        if preferences.hideMenuBarIcon {
            statusMenu.uninstall()
        } else {
            statusMenu.install()
            statusMenu.rebuild()
        }
        if !Preferences.isUsingIsolatedSuite {
            launchConductor.applyLoginItemPreference()
        }

        // Sync follows the preference both ways.
        if preferences.preferencesSync {
            preferencesConductor.startSync()
        } else {
            preferencesConductor.stopSync()
        }

    }

    /// A committed command-name edit only affects the status-menu labels. The
    /// editor has already persisted the command, so avoid re-registering
    /// shortcuts and restarting preference sync for this presentation update.
    func commandNameDidChange() {
        guard !preferences.hideMenuBarIcon else { return }
        statusMenu.rebuild()
    }

    func toggleAutoCenterFocusedWindow() {
        preferences.autoCenterOnFocus.toggle()
        preferencesDidChange()
        if preferences.autoCenterOnFocus {
            focusObserver.refresh()
            autoCenterConductor.centerCurrentTargetImmediately()
        }
    }

    private func applyDockIconPreference() {
        DockIconActivationPolicy.apply(hideDockIcon: preferences.hideDockIcon) {
            NSApp.setActivationPolicy($0)
        }
    }

    func resetDefaults(_ scope: Preferences.ResetScope) {
        DiagnosticLog.shared.log(.warning, .preferences, "preferences-reset", ["scope": "\(scope)"])
        preferences.reset(scope)
        Self.restoreBlacklistAfterPreferencesReset(preferences.storedUserBlacklist,
                                                    into: userBlacklist) { [weak self] in
            self?.focusObserver.refresh()
        }
        preferencesDidChange()
        NSLog("Preferences reset to defaults.")
    }
}

// MARK: - UserBlacklistDelegate

extension AppDelegate: UserBlacklistDelegate, StatusMenuActionHandler {
    /// The blacklist itself holds no storage, so the delegate persists it —
    /// this is the layer the shipping app's `UserAppBlacklist` key belongs to.
    func didChangeList(_ blacklist: UserBlacklist) {
        preferences.storedUserBlacklist = blacklist.snapshot()
        statusMenu.rebuild()
    }
}
