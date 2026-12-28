import Foundation

private var failures: [String] = []

private func check(_ condition: @autoclosure () -> Bool, _ message: String) {
    guard condition() else { failures.append(message); return }
}

private final class DefaultsDomain {
    let name = "com.xxkingstuggle.FrameLit.LegacySnapTests.\(UUID().uuidString)"
    let defaults: UserDefaults

    init() {
        guard let defaults = UserDefaults(suiteName: name) else {
            fatalError("Could not create disposable defaults domain")
        }
        self.defaults = defaults
        defaults.removePersistentDomain(forName: name)
    }

    deinit {
        defaults.removePersistentDomain(forName: name)
    }
}

@main
enum TilingPolicyRegression {
    static func main() {
        testRemovedRuntimeChainIsAbsent()
        testLegacyPreferenceRemainsReadableWithoutChangingSystemTiling()

        if failures.isEmpty {
            print("PASS TilingPolicyRegression")
        } else {
            for failure in failures { fputs("FAIL: \(failure)\n", stderr) }
            exit(1)
        }
    }

    private static func testRemovedRuntimeChainIsAbsent() {
        let root = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
        let removedFiles = [
            "src/FrameLit/Conductor/MouseConductor.swift",
            "src/FrameLit/Conductor/TilingConductor.swift",
            "src/FrameLit/UI/Windows/TilingWindow.swift",
            "src/FrameLit/UI/Windows/Tooltip.swift",
        ]
        check(removedFiles.allSatisfy {
            !FileManager.default.fileExists(atPath: root.appendingPathComponent($0).path)
        }, "drag snapping and its tiling prompt sources are removed")

        let appDelegateURL = root.appendingPathComponent("src/FrameLit/App/AppDelegate.swift")
        let appDelegate = (try? String(contentsOf: appDelegateURL, encoding: .utf8)) ?? ""
        check(!appDelegate.contains("MouseConductor")
              && !appDelegate.contains("TilingConductor")
              && !appDelegate.contains("tilingConductor"),
              "application launch, preference refresh and termination have no drag-snap lifecycle hooks")

        let swiftFiles = (try? FileManager.default.subpathsOfDirectory(
            atPath: root.appendingPathComponent("src/FrameLit").path)) ?? []
        let runtimeSources = swiftFiles.filter { $0.hasSuffix(".swift") }.compactMap { path in
            try? String(contentsOf: root.appendingPathComponent("src/FrameLit").appendingPathComponent(path),
                        encoding: .utf8)
        }.joined(separator: "\n")
        check(!runtimeSources.contains("com.apple.WindowManager")
              && !runtimeSources.contains("enableTilingByEdgeDrag")
              && !runtimeSources.contains("CGEvent.tapCreate"),
              "no application runtime source mutates WindowManager or creates a drag event tap")
    }

    private static func testLegacyPreferenceRemainsReadableWithoutChangingSystemTiling() {
        let preferencesDomain = DefaultsDomain()
        let managerDomain = DefaultsDomain()
        managerDomain.defaults.set(true, forKey: "enableTilingByEdgeDrag")
        managerDomain.defaults.set(false, forKey: "enableTopTilingByEdgeDrag")

        let preferences = Preferences(defaults: preferencesDomain.defaults)
        preferences.snapWindows = true
        check(preferences.snapWindows,
              "the legacy snap preference remains readable for migration compatibility")
        check(managerDomain.defaults.bool(forKey: "enableTilingByEdgeDrag"),
              "reading the legacy preference leaves system edge tiling enabled")
        check(managerDomain.defaults.object(forKey: "enableTopTilingByEdgeDrag") as? Bool == false,
              "reading the legacy preference preserves the separate top-edge setting")

        preferences.snapWindows = false
        check(!preferences.snapWindows,
              "the legacy snap preference remains writable for compatibility")
        check(managerDomain.defaults.bool(forKey: "enableTilingByEdgeDrag")
              && managerDomain.defaults.object(forKey: "enableTopTilingByEdgeDrag") as? Bool == false,
              "changing the legacy preference does not write WindowManager settings")
    }

}
