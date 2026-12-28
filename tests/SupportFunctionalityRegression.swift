import AppKit
import Foundation

@main
enum SupportFunctionalityRegression {
    static func main() {
        if CommandLine.arguments.count == 3, CommandLine.arguments[1] == "--verify-migration" {
            let store = UserDefaults(suiteName: CommandLine.arguments[2])!
            let preferences = Preferences(defaults: store)
            let valid = preferences.paddingAroundWindows == 9
                && preferences.horizontalCommands.isEmpty
                && !preferences.snapWindows
                && store.integer(forKey: AppIdentity.migrationKey) == 1
            print("\(valid ? "PASS" : "FAIL") migrated settings survive an independent process")
            exit(valid ? 0 : 1)
        }
        _ = NSApplication.shared
        var failures = 0
        func check(_ condition: Bool, _ message: String) {
            print("\(condition ? "PASS" : "FAIL") \(message)")
            if !condition { failures += 1 }
        }

        // Exercise the actual AppKit attributed-string range, including emoji
        // preceding the bold text. Swift character indices are not UTF-16.
        for prefix in ["👩🏽‍💻 ", "𠮷 ", "e\u{301} ", "中文 "] {
            let result = Markdown.attributed(prefix + "**FrameLit** 管理窗口")
            let range = (result.string as NSString).range(of: "FrameLit")
            var allBold = true
            for offset in range.location..<NSMaxRange(range) {
                let font = result.attribute(.font, at: offset, effectiveRange: nil) as? NSFont
                allBold = allBold && font.map { NSFontManager.shared.traits(of: $0).contains(.boldFontMask) } == true
            }
            check(allBold, "Markdown bold range handles \(prefix.debugDescription)")
            let firstFont = result.attribute(.font, at: 0, effectiveRange: nil) as? NSFont
            check(firstFont.map { !NSFontManager.shared.traits(of: $0).contains(.boldFontMask) } == true,
                  "Markdown keeps preceding text unbolded")
        }

        let suite = "com.xxkingstuggle.FrameLit.SupportRegression.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        let legacySuite = suite + ".legacy"
        let legacyStore = UserDefaults(suiteName: legacySuite)!
        defer {
            defaults.removePersistentDomain(forName: suite)
            legacyStore.removePersistentDomain(forName: legacySuite)
        }
        defaults.set(false, forKey: PreferenceKey.snapWindows.rawValue)
        let legacy: [String: Any] = [
            PreferenceKey.snapWindows.rawValue: true,
            PreferenceKey.paddingAroundWindows.rawValue: 9.0,
            PreferenceKey.horizontalCommands.rawValue: Data("[]".utf8),
            PreferenceKey.commandGridPresets.rawValue: ["page": "48 × 24"],
            "expandWindowWestComboKey": ["keyCode": 12, "modifiers": 256],
            "NSWindow Frame FrameLift.EnlargedGridEditor": "100 100 1120 828 0 0 1920 1080 ",
            "unrelatedSecret": "do-not-copy",
        ]
        legacyStore.setPersistentDomain(legacy, forName: legacySuite)
        let sourceBefore = legacyStore.persistentDomain(forName: legacySuite)! as NSDictionary
        check(AppIdentity.migratePreferencesIfNeeded(to: defaults, legacyDomainName: legacySuite) == 5,
              "migration copies only missing owned keys")
        check(!defaults.bool(forKey: PreferenceKey.snapWindows.rawValue), "existing FrameLit setting wins")
        check(defaults.double(forKey: PreferenceKey.paddingAroundWindows.rawValue) == 9,
              "migration retains saved spacing")
        check(defaults.data(forKey: PreferenceKey.horizontalCommands.rawValue) == Data("[]".utf8),
              "migration preserves deliberately empty command list")
        check(defaults.dictionary(forKey: PreferenceKey.commandGridPresets.rawValue)?["page"] as? String == "48 × 24",
              "migration retains per-page grid presets")
        check(defaults.object(forKey: "unrelatedSecret") == nil, "unrelated keys never migrate")
        check(defaults.string(forKey: "NSWindow Frame FrameLit.EnlargedGridEditor")
              == legacy["NSWindow Frame FrameLift.EnlargedGridEditor"] as? String,
              "enlarged-editor window frame migrates to its renamed autosave key")
        check(sourceBefore.isEqual(to: legacyStore.persistentDomain(forName: legacySuite)!),
              "legacy source remains unchanged")
        let reopened = UserDefaults(suiteName: suite)!
        check(reopened.double(forKey: PreferenceKey.paddingAroundWindows.rawValue) == 9,
              "reopened store reads migrated settings")
        defaults.synchronize()
        let child = Process()
        child.executableURL = URL(fileURLWithPath: CommandLine.arguments[0])
        child.arguments = ["--verify-migration", suite]
        do {
            try child.run()
            child.waitUntilExit()
            check(child.terminationStatus == 0, "fresh process reads migrated layout and preferences")
        } catch {
            check(false, "migration verification child launches: \(error)")
        }
        defaults.removeObject(forKey: PreferenceKey.paddingAroundWindows.rawValue)
        check(AppIdentity.migratePreferencesIfNeeded(to: defaults, legacyDomainName: legacySuite) == 0
              && defaults.object(forKey: PreferenceKey.paddingAroundWindows.rawValue) == nil,
              "reset does not reimport obsolete values on next launch")

        let dockIconSuite = suite + ".dock-icon"
        let dockIconStore = UserDefaults(suiteName: dockIconSuite)!
        defer { dockIconStore.removePersistentDomain(forName: dockIconSuite) }
        let dockIconKey = PreferenceKey(rawValue: "hideDockIcon")
        check(dockIconKey != nil, "Hide Dock icon has a first-class preference key")
        let initialPreferences = Preferences(defaults: dockIconStore)
        if let dockIconKey {
            check(initialPreferences.value(for: dockIconKey) as? Bool == true,
                  "Hide Dock icon defaults to enabled")
            initialPreferences.setValue(false, for: dockIconKey)
            check(dockIconStore.object(forKey: dockIconKey.rawValue) as? Bool == false,
                  "Hide Dock icon setting persists through the typed preference surface")
            check(Preferences(defaults: dockIconStore).value(for: dockIconKey) as? Bool == false,
                  "Hide Dock icon setting survives Preferences reload")
            check(PreferencesConductor.syncedKeys.contains(dockIconKey),
                  "Hide Dock icon setting participates in preference sync")
            initialPreferences.reset(.preferences)
            check(initialPreferences.value(for: dockIconKey) as? Bool == true,
                  "resetting preferences restores Hide Dock icon to enabled")
        }

        let commandSuite = suite + ".legacy-command"
        let commandStore = UserDefaults(suiteName: commandSuite)!
        defer { commandStore.removePersistentDomain(forName: commandSuite) }
        let legacyActivation = CommandFeature(available: true, enabled: true, area: CommandArea())
        let legacyCommand = CommandSpec(axis: .horizontal, category: .custom,
                                        name: "Legacy activation command",
                                        activationArea: legacyActivation)
        if let data = try? JSONEncoder().encode([legacyCommand]) {
            commandStore.set(data, forKey: PreferenceKey.horizontalCommands.rawValue)
            let loaded = Preferences(defaults: commandStore)
            check(loaded.horizontalCommands.first?.activationArea == legacyActivation,
                  "legacy command activation data remains readable")
            if !loaded.horizontalCommands.isEmpty {
                loaded.horizontalCommands[0].name = "Edited legacy command"
                loaded.saveCommands()
            }
            check(Preferences(defaults: commandStore).horizontalCommands.first?.activationArea == legacyActivation,
                  "saving an edited command preserves legacy activation data")
        } else {
            check(false, "legacy command fixture encodes")
        }
        print("Support functionality regression: \(failures) failures")
        exit(failures == 0 ? 0 : 1)
    }
}
