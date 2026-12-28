// ReviewConductor.swift
// FrameLit

import AppKit
import Foundation
import StoreKit

final class ReviewConductor {

    /// Number of successful commands after which the review prompt may appear.
    static let reviewThreshold = 5

    private let preferences: Preferences
    private let defaults: UserDefaults

    /// Key holding the version the user first installed. Its default comes from
    /// `Properties.plist [DefaultOriginalVersion]`.
    private static let originalVersionKey = "originalVersion"

    /// Mirrors `ReviewConductor.reviewDisabled`.
    ///
    /// False when the app was originally installed before
    /// `Properties.plist [MinOriginalVersion]` — a user who came from an older,
    /// cheaper or free release is never asked for a review.
    private(set) var reviewDisabled = false

    init(preferences: Preferences, defaults: UserDefaults = UserDefaults(suiteName: Preferences.activeSuiteName) ?? .standard) {
        self.preferences = preferences
        self.defaults = defaults
        evaluateVersionGate()
    }

    /// Disables review prompts when the original installed version is missing
    /// or older than `Properties.plist [MinOriginalVersion]`.
    private func evaluateVersionGate() {
        let stored = defaults.string(forKey: Self.originalVersionKey)
        guard let original = stored ?? Optional(AppProperties.defaultOriginalVersion) else {
            NSLog("Could not fetch original app version => Review is disabled.")
            reviewDisabled = true
            return
        }
        let minimum = AppProperties.minimumOriginalVersion
        if FactoryBlacklist.isAtLeastVersion(original, minimum: minimum) {
            NSLog("Original version %@ is younger than threshold %@ => Review is enabled.",
                  original, minimum)
            reviewDisabled = false
        } else {
            NSLog("Original version %@ is older than min version: %@ => Review is disabled.",
                  original, minimum)
            reviewDisabled = true
        }
    }

    /// Call after a command has been applied successfully.
    func recordCommandApplied() {
        guard AppProperties.reviewEnabled, !reviewDisabled, !hasBeenShown else { return }
        let counter = defaults.integer(forKey: PreferenceKey.reviewCounter.rawValue) + 1
        defaults.set(counter, forKey: PreferenceKey.reviewCounter.rawValue)
        NSLog("Review counter: %ld", counter)

        guard counter >= Self.reviewThreshold else { return }
        requestReview()
    }

    private var hasBeenShown: Bool {
        defaults.bool(forKey: PreferenceKey.reviewShown.rawValue)
    }

    /// Mirrors `AppStore.requestReview`. `dummyReview` short-circuits to a log
    /// line so the flow can be exercised without leaving a real rating.
    private func requestReview() {
        if Foggles.isEnabled("dummyReview") {
            NSLog("Dummy review requested.")
            defaults.set(true, forKey: PreferenceKey.reviewShown.rawValue)
            return
        }
        Task { @MainActor in
            let presenter = NSApp.keyWindow?.contentViewController ?? NSViewController()
            AppStore.requestReview(in: presenter)
        }
        defaults.set(true, forKey: PreferenceKey.reviewShown.rawValue)
    }
}
