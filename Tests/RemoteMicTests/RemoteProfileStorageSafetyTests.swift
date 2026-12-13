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

    /// 未知按键的迁移标记不能每次保存都追加一次，未知模式值也不能被改写。
    @Test func unknownRepeatMarkerDoesNotGrowOrChangeMode() throws {
        let (defaults, name) = try Self.isolatedDefaults("repeat-marker")
        defer { defaults.removePersistentDomain(forName: name) }

        let interaction = RemoteButtonInteractionSettings(
            modes: ["futureButton": "singleHold"],
            migratedRepeatButtons: ["futureButton"]
        )
        let mappings = RemoteDeviceMappings(
            buttonBindings: AppSettings.defaultBindings,
            buttonShortcuts: [:],
            secondaryButtonBindings: [:],
            interactionSettings: interaction
        )
        defaults.set(
            try JSONEncoder().encode([
                RemoteDeviceProfile(model: .rc001, mappings: mappings),
            ]),
            forKey: "remoteDeviceProfiles"
        )

        for _ in 0..<3 {
            _ = AppSettings(defaults: defaults)
            let storedData = try #require(defaults.data(forKey: "remoteDeviceProfiles"))
            let stored = try #require(
                try JSONSerialization.jsonObject(with: storedData) as? [[String: Any]]
            )
            let storedMappings = try #require(stored.first?["mappings"] as? [String: Any])
            let storedInteraction = try #require(
                storedMappings["interactionSettings"] as? [String: Any]
            )
            let markers = try #require(
                storedInteraction["migratedRepeatButtons"] as? [String]
            )
            #expect(markers == ["futureButton"])
            let modes = try #require(storedInteraction["modes"] as? [String: String])
            #expect(modes["futureButton"] == "singleHold")
        }
    }

    /// 只修改已知按键时，未知按键的连发设置和未知手势都要保留。
    @Test func unknownRapidPressAndTriggerSurviveEditingHome() throws {
        let (defaults, name) = try Self.isolatedDefaults("unknown-secondary")
        defer { defaults.removePersistentDomain(forName: name) }

        let profile = RemoteDeviceProfile(
            model: .rc001,
            mappings: RemoteDeviceMappings(
                buttonBindings: AppSettings.defaultBindings,
                buttonShortcuts: [:],
                secondaryButtonBindings: [
                    .down: [
                        .doubleClick: ConfiguredButtonAction(action: .openCodex, shortcut: nil),
                    ],
                ]
            )
        )
        var object = try Self.encodedObject(profile)
        var mappings = try #require(object["mappings"] as? [String: Any])
        mappings["buttonRapidPressEnabled"] = ["futureButton": true]
        var secondary = try #require(mappings["secondaryButtonBindings"] as? [String: Any])
        secondary["menu"] = [
            "futureTrigger": try JSONSerialization.jsonObject(
                with: JSONEncoder().encode(
                    ConfiguredButtonAction(action: .openCodex, shortcut: nil)
                )
            ),
        ]
        mappings["secondaryButtonBindings"] = secondary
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
        let storedRapid = try #require(
            storedMappings["buttonRapidPressEnabled"] as? [String: Any]
        )
        #expect(storedRapid["futureButton"] as? Bool == true)
        let storedSecondary = try #require(
            storedMappings["secondaryButtonBindings"] as? [String: Any]
        )
        let storedMenu = try #require(storedSecondary["menu"] as? [String: Any])
        #expect(storedMenu["futureTrigger"] != nil)
        let storedDown = try #require(storedSecondary["down"] as? [String: Any])
        #expect(storedDown["doubleClick"] != nil)
    }

    /// 已知动作和快捷键中的新增参数不能因为编辑其他按键而消失。
    @Test func unknownActionFieldsSurviveEditingHome() throws {
        let (defaults, name) = try Self.isolatedDefaults("unknown-action-fields")
        defer { defaults.removePersistentDomain(forName: name) }

        let profile = RemoteDeviceProfile(
            model: .rc001,
            mappings: RemoteDeviceMappings(
                buttonBindings: AppSettings.defaultBindings,
                buttonShortcuts: [
                    .down: CustomKeyboardShortcut(
                        keyCode: 40,
                        modifierFlags: [.command],
                        keyLabel: "K"
                    ),
                ],
                secondaryButtonBindings: [
                    .down: [
                        .doubleClick: ConfiguredButtonAction(action: .openCodex, shortcut: nil),
                    ],
                ]
            )
        )
        var object = try Self.encodedObject(profile)
        var mappings = try #require(object["mappings"] as? [String: Any])
        var secondary = try #require(mappings["secondaryButtonBindings"] as? [String: Any])
        var down = try #require(secondary["down"] as? [String: Any])
        var action = try #require(down["doubleClick"] as? [String: Any])
        action["futureParameter"] = 7
        down["doubleClick"] = action
        secondary["down"] = down
        mappings["secondaryButtonBindings"] = secondary
        var shortcuts = try #require(mappings["buttonShortcuts"] as? [String: Any])
        var shortcut = try #require(shortcuts["down"] as? [String: Any])
        shortcut["futureShortcutField"] = "keep"
        shortcuts["down"] = shortcut
        mappings["buttonShortcuts"] = shortcuts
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
        let storedSecondary = try #require(
            storedMappings["secondaryButtonBindings"] as? [String: Any]
        )
        let storedDown = try #require(storedSecondary["down"] as? [String: Any])
        let storedAction = try #require(storedDown["doubleClick"] as? [String: Any])
        #expect(storedAction["futureParameter"] as? Int == 7)
        let storedShortcuts = try #require(
            storedMappings["buttonShortcuts"] as? [String: Any]
        )
        let storedShortcut = try #require(storedShortcuts["down"] as? [String: Any])
        #expect(storedShortcut["futureShortcutField"] as? String == "keep")
    }

    /// 选中项属于无法解码的条目时，只临时显示可读档案，保留磁盘选择。
    @Test func preservedStoredSelectionIsNotOverwritten() throws {
        let (defaults, name) = try Self.isolatedDefaults("preserved-selection")
        defer { defaults.removePersistentDomain(forName: name) }

        let readableID = UUID()
        let unknownID = UUID()
        let readable = try Self.encodedObject(
            RemoteDeviceProfile(id: readableID, model: .rc001, mappings: Self.mappings())
        )
        let unknown: [String: Any] = [
            "id": unknownID.uuidString,
            "model": "future_model",
            "mappings": [String: Any](),
        ]
        defaults.set(
            try JSONSerialization.data(withJSONObject: [readable, unknown]),
            forKey: "remoteDeviceProfiles"
        )
        defaults.set(unknownID.uuidString, forKey: "selectedRemoteProfileID")

        let settings = AppSettings(defaults: defaults)
        #expect(settings.remoteDeviceProfiles.map(\.id) == [readableID])
        #expect(settings.selectedRemoteProfileID == readableID)
        #expect(defaults.string(forKey: "selectedRemoteProfileID") == unknownID.uuidString)

        let storedData = try #require(defaults.data(forKey: "remoteDeviceProfiles"))
        let stored = try #require(try JSONSerialization.jsonObject(with: storedData) as? [Any])
        #expect(stored.count == 2)
    }
}
