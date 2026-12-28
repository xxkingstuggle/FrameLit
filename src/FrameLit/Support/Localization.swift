// Localization.swift
// FrameLit

import Foundation

enum Localization {

    private static let table = loadTable(
        forPreferredLanguages: UserDefaults.standard.stringArray(forKey: "AppleLanguages")
            ?? Locale.preferredLanguages,
        bundle: .main
    )

    /// Return the locale used by the app's own tables. Chinese script and
    /// region variants deliberately share the Simplified Chinese UI.
    static func selectedLocalization(forPreferredLanguages languages: [String]) -> String {
        for language in languages {
            let normalized = language.replacingOccurrences(of: "_", with: "-").lowercased()
            if normalized == "zh" || normalized.hasPrefix("zh-") {
                return "zh-Hans"
            }
            if normalized == "en" || normalized.hasPrefix("en-") {
                return "en"
            }
        }
        return "en"
    }

    /// Load one localized strings table, falling back to English if a bundle
    /// is missing or has an unreadable translation table.
    static func loadTable(forPreferredLanguages languages: [String], bundle: Bundle) -> [String: String] {
        let requestedLocalization = selectedLocalization(forPreferredLanguages: languages)
        if let table = readTable(bundle: bundle, localization: requestedLocalization) {
            return table
        }
        if requestedLocalization != "en",
           let englishTable = readTable(bundle: bundle, localization: "en") {
            return englishTable
        }
        return [:]
    }

    private static func readTable(bundle: Bundle, localization: String) -> [String: String]? {
        guard let url = bundle.url(
            forResource: "Localization",
            withExtension: "strings",
            subdirectory: nil,
            localization: localization
        ) else {
            NSLog("Localization.strings for %@ not found in bundle %@", localization, bundle.bundlePath)
            return nil
        }
        guard let data = try? Data(contentsOf: url) else {
            NSLog("Localization.strings unreadable at %@", url.path)
            return nil
        }
        guard let parsed = (try? PropertyListSerialization.propertyList(
            from: data, options: [], format: nil
        )) as? [String: String] else {
            NSLog("Localization.strings could not be parsed (%d bytes)", data.count)
            return nil
        }
        return parsed
    }

    /// Look up a raw key, falling back to the key itself.
    static func string(_ key: String) -> String {
        string(key, using: table)
    }

    /// Resolve a key against an explicit locale and bundle. This keeps
    /// locale-specific behavior directly testable without changing defaults.
    static func string(_ key: String, forPreferredLanguages languages: [String], in bundle: Bundle) -> String {
        string(key, using: loadTable(forPreferredLanguages: languages, bundle: bundle))
    }

    private static func string(_ key: String, using table: [String: String]) -> String {
        table[key] ?? key
    }

    /// Look up a command name. Command rows store the key
    /// `command:default.name.<name>`; custom rows store the user's literal text.
    static func string(forCommandKey key: String) -> String {
        string(forCommandKey: key, using: table)
    }

    static func string(forCommandKey key: String, using table: [String: String]) -> String {
        if key.hasPrefix("command:") {
            return string(key, using: table)
        }
        return key
    }

    /// Look up a key with printf-style substitutions already applied.
    static func format(_ key: String, _ arguments: CVarArg...) -> String {
        format(key, arguments: arguments, using: table)
    }

    static func format(_ key: String, arguments: [CVarArg], using table: [String: String]) -> String {
        String(format: string(key, using: table), arguments: arguments)
    }
}
