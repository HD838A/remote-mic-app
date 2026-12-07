import Foundation
import Testing
@testable import RemoteMic

@Suite("Extended configuration safety")
struct ExtendedConfigurationSafetyTests {
    private static func isolatedDefaults(_ label: String) throws -> (UserDefaults, String) {
        let name = "SayAll.ExtendedConfigSafety.\(label).\(UUID().uuidString)"
        let defaults = try #require(TestUserDefaults(suiteName: name))
        return (defaults, name)
    }

    private static func jsonObject(_ data: Data) throws -> Any {
        try JSONSerialization.jsonObject(with: data)
    }

    private static func storedJSON(_ defaults: UserDefaults, _ key: String) throws -> Any {
        try #require(defaults.data(forKey: key))
    }

    // MARK: - 自定义应用档案

    @Test func customApplicationProfileUnknownDataSurvivesSave() throws {
        let (defaults, name) = try Self.isolatedDefaults("app-profiles")
        defer { defaults.removePersistentDomain(forName: name) }

        let profile = CustomApplicationProfile(
            displayName: "Editor",
            bundleIdentifier: "com.example.editor",
            applicationPath: "/Applications/Editor.app"
        )
        let encoded = try JSONEncoder().encode(profile)
        var object = try #require(try Self.jsonObject(encoded) as? [String: Any])
        object["futureField"] = "keep"
        let unknown: [String: Any] = ["id": UUID().uuidString, "futureShape": true]
        defaults.set(
            try JSONSerialization.data(withJSONObject: [object, unknown]),
            forKey: "customApplicationProfiles"
        )

        let settings = AppSettings(defaults: defaults)
        #expect(settings.customApplicationProfiles.map(\.id) == [profile.id])

        settings.addCustomApplicationProfile(
            CustomApplicationProfile(
                displayName: "Second",
                bundleIdentifier: "com.example.second",
                applicationPath: "/Applications/Second.app"
            )
        )

        let storedData = try #require(defaults.data(forKey: "customApplicationProfiles"))
        let stored = try #require(try Self.jsonObject(storedData) as? [Any])
        #expect(stored.count == 3)
        let first = try #require(stored.compactMap { $0 as? [String: Any] }.first {
            ($0["id"] as? String) == profile.id.uuidString
        })
        #expect(first["futureField"] as? String == "keep")
        #expect(stored.contains { ($0 as? [String: Any])?["futureShape"] as? Bool == true })
        #expect(
            defaults.integer(forKey: AppSettings.customApplicationProfilesSchemaVersionKey)
                == AppSettings.currentCustomApplicationProfilesSchemaVersion
        )
    }

    @Test func customApplicationProfileBackupRestoresEmptyStore() throws {
        let (defaults, name) = try Self.isolatedDefaults("app-profiles-recovery")
        defer { defaults.removePersistentDomain(forName: name) }

        let profile = CustomApplicationProfile(
            displayName: "Editor",
            bundleIdentifier: "com.example.editor",
            applicationPath: "/Applications/Editor.app"
        )
        let payload = try JSONEncoder().encode([profile])
        defaults.set(payload, forKey: "customApplicationProfilesPreviousBackup")
        defaults.set(Data("[]".utf8), forKey: "customApplicationProfiles")

        let settings = AppSettings(defaults: defaults)
        #expect(settings.customApplicationProfiles.map(\.id) == [profile.id])
        #expect(defaults.data(forKey: "customApplicationProfiles") == payload)
    }

    @Test func explicitCustomApplicationProfileClearDoesNotResurrect() throws {
        let (defaults, name) = try Self.isolatedDefaults("app-profiles-clear")
        defer { defaults.removePersistentDomain(forName: name) }

        let profile = CustomApplicationProfile(
            displayName: "Editor",
            bundleIdentifier: "com.example.editor",
            applicationPath: "/Applications/Editor.app"
        )
        defaults.set(
            try JSONEncoder().encode([profile]),
            forKey: "customApplicationProfiles"
        )

        let settings = AppSettings(defaults: defaults)
        settings.removeCustomApplicationProfile(id: profile.id)

        #expect(defaults.data(forKey: "customApplicationProfilesPreviousBackup") == nil)
        let relaunched = AppSettings(defaults: defaults)
        #expect(relaunched.customApplicationProfiles.isEmpty)
    }

    @Test func newerCustomApplicationProfileSchemaIsReadOnly() throws {
        let (defaults, name) = try Self.isolatedDefaults("app-profiles-schema")
        defer { defaults.removePersistentDomain(forName: name) }

        let profile = CustomApplicationProfile(
            displayName: "Editor",
            bundleIdentifier: "com.example.editor",
            applicationPath: "/Applications/Editor.app"
        )
        let payload = try JSONEncoder().encode([profile])
        defaults.set(payload, forKey: "customApplicationProfiles")
        defaults.set(
            AppSettings.currentCustomApplicationProfilesSchemaVersion + 1,
            forKey: AppSettings.customApplicationProfilesSchemaVersionKey
        )

        let settings = AppSettings(defaults: defaults)
        #expect(settings.customApplicationProfiles.isEmpty)
        #expect(settings.corruptedSettingKeys.contains("customApplicationProfiles"))

        settings.addCustomApplicationProfile(
            CustomApplicationProfile(
                displayName: "Second",
                bundleIdentifier: "com.example.second",
                applicationPath: "/Applications/Second.app"
            )
        )
        #expect(defaults.data(forKey: "customApplicationProfiles") == payload)
    }

    // MARK: - 统一基础绑定

    @Test func unifiedBindingUnknownDataSurvivesSave() throws {
        let (defaults, name) = try Self.isolatedDefaults("unified")
        defer { defaults.removePersistentDomain(forName: name) }

        let binding = UnifiedButtonBinding(
            remoteProfileID: UUID(),
            button: .home,
            trigger: .singleClick,
            configured: ConfiguredButtonAction(action: .openCodex, shortcut: nil)
        )
        var object = try #require(
            try Self.jsonObject(JSONEncoder().encode(binding)) as? [String: Any]
        )
        object["futureBindingField"] = true
        var configured = try #require(object["configured"] as? [String: Any])
        configured["futureActionField"] = 7
        object["configured"] = configured
        let unknown: [String: Any] = ["future": true]
        defaults.set(
            try JSONSerialization.data(withJSONObject: [object, unknown]),
            forKey: "unifiedBaseBindings"
        )

        let settings = AppSettings(defaults: defaults)
        #expect(settings.unifiedBaseBindings.count == 1)

        settings.setBaseBinding(.disabled, for: .menu, trigger: .singleClick, profileID: nil)

        let storedData = try #require(defaults.data(forKey: "unifiedBaseBindings"))
        let stored = try #require(try Self.jsonObject(storedData) as? [Any])
        let storedBinding = try #require(stored.compactMap { $0 as? [String: Any] }.first {
            ($0["remoteProfileID"] as? String) == binding.remoteProfileID?.uuidString
        })
        #expect(storedBinding["futureBindingField"] as? Bool == true)
        let storedConfigured = try #require(storedBinding["configured"] as? [String: Any])
        #expect(storedConfigured["futureActionField"] as? Int == 7)
        #expect(stored.contains { ($0 as? [String: Any])?["future"] as? Bool == true })
        #expect(
            defaults.integer(forKey: AppSettings.unifiedBaseBindingsSchemaVersionKey)
                == AppSettings.currentUnifiedBaseBindingsSchemaVersion
        )
    }

    @Test func unifiedBindingBackupRestoresEmptyStore() throws {
        let (defaults, name) = try Self.isolatedDefaults("unified-recovery")
        defer { defaults.removePersistentDomain(forName: name) }

        let binding = UnifiedButtonBinding(
            remoteProfileID: nil,
            button: .home,
            trigger: .singleClick,
            configured: ConfiguredButtonAction(action: .openCodex, shortcut: nil)
        )
        let payload = try JSONEncoder().encode([binding])
        defaults.set(payload, forKey: "unifiedBaseBindingsPreviousBackup")
        defaults.set(Data("[]".utf8), forKey: "unifiedBaseBindings")

        let settings = AppSettings(defaults: defaults)
        #expect(settings.unifiedBaseBindings.count == 1)
        #expect(defaults.data(forKey: "unifiedBaseBindings") == payload)
    }

    @Test func newerUnifiedBindingSchemaIsReadOnly() throws {
        let (defaults, name) = try Self.isolatedDefaults("unified-schema")
        defer { defaults.removePersistentDomain(forName: name) }

        let payload = try JSONEncoder().encode([
            UnifiedButtonBinding(
                remoteProfileID: nil,
                button: .home,
                trigger: .singleClick,
                configured: ConfiguredButtonAction(action: .openCodex, shortcut: nil)
            ),
        ])
        defaults.set(payload, forKey: "unifiedBaseBindings")
        defaults.set(
            AppSettings.currentUnifiedBaseBindingsSchemaVersion + 1,
            forKey: AppSettings.unifiedBaseBindingsSchemaVersionKey
        )

        let settings = AppSettings(defaults: defaults)
        #expect(settings.unifiedBaseBindings.isEmpty)
        #expect(settings.corruptedSettingKeys.contains("unifiedBaseBindings"))

        settings.setBaseBinding(.disabled, for: .menu, trigger: .singleClick, profileID: nil)
        #expect(defaults.data(forKey: "unifiedBaseBindings") == payload)
    }

    // MARK: - 手势时序与学习记录

    @Test func gestureTimingUnknownDataSurvivesSave() throws {
        let (defaults, name) = try Self.isolatedDefaults("gesture-timings")
        defer { defaults.removePersistentDomain(forName: name) }

        let timing = RemoteButtonGestureTiming(
            doubleClickMilliseconds: 300,
            longPressMilliseconds: 550
        )
        var value = try #require(
            try Self.jsonObject(JSONEncoder().encode(timing)) as? [String: Any]
        )
        value["futureTimingField"] = 1
        let invalid: [String: Any] = [
            "doubleClickMilliseconds": 900,
            "longPressMilliseconds": 550,
        ]
        let payload: [String: Any] = [
            XiaomiRemoteModel.rc001.rawValue: value,
            "future_model": ["doubleClickMilliseconds": 250],
            XiaomiRemoteModel.rc003.rawValue: invalid,
        ]
        defaults.set(
            try JSONSerialization.data(withJSONObject: payload),
            forKey: "buttonGestureTimingsByModel"
        )

        let settings = AppSettings(defaults: defaults)
        #expect(settings.buttonGestureTiming(for: .rc001) == timing)
        #expect(settings.corruptedSettingKeys.contains("buttonGestureTimingsByModel"))

        settings.setButtonGestureTiming(
            RemoteButtonGestureTiming(
                doubleClickMilliseconds: 350,
                longPressMilliseconds: 550
            ),
            for: .rc001
        )

        let storedData = try #require(defaults.data(forKey: "buttonGestureTimingsByModel"))
        let stored = try #require(try Self.jsonObject(storedData) as? [String: Any])
        let storedTiming = try #require(stored[XiaomiRemoteModel.rc001.rawValue] as? [String: Any])
        #expect(storedTiming["futureTimingField"] as? Int == 1)
        #expect(storedTiming["doubleClickMilliseconds"] as? Int == 350)
        #expect(stored["future_model"] != nil)
        let storedInvalid = try #require(stored[XiaomiRemoteModel.rc003.rawValue] as? [String: Any])
        #expect(storedInvalid["doubleClickMilliseconds"] as? Int == 900)
    }

    @Test func gestureTimingBackupRestoresEmptyStore() throws {
        let (defaults, name) = try Self.isolatedDefaults("gesture-timings-recovery")
        defer { defaults.removePersistentDomain(forName: name) }

        let timing = RemoteButtonGestureTiming(
            doubleClickMilliseconds: 350,
            longPressMilliseconds: 600
        )
        let payload = try JSONEncoder().encode([
            XiaomiRemoteModel.rc001.rawValue: timing,
        ])
        defaults.set(payload, forKey: "buttonGestureTimingsByModelPreviousBackup")
        defaults.set(Data("{}".utf8), forKey: "buttonGestureTimingsByModel")

        let settings = AppSettings(defaults: defaults)
        #expect(settings.buttonGestureTiming(for: .rc001) == timing)
        #expect(defaults.data(forKey: "buttonGestureTimingsByModel") == payload)
    }

    @Test func gestureLearningUnknownDataSurvivesSave() throws {
        let (defaults, name) = try Self.isolatedDefaults("gesture-learnings")
        defer { defaults.removePersistentDomain(forName: name) }

        let learning = StoredButtonGestureLearning(
            singleClickMilliseconds: 120,
            doubleClickMilliseconds: 300,
            longPressMilliseconds: 550,
            suggestedDoubleClickMilliseconds: 300,
            suggestedLongPressMilliseconds: 550
        )
        var value = try #require(
            try Self.jsonObject(JSONEncoder().encode(learning)) as? [String: Any]
        )
        value["futureLearningField"] = "keep"
        let payload: [String: Any] = [
            XiaomiRemoteModel.rc001.rawValue: value,
            "future_model": ["singleClickMilliseconds": 100],
        ]
        defaults.set(
            try JSONSerialization.data(withJSONObject: payload),
            forKey: "buttonGestureLearningsByModel"
        )

        let settings = AppSettings(defaults: defaults)
        #expect(settings.buttonGestureLearning(for: .rc001) == learning)

        settings.setButtonGestureLearning(
            StoredButtonGestureLearning(
                singleClickMilliseconds: 130,
                doubleClickMilliseconds: 300,
                longPressMilliseconds: 550,
                suggestedDoubleClickMilliseconds: 300,
                suggestedLongPressMilliseconds: 550
            ),
            for: .rc001
        )

        let storedData = try #require(defaults.data(forKey: "buttonGestureLearningsByModel"))
        let stored = try #require(try Self.jsonObject(storedData) as? [String: Any])
        let storedLearning = try #require(
            stored[XiaomiRemoteModel.rc001.rawValue] as? [String: Any]
        )
        #expect(storedLearning["futureLearningField"] as? String == "keep")
        #expect(storedLearning["singleClickMilliseconds"] as? Int == 130)
        #expect(stored["future_model"] != nil)
    }

    // MARK: - 枚举偏好与麦克风快捷键

    @Test func unreadablePreferenceIsNotOverwritten() throws {
        let (defaults, name) = try Self.isolatedDefaults("enum-preference")
        defer { defaults.removePersistentDomain(forName: name) }

        let garbageShortcut = Data("garbage".utf8)
        defaults.set("future_language", forKey: "applicationLanguage")
        defaults.set("future_key_mode", forKey: "voiceKeyMode")
        defaults.set(garbageShortcut, forKey: "macMicrophoneShortcut")

        let settings = AppSettings(defaults: defaults)
        #expect(settings.applicationLanguage == .system)
        #expect(settings.voiceKeyMode == .function)
        #expect(settings.corruptedSettingKeys.contains("applicationLanguage"))
        #expect(settings.corruptedSettingKeys.contains("voiceKeyMode"))
        #expect(settings.corruptedSettingKeys.contains("macMicrophoneShortcut"))

        settings.applicationLanguage = .english
        settings.voiceKeyMode = .leftCommand
        settings.macMicrophoneShortcut = CustomKeyboardShortcut(
            keyCode: 40,
            modifierFlags: [.command],
            keyLabel: "K"
        )

        #expect(defaults.string(forKey: "applicationLanguage") == "future_language")
        #expect(defaults.string(forKey: "voiceKeyMode") == "future_key_mode")
        #expect(defaults.data(forKey: "macMicrophoneShortcut") == garbageShortcut)
    }

    // MARK: - 自愈

    @Test func unreadableCustomApplicationProfilesSelfHealFromBackup() throws {
        let (defaults, name) = try Self.isolatedDefaults("app-profiles-self-heal")
        defer { defaults.removePersistentDomain(forName: name) }

        let profile = CustomApplicationProfile(
            displayName: "Editor",
            bundleIdentifier: "com.example.editor",
            applicationPath: "/Applications/Editor.app"
        )
        let backup = try JSONEncoder().encode([profile])
        let garbage = Data("not json".utf8)
        defaults.set(backup, forKey: "customApplicationProfilesPreviousBackup")
        defaults.set(garbage, forKey: "customApplicationProfiles")

        let settings = AppSettings(defaults: defaults)
        #expect(settings.customApplicationProfiles.map(\.id) == [profile.id])
        #expect(defaults.data(forKey: "customApplicationProfiles") == backup)
        #expect(defaults.data(forKey: "customApplicationProfiles.corrupt") == garbage)
    }

    @Test func unreadableRemoteProfilesSelfHealFromBackup() throws {
        let (defaults, name) = try Self.isolatedDefaults("profiles-self-heal")
        defer { defaults.removePersistentDomain(forName: name) }

        let profile = RemoteDeviceProfile(
            model: .rc001,
            mappings: RemoteDeviceMappings(
                buttonBindings: AppSettings.defaultBindings,
                buttonShortcuts: [:],
                secondaryButtonBindings: [:]
            )
        )
        let backup = try JSONEncoder().encode([profile])
        let garbage = Data("not json".utf8)
        defaults.set(backup, forKey: "remoteDeviceProfilesPreviousBackup")
        defaults.set(garbage, forKey: "remoteDeviceProfiles")

        let settings = AppSettings(defaults: defaults)
        #expect(settings.remoteDeviceProfiles.map(\.id) == [profile.id])
        let storedData = try #require(defaults.data(forKey: "remoteDeviceProfiles"))
        let stored = try JSONDecoder().decode([RemoteDeviceProfile].self, from: storedData)
        #expect(stored.map(\.id) == [profile.id])
        #expect(defaults.data(forKey: "remoteDeviceProfiles.corrupt") == garbage)
    }

    @Test func unreadableUnifiedBindingsSelfHealFromBackup() throws {
        let (defaults, name) = try Self.isolatedDefaults("unified-self-heal")
        defer { defaults.removePersistentDomain(forName: name) }

        let binding = UnifiedButtonBinding(
            remoteProfileID: nil,
            button: .home,
            trigger: .singleClick,
            configured: ConfiguredButtonAction(action: .openCodex, shortcut: nil)
        )
        let backup = try JSONEncoder().encode([binding])
        let garbage = Data("not json".utf8)
        defaults.set(backup, forKey: "unifiedBaseBindingsPreviousBackup")
        defaults.set(garbage, forKey: "unifiedBaseBindings")

        let settings = AppSettings(defaults: defaults)
        #expect(settings.unifiedBaseBindings.count == 1)
        #expect(defaults.data(forKey: "unifiedBaseBindings") == backup)
        #expect(defaults.data(forKey: "unifiedBaseBindings.corrupt") == garbage)
    }

    // MARK: - 审查修复

    @Test func remoteProfileBackupFollowsSuccessfulSaves() throws {
        let (defaults, name) = try Self.isolatedDefaults("profile-backup-refresh")
        defer { defaults.removePersistentDomain(forName: name) }

        let profile = RemoteDeviceProfile(
            model: .rc001,
            mappings: RemoteDeviceMappings(
                buttonBindings: AppSettings.defaultBindings,
                buttonShortcuts: [:],
                secondaryButtonBindings: [:]
            )
        )
        defaults.set(try JSONEncoder().encode([profile]), forKey: "remoteDeviceProfiles")

        let first = AppSettings(defaults: defaults)
        let profileID = try #require(first.selectedRemoteProfileID)
        first.setAction(.openCodex, for: .home, trigger: .singleClick)
        first.setAction(.openWeChat, for: .home, trigger: .singleClick)

        let second = AppSettings(defaults: defaults)
        second.setAction(.commandCopy, for: .menu, trigger: .singleClick)

        defaults.set(Data("not json".utf8), forKey: "remoteDeviceProfiles")

        let recovered = AppSettings(defaults: defaults)
        let restored = try #require(recovered.remoteDeviceProfiles.first { $0.id == profileID })
        #expect(restored.mappings.parsedButtonBindings[.home] == .openWeChat)
        #expect(restored.mappings.parsedButtonBindings[.menu] == .commandCopy)
    }

    @Test func wrongTypeStoreSelfHealsFromBackup() throws {
        let (defaults, name) = try Self.isolatedDefaults("wrong-type-self-heal")
        defer { defaults.removePersistentDomain(forName: name) }

        let profile = CustomApplicationProfile(
            displayName: "Editor",
            bundleIdentifier: "com.example.editor",
            applicationPath: "/Applications/Editor.app"
        )
        let backup = try JSONEncoder().encode([profile])
        defaults.set(backup, forKey: "customApplicationProfilesPreviousBackup")
        defaults.set(
            try JSONSerialization.data(withJSONObject: ["not": "an array"]),
            forKey: "customApplicationProfiles"
        )

        let settings = AppSettings(defaults: defaults)
        #expect(settings.customApplicationProfiles.map(\.id) == [profile.id])
        #expect(defaults.data(forKey: "customApplicationProfiles") == backup)
        #expect(defaults.data(forKey: "customApplicationProfiles.corrupt") != nil)
    }

    @Test func repeatedCorruptionPreservesEachOriginalPayload() throws {
        let (defaults, name) = try Self.isolatedDefaults("repeated-corruption")
        defer { defaults.removePersistentDomain(forName: name) }

        let profile = CustomApplicationProfile(
            displayName: "Editor",
            bundleIdentifier: "com.example.editor",
            applicationPath: "/Applications/Editor.app"
        )
        let backup = try JSONEncoder().encode([profile])
        let firstGarbage = Data("garbage-one".utf8)
        let secondGarbage = Data("garbage-two".utf8)
        defaults.set(backup, forKey: "customApplicationProfilesPreviousBackup")
        defaults.set(firstGarbage, forKey: "customApplicationProfiles")
        _ = AppSettings(defaults: defaults)
        #expect(defaults.data(forKey: "customApplicationProfiles.corrupt") == firstGarbage)

        defaults.set(secondGarbage, forKey: "customApplicationProfiles")
        _ = AppSettings(defaults: defaults)
        #expect(defaults.data(forKey: "customApplicationProfiles.corrupt") == secondGarbage)
        #expect(
            defaults.data(forKey: "customApplicationProfilesUnreadableBackup") == firstGarbage
        )
        #expect(defaults.data(forKey: "customApplicationProfiles") == backup)
    }

    @Test func unifiedBindingBackupIsCreatedOnFirstLoadAndRestores() throws {
        let (defaults, name) = try Self.isolatedDefaults("unified-first-backup")
        defer { defaults.removePersistentDomain(forName: name) }

        let binding = UnifiedButtonBinding(
            remoteProfileID: nil,
            button: .home,
            trigger: .singleClick,
            configured: ConfiguredButtonAction(action: .openCodex, shortcut: nil)
        )
        defaults.set(try JSONEncoder().encode([binding]), forKey: "unifiedBaseBindings")

        let settings = AppSettings(defaults: defaults)
        #expect(settings.unifiedBaseBindings.count == 1)
        let backupData = try #require(defaults.data(forKey: "unifiedBaseBindingsPreviousBackup"))
        let backup = try JSONDecoder().decode([UnifiedButtonBinding].self, from: backupData)
        #expect(backup.count == 1)

        defaults.set(Data("not json".utf8), forKey: "unifiedBaseBindings")
        let recovered = AppSettings(defaults: defaults)
        #expect(recovered.unifiedBaseBindings.count == 1)
    }
}
