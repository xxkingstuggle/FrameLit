// CommandSpec.swift
// FrameLit

import Foundation
import CoreGraphics

/// Which axis a command list belongs to. The horizontal list is laid out on a
/// 24 x 12 grid, the vertical list on a 12 x 24 grid — both represent the same
/// screen proportions, only the legend differs.
enum CommandAxis: String, Codable, CaseIterable {
    case horizontal
    case vertical

    var gridColumns: Int { self == .horizontal ? 24 : 12 }
    var gridRows: Int { self == .horizontal ? 12 : 24 }

    var displayName: String {
        switch self {
        case .horizontal: return "Horizontal"
        case .vertical: return "Vertical"
        }
    }
}

/// Category of a command row. Divider rows are separators with no behaviour.
enum CommandCategory: String, Codable {
    case custom
    case special
    case divider
}

/// The behaviour of a `special` command. Recovered from the `specialType`
/// values present in both shipped command lists.
enum SpecialCommandType: String, Codable {
    // Retained only to decode and discard persisted rows from prior releases.
    case nextDisplay
    case previousDisplay
    case center
    case restore
    case stayOnTop
    case settings
}

/// Explicit coordinate resolution for a frame. A missing value means the
/// command axis's legacy grid; global axis dimensions are never enlarged.
struct GridResolution: Codable, Equatable, Hashable {
    var columns: Int
    var rows: Int

    init(columns: Int, rows: Int) {
        self.columns = columns
        self.rows = rows
    }

    static func legacy(for axis: CommandAxis) -> GridResolution {
        GridResolution(columns: axis.gridColumns, rows: axis.gridRows)
    }
}

/// A rectangle on the command grid.
///
/// Legacy JSON is `frame: [[x, y], [w, h]]` on the axis's original grid. Edited
/// frames use a versioned object carrying their own resolution, so adding finer
/// presets cannot reinterpret existing layouts or repeatedly rescale them.
struct GridFrame: Codable, Equatable, Hashable {
    static let currentVersion = 1
    var origin: GridPoint
    var size: GridSize
    var version: Int?
    var grid: GridResolution?

    init(origin: GridPoint, size: GridSize,
         version: Int? = nil, grid: GridResolution? = nil) {
        self.origin = origin
        self.size = size
        self.version = version
        self.grid = grid
    }

    func resolution(for axis: CommandAxis) -> GridResolution {
        grid ?? .legacy(for: axis)
    }

    private enum CodingKeys: String, CodingKey {
        case version, grid, origin, size
    }

    init(from decoder: Decoder) throws {
        if var container = try? decoder.unkeyedContainer() {
            let origin = try container.decode([Int].self)
            let size = try container.decode([Int].self)
            guard origin.count == 2, size.count == 2 else {
                throw DecodingError.dataCorrupted(.init(
                    codingPath: decoder.codingPath,
                    debugDescription: "GridFrame expects [[x, y], [w, h]]"))
            }
            self.origin = GridPoint(x: origin[0], y: origin[1])
            self.size = GridSize(width: size[0], height: size[1])
            return
        }
        let container = try decoder.container(keyedBy: CodingKeys.self)
        version = try container.decode(Int.self, forKey: .version)
        guard version == Self.currentVersion else {
            throw DecodingError.dataCorrupted(.init(codingPath: decoder.codingPath,
                debugDescription: "Unsupported GridFrame version"))
        }
        grid = try container.decode(GridResolution.self, forKey: .grid)
        guard let grid, grid.columns > 0, grid.rows > 0,
              grid.columns <= 4096, grid.rows <= 4096 else {
            throw DecodingError.dataCorrupted(.init(codingPath: decoder.codingPath,
                debugDescription: "GridFrame resolution must be between 1 and 4096 cells"))
        }
        if let point = try? container.decode([Int].self, forKey: .origin),
           let extent = try? container.decode([Int].self, forKey: .size) {
            guard point.count == 2, extent.count == 2 else {
                throw DecodingError.dataCorrupted(.init(codingPath: decoder.codingPath,
                    debugDescription: "Versioned GridFrame origin and size require two coordinates"))
            }
            origin = GridPoint(x: point[0], y: point[1])
            size = GridSize(width: extent[0], height: extent[1])
        } else {
            origin = try container.decode(GridPoint.self, forKey: .origin)
            size = try container.decode(GridSize.self, forKey: .size)
        }
    }

    func encode(to encoder: Encoder) throws {
        guard version != nil || grid != nil else {
            var container = encoder.unkeyedContainer()
            try container.encode([origin.x, origin.y])
            try container.encode([size.width, size.height])
            return
        }
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(version ?? Self.currentVersion, forKey: .version)
        try container.encode(grid, forKey: .grid)
        try container.encode([origin.x, origin.y], forKey: .origin)
        try container.encode([size.width, size.height], forKey: .size)
    }
}

struct GridPoint: Codable, Equatable, Hashable {
    var x: Int
    var y: Int
}

struct GridSize: Codable, Equatable, Hashable {
    var width: Int
    var height: Int
}

/// One rectangle inside an activation or target area. Segments carry a stable
/// UUID so the settings UI can identify and remove them individually.
struct AreaSegment: Codable, Equatable, Hashable, Identifiable {
    var id: UUID
    var frame: GridFrame

    init(id: UUID = UUID(), frame: GridFrame) {
        self.id = id
        self.frame = frame
    }
}

struct CommandArea: Codable, Equatable, Hashable {
    var segments: [AreaSegment]

    init(segments: [AreaSegment] = []) {
        self.segments = segments
    }
}

/// A toggleable sub-feature (activation area, target area, menu visibility…).
/// The shipped JSON carries `available` and `enabled` per feature.
struct CommandFeature: Codable, Equatable, Hashable {
    var available: Bool
    /// Omitted for target areas, which have no on/off switch.
    var enabled: Bool
    var area: CommandArea?

    init(available: Bool = true, enabled: Bool = true, area: CommandArea? = nil) {
        self.available = available
        self.enabled = enabled
        self.area = area
    }

    private enum CodingKeys: String, CodingKey {
        case available, enabled, area
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        // `targetArea` carries only `available` and `area`; a missing `enabled`
        // means the feature is always on.
        self.available = try container.decodeIfPresent(Bool.self, forKey: .available) ?? true
        // A row that omits `enabled` is always on; an explicit false wins.
        self.enabled = try container.decodeIfPresent(Bool.self, forKey: .enabled) ?? true
        self.area = try container.decodeIfPresent(CommandArea.self, forKey: .area)
    }
}

/// Keyboard shortcut stored as a Carbon virtual key code plus modifier mask.
/// Modifier values are Carbon flags: 4096 = control, 2048 = option,
/// 256 = shift, 128 = command. The shipped lists use 6144 (⌃⌥) and 6400 (⌃⌥⇧).
struct KeyboardShortcutSpec: Codable, Equatable, Hashable {
    var carbonKeyCode: Int
    var carbonModifiers: Int

    init(carbonKeyCode: Int, carbonModifiers: Int) {
        self.carbonKeyCode = carbonKeyCode
        self.carbonModifiers = carbonModifiers
    }
}

struct CommandShortcutFeature: Codable, Equatable, Hashable {
    var available: Bool
    var enabled: Bool
    var shortcut: KeyboardShortcutSpec?

    init(available: Bool = true, enabled: Bool = true, shortcut: KeyboardShortcutSpec? = nil) {
        self.available = available
        self.enabled = enabled
        self.shortcut = shortcut
    }

    private enum CodingKeys: String, CodingKey {
        case available, enabled, shortcut
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.available = try container.decodeIfPresent(Bool.self, forKey: .available) ?? true
        self.enabled = try container.decodeIfPresent(Bool.self, forKey: .enabled) ?? true
        self.shortcut = try container.decodeIfPresent(KeyboardShortcutSpec.self, forKey: .shortcut)
    }
}

/// A single row in the command list. Matches the shipped JSON schema exactly so
/// that the original resource files decode unchanged.
struct CommandSpec: Codable, Equatable, Identifiable {
    var id: UUID
    var axis: CommandAxis
    var category: CommandCategory
    var name: String?
    var specialType: SpecialCommandType?
    var legacyKey: String?
    var targetArea: CommandFeature?
    var activationArea: CommandFeature?
    var keyboardShortcut: CommandShortcutFeature?
    var visibleInGreenButtonMenu: CommandFeature?
    var visibleInMenuBar: CommandFeature?

    init(id: UUID = UUID(),
         axis: CommandAxis,
         category: CommandCategory,
         name: String? = nil,
         specialType: SpecialCommandType? = nil,
         legacyKey: String? = nil,
         targetArea: CommandFeature? = nil,
         activationArea: CommandFeature? = nil,
         keyboardShortcut: CommandShortcutFeature? = nil,
         visibleInGreenButtonMenu: CommandFeature? = nil,
         visibleInMenuBar: CommandFeature? = nil) {
        self.id = id
        self.axis = axis
        self.category = category
        self.name = name
        self.specialType = specialType
        self.legacyKey = legacyKey
        self.targetArea = targetArea
        self.activationArea = activationArea
        self.keyboardShortcut = keyboardShortcut
        self.visibleInGreenButtonMenu = visibleInGreenButtonMenu
        self.visibleInMenuBar = visibleInMenuBar
    }

    /// Divider rows are rendered as separators and cannot be executed,
    /// renamed, or assigned a shortcut.
    var isDivider: Bool { category == .divider }

    /// True when this row executes a special action rather than a grid area.
    var isSpecial: Bool { category == .special && specialType != nil }

    /// Human-readable name with the localisation key resolved.
    var displayName: String {
        guard let name else { return "" }
        return Localization.string(forCommandKey: name)
    }

    /// True if the command can be removed from the list. Special commands are built-in.
    var isRemovable: Bool { !isDivider && !isSpecial }
}
