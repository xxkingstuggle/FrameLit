// PreferenceMigration.swift
// FrameLit

import Foundation

enum PreferenceMigration {

    static let currentVersion = "3.1.0"
    private static let legacyShortcutMigrationVersion = "3.0.0"
    private static let retiredDisplayMovementLegacyKeys: Set<String> = [
        "moveWindowToNextDisplay",
        "moveWindowToPreviousDisplay",
    ]

    /// Legacy shortcut keys that map onto a shipped 3.0 command.
    ///
    /// Key is the V2 defaults key; value is the `legacyKey` used by the shipped
    /// command row, so the two can be matched without hard-coding row order.
    static let legacyShortcutKeys: [String: String] = [
        "expandWindowWestComboKey":         "expandWindowWestComboKey",
        "expandWindowEastComboKey":         "expandWindowEastComboKey",
        "expandWindowNorthComboKey":        "expandWindowNorthComboKey",
        "expandWindowSouthComboKey":        "expandWindowSouthComboKey",
        "expandWindowNorthWestComboKey":    "expandWindowNorthWestComboKey",
        "expandWindowNorthEastComboKey":    "expandWindowNorthEastComboKey",
        "expandWindowSouthWestComboKey":    "expandWindowSouthWestComboKey",
        "expandWindowSouthEastComboKey":    "expandWindowSouthEastComboKey",
        "expandWindowLeftThirdComboKey":    "expandWindowLeftThirdComboKey",
        "expandWindowCenterThirdComboKey":  "expandWindowCenterThirdComboKey",
        "expandWindowRightThirdComboKey":   "expandWindowRightThirdComboKey",
        "expandWindowLeftTwoThirdsComboKey":   "expandWindowLeftTwoThirdsComboKey",
        "expandWindowCenterTwoThirdsComboKey": "expandWindowCenterTwoThirdsComboKey",
        "expandWindowRightTwoThirdsComboKey":  "expandWindowRightTwoThirdsComboKey",
        "maximizeWindowComboKey":           "maximizeWindowComboKey",
        "centerWindowComboKey":             "centerWindowComboKey",
        "restoreWindowComboKey":            "restoreWindowComboKey",
    ]

    /// V2 commands that no longer exist in 3.0. They are removed with a log
    /// line, matching "Removed `%s`."
    static let removedLegacyKeys: [String] = [
        "expandWindowFirstSixthComboKey",
        "expandWindowSecondSixthComboKey",
        "expandWindowThirdSixthComboKey",
        "expandWindowFourthSixthComboKey",
        "expandWindowFifthSixthComboKey",
        "expandWindowSixthSixthComboKey",
        "expandWindowLeftOrTopFiveSixthsComboKey",
        "expandWindowRightOrBottomFiveSixthsComboKey",
        "moveWindowToNextDisplay",
        "moveWindowToPreviousDisplay",
    ]

    /// Run migration if the stored version is older than `currentVersion`.
    /// Returns true when anything changed.
    @discardableResult
    static func migrateIfNeeded(preferences: Preferences,
                                defaults: UserDefaults) -> Bool {
        let force = Foggles.isEnabled("forceMigration")
        if force {
            NSLog("Forced migration from %@", defaults.string(
                forKey: PreferenceKey.lastMigratedVersion.rawValue) ?? "unset")
        }

        let stored = defaults.string(forKey: PreferenceKey.lastMigratedVersion.rawValue)
        guard force || stored == nil || stored!.compare(currentVersion, options: .numeric) == .orderedAscending else {
            return false
        }

        let from = stored ?? "2.0"
        NSLog("Preference migration %@ -> %@ started.", from, currentVersion)

        let migrateLegacyShortcuts = force || stored == nil
            || stored!.compare(legacyShortcutMigrationVersion, options: .numeric) == .orderedAscending
        var migrated = 0
        var removed = 0

        if migrateLegacyShortcuts {
            // Copy pre-3.0 legacy shortcuts into their command rows only once.
            // Re-running this during a command-list cleanup would overwrite
            // customized shortcuts with stale key-code values.
            for axis in CommandAxis.allCases {
                var commands = axis == .horizontal
                    ? preferences.horizontalCommands
                    : preferences.verticalCommands
                var changed = false

                for index in commands.indices {
                    guard let legacy = commands[index].legacyKey,
                          commands[index].isDivider == false else { continue }
                    // The stored legacy value is a dictionary {keyCode, modifiers}
                    // in V2 and a raw integer pair in V1.
                    guard let shortcut = readLegacyShortcut(legacy, defaults: defaults) else { continue }
                    var feature = commands[index].keyboardShortcut ?? CommandShortcutFeature()
                    feature.shortcut = shortcut
                    feature.enabled = true
                    commands[index].keyboardShortcut = feature
                    changed = true
                    migrated += 1
                    NSLog("Migrated `%@` to `%@`.", legacy, commands[index].name ?? "")
                    defaults.removeObject(forKey: legacy)
                }

                if changed {
                    if axis == .horizontal { preferences.horizontalCommands = commands }
                    else { preferences.verticalCommands = commands }
                }
            }

            // Drop V2 keys that the 3.0 model no longer has.
            for legacy in removedLegacyKeys where !retiredDisplayMovementLegacyKeys.contains(legacy)
                && defaults.object(forKey: legacy) != nil {
                    defaults.removeObject(forKey: legacy)
                    removed += 1
                    NSLog("Removed `%@`.", legacy)
            }
        }

        // These two shortcut keys belonged to the rows retired in 3.1 and are
        // always discarded, including on upgrades from 3.0.
        for legacy in retiredDisplayMovementLegacyKeys where defaults.object(forKey: legacy) != nil {
            defaults.removeObject(forKey: legacy)
            removed += 1
            NSLog("Removed `%@`.", legacy)
        }

        preferences.saveCommands()
        defaults.set(currentVersion, forKey: PreferenceKey.lastMigratedVersion.rawValue)

        NSLog("Preferences migrated: %ld, removed: %ld.", migrated, removed)
        NSLog("Preference migration %@ -> %@ finished.", from, currentVersion)
        return force || stored != currentVersion || migrated > 0 || removed > 0
    }

    /// Read a V2 shortcut. V2 stored a dictionary with `keyCode` and
    /// `modifiers`; very old builds stored a plain integer.
    static func readLegacyShortcut(_ key: String, defaults: UserDefaults) -> KeyboardShortcutSpec? {
        if let dict = defaults.dictionary(forKey: key),
           let code = dict["keyCode"] as? Int,
           let modifiers = dict["modifiers"] as? Int {
            return KeyboardShortcutSpec(carbonKeyCode: code, carbonModifiers: modifiers)
        }
        if defaults.object(forKey: key) != nil {
            let combined = defaults.integer(forKey: key)
            guard combined != 0 else { return nil }
            // Packed form: high 16 bits modifiers, low 16 bits key code.
            return KeyboardShortcutSpec(carbonKeyCode: combined & 0xFFFF,
                                        carbonModifiers: (combined >> 16) & 0xFFFF)
        }
        return nil
    }
}
