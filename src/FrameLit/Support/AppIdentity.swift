import Foundation

/// Current product identity. Historical names are only used as read-only
/// migration sources, never as destinations for new settings.
enum AppIdentity {
    static let name = "FrameLit"
    static let bundleIdentifier = "com.xxkingstuggle.FrameLit"
    static let legacyBundleIdentifier = "com.xxkingstuggle.FrameLift"
    static let migrationKey = "frameLitIdentityMigrationVersion"

    /// Copy only FrameLift's owned keys once, before registering defaults.
    /// Existing FrameLit values always win. A marker prevents a later reset
    /// from silently resurrecting settings from the old application.
    @discardableResult
    static func migratePreferencesIfNeeded(to defaults: UserDefaults,
                                           legacyDomainName: String = legacyBundleIdentifier) -> Int {
        guard defaults.integer(forKey: migrationKey) < 1 else { return 0 }
        let source = defaults.persistentDomain(forName: legacyDomainName) ?? [:]
        let keys = Set(PreferenceKey.allCases.map(\.rawValue))
            .union(PreferenceMigration.legacyShortcutKeys.keys)
            .union(PreferenceMigration.removedLegacyKeys)
            .union(["originalVersion"])
        var copied = 0
        for key in keys.sorted() {
            guard defaults.object(forKey: key) == nil, let value = source[key] else { continue }
            defaults.set(value, forKey: key)
            copied += 1
        }
        let frameKey = "NSWindow Frame FrameLit.EnlargedGridEditor"
        if defaults.object(forKey: frameKey) == nil,
           let frame = source["NSWindow Frame FrameLift.EnlargedGridEditor"] as? String {
            defaults.set(frame, forKey: frameKey)
            copied += 1
        }
        defaults.set(1, forKey: migrationKey)
        return copied
    }
}
