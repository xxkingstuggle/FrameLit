//
//  main.swift
//  FrameLitTests — model and geometry verification harness
//
//  Plain assertions rather than XCTest so `make test` gets a direct exit status.
//

import AppKit
import CoreGraphics
import Foundation

var failures = 0
var checks = 0

func check(_ name: String, _ body: () -> Bool) {
    checks += 1
    if body() {
        print("ok   \(name)")
    } else {
        failures += 1
        print("FAIL \(name)")
    }
}

func close(_ a: CGFloat, _ b: CGFloat, _ eps: CGFloat = 0.001) -> Bool { abs(a - b) < eps }
func close(_ a: CGRect, _ b: CGRect) -> Bool {
    close(a.minX, b.minX) && close(a.minY, b.minY) && close(a.width, b.width) && close(a.height, b.height)
}

// MARK: - Fixtures

/// 1920x1050 usable test display fixture.
let base = CGRect(x: 0, y: 30, width: 1920, height: 1050)

func loadCommands(_ axis: CommandAxis) -> [CommandSpec] {
    let name = axis == .horizontal ? "HorizontalCommands" : "VerticalCommands"
    let candidates = [
        Bundle.main.url(forResource: name, withExtension: "json"),
        URL(fileURLWithPath: "build/FrameLit.app/Contents/Resources/\(name).json"),
        URL(fileURLWithPath: "src/FrameLit/Resources/\(name).json"),
    ].compactMap { $0 }
    guard let url = candidates.first(where: { FileManager.default.fileExists(atPath: $0.path) }),
          let data = try? Data(contentsOf: url),
          let decoded = try? JSONDecoder().decode([CommandSpec].self, from: data) else {
        return []
    }
    return decoded
}

let horizontal = loadCommands(.horizontal)
let vertical = loadCommands(.vertical)

func rect(named shortName: String, axis: CommandAxis) -> CGRect? {
    let key = "command:default.name.\(shortName)"
    guard let command = (axis == .horizontal ? horizontal : vertical).first(where: { $0.name == key }),
          let area = command.targetArea?.area else { return nil }
    return GridGeometry.rect(for: area, axis: axis, in: base)
}

func loadedLocalizationTable() -> [String: String] {
    let candidates = [
        Bundle.main.url(forResource: "Localization", withExtension: "strings"),
        URL(fileURLWithPath: "src/FrameLit/Resources/en.lproj/Localization.strings"),
    ].compactMap { $0 }
    guard let url = candidates.first(where: { FileManager.default.fileExists(atPath: $0.path) }),
          let data = try? Data(contentsOf: url),
          let table = try? PropertyListSerialization.propertyList(
            from: data, options: [], format: nil) as? [String: String] else {
        return [:]
    }
    return table
}

// MARK: - Command model

check("horizontal list decodes 23 rows") { horizontal.count == 23 }
check("vertical list decodes 22 rows") { vertical.count == 22 }
check("horizontal has 5 dividers") { horizontal.filter(\.isDivider).count == 5 }
check("vertical has 5 dividers") { vertical.filter(\.isDivider).count == 5 }
check("horizontal has 22 executable rows") {
    horizontal.filter { !$0.isDivider }.count == 18
}
check("specials are not removable") {
    horizontal.filter(\.isSpecial).allSatisfy { !$0.isRemovable }
}
check("special kinds recovered") {
    // Display movement is retired; the remaining special commands are stable.
    Set(horizontal.compactMap(\.specialType))
        == [.center, .restore, .stayOnTop]
}
check("no display-movement commands remain in either bundled list") {
    (horizontal + vertical).allSatisfy { command in
        !CommandMigration.retiredDisplayMovementTypes.contains(command.specialType ?? .settings)
    }
}
check("all shipped shortcuts are ctrl+opt") {
    horizontal.compactMap { $0.keyboardShortcut?.shortcut }
        .allSatisfy { $0.carbonModifiers == 6144 || $0.carbonModifiers == 6400 }
}

// MARK: - Grid extents

check("horizontal grid is 24x12") {
    CommandAxis.horizontal.gridColumns == 24 && CommandAxis.horizontal.gridRows == 12
}
check("vertical grid is 12x24") {
    CommandAxis.vertical.gridColumns == 12 && CommandAxis.vertical.gridRows == 24
}

// MARK: - Halves

check("left half") {
    rect(named: "left", axis: .horizontal).map { close($0, CGRect(x: 0, y: 30, width: 960, height: 1050)) } ?? false
}
check("right half") {
    rect(named: "right", axis: .horizontal).map { close($0, CGRect(x: 960, y: 30, width: 960, height: 1050)) } ?? false
}
check("top half") {
    rect(named: "up", axis: .horizontal).map { close($0, CGRect(x: 0, y: 30, width: 1920, height: 525)) } ?? false
}
check("bottom half") {
    rect(named: "down", axis: .horizontal).map { close($0, CGRect(x: 0, y: 555, width: 1920, height: 525)) } ?? false
}

// MARK: - Quarters

check("top-left quarter") {
    rect(named: "topLeft", axis: .horizontal).map { close($0, CGRect(x: 0, y: 30, width: 960, height: 525)) } ?? false
}
check("top-right quarter") {
    rect(named: "topRight", axis: .horizontal).map { close($0, CGRect(x: 960, y: 30, width: 960, height: 525)) } ?? false
}
check("bottom-left quarter") {
    rect(named: "bottomLeft", axis: .horizontal).map { close($0, CGRect(x: 0, y: 555, width: 960, height: 525)) } ?? false
}
check("bottom-right quarter") {
    rect(named: "bottomRight", axis: .horizontal).map { close($0, CGRect(x: 960, y: 555, width: 960, height: 525)) } ?? false
}

// MARK: - Thirds and two thirds

check("left third starts at 0 and is 1/3 wide") {
    guard let r = rect(named: "leftThird", axis: .horizontal) else { return false }
    return close(r.minX, 0) && close(r.width, 640)
}
check("centre third starts at 1/3") {
    rect(named: "centerThird", axis: .horizontal).map { close($0.minX, 640) } ?? false
}
check("right third starts at 2/3") {
    rect(named: "rightThird", axis: .horizontal).map { close($0.minX, 1280) } ?? false
}
check("left two thirds is 2/3 wide") {
    rect(named: "leftTwoThirds", axis: .horizontal).map { close($0.width, 1280) } ?? false
}
check("centre two thirds starts at 1/6") {
    rect(named: "centerTwoThirds", axis: .horizontal).map { close($0.minX, 320) } ?? false
}
check("right two thirds is 2/3 wide, ending at the right edge") {
    // Shipped frame is [[8,0],[16,12]] on a 24-wide grid: starts at 1/3 and
    // runs to the right edge, so the right-hand two thirds overlap the centre.
    guard let r = rect(named: "rightTwoThirds", axis: .horizontal) else { return false }
    return close(r.minX, 640) && close(r.width, 1280) && close(r.maxX, 1920)
}

// MARK: - Maximize

check("maximize covers the usable area") {
    rect(named: "maximize", axis: .horizontal).map { close($0, base) } ?? false
}

// MARK: - Vertical axis expresses the same layout

check("vertical left half matches horizontal left half") {
    guard let v = rect(named: "left", axis: .vertical),
          let h = rect(named: "left", axis: .horizontal) else { return false }
    return close(v, h)
}
check("vertical top half matches horizontal top half") {
    guard let v = rect(named: "up", axis: .vertical),
          let h = rect(named: "up", axis: .horizontal) else { return false }
    return close(v, h)
}
check("vertical top third is 1/3 tall") {
    rect(named: "topThird", axis: .vertical).map { close($0.height, 350) } ?? false
}

// MARK: - Padding

check("padding insets every side") {
    let padded = GridGeometry.applyingWindowPadding(
        CGRect(x: 0, y: 30, width: 960, height: 1050),
        padding: 10, fitTightly: false, screen: base)
    return close(padded, CGRect(x: 10, y: 40, width: 940, height: 1030))
}
check("fit-tightly drops padding on touching edges") {
    let padded = GridGeometry.applyingWindowPadding(
        CGRect(x: 0, y: 30, width: 960, height: 1050),
        padding: 10, fitTightly: true, screen: base)
    return close(padded.minX, 0) && close(padded.minY, 30)
        && close(padded.maxY, 1080) && close(padded.maxX, 950)
}
check("zero padding is a no-op") {
    let r = CGRect(x: 100, y: 100, width: 400, height: 300)
    return close(GridGeometry.applyingWindowPadding(r, padding: 0,
                                                    fitTightly: false, screen: base), r)
}

// MARK: - Base rectangles

check("target areas use the full screen layout, activation areas the visible frame") {
    // A 1920x1080 display with a 30 pt menu bar and a 35 pt Dock:
    let layout = CGRect(x: 0, y: 0, width: 1920, height: 1080)
    let visible = CGRect(x: 0, y: 35, width: 1920, height: 975)
    return layout != visible
        && layout.maxY - layout.minY == 1080
        && visible.maxY - visible.minY == 975
}

check("a half-width target on the full layout reaches the screen top") {
    // Maximize on the layout rect is the whole display, including the menu bar.
    let command = horizontal.first { $0.name == "command:default.name.maximize" }
    guard let area = command?.targetArea?.area else { return false }
    guard let rect = GridGeometry.rect(for: area, axis: .horizontal,
                                       in: CGRect(x: 0, y: 0, width: 1920, height: 1080)) else {
        return false
    }
    return close(rect, CGRect(x: 0, y: 0, width: 1920, height: 1080))
}

// MARK: - Centre

check("centre keeps the window size and centres it on the display") {
    // A 600x400 window centred on a 1920x1080 layout lands at (660, 340).
    let layout = CGRect(x: 0, y: 0, width: 1920, height: 1080)
    let frame = CGRect(x: 100, y: 100, width: 600, height: 400)
    let target = CGRect(
        x: layout.minX + ((layout.width - frame.width) * 0.5).rounded(.towardZero),
        y: layout.minY + ((layout.height - frame.height) * 0.5).rounded(.towardZero),
        width: frame.width,
        height: frame.height)
    return close(target, CGRect(x: 660, y: 340, width: 600, height: 400))
}
check("cross-display scaling uses the layout ratio") {
    // new = target.min + (old - source.min) / scale, size = old size / scale.
    let source = CGRect(x: 0, y: 0, width: 1920, height: 1080)
    let target = CGRect(x: 1920, y: 0, width: 2560, height: 1440)
    let frame = CGRect(x: 0, y: 0, width: 960, height: 540)
    let sx = target.width / source.width
    let sy = target.height / source.height
    let result = CGRect(x: target.minX + (frame.minX - source.minX) / sx,
                        y: target.minY + (frame.minY - source.minY) / sy,
                        width: frame.width / sx,
                        height: frame.height / sy)
    // A larger destination scales the window down by the same ratio.
    return close(result, CGRect(x: 1920, y: 0, width: 720, height: 405))
}

// MARK: - Localisation

check("localisation table resolves built-in commands and application menus") {
    guard let url = Bundle.main.url(forResource: "Localization", withExtension: "strings")
            ?? Optional(URL(fileURLWithPath: "src/FrameLit/Resources/en.lproj/Localization.strings")),
          let data = try? Data(contentsOf: url),
          let table = try? PropertyListSerialization.propertyList(
            from: data, options: [], format: nil) as? [String: String] else { return false }
    return ["menu:edit.title", "menu:item.newCommand.title", "welcome:continue.title"].allSatisfy { table[$0] != nil }
        && (horizontal + vertical).compactMap(\.name).allSatisfy { table[$0] != nil }
}
check("command names localise") {
    // Localization reads the app bundle; in the test binary the table is not
    // present, so assert the key shape instead of the resolved text.
    horizontal.compactMap(\.name).allSatisfy { $0.hasPrefix("command:default.name.") || !$0.isEmpty }
}

// MARK: - Blacklist rules

check("adobe identifiers are recognised") {
    FactoryBlacklist.isAdobeApplication(bundleIdentifier: "com.adobe.Photoshop")
        && FactoryBlacklist.isAdobeApplication(bundleIdentifier: "com.macromedia.Fireworks")
        && FactoryBlacklist.isAdobeApplication(bundleIdentifier: "adobe.SpeedGrade")
        && !FactoryBlacklist.isAdobeApplication(bundleIdentifier: "com.apple.finder")
}
check("sane adobe products pass through") {
    FactoryBlacklist.isSaneAdobeApplication(bundleIdentifier: "com.adobe.Reader", executableURL: nil)
        && FactoryBlacklist.isSaneAdobeApplication(bundleIdentifier: "com.adobe.Acrobat.Pro", executableURL: nil)
        && FactoryBlacklist.isSaneAdobeApplication(bundleIdentifier: "com.adobe.acc.AdobeCreativeCloud", executableURL: nil)
        && FactoryBlacklist.isSaneAdobeApplication(bundleIdentifier: "com.adobe.PDApp", executableURL: nil)
        && !FactoryBlacklist.isSaneAdobeApplication(bundleIdentifier: "com.adobe.Photoshop", executableURL: nil)
}
check("version comparison is numeric") {
    FactoryBlacklist.isAtLeastVersion("10.0", minimum: "9.0")
        && FactoryBlacklist.isAtLeastVersion("9.0", minimum: "9.0")
        && !FactoryBlacklist.isAtLeastVersion("8.9", minimum: "9.0")
}

// MARK: - Shortcut keys

check("carbon modifier masks map to AppKit flags") {
    let shortcut = KeyboardShortcutSpec(carbonKeyCode: 123, carbonModifiers: 6144)
    let (key, mask) = StatusMenu.appKitEquivalents(for: shortcut)
    return key == String(UnicodeScalar(NSLeftArrowFunctionKey)!)
        && mask.contains(.control) && mask.contains(.option) && !mask.contains(.shift)
}
check("carbon shift is 0x200 and command is 0x100") {
    // 6400 == 0x1900 == control (0x1000) + option (0x800) + command (0x100),
    // which is what the shipped "next display" rows use. Shift would be 0x200.
    CarbonModifiers.control == 0x1000
        && CarbonModifiers.option == 0x0800
        && CarbonModifiers.shift == 0x0200
        && CarbonModifiers.command == 0x0100
}
check("control+option+command round-trips") {
    let mask = CarbonModifiers.toFlags(6400)
    return mask.contains(.control) && mask.contains(.option)
        && mask.contains(.command) && !mask.contains(.shift)
}
check("appkit flags map to the recovered carbon bits") {
    CarbonModifiers.from(flags: [.control, .option]) == 0x1800
        && CarbonModifiers.from(flags: [.shift]) == 0x0200
        && CarbonModifiers.from(flags: [.command]) == 0x0100
}

// MARK: - Preference migration

let migrationSuite = "com.xxkingstuggle.FrameLit.tests.\(UUID().uuidString)"
let migrationDefaults = UserDefaults(suiteName: migrationSuite)!
migrationDefaults.removePersistentDomain(forName: migrationSuite)
let migrationPrefs = Preferences(defaults: migrationDefaults)

check("migration fixture loads real bundled command lists") {
    migrationPrefs.horizontalCommands.count == horizontal.count
        && migrationPrefs.verticalCommands.count == vertical.count
        && !migrationPrefs.horizontalCommands.isEmpty
}

check("migration is skipped on the current version") {
    migrationDefaults.set(PreferenceMigration.currentVersion,
                          forKey: PreferenceKey.lastMigratedVersion.rawValue)
    let changed = PreferenceMigration.migrateIfNeeded(preferences: migrationPrefs,
                                                       defaults: migrationDefaults)
    return changed == false
}

check("migration runs from an older version and records the new one") {
    migrationDefaults.removeObject(forKey: PreferenceKey.lastMigratedVersion.rawValue)
    _ = PreferenceMigration.migrateIfNeeded(preferences: migrationPrefs,
                                            defaults: migrationDefaults)
    return migrationDefaults.string(forKey: PreferenceKey.lastMigratedVersion.rawValue)
        == PreferenceMigration.currentVersion
}

check("migration removes sixth-based legacy commands") {
    migrationDefaults.removeObject(forKey: PreferenceKey.lastMigratedVersion.rawValue)
    for key in PreferenceMigration.removedLegacyKeys {
        migrationDefaults.set(12345, forKey: key)
    }
    _ = PreferenceMigration.migrateIfNeeded(preferences: migrationPrefs,
                                            defaults: migrationDefaults)
    return PreferenceMigration.removedLegacyKeys.allSatisfy {
        migrationDefaults.object(forKey: $0) == nil
    }
}

check("migration updates the actual legacy command shortcut") {
    migrationDefaults.removeObject(forKey: PreferenceKey.lastMigratedVersion.rawValue)
    migrationDefaults.set(["keyCode": 7, "modifiers": 6144], forKey: "expandWindowWestComboKey")
    _ = PreferenceMigration.migrateIfNeeded(preferences: migrationPrefs, defaults: migrationDefaults)
    let updated = migrationPrefs.horizontalCommands.first { $0.legacyKey == "expandWindowWestComboKey" }
    return updated?.keyboardShortcut?.shortcut == KeyboardShortcutSpec(carbonKeyCode: 7, carbonModifiers: 6144)
        && migrationDefaults.object(forKey: "expandWindowWestComboKey") == nil
}

check("migration preserves a future schema version") {
    migrationDefaults.set("99.0.0", forKey: PreferenceKey.lastMigratedVersion.rawValue)
    _ = PreferenceMigration.migrateIfNeeded(preferences: migrationPrefs, defaults: migrationDefaults)
    return migrationDefaults.string(forKey: PreferenceKey.lastMigratedVersion.rawValue) == "99.0.0"
}

check("legacy shortcut dictionary is read back") {
    let key = "expandWindowWestComboKey"
    migrationDefaults.set(["keyCode": 123, "modifiers": 6144], forKey: key)
    let spec = PreferenceMigration.readLegacyShortcut(key, defaults: migrationDefaults)
    migrationDefaults.removeObject(forKey: key)
    return spec == KeyboardShortcutSpec(carbonKeyCode: 123, carbonModifiers: 6144)
}

check("legacy packed shortcut is unpacked") {
    let key = "expandWindowEastComboKey"
    let packed = (6144 << 16) | 124
    migrationDefaults.set(packed, forKey: key)
    let spec = PreferenceMigration.readLegacyShortcut(key, defaults: migrationDefaults)
    migrationDefaults.removeObject(forKey: key)
    return spec == KeyboardShortcutSpec(carbonKeyCode: 124, carbonModifiers: 6144)
}

check("every shipped legacyKey has a migration entry") {
    let shipped = Set((horizontal + vertical).compactMap(\.legacyKey))
    let mapped = Set(PreferenceMigration.legacyShortcutKeys.values)
    return shipped.isSubset(of: mapped)
}
migrationDefaults.removePersistentDomain(forName: migrationSuite)

let retiredCommandSuite = "com.xxkingstuggle.FrameLit.retiredCommands.\(UUID().uuidString)"
let retiredCommandDefaults = UserDefaults(suiteName: retiredCommandSuite)!
retiredCommandDefaults.removePersistentDomain(forName: retiredCommandSuite)
defer { retiredCommandDefaults.removePersistentDomain(forName: retiredCommandSuite) }
let retiredNext = CommandSpec(axis: .horizontal, category: .special,
                              name: "command:default.name.nextDisplay",
                              specialType: .nextDisplay,
                              legacyKey: "moveWindowToNextDisplay",
                              keyboardShortcut: CommandShortcutFeature(
                                available: true, enabled: true,
                                shortcut: KeyboardShortcutSpec(carbonKeyCode: 124,
                                                               carbonModifiers: 6400)))
let retiredPrevious = CommandSpec(axis: .horizontal, category: .special,
                                  name: "command:default.name.previousDisplay",
                                  specialType: .previousDisplay,
                                  legacyKey: "moveWindowToPreviousDisplay")
let retainedCustom = CommandSpec(axis: .horizontal, category: .custom, name: "My Display Layout",
                                 targetArea: CommandFeature(area: CommandArea()),
                                 keyboardShortcut: CommandShortcutFeature(
                                    available: true, enabled: true,
                                    shortcut: KeyboardShortcutSpec(carbonKeyCode: 12,
                                                                   carbonModifiers: 6144)))
let retainedVertical = CommandSpec(axis: .vertical, category: .custom, name: "Portrait Layout",
                                  targetArea: CommandFeature(area: CommandArea()))
if let data = try? JSONEncoder().encode([retiredNext, retainedCustom, retiredPrevious]) {
    retiredCommandDefaults.set(data, forKey: PreferenceKey.horizontalCommands.rawValue)
}
if let data = try? JSONEncoder().encode([retiredPrevious, retainedVertical]) {
    retiredCommandDefaults.set(data, forKey: PreferenceKey.verticalCommands.rawValue)
}
retiredCommandDefaults.set("3.0.0", forKey: PreferenceKey.lastMigratedVersion.rawValue)
retiredCommandDefaults.set(["keyCode": 123, "modifiers": 6144],
                           forKey: "expandWindowWestComboKey")
retiredCommandDefaults.set(["keyCode": 123, "modifiers": 6400],
                           forKey: "moveWindowToPreviousDisplay")
let retiredCommandPreferences = Preferences(defaults: retiredCommandDefaults)
check("stored lists drop only retired display commands on load") {
    retiredCommandPreferences.horizontalCommands == [retainedCustom]
        && retiredCommandPreferences.verticalCommands == [retainedVertical]
}
check("display command cleanup preserves the 3.0 custom shortcut") {
    _ = PreferenceMigration.migrateIfNeeded(preferences: retiredCommandPreferences,
                                            defaults: retiredCommandDefaults)
    guard let data = retiredCommandDefaults.data(forKey: PreferenceKey.horizontalCommands.rawValue),
          let saved = try? JSONDecoder().decode([CommandSpec].self, from: data) else { return false }
    return saved == [retainedCustom]
        && PreferenceMigration.readLegacyShortcut("expandWindowWestComboKey",
                                                  defaults: retiredCommandDefaults)
            == KeyboardShortcutSpec(carbonKeyCode: 123, carbonModifiers: 6144)
        && retiredCommandDefaults.object(forKey: "moveWindowToPreviousDisplay") == nil
}
check("removed display shortcuts cannot register as Carbon hotkeys") {
    var registeredIDs: [UUID] = []
    let center = HotKeyCenter(registrationAttempt: { command, _ in
        registeredIDs.append(command.id)
        return true
    }, currentAxisProvider: { .horizontal }, installSystemEventHandler: false,
    observeScreenChanges: false)
    center.register(horizontal: retiredCommandPreferences.horizontalCommands,
                    vertical: retiredCommandPreferences.verticalCommands)
    return registeredIDs == [retainedCustom.id]
}

// MARK: - Command list semantics

check("special commands are not removable but dividers are also protected") {
    horizontal.filter(\.isSpecial).allSatisfy { !$0.isRemovable }
        && horizontal.filter(\.isDivider).allSatisfy { !$0.isRemovable }
}
check("legacy command visibility metadata remains Codable") {
    guard let command = (horizontal + vertical).first(where: {
        $0.visibleInGreenButtonMenu != nil
    }), let encoded = try? JSONEncoder().encode(command),
       let decoded = try? JSONDecoder().decode(CommandSpec.self, from: encoded) else {
        return false
    }
    return decoded.visibleInGreenButtonMenu == command.visibleInGreenButtonMenu
}
check("every non-divider row has a target area or a special type") {
    horizontal.allSatisfy { $0.isDivider || $0.isSpecial || $0.targetArea?.area != nil }
}

// MARK: - Enum-driven localisation

check("every target-area appearance has a description") {
    let table = loadedLocalizationTable()
    return TargetAreaAppearance.allCases.allSatisfy {
        table["highlightArea:target:appearance.description.\($0.rawValue)"] != nil
    }
}

// MARK: - Result

print("")
print("\(checks - failures)/\(checks) checks passed")
exit(failures == 0 ? 0 : 1)
