// Blacklist.swift
// FrameLit

import AppKit
import Foundation

/// Built-in application exclusions.
enum FactoryBlacklist {

    /// Bundle identifiers the shipping app treats specially, together with the
    /// minimum version below which they are excluded.
    static let versionGated: [String: String] = [
        "com.apple.garageband": "6.0.0",
        "com.apple.iPhoto": "9.0.0",
    ]

    /// Adobe products that are allowed through despite matching the Adobe
    /// prefix rules.
    static let saneAdobeIdentifiers: Set<String> = [
        "com.adobe.Reader",
        "adobe.SpeedGrade",
        "com.adobe.acc.AdobeCreativeCloud",
        "com.adobe.PDApp",
    ]

    static func isAdobeApplication(bundleIdentifier: String?) -> Bool {
        guard let id = bundleIdentifier else { return false }
        return id.hasPrefix("com.adobe")
            || id.hasPrefix("com.macromedia")
            || id.hasPrefix("adobe")
    }

    /// Mirrors `isSaneAdobeApplication:`. Also implements the "last modified
    /// after 2020-01-01" escape hatch the shipping code applies to unknown
    /// Adobe builds.
    static func isSaneAdobeApplication(bundleIdentifier: String?,
                                       executableURL: URL?) -> Bool {
        guard let id = bundleIdentifier else { return false }
        if id == "com.adobe.Reader" { return true }
        if id.lowercased().hasPrefix("com.adobe.acrobat") { return true }
        if saneAdobeIdentifiers.contains(id) { return true }

        // Newer Adobe builds are allowed when their bundle was touched after
        // the cutoff the shipping binary hard-codes (0x41d6064b20000000 as a
        // Double is 2020-01-01T00:00:00Z).
        let cutoff = Date(timeIntervalSince1970: 1_577_836_800)
        if let url = executableURL,
           let attrs = try? FileManager.default.attributesOfItem(atPath: url.path),
           let modified = attrs[.modificationDate] as? Date {
            return modified > cutoff
        }
        return false
    }

    /// Version test used by the GarageBand / iPhoto gates.
    static func isAtLeastVersion(_ version: String, minimum: String) -> Bool {
        version.compare(minimum, options: .numeric) != .orderedAscending
    }

    /// Mirrors `containsApplication:` — true when the app must NOT be tiled.
    static func containsApplication(_ app: NSRunningApplication) -> Bool {
        let id = app.bundleIdentifier

        if isAdobeApplication(bundleIdentifier: id) {
            return !isSaneAdobeApplication(bundleIdentifier: id,
                                           executableURL: app.executableURL)
        }

        if let id, let minimum = versionGated[id] {
            let version = shortVersion(for: app)
            if !isAtLeastVersion(version, minimum: minimum) {
                return true
            }
        }
        return false
    }

    private static func shortVersion(for app: NSRunningApplication) -> String {
        guard let url = app.bundleURL,
              let bundle = Bundle(url: url) else { return "0" }
        return bundle.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0"
    }
}

/// Notification posted by `UserBlacklist` on every mutation.
extension Notification.Name {
    static let appListDidChange = Notification.Name("AppListDidChangeNotification")
}

/// User-configured application ignore list.
///
/// Announces every mutation in three ways so observers can subscribe via
/// notifications, the delegate callback, or `AppListDidChangeNotification`.
/// Persistence is owned by `Preferences` via `snapshot()` and `restore(_:)`.
final class UserBlacklist {

    /// Posted whenever the set changes. Kept for source compatibility with the
    /// earlier constant name.
    static let didChangeNotification = Notification.Name.appListDidChange

    weak var delegate: UserBlacklistDelegate?

    /// Notification center used to broadcast blacklist changes.
    let radio = NotificationCenter.default

    /// In-memory set of ignored bundle identifiers.
    private(set) var bundleIdentifiers: Set<String>

    /// Array view of ignored bundle identifiers.
    var list: [String] { Array(bundleIdentifiers) }

    init(initial: [String] = []) {
        self.bundleIdentifiers = Set(initial)
    }

    /// The identifiers to persist, in a stable order.
    func snapshot() -> [String] {
        bundleIdentifiers.sorted()
    }

    /// Replace the in-memory set from stored preferences, without announcing.
    func restore(_ identifiers: [String]) {
        bundleIdentifiers = Set(identifiers)
    }

    func contains(_ app: NSRunningApplication) -> Bool {
        guard let id = app.bundleIdentifier else { return false }
        return bundleIdentifiers.contains(id)
    }

    func add(_ app: NSRunningApplication) {
        guard let id = app.bundleIdentifier else { return }
        bundleIdentifiers.insert(id)
        persist()
    }

    func remove(_ app: NSRunningApplication) {
        guard let id = app.bundleIdentifier else { return }
        bundleIdentifiers.remove(id)
        persist()
    }

    func toggle(_ app: NSRunningApplication) {
        if contains(app) { remove(app) } else { add(app) }
    }

    /// Mirrors `setList:` — adds the identifiers, then announces the change
    /// three ways.
    func setList(_ identifiers: [String]) {
        willChangeValue(forKey: "list")
        bundleIdentifiers.formUnion(identifiers)
        didChangeValue(forKey: "list")
        announce()
    }

    private func persist() {
        // No storage here: the owner writes `snapshot()` to preferences.
        announce()
    }

    /// Broadcasts the change to the delegate and notification center.
    private func announce() {
        delegate?.didChangeList(self)
        radio.post(name: .appListDidChange, object: self)
    }

    // KVO compliance, matching the ObjC class's explicit will/did calls.
    //
    // `UserBlacklist` is a Swift class, not `NSObject`, so it cannot carry real
    // KVO. The equivalent is a pair of plain notifications with the same names,
    // posted around the mutation so an observer sees the same ordering the ObjC
    // class produces. A consumer that needs the value reads `list` in the
    // "did" notification, exactly as it would in a KVO callback.
    static let willChangeList = Notification.Name("UserBlacklist.willChange.list")
    static let didChangeListNotification = Notification.Name("UserBlacklist.didChange.list")

    private func willChangeValue(forKey key: String) {
        guard key == "list" else { return }
        radio.post(name: Self.willChangeList, object: self)
    }

    private func didChangeValue(forKey key: String) {
        guard key == "list" else { return }
        radio.post(name: Self.didChangeListNotification, object: self)
    }
}

protocol UserBlacklistDelegate: AnyObject {
    /// Called with the updated list on every mutation.
    func didChangeList(_ blacklist: UserBlacklist)
}

/// Mirror of the combined check the focus observer performs each time the
/// frontmost application changes. `FocusObserver` logs
/// "App enabled: %{bool}d" and "Current app supported: %{bool}d".
final class ApplicationFilter {

    private let userBlacklist: UserBlacklist
    private let selfBundleIdentifier = Bundle.main.bundleIdentifier

    init(userBlacklist: UserBlacklist) {
        self.userBlacklist = userBlacklist
    }

    /// True when FrameLit may manage windows of this application.
    func isSupported(_ app: NSRunningApplication?) -> Bool {
        guard let app else { return false }
        if app.bundleIdentifier == selfBundleIdentifier { return false }
        if app.isTerminated { return false }
        if FactoryBlacklist.containsApplication(app) { return false }
        if userBlacklist.contains(app) { return false }
        return true
    }
}
