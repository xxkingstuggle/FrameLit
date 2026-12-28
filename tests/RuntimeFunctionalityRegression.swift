import AppKit
import Carbon
import Foundation

@main
enum RuntimeFunctionalityRegression {
    static func main() {
        var failures = 0
        var checks = 0

        func check(_ condition: Bool, _ message: String) {
            checks += 1
            print("\(condition ? "PASS" : "FAIL") \(message)")
            if !condition { failures += 1 }
        }

        func body(of declaration: String, in source: String) -> String? {
            guard let declarationRange = source.range(of: declaration),
                  let openingBrace = source[declarationRange.lowerBound...].firstIndex(of: "{") else {
                return nil
            }
            var depth = 0
            var index = openingBrace
            while index < source.endIndex {
                if source[index] == "{" {
                    depth += 1
                } else if source[index] == "}" {
                    depth -= 1
                    if depth == 0 {
                        let bodyStart = source.index(after: openingBrace)
                        return String(source[bodyStart..<index])
                    }
                }
                source.formIndex(after: &index)
            }
            return nil
        }

        func makeStore() -> (String, UserDefaults) {
            let suite = "com.xxkingstuggle.FrameLit.RuntimeRegression.\(UUID().uuidString)"
            let store = UserDefaults(suiteName: suite)!
            store.removePersistentDomain(forName: suite)
            return (suite, store)
        }

        let (preferenceSuite, preferenceDefaults) = makeStore()
        defer { preferenceDefaults.removePersistentDomain(forName: preferenceSuite) }
        // Simulate a persisted value from an earlier build without introducing
        // the deleted feature back into the active PreferenceKey surface.
        preferenceDefaults.set(true, forKey: "highlightActivationAreas")
        let preferences = Preferences(defaults: preferenceDefaults)

        // The blue target overlays have been removed, including the drag
        // preview, command flash and panel/timer ownership. Persisted legacy
        // appearance settings cannot re-enable a removed runtime conductor.
        let delegatePropertyNames = Mirror(reflecting: AppDelegate()).children.compactMap(\.label)
        check(delegatePropertyNames.allSatisfy {
            !$0.localizedCaseInsensitiveContains("highlightConductor")
        }, "application runtime no longer owns a target-overlay conductor")

        let removedPreferenceKeys: Set<String> = [
            "highlightActivationAreas", "activationAreaAppearance",
            "activationAreaBackgroundColor", "activationAreaOutlineColor",
            "activationAreaOutlineWidth", "showGreenButtonMenu", "greenButtonDelay",
            "greenButtonMenuAppearance", "greenButtonMenuModifier",
        ]
        check(PreferenceKey.allCases.allSatisfy { !removedPreferenceKeys.contains($0.rawValue) },
              "removed overlay and green-button settings are absent from the active preference model")
        check(PreferencesConductor.syncedKeys.allSatisfy {
            !removedPreferenceKeys.contains($0.rawValue)
        }, "removed feature settings no longer participate in synchronization")
        let appDelegateStoredProperties = Mirror(reflecting: AppDelegate()).children
            .compactMap(\.label)
        check(appDelegateStoredProperties.allSatisfy {
            !$0.localizedCaseInsensitiveContains("greenButton")
        }, "application runtime no longer owns a green-button event-tap conductor")

        check(preferences.hideDockIcon,
              "the Dock icon is hidden by default for a fresh preference store")
        check(DockIconActivationPolicy.hideDockIconPreference(from: preferenceDefaults),
              "launch policy defaults to hiding the Dock icon when no value is saved")
        var selectedActivationPolicy: NSApplication.ActivationPolicy?
        DockIconActivationPolicy.apply(hideDockIcon: preferences.hideDockIcon) {
            selectedActivationPolicy = $0
        }
        check(selectedActivationPolicy == .accessory,
              "the hide-Dock preference selects accessory activation policy")
        preferences.hideDockIcon = false
        check(!DockIconActivationPolicy.hideDockIconPreference(from: preferenceDefaults),
              "launch policy reads a saved request to show the Dock icon")
        DockIconActivationPolicy.apply(hideDockIcon: preferences.hideDockIcon) {
            selectedActivationPolicy = $0
        }
        check(selectedActivationPolicy == .regular,
              "showing the Dock icon selects regular activation policy")

        let appSource = (try? String(contentsOfFile: "src/FrameLit/App/AppDelegate.swift",
                                     encoding: .utf8)) ?? ""
        let startupSource = (try? String(contentsOfFile: "src/FrameLit/App/main.swift",
                                         encoding: .utf8)) ?? ""
        check(startupSource.contains("DockIconActivationPolicy.hideDockIconPreference")
              && startupSource.contains("DockIconActivationPolicy.policy"),
              "initial activation policy is selected from the saved preference before the app runs")
        for lifecycleEntry in ["func applicationDidFinishLaunching", "func applicationShouldHandleReopen",
                               "func showSettings()", "func settingsDidClose()",
                               "func preferencesDidChange()"] {
            check(body(of: lifecycleEntry, in: appSource)?.contains("applyDockIconPreference()") == true,
                  "\(lifecycleEntry) reapplies the saved Dock policy")
        }
        let onboardingSource = (try? String(contentsOfFile: "src/FrameLit/UI/Windows/OnboardingWindow.swift",
                                            encoding: .utf8)) ?? ""
        for onboardingEntry in ["func show()", "private func resetOnboardingState()"] {
            check(body(of: onboardingEntry, in: onboardingSource)?.contains("applyDockIconPreference()") == true,
                  "onboarding \(onboardingEntry) preserves the saved Dock policy")
        }

        preferences.setValue(TargetAreaAppearance.inverse.rawValue, for: .targetAreaAppearance)
        check(preferenceDefaults.string(forKey: PreferenceKey.targetAreaAppearance.rawValue) == "inverse",
              "legacy target-area appearance data remains readable for compatibility")
        check(preferences.targetAreaAppearance == .inverse,
              "typed legacy target-area access reads compatible stored values")
        if let legacyCommand = preferences.horizontalCommands.first(where: {
            $0.visibleInGreenButtonMenu != nil
        }), let encoded = try? JSONEncoder().encode(legacyCommand),
           let decoded = try? JSONDecoder().decode(CommandSpec.self, from: encoded) {
            check(decoded.visibleInGreenButtonMenu == legacyCommand.visibleInGreenButtonMenu,
                  "legacy command visibility metadata remains Codable for data compatibility")
        } else {
            check(false, "bundled commands retain the legacy visibility field for compatibility")
        }
        check(preferenceDefaults.object(forKey: AppIdentity.migrationKey) == nil,
              "injected preference stores do not run production identity migration")
        check(Preferences.suiteName == AppIdentity.bundleIdentifier,
              "runtime preference store uses the FrameLit identity")

        let (colorSuite, colorDefaults) = makeStore()
        defer { colorDefaults.removePersistentDomain(forName: colorSuite) }
        let colorPreferences = Preferences(defaults: colorDefaults)
        let testColorPanel = NSColorPanel()
        let colorManager = ColorPanelManager(preferences: colorPreferences,
                                             panel: testColorPanel,
                                             presentPanel: { _ in })
        var colorCallback: (ColorPanelManager.Picker, NSColor)?
        colorManager.show(.targetBackground, current: .black) { picker, color in
            colorCallback = (picker, color)
        }
        let editedColor = NSColor(calibratedRed: 0.25, green: 0.5, blue: 0.75, alpha: 0.8)
        testColorPanel.color = editedColor
        let colorActionDelivered = NSApplication.shared.sendAction(
            #selector(ColorPanelManager.colorChanged(_:)), to: colorManager, from: testColorPanel)
        check(colorActionDelivered
              && colorDefaults.string(forKey: PreferenceKey.targetAreaBackgroundColor.rawValue)
                == editedColor.hexRGBA,
              "color-panel target/action persists the selected color through the typed AppKit action")
        check(colorCallback?.0 == .targetBackground
              && colorCallback?.1.hexRGBA == editedColor.hexRGBA,
              "color-panel changes reach the active picker callback")
        colorManager.dismiss()

        let (resetSuite, resetDefaults) = makeStore()
        defer { resetDefaults.removePersistentDomain(forName: resetSuite) }
        let resetPreferences = Preferences(defaults: resetDefaults)
        resetDefaults.set(["command-id": "48 × 24"],
                          forKey: PreferenceKey.commandGridPresets.rawValue)
        resetPreferences.reset(.preferences)
        check(resetDefaults.object(forKey: PreferenceKey.commandGridPresets.rawValue) == nil,
              "restoring all preferences clears saved per-command grid presets")

        let (blacklistSuite, blacklistDefaults) = makeStore()
        defer { blacklistDefaults.removePersistentDomain(forName: blacklistSuite) }
        blacklistDefaults.set(["com.example.Blocked"], forKey: PreferenceKey.userBlacklist.rawValue)
        let blacklistPreferences = Preferences(defaults: blacklistDefaults)
        let runtimeBlacklist = UserBlacklist(initial: blacklistPreferences.storedUserBlacklist)
        blacklistPreferences.reset(.preferences)
        var blacklistFocusRefreshes = 0
        AppDelegate.restoreBlacklistAfterPreferencesReset(blacklistPreferences.storedUserBlacklist,
                                                          into: runtimeBlacklist) {
            blacklistFocusRefreshes += 1
        }
        check(blacklistPreferences.storedUserBlacklist.isEmpty
              && runtimeBlacklist.snapshot().isEmpty && blacklistFocusRefreshes == 1,
              "resetting preferences removes the active blacklist and refreshes target eligibility")

        let (loginSuite, loginDefaults) = makeStore()
        defer { loginDefaults.removePersistentDomain(forName: loginSuite) }
        loginDefaults.register(defaults: [PreferenceKey.launchAtLogin.rawValue: false])
        check(LaunchConductor.shouldOfferLaunchAtLogin(defaults: loginDefaults,
                                                       domainName: loginSuite),
              "registered false default does not count as a user's login-item answer")
        loginDefaults.set(false, forKey: PreferenceKey.launchAtLogin.rawValue)
        loginDefaults.set(4, forKey: PreferenceKey.launchCounter.rawValue)
        let launchPreferences = Preferences(defaults: loginDefaults)
        var legacyLauncherCleanupCalls = 0
        let launchConductor = LaunchConductor(
            preferences: launchPreferences,
            defaults: loginDefaults,
            defaultsDomainName: loginSuite,
            terminateLegacyLauncher: { legacyLauncherCleanupCalls += 1 },
            isLoginItemRegistered: { false },
            updateLoginItem: { _ in })
        launchConductor.handleLaunch()
        check(legacyLauncherCleanupCalls == 1
              && loginDefaults.integer(forKey: PreferenceKey.launchCounter.rawValue) == 5,
              "launch flow updates the app-owned counter without touching global defaults")
        check(!LaunchConductor.shouldOfferLaunchAtLogin(defaults: loginDefaults,
                                                        domainName: loginSuite),
              "an explicit opt-out suppresses the login-item prompt")

        let (loginFailureSuite, loginFailureDefaults) = makeStore()
        defer { loginFailureDefaults.removePersistentDomain(forName: loginFailureSuite) }
        let loginFailurePreferences = Preferences(defaults: loginFailureDefaults)
        loginFailurePreferences.launchAtLogin = true
        var loginFailurePresented = false
        let failingLoginConductor = LaunchConductor(
            preferences: loginFailurePreferences,
            isLoginItemRegistered: { false },
            updateLoginItem: { _ in throw NSError(domain: "RuntimeRegression", code: 1) },
            recordLoginItemFailure: { _, _ in })
        failingLoginConductor.onLoginItemUpdateFailure = { _, _ in loginFailurePresented = true }
        failingLoginConductor.applyLoginItemPreference()
        check(!loginFailurePreferences.launchAtLogin,
              "failed login-item registration restores the preference to the actual disabled state")
        check(loginFailurePresented,
              "failed login-item registration reports the unavailable system action")

        let (legacyLoginSuite, legacyLoginDefaults) = makeStore()
        defer { legacyLoginDefaults.removePersistentDomain(forName: legacyLoginSuite) }
        let legacyLoginPreferences = Preferences(defaults: legacyLoginDefaults)
        check(LaunchConductor.containsLegacyLoginItem([
            "/Applications/FrameLift.app/Contents/MacOS/FrameLift",
            "com.xxkingstuggle.FrameLift.launcher"
        ]) && !LaunchConductor.containsLegacyLoginItem([
            "/Applications/FrameLit.app/Contents/MacOS/FrameLit"
        ]), "legacy login migration recognizes only the prior FrameLift identity")
        let didMigrateLegacyLogin = LaunchConductor.migrateLegacyLoginItem(
            ["com.xxkingstuggle.FrameLift"], preferences: legacyLoginPreferences,
            defaults: legacyLoginDefaults, domainName: legacyLoginSuite)
        check(didMigrateLegacyLogin && legacyLoginPreferences.launchAtLogin
              && legacyLoginDefaults.bool(forKey: PreferenceKey.legacyLoginItemMigrationComplete.rawValue),
              "legacy login intent imports once when no new preference was explicitly set")
        legacyLoginPreferences.launchAtLogin = false
        legacyLoginPreferences.reset(.preferences)
        let migratedAgain = LaunchConductor.migrateLegacyLoginItem(
            ["com.xxkingstuggle.FrameLift"], preferences: legacyLoginPreferences,
            defaults: legacyLoginDefaults, domainName: legacyLoginSuite)
        check(!migratedAgain && !legacyLoginPreferences.launchAtLogin,
              "login-item migration does not resurrect a legacy opt-in after reset")

        let (migrationSuite, migrationDefaults) = makeStore()
        defer { migrationDefaults.removePersistentDomain(forName: migrationSuite) }
        let migrationPreferences = Preferences(defaults: migrationDefaults)
        migrationDefaults.set(["keyCode": 12, "modifiers": 256],
                              forKey: "expandWindowWestComboKey")
        var shortcutSeenByRegistration: KeyboardShortcutSpec?
        AppDelegate.migratePreferencesBeforeShortcutRegistration(
            preferences: migrationPreferences,
            defaults: migrationDefaults) {
                shortcutSeenByRegistration = migrationPreferences.horizontalCommands
                    .first(where: { $0.legacyKey == "expandWindowWestComboKey" })?
                    .keyboardShortcut?.shortcut
            }
        check(shortcutSeenByRegistration == KeyboardShortcutSpec(carbonKeyCode: 12,
                                                                  carbonModifiers: 256),
              "legacy shortcuts are migrated before Carbon registration reads commands")

        check(PreferencesConductor.syncedKeys.contains(.commandGridPresets),
              "per-command grid presets participate in preference sync")
        check(PreferencesConductor.syncedKeys.contains(.autoCenterOnFocus),
              "auto-center preference participates in preference sync")
        check(!PreferencesConductor.syncedKeys.contains(.userBlacklist),
              "the local-only blacklist is not pushed one-way into iCloud")

        let (autoCenterSuite, autoCenterDefaults) = makeStore()
        defer { autoCenterDefaults.removePersistentDomain(forName: autoCenterSuite) }
        let autoCenterPreferences = Preferences(defaults: autoCenterDefaults)
        final class StatusMenuAutoCenterSpy: StatusMenuActionHandler {
            let blacklist = UserBlacklist()
            var toggleCalls = 0
            func execute(_ command: CommandSpec) {}
            func showAbout() {}
            func showAuthorization() {}
            func showSettings() {}
            func openHelp() {}
            func openDiagnosticLog() {}
            func toggleAutoCenterFocusedWindow() { toggleCalls += 1 }
        }
        let spyHandler = StatusMenuAutoCenterSpy()
        let autoCenterMenu = StatusMenu(preferences: autoCenterPreferences,
                                        appDelegate: spyHandler,
                                        currentAxis: { .horizontal })
        autoCenterMenu.rebuild()
        let autoCenterTitle = Localization.string("menu:item.autoCenterOnFocus.title")
        let initialMenuItem = autoCenterMenu.items.first { $0.title == autoCenterTitle }
        check(!autoCenterPreferences.autoCenterOnFocus && initialMenuItem?.state == .off,
              "auto-center defaults to false and StatusMenu renders unchecked state")
        if let item = initialMenuItem, let action = item.action {
            _ = NSApplication.shared.sendAction(action, to: item.target, from: item)
        }
        autoCenterPreferences.autoCenterOnFocus = true
        autoCenterMenu.rebuild()
        let enabledMenuItem = autoCenterMenu.items.first { $0.title == autoCenterTitle }
        check(spyHandler.toggleCalls == 1
              && Preferences(defaults: autoCenterDefaults).autoCenterOnFocus
              && enabledMenuItem?.state == .on,
              "StatusMenu auto-center item invokes handler, persists enabled state, and renders checkmark")
        autoCenterPreferences.reset(.preferences)
        check(!autoCenterPreferences.autoCenterOnFocus,
              "resetting preferences restores auto-center default to false")

        let (clearSuite, clearDefaults) = makeStore()
        defer { clearDefaults.removePersistentDomain(forName: clearSuite) }
        let clearPreferences = Preferences(defaults: clearDefaults)
        clearDefaults.set("temporary", forKey: "clear-me")
        let clearConductor = PreferencesConductor(
            preferences: clearPreferences,
            localStore: clearDefaults,
            localDomainName: clearSuite,
            synchronizeRemote: { false },
            hasICloudAccount: { false },
            recordSyncFailure: { _ in })
        clearConductor.clearLocal()
        check(clearDefaults.object(forKey: "clear-me") == nil,
              "clear-local removes the injected FrameLit defaults domain, not the test runner domain")

        check(AppDelegate.shouldOpenSettingsOnReopen(hideMenuBarIcon: false,
                                                       hasVisibleWindows: false)
              && AppDelegate.shouldOpenSettingsOnReopen(hideMenuBarIcon: false,
                                                        hasVisibleWindows: true)
              && AppDelegate.shouldOpenSettingsOnReopen(hideMenuBarIcon: true,
                                                        hasVisibleWindows: false)
              && AppDelegate.shouldOpenSettingsOnReopen(hideMenuBarIcon: true,
                                                        hasVisibleWindows: true),
              "reopening the app always opens or raises Settings regardless of menu-bar or visible-window state")

        check(AppDelegate.isLoginItemLaunch(arguments: ["FrameLit", AppDelegate.launchedAtLoginArgument],
                                            appleEventPropData: nil)
              && AppDelegate.isLoginItemLaunch(arguments: ["FrameLit"],
                                               appleEventPropData: OSType(keyAELaunchedAsLogInItem))
              && !AppDelegate.isLoginItemLaunch(arguments: ["FrameLit"], appleEventPropData: nil),
              "login-item launch detection recognizes helper argument and Apple Event descriptor")

        check(AppDelegate.isInteractiveLaunchAppleEvent(eventClass: AEEventClass(kCoreEventClass),
                                                        eventID: AEEventID(kAEOpenApplication),
                                                        propData: nil)
              && AppDelegate.isInteractiveLaunchAppleEvent(eventClass: AEEventClass(kCoreEventClass),
                                                           eventID: AEEventID(kAEReopenApplication),
                                                           propData: nil)
              && !AppDelegate.isInteractiveLaunchAppleEvent(eventClass: AEEventClass(kCoreEventClass),
                                                            eventID: AEEventID(kAEOpenApplication),
                                                            propData: OSType(keyAELaunchedAsLogInItem))
              && !AppDelegate.isInteractiveLaunchAppleEvent(eventClass: AEEventClass(kCoreEventClass),
                                                            eventID: AEEventID(kAEOpenDocuments),
                                                            propData: nil),
              "interactive launch Apple Event helper excludes login-item and non-open events")

        check(AppDelegate.shouldOpenSettingsOnLaunch(autoOpenFlag: false, settingsOpened: false,
                                                     freshStart: true, hideMenuBarIcon: false,
                                                     isLoginItem: true, isInteractiveAppleEvent: false,
                                                     environment: [:])
              && !AppDelegate.shouldOpenSettingsOnLaunch(autoOpenFlag: false, settingsOpened: true,
                                                         freshStart: false, hideMenuBarIcon: false,
                                                         isLoginItem: true, isInteractiveAppleEvent: false,
                                                         environment: [:])
              && !AppDelegate.shouldOpenSettingsOnLaunch(autoOpenFlag: false, settingsOpened: true,
                                                         freshStart: false, hideMenuBarIcon: true,
                                                         isLoginItem: true, isInteractiveAppleEvent: false,
                                                         environment: [:])
              && AppDelegate.shouldOpenSettingsOnLaunch(autoOpenFlag: false, settingsOpened: true,
                                                        freshStart: false, hideMenuBarIcon: false,
                                                        isLoginItem: false, isInteractiveAppleEvent: true,
                                                        environment: [:])
              && AppDelegate.shouldOpenSettingsOnLaunch(autoOpenFlag: false, settingsOpened: true,
                                                        freshStart: false, hideMenuBarIcon: true,
                                                        isLoginItem: false, isInteractiveAppleEvent: false,
                                                        environment: [:])
              && !AppDelegate.shouldOpenSettingsOnLaunch(autoOpenFlag: false, settingsOpened: true,
                                                         freshStart: false, hideMenuBarIcon: true,
                                                         isLoginItem: false, isInteractiveAppleEvent: true,
                                                         environment: ["FRAMELIT_RUN_COMMAND": "command:default.name.left"])
              && !AppDelegate.shouldOpenSettingsOnLaunch(autoOpenFlag: false, settingsOpened: true,
                                                         freshStart: false, hideMenuBarIcon: false,
                                                         isLoginItem: false, isInteractiveAppleEvent: true,
                                                         environment: ["FRAMELIT_OPEN_ABOUT": "1"]),
              "launch settings policy opens on fresh install, interactive open, or hidden menu bar, stays quiet on login items and CLI hooks")

        var activationCalls = 0
        final class SpyWindow: NSWindow {
            var orderFrontRegardlessCalls = 0
            var deminiaturizeCalls = 0
            var simulatedMiniaturized = true
            override var isMiniaturized: Bool { simulatedMiniaturized }
            override func deminiaturize(_ sender: Any?) {
                deminiaturizeCalls += 1
                simulatedMiniaturized = false
            }
            override func orderFrontRegardless() { orderFrontRegardlessCalls += 1 }
        }
        let spyWindow = SpyWindow(contentRect: NSRect(x: -4000, y: -4000, width: 200, height: 150),
                                  styleMask: [.titled], backing: .buffered, defer: false)
        spyWindow.isReleasedWhenClosed = false
        AppDelegate.presentWindow(spyWindow) { activationCalls += 1 }
        check(activationCalls == 1 && spyWindow.deminiaturizeCalls == 1 && spyWindow.orderFrontRegardlessCalls == 1,
              "presentWindow activates the app, deminiaturizes minimized windows, and orders the window front")
        spyWindow.close()

        check(!StatusMenu.shouldInstall(statusItemExists: true, hideMenuBarIcon: false),
              "settings refresh does not create a duplicate menu-bar item")
        check(StatusMenu.shouldInstall(statusItemExists: false, hideMenuBarIcon: false)
              && !StatusMenu.shouldInstall(statusItemExists: false, hideMenuBarIcon: true),
              "menu-bar visibility preference controls first-time installation")

        let settingsCommand = CommandSpec(axis: .horizontal, category: .special,
                                          specialType: .settings)
        var settingsOpened = false
        check(AppDelegate.routeSettingsCommand(settingsCommand) { settingsOpened = true },
              "Settings special command is consumed by the application command router")
        check(settingsOpened,
              "Settings special command opens settings without requiring an AX target")
        let ordinaryCommand = CommandSpec(axis: .horizontal, category: .special,
                                          specialType: .center)
        settingsOpened = false
        check(!AppDelegate.routeSettingsCommand(ordinaryCommand) { settingsOpened = true }
              && !settingsOpened,
              "ordinary special commands continue to the window action path")

        let (stayTopSuite, stayTopDefaults) = makeStore()
        defer { stayTopDefaults.removePersistentDomain(forName: stayTopSuite) }
        let stayTopPreferences = Preferences(defaults: stayTopDefaults)
        let stayTopConductor = WindowConductor(preferences: stayTopPreferences,
                                               raiseWindow: { _ in true })
        let systemWideElement = AXWindow(handle: AXUIElementCreateSystemWide())
        let stayTopCommand = CommandSpec(axis: .horizontal, category: .special,
                                         specialType: .stayOnTop)
        let enabledStayOnTop = stayTopConductor.resizer.execute(stayTopCommand,
                                                                on: systemWideElement)
        let disabledStayOnTop = stayTopConductor.resizer.execute(stayTopCommand,
                                                                 on: systemWideElement)
        check(enabledStayOnTop && disabledStayOnTop
              && !stayTopConductor.isStayOnTop(systemWideElement),
              "stay-on-top reports both enable and disable toggles as successful commands")

        let hotkeyGood = CommandSpec(
            axis: .horizontal, category: .custom, name: "Good",
            keyboardShortcut: CommandShortcutFeature(
                shortcut: KeyboardShortcutSpec(carbonKeyCode: 0, carbonModifiers: 256)))
        let hotkeyConflict = CommandSpec(
            axis: .horizontal, category: .custom, name: "Conflict",
            keyboardShortcut: CommandShortcutFeature(
                shortcut: KeyboardShortcutSpec(carbonKeyCode: 1, carbonModifiers: 256)))
        let hotkeyDisabled = CommandSpec(
            axis: .horizontal, category: .custom, name: "Disabled",
            keyboardShortcut: CommandShortcutFeature(available: true, enabled: false,
                shortcut: KeyboardShortcutSpec(carbonKeyCode: 2, carbonModifiers: 256)))
        let verticalHotkey = CommandSpec(
            axis: .vertical, category: .custom, name: "Vertical",
            keyboardShortcut: CommandShortcutFeature(
                shortcut: KeyboardShortcutSpec(carbonKeyCode: 3, carbonModifiers: 256)))
        var activeHotkeyAxis = CommandAxis.horizontal
        var registrationAttempts: [UUID] = []
        var reportedShortcutFailures: [[UUID]] = []
        let hotkeyCenter = HotKeyCenter(
            registrationAttempt: { command, _ in
                registrationAttempts.append(command.id)
                return command.id != hotkeyConflict.id
            },
            currentAxisProvider: { activeHotkeyAxis },
            recordRegistrationFailure: { _, _ in },
            installSystemEventHandler: false,
            observeScreenChanges: false)
        hotkeyCenter.onRegistrationFailures = { failed in
            reportedShortcutFailures.append(failed.map(\.id))
        }
        hotkeyCenter.register(horizontal: [hotkeyGood, hotkeyConflict, hotkeyDisabled],
                              vertical: [verticalHotkey])
        check(registrationAttempts == [hotkeyGood.id, hotkeyConflict.id],
              "shortcut registration uses enabled commands from only the active orientation")
        check(hotkeyCenter.registered,
              "a partially successful registration keeps working shortcuts active")
        check(reportedShortcutFailures == [[hotkeyConflict.id]],
              "Carbon registration conflicts are surfaced to the app once per failed command")
        registrationAttempts.removeAll()
        hotkeyCenter.register(horizontal: [hotkeyGood, hotkeyConflict], vertical: [verticalHotkey])
        check(registrationAttempts == [hotkeyGood.id, hotkeyConflict.id]
              && reportedShortcutFailures.count == 1,
              "shortcut refresh replaces registrations without repeating the same conflict alert")
        hotkeyCenter.register(horizontal: [hotkeyGood], vertical: [verticalHotkey])
        activeHotkeyAxis = .vertical
        hotkeyCenter.register(horizontal: [hotkeyGood], vertical: [verticalHotkey])
        check(hotkeyCenter.activeAxis == .vertical
              && registrationAttempts.last == verticalHotkey.id,
              "display orientation changes refresh Carbon shortcuts against the vertical list")
        hotkeyCenter.setSuspended(true)
        check(!hotkeyCenter.registered,
              "shortcuts are unregistered while an app-owned window is active")
        hotkeyCenter.setSuspended(false)
        check(hotkeyCenter.registered && registrationAttempts.last == verticalHotkey.id,
              "shortcuts re-register after leaving an app-owned window")
        activeHotkeyAxis = .horizontal
        hotkeyCenter.register(horizontal: [hotkeyGood, hotkeyConflict], vertical: [verticalHotkey])
        check(reportedShortcutFailures.count == 2,
              "a conflict is reported again when it reappears after being resolved")

        let (syncSuite, syncDefaults) = makeStore()
        defer { syncDefaults.removePersistentDomain(forName: syncSuite) }
        let syncPreferences = Preferences(defaults: syncDefaults)
        syncPreferences.preferencesSync = true
        var syncFailurePresented = false
        let failingSyncConductor = PreferencesConductor(
            preferences: syncPreferences,
            localStore: syncDefaults,
            synchronizeRemote: { false },
            hasICloudAccount: { true },
            recordSyncFailure: { _ in })
        failingSyncConductor.onSyncUnavailable = { _ in syncFailurePresented = true }
        defer { failingSyncConductor.stopSync() }
        failingSyncConductor.startSync()
        check(!syncPreferences.preferencesSync,
              "failed iCloud synchronization turns off the preference instead of leaving a false enabled state")
        check(syncFailurePresented,
              "missing iCloud capability reports an actionable synchronization failure")

        print("Runtime functionality regression: \(checks - failures)/\(checks) checks passed")
        exit(failures == 0 ? 0 : 1)
    }
}
