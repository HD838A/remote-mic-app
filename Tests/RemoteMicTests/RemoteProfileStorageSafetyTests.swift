import Foundation
import Testing
@testable import RemoteMic

@Suite("Remote profile storage safety")
struct RemoteProfileStorageSafetyTests {
    private static func isolatedDefaults(_ label: String) throws -> (UserDefaults, String) {
        let name = "SayAll.ProfileStorageSafety.\(label).\(UUID().uuidString)"
        let defaults = try #require(TestUserDefaults(suiteName: name))
        return (defaults, name)
    }

    private static func mappings() -> RemoteDeviceMappings {
        RemoteDeviceMappings(
            buttonBindings: AppSettings.defaultBindings,
            buttonShortcuts: [:],
            secondaryButtonBindings: [:]
        )
    }

    private static func encodedObject(_ profile: RemoteDeviceProfile) throws -> [String: Any] {
        let data = try JSONEncoder().encode(profile)
        return try #require(
            try JSONSerialization.jsonObject(with: data) as? [String: Any]
        )
    }

    private static func storedElements(_ defaults: UserDefaults) throws -> [Any] {
        let data = try #require(defaults.data(forKey: "remoteDeviceProfiles"))
        return try #require(try JSONSerialization.jsonObject(with: data) as? [Any])
    }

    /// 一个无法解码的条目不能连累其他档案，保存后必须原样保留。
    @Test func unknownEntryIsPreservedWhileKnownProfilesStayUsable() throws {
        let (defaults, name) = try Self.isolatedDefaults("unknown-entry")
        defer { defaults.removePersistentDomain(forName: name) }

        let known = RemoteDeviceProfile(
            model: .rc001,
            bluetoothIdentifier: UUID(),
            hidFingerprint: "known-hid",
            mappings: Self.mappings()
        )
        let unknownEntry: [String: Any] = [
            "id": UUID().uuidString,
            "model": "future_model",
            "mappings": ["buttonBindings": [:]],
        ]
        defaults.set(
            try JSONSerialization.data(withJSONObject: [
                try Self.encodedObject(known),
                unknownEntry,
            ]),
            forKey: "remoteDeviceProfiles"
        )

        let settings = AppSettings(defaults: defaults)
        #expect(settings.remoteDeviceProfiles.map(\.id) == [known.id])
        #expect(settings.corruptedSettingKeys.isEmpty)

        settings.registerBluetoothRemote(identifier: UUID())

        let stored = try Self.storedElements(defaults)
        let models = stored.compactMap { ($0 as? [String: Any])?["model"] as? String }
        #expect(models.contains("future_model"))
        #expect(stored.count == 3)
        #expect(
            defaults.integer(forKey: AppSettings.remoteProfilesSchemaVersionKey)
                == AppSettings.currentRemoteProfilesSchemaVersion
        )

        let relaunched = AppSettings(defaults: defaults)
        #expect(relaunched.remoteDeviceProfiles.contains { $0.id == known.id })
        #expect(try Self.storedElements(defaults).count == 3)
    }

    /// 已知档案里当前构建不认识的字段也必须保留。
    @Test func unknownFieldsInsideKnownProfileSurviveSave() throws {
        let (defaults, name) = try Self.isolatedDefaults("unknown-fields")
        defer { defaults.removePersistentDomain(forName: name) }

        let known = RemoteDeviceProfile(
            model: .rc001,
            bluetoothIdentifier: UUID(),
            hidFingerprint: "future-fields-hid",
            mappings: Self.mappings()
        )
        var object = try Self.encodedObject(known)
        object["futureField"] = 42
        var mappingObject = try #require(object["mappings"] as? [String: Any])
        mappingObject["futureMapping"] = "future"
        object["mappings"] = mappingObject
        defaults.set(
            try JSONSerialization.data(withJSONObject: [object]),
            forKey: "remoteDeviceProfiles"
        )

        let settings = AppSettings(defaults: defaults)
        settings.registerBluetoothRemote(identifier: UUID())

        let stored = try Self.storedElements(defaults)
        let storedKnown = try #require(stored.compactMap { $0 as? [String: Any] }.first {
            ($0["id"] as? String) == known.id.uuidString
        })
        #expect((storedKnown["futureField"] as? Int) == 42)
        let storedMappings = try #require(storedKnown["mappings"] as? [String: Any])
        #expect((storedMappings["futureMapping"] as? String) == "future")
    }

    /// 其他配置键同样只读：无法读取时不写回默认值。
    @Test func unreadableCustomApplicationProfilesIsNeverOverwritten() throws {
        let (defaults, name) = try Self.isolatedDefaults("unreadable-app-profiles")
        defer { defaults.removePersistentDomain(forName: name) }

        let payload = Data("{\"broken\":true}".utf8)
        defaults.set(payload, forKey: "customApplicationProfiles")

        let settings = AppSettings(defaults: defaults)
        #expect(settings.corruptedSettingKeys.contains("customApplicationProfiles"))

        settings.addCustomApplicationProfile(
            CustomApplicationProfile(
                displayName: "示例 App",
                bundleIdentifier: "com.example.application",
                applicationPath: "/Applications/Example.app"
            )
        )

        #expect(defaults.data(forKey: "customApplicationProfiles") == payload)
    }

    /// 更高 schema 版本的数据只读运行：内存里可以有回退档案，但绝不写回。
    @Test func newerSchemaVersionIsReadOnly() throws {
        let (defaults, name) = try Self.isolatedDefaults("newer-schema")
        defer { defaults.removePersistentDomain(forName: name) }

        let profile = RemoteDeviceProfile(
            model: .rc001,
            bluetoothIdentifier: UUID(),
            hidFingerprint: "newer-schema-hid",
            mappings: Self.mappings()
        )
        let payload = try JSONEncoder().encode([profile])
        defaults.set(payload, forKey: "remoteDeviceProfiles")
        defaults.set(
            AppSettings.currentRemoteProfilesSchemaVersion + 1,
            forKey: AppSettings.remoteProfilesSchemaVersionKey
        )

        let settings = AppSettings(defaults: defaults)
        #expect(settings.corruptedSettingKeys.contains("remoteDeviceProfiles"))
        #expect(settings.remoteDeviceProfiles.count == 1)
        #expect(
            defaults.data(forKey: AppSettings.unreadableRemoteProfilesBackupKey) == payload
        )

        settings.registerBluetoothRemote(identifier: UUID())

        #expect(defaults.data(forKey: "remoteDeviceProfiles") == payload)
        #expect(
            defaults.integer(forKey: AppSettings.remoteProfilesSchemaVersionKey)
                == AppSettings.currentRemoteProfilesSchemaVersion + 1
        )
    }

    /// 重置后，关闭的连发不能从旧 JSON 里复活。
    @Test func resetClearsPersistedRapidPress() throws {
        let (defaults, name) = try Self.isolatedDefaults("reset-rapid")
        defer { defaults.removePersistentDomain(forName: name) }

        let profile = RemoteDeviceProfile(
            model: .rc001,
            mappings: RemoteDeviceMappings(
                buttonBindings: AppSettings.defaultBindings,
                buttonShortcuts: [:],
                secondaryButtonBindings: [:],
                buttonRapidPressEnabled: [.volumeDown: true]
            )
        )
        defaults.set(try JSONEncoder().encode([profile]), forKey: "remoteDeviceProfiles")

        let settings = AppSettings(defaults: defaults)
        #expect(settings.buttonRapidPressEnabled[.volumeDown] == true)

        settings.resetBindings()

        let storedData = try #require(defaults.data(forKey: "remoteDeviceProfiles"))
        let stored = try #require(
            try JSONSerialization.jsonObject(with: storedData) as? [[String: Any]]
        )
        let storedMappings = try #require(stored.first?["mappings"] as? [String: Any])
        #expect(storedMappings["buttonRapidPressEnabled"] == nil)

        let relaunched = AppSettings(defaults: defaults)
        #expect(relaunched.buttonRapidPressEnabled[.volumeDown] != true)
    }

    /// 当前版本不认识的按键不因编辑已知按键而消失。
    @Test func unknownButtonKeySurvivesEditingKnownButton() throws {
        let (defaults, name) = try Self.isolatedDefaults("unknown-button-key")
        defer { defaults.removePersistentDomain(forName: name) }

        let profile = RemoteDeviceProfile(model: .rc001, mappings: Self.mappings())
        var object = try Self.encodedObject(profile)
        var mappings = try #require(object["mappings"] as? [String: Any])
        var bindings = try #require(mappings["buttonBindings"] as? [String: Any])
        bindings["futureButton"] = try JSONSerialization.jsonObject(
            with: JSONEncoder().encode(ButtonAction.openCodex),
            options: .fragmentsAllowed
        )
        mappings["buttonBindings"] = bindings
        object["mappings"] = mappings
        defaults.set(
            try JSONSerialization.data(withJSONObject: [object]),
            forKey: "remoteDeviceProfiles"
        )

        let settings = AppSettings(defaults: defaults)
        settings.setAction(.commandCopy, for: .home, trigger: .singleClick)

        let storedData = try #require(defaults.data(forKey: "remoteDeviceProfiles"))
        let stored = try #require(
            try JSONSerialization.jsonObject(with: storedData) as? [[String: Any]]
        )
        let storedMappings = try #require(stored.first?["mappings"] as? [String: Any])
        let storedBindings = try #require(storedMappings["buttonBindings"] as? [String: Any])
        #expect(storedBindings["futureButton"] != nil)
        #expect(storedBindings["home"] != nil)

        let relaunched = AppSettings(defaults: defaults)
        let relaunchedBindings = try #require(
            relaunched.remoteDeviceProfiles.first?.mappings.buttonBindings
        )
        #expect(relaunchedBindings["futureButton"] != nil)
    }

    /// 只读期间临时档案的选中项不能覆盖磁盘上的设备选择。
    @Test func readOnlySchemaKeepsStoredSelection() throws {
        let (defaults, name) = try Self.isolatedDefaults("readonly-selection")
        defer { defaults.removePersistentDomain(forName: name) }

        let firstID = UUID()
        let secondID = UUID()
        defaults.set(
            try JSONEncoder().encode([
                RemoteDeviceProfile(id: firstID, model: .rc001, mappings: Self.mappings()),
                RemoteDeviceProfile(id: secondID, model: .rc003, mappings: Self.mappings()),
            ]),
            forKey: "remoteDeviceProfiles"
        )
        defaults.set(secondID.uuidString, forKey: "selectedRemoteProfileID")
        defaults.set(
            AppSettings.currentRemoteProfilesSchemaVersion + 1,
            forKey: AppSettings.remoteProfilesSchemaVersionKey
        )

        let settings = AppSettings(defaults: defaults)
        #expect(settings.remoteDeviceProfiles.count == 1)
        #expect(settings.selectedRemoteProfileID != secondID)
        #expect(defaults.string(forKey: "selectedRemoteProfileID") == secondID.uuidString)
    }
}
