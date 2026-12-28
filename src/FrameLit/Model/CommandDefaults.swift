// CommandDefaults.swift
// FrameLit

import Foundation

enum CommandDefaults {

    /// Decode a bundled command list.
    ///
    /// The shipped JSON omits keys for rows that do not have them (a divider has
    /// no `keyboardShortcut`, a special row has no `targetArea`), which the
    /// synthesised decoder handles because every property is optional except
    /// `id`, `axis` and `category`.
    static func bundled(axis: CommandAxis) -> [CommandSpec] {
        let name = axis == .horizontal ? "HorizontalCommands" : "VerticalCommands"
        guard let url = Bundle.main.url(forResource: name, withExtension: "json"),
              let data = try? Data(contentsOf: url) else {
            NSLog("Missing bundled command list %@.json", name)
            DiagnosticLog.shared.log(.error, .preferences, "bundled-commands-missing", ["list": name])
            return []
        }
        do {
            return try JSONDecoder().decode([CommandSpec].self, from: data)
        } catch {
            NSLog("Failed to decode %@.json: %@", name, String(describing: error))
            DiagnosticLog.shared.log(.error, .preferences, "bundled-commands-decode-failed", ["list": name])
            return []
        }
    }
}
