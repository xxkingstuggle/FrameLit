// Properties.swift
// FrameLit

import Foundation

enum AppProperties {

    private static let values: [String: String] = {
        guard let url = Bundle.main.url(forResource: "Properties", withExtension: "plist"),
              let data = try? Data(contentsOf: url),
              let plist = try? PropertyListSerialization.propertyList(
                from: data, options: [], format: nil) as? [String: String] else {
            return [:]
        }
        return plist
    }()

    static var helpURL: URL? { string("HelpUrl").flatMap(URL.init(string:)) }
    static var supportURL: URL? { string("SupportUrl").flatMap(URL.init(string:)) }
    static var privacyPolicyURL: URL? { string("PrivacyPolicyUrl").flatMap(URL.init(string:)) }
    static var appleAccountURL: URL? { string("AppleAccountUrl").flatMap(URL.init(string:)) }
    static var reviewEnabled: Bool { string("ReviewEnabled") == "true" }
    /// The oldest originally-installed version that is eligible for the review
    /// prompt. Read by the review gate, not by migration.
    static var minimumOriginalVersion: String { string("MinOriginalVersion") ?? "3.0.0" }

    /// Fallback for the originally-installed version when the stored value is
    /// missing.
    static var defaultOriginalVersion: String { string("DefaultOriginalVersion") ?? "1.0" }

    private static func string(_ key: String) -> String? { values[key] }
}

/// Reads feature flags from `Contents/Resources/Foggle.plist`.
///
/// Active flags consulted by this build:
///
///   settingsWindowAutoOpen       open Settings at launch
///   displayDisabledCommandButton show remove buttons that are disabled
///   dummyReview                  exercise the review prompt path
///   forceMigration               bypass version migration gating
///   lastSyncTimestamp            include the iCloud last-sync caption
///
/// Other entries remain in the plist without active consumers in this build.
enum Foggles {
    private static let values: [String: Bool] = {
        guard let url = Bundle.main.url(forResource: "Foggle", withExtension: "plist"),
              let data = try? Data(contentsOf: url),
              let plist = try? PropertyListSerialization.propertyList(
                from: data, options: [], format: nil) as? [String: Bool] else {
            return [:]
        }
        return plist
    }()

    static func isEnabled(_ name: String) -> Bool { values[name] ?? false }
}
