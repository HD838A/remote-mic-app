import Foundation
import Testing
@testable import RemoteMic

/// A stored-but-unreadable payload used to look exactly like a first run, so a version
/// mismatch or truncated write silently reset every mapping with no log and no UI hint.
/// These tests drive the real `AppSettings(defaults:)` load against real undecodable bytes.
@Suite("Settings corruption recovery")
struct SettingsCorruptionRecoveryTests {
    private static let garbage = Data("not json".utf8)

    @Test func legacyChromecastProfilesRetainEveryDeviceAndMappingOnUpgrade() throws {
        let suiteName = "SettingsCorruptionRecoveryTests.legacyChromecast.\(UUID().uuidString)"
        let defaults = try #require(TestUserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let mappings = RemoteDeviceMappings(
            buttonBindings: AppSettings.defaultBindings.merging([.up: .commandCopy]) { _, saved in saved },
            buttonShortcuts: [:],
            secondaryButtonBindings: [.down: [.doubleClick: .disabled]]
        )
        let profiles = [
            RemoteDeviceProfile(model: .rc003, mappings: mappings),
            RemoteDeviceProfile(model: .chromecastVoiceRemote, mappings: mappings),
        ]
        let encoded = try JSONEncoder().encode(profiles)
        let legacy = try #require(String(data: encoded, encoding: .utf8))
            .replacingOccurrences(of: "chromecast_voice_remote", with: "chromecase_voice_remote")
        defaults.set(Data(legacy.utf8), forKey: "remoteDeviceProfiles")
        defaults.set(profiles[1].id.uuidString, forKey: "selectedRemoteProfileID")

        let upgraded = AppSettings(defaults: defaults)

        #expect(upgraded.corruptedSettingKeys.isEmpty)
        let withoutInteraction = upgraded.remoteDeviceProfiles.map { profile in
            var profile = profile
            profile.mappings.interactionSettings = nil
            return profile
        }
        #expect(withoutInteraction == profiles)
        #expect(upgraded.remoteDeviceProfiles.allSatisfy { $0.mappings.interactionSettings != nil })
        #expect(defaults.data(forKey: "buttonInteractionMigrationBackup") == Data(legacy.utf8))
        #expect(upgraded.selectedRemoteProfileID == profiles[1].id)
        #expect(upgraded.buttonBindings[.up] == .commandCopy)
        #expect(defaults.data(forKey: "remoteDeviceProfiles.corrupt") == nil)
        let resaved = try JSONEncoder().encode(upgraded.remoteDeviceProfiles)
        #expect(String(data: resaved, encoding: .utf8)?.contains("chromecase_voice_remote") == false)
        #expect(try JSONDecoder().decode([RemoteDeviceProfile].self, from: resaved) == upgraded.remoteDeviceProfiles)
    }

    @Test func unknownRemoteModelStillFailsWithoutIncludingItsValueInTheError() throws {
        let payload = Data(#""unrecognized-user-value""#.utf8)
        do {
            _ = try JSONDecoder().decode(XiaomiRemoteModel.self, from: payload)
            Issue.record("Unknown models must not be silently adopted")
        } catch DecodingError.dataCorrupted(let context) {
            #expect(context.debugDescription == "Unsupported remote model")
        }
    }

    private func isolatedDefaults(
        _ label: String,
        suiteName: inout String
    ) throws -> UserDefaults {
        suiteName = "SettingsCorruptionRecoveryTests.\(label).\(UUID().uuidString)"
        return try #require(TestUserDefaults(suiteName: suiteName))
    }

    @Test func unreadableButtonBindingsFallBackToDefaultsAndAreReportedAsCorrupt() throws {
        var suiteName = ""
        let defaults = try isolatedDefaults("buttonBindings", suiteName: &suiteName)
        defer { defaults.removePersistentDomain(forName: suiteName) }
        defaults.set(Self.garbage, forKey: "buttonBindings")

        let settings = AppSettings(defaults: defaults)

        #expect(settings.buttonBindings == AppSettings.defaultBindings)
        #expect(settings.corruptedSettingKeys == ["buttonBindings"])
        #expect(defaults.data(forKey: "buttonBindings.corrupt") == Self.garbage)
        // The unreadable bytes must survive the load so the reset stays recoverable.
        #expect(defaults.data(forKey: "buttonBindings") == Self.garbage)
    }

    @Test func unreadableButtonInteractionAndGestureTimingSettingsAreReportedAndBackedUp() throws {
        var suiteName = ""
        let defaults = try isolatedDefaults("buttonInteraction", suiteName: &suiteName)
        defer { defaults.removePersistentDomain(forName: suiteName) }
        defaults.set(Self.garbage, forKey: "buttonInteractionSettings")
        defaults.set(Self.garbage, forKey: "buttonGestureTimingsByModel")

        let settings = AppSettings(defaults: defaults)

        #expect(Set(settings.corruptedSettingKeys).isSuperset(
            of: ["buttonInteractionSettings", "buttonGestureTimingsByModel"]
        ))
        #expect(defaults.data(forKey: "buttonInteractionSettings.corrupt") == Self.garbage)
        #expect(defaults.data(forKey: "buttonGestureTimingsByModel.corrupt") == Self.garbage)
        #expect(settings.buttonGestureTimingsByModel.isEmpty)
        #expect(settings.buttonGestureTiming(for: .rc003) == RemoteButtonGestureTiming())
        // The degraded load must keep reporting itself instead of silently behaving like a first run.
        #expect(!settings.interactionSettings.isValid)
    }

    @Test func structurallyMismatchedCustomApplicationProfilesAreReportedAsCorrupt() throws {
        var suiteName = ""
        let defaults = try isolatedDefaults("customApplicationProfiles", suiteName: &suiteName)
        defer { defaults.removePersistentDomain(forName: suiteName) }
        // Valid JSON, wrong shape: the array element is missing every required field. This is
        // what an incompatible schema change looks like, and it decodes no better than garbage.
        let payload = Data(#"[{"displayName":"Editor"}]"#.utf8)
        defaults.set(payload, forKey: "customApplicationProfiles")

        let settings = AppSettings(defaults: defaults)

        #expect(settings.customApplicationProfiles.isEmpty)
        #expect(settings.corruptedSettingKeys == ["customApplicationProfiles"])
        #expect(defaults.data(forKey: "customApplicationProfiles.corrupt") == payload)
        #expect(defaults.data(forKey: "customApplicationProfiles") == payload)
    }

    @Test func unreadableRemoteDeviceProfilesStillMigrateAndAreReportedAsCorrupt() throws {
        var suiteName = ""
        let defaults = try isolatedDefaults("remoteDeviceProfiles", suiteName: &suiteName)
        defer { defaults.removePersistentDomain(forName: suiteName) }
        // Valid JSON object where an array is expected.
        let payload = Data(#"{"profiles":[]}"#.utf8)
        defaults.set(payload, forKey: "remoteDeviceProfiles")

        let settings = AppSettings(defaults: defaults)

        #expect(settings.corruptedSettingKeys == ["remoteDeviceProfiles"])
        #expect(defaults.data(forKey: "remoteDeviceProfiles.corrupt") == payload)
        // 无法读取的原始字节在加载时立即复制到恢复键，并保留在活动键中。
        #expect(defaults.data(forKey: AppSettings.unreadableRemoteProfilesBackupKey) == payload)
        #expect(defaults.data(forKey: "remoteDeviceProfiles") == payload)
        // 后续保存也不覆盖无法读取的数据。
        settings.registerBluetoothRemote(identifier: UUID())
        #expect(defaults.data(forKey: "remoteDeviceProfiles") == payload)
        // Same fallback as before: one migrated profile carrying the legacy mappings.
        #expect(settings.remoteDeviceProfiles.count == 1)
        #expect(settings.selectedRemoteProfileID == settings.remoteDeviceProfiles.first?.id)
        #expect(
            settings.remoteDeviceProfiles.first?.mappings.parsedButtonBindings
                == AppSettings.defaultBindings
        )
        #expect(settings.buttonBindings == AppSettings.defaultBindings)
    }

    @Test func everyCorruptedKeyIsReportedOnceInASingleLoad() throws {
        var suiteName = ""
        let defaults = try isolatedDefaults("multipleKeys", suiteName: &suiteName)
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let keys = ["buttonBindings", "customApplicationProfiles", "remoteDeviceProfiles"]
        for key in keys {
            defaults.set(Self.garbage, forKey: key)
        }

        let settings = AppSettings(defaults: defaults)

        #expect(Set(settings.corruptedSettingKeys) == Set(keys))
        #expect(settings.corruptedSettingKeys.count == keys.count)
        for key in keys {
            #expect(defaults.data(forKey: "\(key).corrupt") == Self.garbage)
        }
        #expect(settings.buttonBindings == AppSettings.defaultBindings)
        #expect(settings.customApplicationProfiles.isEmpty)
        #expect(settings.remoteDeviceProfiles.count == 1)
    }

    @Test func aFirstRunWithNoStoredDataIsNeverReportedAsCorrupt() throws {
        var suiteName = ""
        let defaults = try isolatedDefaults("firstRun", suiteName: &suiteName)
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let settings = AppSettings(defaults: defaults)

        #expect(settings.corruptedSettingKeys.isEmpty)
        for key in ["buttonBindings", "customApplicationProfiles", "remoteDeviceProfiles"] {
            #expect(defaults.data(forKey: "\(key).corrupt") == nil)
        }
        // The first-run defaults themselves must be unchanged by the new detection path.
        #expect(settings.buttonBindings == AppSettings.defaultBindings)
        #expect(settings.customApplicationProfiles.isEmpty)
        #expect(settings.remoteDeviceProfiles.count == 1)
        // 用户音量默认 100%（原始音量），dB 视图对应 0 dB。
        #expect(settings.outputVolumePercent == 100)
        #expect(settings.gainDB == 0)
    }

    @Test func validStoredSettingsReloadWithoutBeingReportedAsCorrupt() throws {
        var suiteName = ""
        let defaults = try isolatedDefaults("validReload", suiteName: &suiteName)
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let saved = AppSettings(defaults: defaults)
        saved.setAction(.arrowLeft, for: .up)
        let profileID = saved.addCustomApplicationProfile(
            CustomApplicationProfile(
                displayName: "Editor",
                bundleIdentifier: "com.example.editor",
                applicationPath: "/Applications/Editor.app"
            )
        )

        let reloaded = AppSettings(defaults: defaults)

        #expect(reloaded.buttonBindings[.up] == .arrowLeft)
        #expect(reloaded.customApplicationProfiles.map(\.id) == [profileID])
        #expect(reloaded.corruptedSettingKeys.isEmpty)
        for key in ["buttonBindings", "customApplicationProfiles", "remoteDeviceProfiles"] {
            #expect(defaults.data(forKey: "\(key).corrupt") == nil)
        }
    }

    @Test func storedGainOverridesTheTenDecibelFirstRunDefault() throws {
        var suiteName = ""
        let defaults = try isolatedDefaults("storedGain", suiteName: &suiteName)
        defer { defaults.removePersistentDomain(forName: suiteName) }
        defaults.set(6.0, forKey: "gainDB")

        #expect(AppSettings(defaults: defaults).gainDB == 6)
    }

    @Test func unreadableFirstUseEventsFallBackToEmptyAndPreserveTheirBytes() throws {
        var suiteName = ""
        let defaults = try isolatedDefaults("firstUseEvents", suiteName: &suiteName)
        defer { defaults.removePersistentDomain(forName: suiteName) }
        defaults.set(Self.garbage, forKey: "onboarding.diagnostics.events")

        let settings = AppSettings(defaults: defaults)

        #expect(settings.firstUseEvents.isEmpty)
        #expect(defaults.data(forKey: "onboarding.diagnostics.events.corrupt") == Self.garbage)
        // Onboarding telemetry is not user configuration, so reading it must not raise the
        // user-facing corrupted-settings signal, and repeated reads must not accumulate keys.
        _ = settings.firstUseEvents
        #expect(settings.corruptedSettingKeys.isEmpty)
    }
}
