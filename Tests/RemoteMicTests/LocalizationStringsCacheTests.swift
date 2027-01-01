import Foundation
import Testing
@testable import RemoteMic

@Suite("Localization strings cache")
struct LocalizationStringsCacheTests {
    private func makeSettings(
        _ language: AppLanguage
    ) throws -> (settings: AppSettings, defaults: UserDefaults, suiteName: String) {
        let name = "LocalizationStringsCacheTests.\(UUID().uuidString)"
        let defaults = try #require(TestUserDefaults(suiteName: name))
        let settings = AppSettings(defaults: defaults)
        settings.applicationLanguage = language
        return (settings, defaults, name)
    }

    @Test func loadsEachLanguageTableOnceAndReusesIt() throws {
        let (settings, defaults, name) = try makeSettings(.simplifiedChinese)
        defer { defaults.removePersistentDomain(forName: name) }
        let tables: [String: [String: String]] = [
            "zh-Hans": ["greeting": "你好"],
            "en": ["greeting": "Hello", "only_en": "English only"],
        ]
        var loadCounts: [String: Int] = [:]
        let localization = LocalizationStore(
            settings: settings,
            resourceBundle: .main,
            stringsTableLoader: { identifier in
                loadCounts[identifier, default: 0] += 1
                return tables[identifier] ?? [:]
            }
        )

        for _ in 0..<200 {
            #expect(localization.text("greeting") == "你好")
        }
        #expect(loadCounts["zh-Hans"] == 1)
        #expect(loadCounts["en"] == nil)

        // 当前语言缺 key 时回退英文，英文表也只加载一次。
        for _ in 0..<200 {
            #expect(localization.text("only_en") == "English only")
        }
        #expect(loadCounts["zh-Hans"] == 1)
        #expect(loadCounts["en"] == 1)

        #expect(localization.text("missing_key") == "missing_key")
        #expect(loadCounts["en"] == 1)

        // 切换语言复用已缓存的英文表，不重新解析。
        localization.select(.english)
        for _ in 0..<200 {
            #expect(localization.text("greeting") == "Hello")
        }
        #expect(loadCounts["en"] == 1)
        #expect(loadCounts["zh-Hans"] == 1)
    }

    @Test func valueEqualToKeyStillFallsBackToEnglish() throws {
        let (settings, defaults, name) = try makeSettings(.simplifiedChinese)
        defer { defaults.removePersistentDomain(forName: name) }
        let tables: [String: [String: String]] = [
            "zh-Hans": ["self_mapped": "self_mapped"],
            "en": ["self_mapped": "Fallback value"],
        ]
        let localization = LocalizationStore(
            settings: settings,
            resourceBundle: .main,
            stringsTableLoader: { tables[$0] ?? [:] }
        )
        #expect(localization.text("self_mapped") == "Fallback value")
    }

    @Test func missingTablesReturnKeyWithoutCrashing() throws {
        let (settings, defaults, name) = try makeSettings(.simplifiedChinese)
        defer { defaults.removePersistentDomain(forName: name) }
        let localization = LocalizationStore(
            settings: settings,
            resourceBundle: .main,
            stringsTableLoader: { _ in [:] }
        )
        #expect(localization.text("missing_key") == "missing_key")
    }

    @Test func systemLocalizedTextMatchesNSLocalizedString() throws {
        let bundle = RemoteMicResourceBundle.mainOrDevelopment
        let keys = [
            "notice.action.reopen_common_phrases",
            "notice.action.open_system_settings",
            "notice.action.retry",
            "notice.action.dismiss",
            "notice.accessibility.dismiss",
            "notice.accessibility.error_prefix",
            "notice.accessibility.warning_prefix",
        ]
        for key in keys {
            let expected = NSLocalizedString(key, bundle: bundle, comment: "")
            for _ in 0..<10 {
                #expect(noticeLocalized(key) == expected)
                #expect(LocalizationStore.systemLocalizedText(key, resourceBundle: bundle) == expected)
            }
        }
        #expect(noticeLocalized("missing.notice.key") == "missing.notice.key")
    }

    @Test func realResourceBundleLoadsCompiledStringsFiles() throws {
        let (settings, defaults, name) = try makeSettings(.simplifiedChinese)
        defer { defaults.removePersistentDomain(forName: name) }
        let localization = LocalizationStore(
            settings: settings,
            resourceBundle: RemoteMicResourceBundle.mainOrDevelopment
        )
        #expect(localization.text("menu.show_logs") == "显示日志")
        // 另建一个实例走进程级缓存，仍能得到正确结果（不再重复解析文件）。
        let another = LocalizationStore(
            settings: settings,
            resourceBundle: RemoteMicResourceBundle.mainOrDevelopment
        )
        #expect(another.text("menu.show_logs") == "显示日志")
        localization.select(.english)
        #expect(localization.text("menu.show_logs") == "Show Logs")
        #expect(another.text("menu.show_logs") == "显示日志")
    }
}
