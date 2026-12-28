// ApplicationContext.swift
// FrameLit

import Foundation

final class ApplicationContext {

    let preferences: Preferences

    init(preferences: Preferences) {
        self.preferences = preferences
        // `Preferences.init` registers defaults for exposed properties;
        // `AppDelegate` runs explicit registration before launching services.
    }
}
