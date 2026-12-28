// Preferences.swift
// FrameLit

import AppKit
import Combine
import Foundation

// MARK: - Preference keys

enum PreferenceKey: String, CaseIterable {
    // General
    case launchAtLogin
    case hideMenuBarIcon
    case hideDockIcon
    case autoCenterOnFocus
    case preferencesSync
    case freshStart
    case settingsOpened
    case launchCounter
    case lastMigratedVersion
    case legacyLoginItemMigrationComplete
    case lastPreferenceSync
    case reviewShown
    case reviewCounter

    // Mouse
    case snapWindows
    case restoreToOriginalSize

    // Spacing
    case paddingAroundWindows
    case fitTightlyToScreenEdges
    case avoidDockAndMenuBar

    // Activation areas
    case activationAreaScale
    case activationAreaEdgeWidth

    // Target areas
    case targetAreaAppearance
    case targetAreaBackgroundColor
    case targetAreaOutlineColor
    case targetAreaOutlineWidth

    // Command lists
    case horizontalCommands
    case verticalCommands
    case commandGridPresets = "commandGridPresets"
    case horizontalExpanded
    case verticalExpanded

    // Blacklist
    case userBlacklist

    // Dialogs
    case hideRemoveCommandDialog
    case hideRemoveSegmentDialog
}

enum TargetAreaAppearance: String, Codable, CaseIterable {
    case automatic
    case light
    case dark
    case inverse
    case custom
}

// MARK: - Store

/// Observable preference store using FrameLit's independent preference domain.
final class Preferences: ObservableObject {

    static let suiteName = AppIdentity.bundleIdentifier
    static let isolatedSuiteEnvironmentKey = "FRAMELIT_DEFAULTS_SUITE"

    /// Active defaults domain. Production always uses `suiteName`; tests and
    /// live verification can pass `FRAMELIT_DEFAULTS_SUITE` to run isolated
    /// without touching user preferences.
    static var activeSuiteName: String {
        if let override = ProcessInfo.processInfo.environment[isolatedSuiteEnvironmentKey]?
            .trimmingCharacters(in: .whitespacesAndNewlines),
           !override.isEmpty {
            return override
        }
        return suiteName
    }

    static var isUsingIsolatedSuite: Bool {
        activeSuiteName != suiteName
    }

    private let defaults: UserDefaults
    private let syncStore: NSUbiquitousKeyValueStore?

    /// Serialises command lists and exposes them to the UI.
    @Published var horizontalCommands: [CommandSpec]
    @Published var verticalCommands: [CommandSpec]

    private var observers: [String: AnyCancellable] = [:]

    init(defaults: UserDefaults? = nil,
         ubiquitousStore: NSUbiquitousKeyValueStore? = nil) {
        let resolvedStore = defaults
            ?? UserDefaults(suiteName: Preferences.activeSuiteName)
            ?? .standard
        if defaults == nil, !Preferences.isUsingIsolatedSuite {
            AppIdentity.migratePreferencesIfNeeded(to: resolvedStore)
        }
        self.defaults = resolvedStore
        self.syncStore = ubiquitousStore
        self.horizontalCommands = Preferences.loadCommands(axis: .horizontal, from: resolvedStore)
        self.verticalCommands = Preferences.loadCommands(axis: .vertical, from: resolvedStore)
        registerDefaults()
        observeUbiquitousStore()
    }

    // MARK: Defaults

    /// Registers default values for a fresh installation.
    func registerDefaults() {
        defaults.register(defaults: [
            PreferenceKey.launchAtLogin.rawValue: false,
            PreferenceKey.hideMenuBarIcon.rawValue: false,
            PreferenceKey.hideDockIcon.rawValue: true,
            PreferenceKey.autoCenterOnFocus.rawValue: false,
            PreferenceKey.preferencesSync.rawValue: false,
            PreferenceKey.freshStart.rawValue: true,
            PreferenceKey.settingsOpened.rawValue: false,
            PreferenceKey.launchCounter.rawValue: 0,
            PreferenceKey.reviewShown.rawValue: false,
            PreferenceKey.reviewCounter.rawValue: 0,

            PreferenceKey.snapWindows.rawValue: false,
            PreferenceKey.restoreToOriginalSize.rawValue: true,

            PreferenceKey.paddingAroundWindows.rawValue: 0,
            PreferenceKey.fitTightlyToScreenEdges.rawValue: false,
            PreferenceKey.avoidDockAndMenuBar.rawValue: true,

            PreferenceKey.activationAreaScale.rawValue: 80,
            PreferenceKey.activationAreaEdgeWidth.rawValue: 8,

            PreferenceKey.targetAreaAppearance.rawValue: TargetAreaAppearance.automatic.rawValue,
            PreferenceKey.targetAreaBackgroundColor.rawValue: "00ADFF26",
            PreferenceKey.targetAreaOutlineColor.rawValue: "2C92FABF",
            PreferenceKey.targetAreaOutlineWidth.rawValue: 2,

            PreferenceKey.horizontalExpanded.rawValue: true,
            PreferenceKey.verticalExpanded.rawValue: false,

            PreferenceKey.hideRemoveCommandDialog.rawValue: false,
            PreferenceKey.hideRemoveSegmentDialog.rawValue: false,
        ])
    }

    // MARK: Typed accessors

    private func bool(_ key: PreferenceKey) -> Bool {
        defaults.bool(forKey: key.rawValue)
    }

    /// Write to iCloud only while syncing is enabled.
    private func syncToRemote(_ value: Any, for key: PreferenceKey) {
        guard preferencesSync else { return }
        syncStore?.set(value, forKey: key.rawValue)
    }

    private func set(_ key: PreferenceKey, _ value: Bool) {
        defaults.set(value, forKey: key.rawValue)
        syncToRemote(value, for: key)
        objectWillChange.send()
    }

    private func int(_ key: PreferenceKey) -> Int {
        defaults.integer(forKey: key.rawValue)
    }

    private func set(_ key: PreferenceKey, _ value: Int) {
        defaults.set(value, forKey: key.rawValue)
        syncToRemote(value, for: key)
        objectWillChange.send()
    }

    private func double(_ key: PreferenceKey) -> Double {
        defaults.double(forKey: key.rawValue)
    }

    private func set(_ key: PreferenceKey, _ value: Double) {
        defaults.set(value, forKey: key.rawValue)
        syncToRemote(value, for: key)
        objectWillChange.send()
    }

    private func string(_ key: PreferenceKey) -> String {
        defaults.string(forKey: key.rawValue) ?? ""
    }

    private func set(_ key: PreferenceKey, _ value: String) {
        defaults.set(value, forKey: key.rawValue)
        syncToRemote(value, for: key)
        objectWillChange.send()
    }

    // MARK: Public surface

    var launchAtLogin: Bool {
        get { bool(.launchAtLogin) }
        set { set(.launchAtLogin, newValue) }
    }

    var hideMenuBarIcon: Bool {
        get { bool(.hideMenuBarIcon) }
        set { set(.hideMenuBarIcon, newValue) }
    }

    var hideDockIcon: Bool {
        get { bool(.hideDockIcon) }
        set { set(.hideDockIcon, newValue) }
    }

    var autoCenterOnFocus: Bool {
        get { bool(.autoCenterOnFocus) }
        set { set(.autoCenterOnFocus, newValue) }
    }

    var preferencesSync: Bool {
        get { bool(.preferencesSync) }
        set { set(.preferencesSync, newValue) }
    }

    var freshStart: Bool {
        get { bool(.freshStart) }
        set { set(.freshStart, newValue) }
    }

    var snapWindows: Bool {
        get { bool(.snapWindows) }
        set { set(.snapWindows, newValue) }
    }

    var restoreToOriginalSize: Bool {
        get { bool(.restoreToOriginalSize) }
        set { set(.restoreToOriginalSize, newValue) }
    }

    var paddingAroundWindows: Double {
        get { double(.paddingAroundWindows) }
        set { set(.paddingAroundWindows, newValue) }
    }

    var fitTightlyToScreenEdges: Bool {
        get { bool(.fitTightlyToScreenEdges) }
        set { set(.fitTightlyToScreenEdges, newValue) }
    }

    var avoidDockAndMenuBar: Bool {
        get { bool(.avoidDockAndMenuBar) }
        set { set(.avoidDockAndMenuBar, newValue) }
    }

    var activationAreaScale: Double {
        get { double(.activationAreaScale) }
        set { set(.activationAreaScale, newValue) }
    }

    var activationAreaEdgeWidth: Double {
        get { double(.activationAreaEdgeWidth) }
        set { set(.activationAreaEdgeWidth, newValue) }
    }

    var targetAreaAppearance: TargetAreaAppearance {
        get { TargetAreaAppearance(rawValue: string(.targetAreaAppearance)) ?? .automatic }
        set { set(.targetAreaAppearance, newValue.rawValue) }
    }

    var targetAreaBackgroundColor: NSColor {
        get { NSColor(hex: string(.targetAreaBackgroundColor)) ?? .clear }
        set { set(.targetAreaBackgroundColor, newValue.hexRGBA) }
    }

    var targetAreaOutlineColor: NSColor {
        get { NSColor(hex: string(.targetAreaOutlineColor)) ?? .clear }
        set { set(.targetAreaOutlineColor, newValue.hexRGBA) }
    }

    var targetAreaOutlineWidth: Double {
        get { double(.targetAreaOutlineWidth) }
        set { set(.targetAreaOutlineWidth, newValue) }
    }

    /// Persisted user blacklist. The stored property is `userBlacklist` in the
    /// reflection table (`PreferencesViewModel._userBlacklist`); the type
    /// `UserAppBlacklist` is a separate enum, not a key.
    var storedUserBlacklist: [String] {
        get { defaults.stringArray(forKey: PreferenceKey.userBlacklist.rawValue) ?? [] }
        set {
            defaults.set(newValue, forKey: PreferenceKey.userBlacklist.rawValue)
            objectWillChange.send()
        }
    }

    /// Each editor page owns its lens. Values are validated dropdown titles;
    /// no geometry is read or written when this preference changes.
    func gridPreset(for command: CommandSpec) -> GridPreset {
        let stored = defaults.dictionary(forKey: PreferenceKey.commandGridPresets.rawValue)
        guard let title = stored?[command.id.uuidString] as? String,
              let preset = GridPreset.saved(title, for: command.axis) else {
            return .finest(for: command.axis)
        }
        return preset
    }

    func setGridPreset(_ preset: GridPreset, for command: CommandSpec) {
        var stored = defaults.dictionary(forKey: PreferenceKey.commandGridPresets.rawValue) ?? [:]
        stored[command.id.uuidString] = preset.title
        defaults.set(stored, forKey: PreferenceKey.commandGridPresets.rawValue)
        syncToRemote(stored, for: .commandGridPresets)
    }

    var hideRemoveCommandDialog: Bool {
        get { bool(.hideRemoveCommandDialog) }
        set { set(.hideRemoveCommandDialog, newValue) }
    }

    var hideRemoveSegmentDialog: Bool {
        get { bool(.hideRemoveSegmentDialog) }
        set { set(.hideRemoveSegmentDialog, newValue) }
    }

    // MARK: Generic access

    /// Read a preference through the typed surface so registered defaults are
    /// honoured. Used by the settings form.
    func value(for key: PreferenceKey) -> Any? {
        switch key {
        case .launchAtLogin: return launchAtLogin
        case .hideMenuBarIcon: return hideMenuBarIcon
        case .hideDockIcon: return hideDockIcon
        case .autoCenterOnFocus: return autoCenterOnFocus
        case .preferencesSync: return preferencesSync
        case .snapWindows: return snapWindows
        case .restoreToOriginalSize: return restoreToOriginalSize
        case .paddingAroundWindows: return paddingAroundWindows
        case .fitTightlyToScreenEdges: return fitTightlyToScreenEdges
        case .avoidDockAndMenuBar: return avoidDockAndMenuBar
        case .activationAreaScale: return activationAreaScale
        case .activationAreaEdgeWidth: return activationAreaEdgeWidth
        case .targetAreaOutlineWidth: return targetAreaOutlineWidth
        case .hideRemoveCommandDialog: return hideRemoveCommandDialog
        case .hideRemoveSegmentDialog: return hideRemoveSegmentDialog
        default:
            if defaults.object(forKey: key.rawValue) == nil { return nil }
            return defaults.object(forKey: key.rawValue)
        }
    }

    /// Write a preference through the typed surface.
    func setValue(_ value: Any?, for key: PreferenceKey) {
        switch key {
        case .launchAtLogin: launchAtLogin = value as? Bool ?? false
        case .hideMenuBarIcon: hideMenuBarIcon = value as? Bool ?? false
        case .hideDockIcon: hideDockIcon = value as? Bool ?? true
        case .autoCenterOnFocus: autoCenterOnFocus = value as? Bool ?? false
        case .preferencesSync: preferencesSync = value as? Bool ?? false
        case .snapWindows: snapWindows = value as? Bool ?? false
        case .restoreToOriginalSize: restoreToOriginalSize = value as? Bool ?? false
        case .paddingAroundWindows: paddingAroundWindows = value as? Double ?? 0
        case .fitTightlyToScreenEdges: fitTightlyToScreenEdges = value as? Bool ?? false
        case .avoidDockAndMenuBar: avoidDockAndMenuBar = value as? Bool ?? true
        case .activationAreaScale: activationAreaScale = value as? Double ?? 0
        case .activationAreaEdgeWidth: activationAreaEdgeWidth = value as? Double ?? 0
        case .targetAreaOutlineWidth: targetAreaOutlineWidth = value as? Double ?? 0
        case .hideRemoveCommandDialog: hideRemoveCommandDialog = value as? Bool ?? false
        case .hideRemoveSegmentDialog: hideRemoveSegmentDialog = value as? Bool ?? false
        case .horizontalExpanded, .verticalExpanded: set(key, value as? Bool ?? false)
        case .targetAreaAppearance:
            if let value = value as? String { set(key, value) }
        default: break
        }
    }

    // MARK: Command persistence

    static func loadCommands(axis: CommandAxis, from defaults: UserDefaults) -> [CommandSpec] {
        let key = axis == .horizontal ? PreferenceKey.horizontalCommands.rawValue
                                      : PreferenceKey.verticalCommands.rawValue
        if let data = defaults.data(forKey: key) {
            do {
                let decoded = try JSONDecoder().decode([CommandSpec].self, from: data)
                return CommandMigration.removingDisplayMovement(from: decoded)
            } catch {
                let backupKey = "\(key).corruptBackup"
                if defaults.data(forKey: backupKey) == nil {
                    defaults.set(data, forKey: backupKey)
                }
                DiagnosticLog.shared.log(.error, .preferences, "commands-decode-failed",
                                         ["axis": axis.rawValue])
            }
        }
        return CommandMigration.removingDisplayMovement(from: CommandDefaults.bundled(axis: axis))
    }

    func saveCommands() {
        let currentHorizontal = horizontalCommands
        let currentVertical = verticalCommands
        let cleanedHorizontal = CommandMigration.removingDisplayMovement(from: currentHorizontal)
        let cleanedVertical = CommandMigration.removingDisplayMovement(from: currentVertical)
        if currentHorizontal != cleanedHorizontal { horizontalCommands = cleanedHorizontal }
        if currentVertical != cleanedVertical { verticalCommands = cleanedVertical }
        do {
            let data = try JSONEncoder().encode(horizontalCommands)
            defaults.set(data, forKey: PreferenceKey.horizontalCommands.rawValue)
            syncToRemote(data, for: .horizontalCommands)
        } catch {
            DiagnosticLog.shared.log(.error, .preferences, "commands-encode-failed",
                                     ["axis": CommandAxis.horizontal.rawValue])
        }
        do {
            let data = try JSONEncoder().encode(verticalCommands)
            defaults.set(data, forKey: PreferenceKey.verticalCommands.rawValue)
            syncToRemote(data, for: .verticalCommands)
        } catch {
            DiagnosticLog.shared.log(.error, .preferences, "commands-encode-failed",
                                     ["axis": CommandAxis.vertical.rawValue])
        }
    }

    /// Restore a section to its shipped defaults.
    /// Mirrors the shipping app's "Restore to defaults" sheet, whose three
    /// options are "Restore All", "Restore Commands", "Restore Preferences".
    enum ResetScope { case all, commands, preferences }

    func reset(_ scope: ResetScope) {
        switch scope {
        case .all:
            resetCommands()
            resetPreferences()
        case .commands:
            resetCommands()
        case .preferences:
            resetPreferences()
        }
    }

    private func resetCommands() {
        horizontalCommands = CommandDefaults.bundled(axis: .horizontal)
        verticalCommands = CommandDefaults.bundled(axis: .vertical)
        saveCommands()
    }

    private func resetPreferences() {
        for key in PreferenceKey.allCases {
            switch key {
            // A reset restores preferences, but must not re-import a legacy
            // login-item entry which the public API cannot remove.
            case .horizontalCommands, .verticalCommands, .legacyLoginItemMigrationComplete: continue
            default: defaults.removeObject(forKey: key.rawValue)
            }
        }
        registerDefaults()
        objectWillChange.send()
    }

    // MARK: iCloud

    /// Mirrors `PreferencesConductor`: keys arriving from iCloud are applied
    /// locally. The shipping app logs "UKVS values on server changed. Updated
    /// preferences keys are: %s." and "UKVS quota exceeded (1MB).".
    private func observeUbiquitousStore() {
        guard let syncStore else { return }
        observers["external"] = NotificationCenter.default
            .publisher(for: NSUbiquitousKeyValueStore.didChangeExternallyNotification,
                       object: syncStore)
            .sink { [weak self] note in
                guard let self, self.preferencesSync else { return }
                let reason = note.userInfo?[NSUbiquitousKeyValueStoreChangeReasonKey] as? Int
                if reason == NSUbiquitousKeyValueStoreQuotaViolationChange {
                    NSLog("UKVS quota exceeded (1MB).")
                    return
                }
                let keys = note.userInfo?[NSUbiquitousKeyValueStoreChangedKeysKey] as? [String] ?? []
                NSLog("UKVS values on server changed. Updated preferences keys are: %@.", keys.joined(separator: ", "))
                self.reloadCommandLists()
                self.objectWillChange.send()
            }
    }

    /// Reload the two command arrays without touching in-flight edits.
    func reloadCommandLists() {
        horizontalCommands = Preferences.loadCommands(axis: .horizontal, from: defaults)
        verticalCommands = Preferences.loadCommands(axis: .vertical, from: defaults)
    }
}

/// Removes the retired display-movement commands from built-in, imported, and
/// previously synced lists while preserving every other user command and its
/// order. Their enum cases remain decodable so an upgrade never invalidates an
/// entire list just because it contains an obsolete row.
enum CommandMigration {
    private static let retiredDisplayMovementLegacyKeys: Set<String> = [
        "moveWindowToNextDisplay",
        "moveWindowToPreviousDisplay",
    ]

    static let retiredDisplayMovementTypes: Set<SpecialCommandType> = [.nextDisplay, .previousDisplay]
    static let retiredDisplayMovementNames: Set<String> = [
        "command:default.name.nextDisplay",
        "command:default.name.previousDisplay",
    ]

    static func removingDisplayMovement(from commands: [CommandSpec]) -> [CommandSpec] {
        commands.filter { command in
            if let specialType = command.specialType,
               retiredDisplayMovementTypes.contains(specialType) { return false }
            if command.category == .special {
                if retiredDisplayMovementNames.contains(command.name ?? "") { return false }
                if let legacyKey = command.legacyKey,
                   retiredDisplayMovementLegacyKeys.contains(legacyKey) { return false }
            }
            return true
        }
    }
}

// MARK: - Colour helpers

extension NSColor {
    /// Parses the shipping app's 8-character `RRGGBBAA` hex form.
    convenience init?(hex: String) {
        var value = hex.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        if value.hasPrefix("#") { value.removeFirst() }
        guard value.count == 8, let raw = UInt32(value, radix: 16) else { return nil }
        self.init(srgbRed: CGFloat((raw >> 24) & 0xFF) / 255.0,
                  green: CGFloat((raw >> 16) & 0xFF) / 255.0,
                  blue: CGFloat((raw >> 8) & 0xFF) / 255.0,
                  alpha: CGFloat(raw & 0xFF) / 255.0)
    }

    var hexRGBA: String {
        guard let rgb = usingColorSpace(.sRGB) else { return "000000FF" }
        let r = Int(round(rgb.redComponent * 255))
        let g = Int(round(rgb.greenComponent * 255))
        let b = Int(round(rgb.blueComponent * 255))
        let a = Int(round(rgb.alphaComponent * 255))
        return String(format: "%02X%02X%02X%02X", r, g, b, a)
    }
}
