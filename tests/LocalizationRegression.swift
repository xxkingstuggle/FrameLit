import Foundation

@main
struct LocalizationRegression {
    static func main() throws {
        let testBundle = Bundle.main
        let chinese = Localization.loadTable(forPreferredLanguages: ["zh-Hant"], bundle: testBundle)
        expect(Localization.string("menu:help.title", forPreferredLanguages: ["zh-Hant"], in: testBundle) == "帮助",
               "the Chinese locale loads Simplified Chinese")
        expect(Localization.string(forCommandKey: "command:default.name.right", using: chinese) == "右侧",
               "built-in command names are translated")
        expect(Localization.string(forCommandKey: "My custom command", using: chinese) == "My custom command",
               "custom command names remain literal")
        expect(Localization.string("unknown:key", forPreferredLanguages: ["zh-Hans"], in: testBundle) == "unknown:key",
               "unknown keys fall back to themselves")
        expect(Localization.format("preferences:content.section.iCloud.item.preferencesSync.lastSync",
                                   arguments: ["10:30"], using: chinese)
               == "上次同步：10:30。", "Chinese format strings substitute their argument")

        let localeCases: [([String], String)] = [
            (["zh-Hans"], "zh-Hans"),
            (["zh-CN"], "zh-Hans"),
            (["zh"], "zh-Hans"),
            (["zh-Hant"], "zh-Hans"),
            (["zh_TW"], "zh-Hans"),
            (["fr", "zh-CN"], "zh-Hans"),
            (["en"], "en"),
            (["en-US"], "en"),
            (["fr"], "en"),
            ([], "en")
        ]
        for (languages, expected) in localeCases {
            expect(Localization.selectedLocalization(forPreferredLanguages: languages) == expected,
                   "locale selection for \(languages) -> \(expected)")
        }

        guard CommandLine.arguments.count == 2,
              let appBundle = Bundle(path: CommandLine.arguments[1]) else {
            fatalError("pass the built FrameLit.app path")
        }
        let appChinese = Localization.loadTable(forPreferredLanguages: ["zh-Hant"], bundle: appBundle)
        let english = Localization.loadTable(forPreferredLanguages: ["en-US"], bundle: appBundle)
        expect(appChinese["menu:help.title"] == "帮助", "the built app bundle loads zh-Hans resources")
        expect(english["menu:help.title"] == "Help", "the built app bundle loads English resources")
        expect(appChinese["about:window.text.title"] == "FrameLit"
               && english["about:window.text.title"] == "FrameLit",
               "both locales identify the current application as FrameLit")
        expect(appBundle.bundleIdentifier == "com.xxkingstuggle.FrameLit"
               && appBundle.object(forInfoDictionaryKey: "CFBundleExecutable") as? String == "FrameLit",
               "built application identity and executable agree")
        let launcher = appBundle.bundleURL.appendingPathComponent("Contents/Library/LoginItems/FrameLitLauncher.app")
        expect(Bundle(url: launcher)?.bundleIdentifier == "com.xxkingstuggle.FrameLit.launcher",
               "the renamed launcher is bundled with the matching identity")
        for (locale, bundled) in [("zh-Hans", appChinese), ("en", english)] {
            let sourceURL = URL(fileURLWithPath: "src/FrameLit/Resources/\(locale).lproj/Localization.strings")
            let sourceData = try Data(contentsOf: sourceURL)
            let source = try PropertyListSerialization.propertyList(from: sourceData, format: nil) as? [String: String]
            expect(source == bundled, "the built \(locale) table exactly matches the source resources")
        }
        expect(Set(appChinese.keys) == Set(english.keys),
               "both built language tables contain matching keys")

        print("Localization checks passed: Chinese and English selection, command handling, formatting, and built app bundle resources.")
    }

    private static func expect(_ condition: @autoclosure () -> Bool, _ message: String) {
        guard condition() else { fatalError("Localization regression: \(message)") }
    }
}
