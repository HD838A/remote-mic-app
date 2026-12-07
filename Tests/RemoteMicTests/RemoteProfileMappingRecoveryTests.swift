import Foundation
import Testing
@testable import RemoteMic

@Suite("Remote profile mapping recovery")
struct RemoteProfileMappingRecoveryTests {
    private static func shortcut(
        _ keyCode: UInt16 = 40,
        _ label: String = "K"
    ) -> CustomKeyboardShortcut {
        CustomKeyboardShortcut(
            keyCode: keyCode,
            modifierFlags: [.command],
            keyLabel: label
        )
    }

    private static func mappings(
        bindings: [RemoteButton: ButtonAction] = [:],
        shortcuts: [RemoteButton: CustomKeyboardShortcut] = [:],
        appIDs: [RemoteButton: UUID] = [:],
        secondary: [RemoteButton: [ButtonTrigger: ConfiguredButtonAction]] = [:],
        rapid: [RemoteButton: Bool] = [:]
    ) -> RemoteDeviceMappings {
        RemoteDeviceMappings(
            buttonBindings: AppSettings.defaultBindings.merging(bindings) { _, new in new },
            buttonShortcuts: shortcuts,
            buttonApplicationProfileIDs: appIDs,
            secondaryButtonBindings: secondary,
            buttonRapidPressEnabled: rapid
        )
    }

    private static func isolatedDefaults(_ label: String) throws -> (UserDefaults, String) {
        let name = "SayAll.ProfileMappingRecovery.\(label).\(UUID().uuidString)"
        let defaults = try #require(TestUserDefaults(suiteName: name))
        return (defaults, name)
    }

    @Test func identityMatchRestoresMissingActionFields() throws {
        let (defaults, name) = try Self.isolatedDefaults("identity")
        defer { defaults.removePersistentDomain(forName: name) }

        let bluetoothIdentifier = UUID()
        let currentID = UUID()
        defaults.set(
            try JSONEncoder().encode([
                RemoteDeviceProfile(
                    id: currentID,
                    model: .rc001,
                    bluetoothIdentifier: bluetoothIdentifier,
                    hidFingerprint: "recovery-hid",
                    mappings: Self.mappings()
                ),
            ]),
            forKey: "remoteDeviceProfiles"
        )
        defaults.set(
            try JSONEncoder().encode([
                RemoteDeviceProfile(
                    id: UUID(),
                    model: .rc001,
                    bluetoothIdentifier: bluetoothIdentifier,
                    hidFingerprint: "recovery-hid",
                    mappings: Self.mappings(
                        shortcuts: [.down: Self.shortcut()],
                        appIDs: [.menu: UUID()],
                        secondary: [
                            .down: [
                                .doubleClick: ConfiguredButtonAction(
                                    action: .openCustomApplication,
                                    shortcut: nil,
                                    applicationProfileID: UUID()
                                ),
                            ],
                        ],
                        rapid: [.volumeDown: true]
                    )
                ),
            ]),
            forKey: "remoteDeviceProfilesMergeBackup"
        )

        let settings = AppSettings(defaults: defaults)
        let restored = try #require(settings.remoteDeviceProfiles.first { $0.id == currentID })
        #expect(restored.bluetoothIdentifier == bluetoothIdentifier)
        #expect(restored.hidFingerprint == "recovery-hid")
        #expect(restored.mappings.parsedButtonShortcuts[.down] != nil)
        #expect(restored.mappings.parsedButtonApplicationProfileIDs[.menu] != nil)
        #expect(restored.mappings.parsedSecondaryButtonBindings[.down]?[.doubleClick]?.action
            == .openCustomApplication)
        #expect(restored.mappings.parsedButtonRapidPressEnabled[.volumeDown] == true)
        #expect((defaults.stringArray(forKey: AppSettings.mappingRecoveryEvaluatedKey) ?? []).count == 1)
    }

    @Test func uniqueRemainingCandidateRestoresTheSecondIdenticalRemote() throws {
        let (defaults, name) = try Self.isolatedDefaults("elimination")
        defer { defaults.removePersistentDomain(forName: name) }

        let firstBT = UUID()
        let secondBT = UUID()
        let firstID = UUID()
        let secondID = UUID()
        defaults.set(
            try JSONEncoder().encode([
                RemoteDeviceProfile(
                    id: firstID, model: .rc001, bluetoothIdentifier: firstBT,
                    hidFingerprint: "first-hid", mappings: Self.mappings()
                ),
                RemoteDeviceProfile(
                    id: secondID, model: .rc001, bluetoothIdentifier: secondBT,
                    hidFingerprint: "second-hid", mappings: Self.mappings()
                ),
            ]),
            forKey: "remoteDeviceProfiles"
        )
        defaults.set(
            try JSONEncoder().encode([
                RemoteDeviceProfile(
                    id: UUID(), model: .rc001, bluetoothIdentifier: firstBT,
                    hidFingerprint: "first-hid",
                    mappings: Self.mappings(shortcuts: [.down: Self.shortcut()])
                ),
            ]),
            forKey: "remoteDeviceProfilesMergeBackup"
        )
        defaults.set(
            try JSONEncoder().encode([
                RemoteDeviceProfile(
                    id: UUID(), model: .rc001,
                    bluetoothIdentifier: UUID(), hidFingerprint: "old-hid",
                    mappings: Self.mappings(bindings: [.home: .openCodex])
                ),
            ]),
            forKey: "remoteDeviceProfiles.corrupt"
        )

        let settings = AppSettings(defaults: defaults)
        let first = try #require(settings.remoteDeviceProfiles.first { $0.id == firstID })
        let second = try #require(settings.remoteDeviceProfiles.first { $0.id == secondID })
        #expect(first.mappings.parsedButtonShortcuts[.down] != nil)
        #expect(second.mappings.parsedButtonBindings[.home] == .openCodex)
        #expect(second.bluetoothIdentifier == secondBT)
    }

    @Test func ambiguousCandidatesAreNotApplied() throws {
        let (defaults, name) = try Self.isolatedDefaults("ambiguous")
        defer { defaults.removePersistentDomain(forName: name) }

        let firstID = UUID()
        let secondID = UUID()
        defaults.set(
            try JSONEncoder().encode([
                RemoteDeviceProfile(
                    id: firstID, model: .rc001, bluetoothIdentifier: UUID(),
                    hidFingerprint: "first-hid", mappings: Self.mappings()
                ),
                RemoteDeviceProfile(
                    id: secondID, model: .rc001, bluetoothIdentifier: UUID(),
                    hidFingerprint: "second-hid", mappings: Self.mappings()
                ),
            ]),
            forKey: "remoteDeviceProfiles"
        )
        defaults.set(
            try JSONEncoder().encode([
                RemoteDeviceProfile(
                    id: UUID(), model: .rc001, bluetoothIdentifier: UUID(),
                    hidFingerprint: "old-one", mappings: Self.mappings(bindings: [.home: .openCodex])
                ),
                RemoteDeviceProfile(
                    id: UUID(), model: .rc001, bluetoothIdentifier: UUID(),
                    hidFingerprint: "old-two", mappings: Self.mappings(bindings: [.menu: .openWeChat])
                ),
            ]),
            forKey: "remoteDeviceProfiles.corrupt"
        )

        let settings = AppSettings(defaults: defaults)
        let first = try #require(settings.remoteDeviceProfiles.first { $0.id == firstID })
        let second = try #require(settings.remoteDeviceProfiles.first { $0.id == secondID })
        #expect(first.mappings.parsedButtonBindings[.home] == AppSettings.defaultBindings[.home])
        #expect(second.mappings.parsedButtonBindings[.menu] == AppSettings.defaultBindings[.menu])
        #expect(first.mappings.parsedButtonShortcuts.isEmpty)
        #expect(second.mappings.parsedButtonShortcuts.isEmpty)
    }

    @Test func existingCustomValuesWin() throws {
        let (defaults, name) = try Self.isolatedDefaults("existing")
        defer { defaults.removePersistentDomain(forName: name) }

        let bluetoothIdentifier = UUID()
        let currentID = UUID()
        let ownShortcut = Self.shortcut(11, "A")
        let ownAppID = UUID()
        defaults.set(
            try JSONEncoder().encode([
                RemoteDeviceProfile(
                    id: currentID, model: .rc001, bluetoothIdentifier: bluetoothIdentifier,
                    hidFingerprint: "same-hid",
                    mappings: Self.mappings(
                        shortcuts: [.down: ownShortcut],
                        appIDs: [.menu: ownAppID]
                    )
                ),
            ]),
            forKey: "remoteDeviceProfiles"
        )
        defaults.set(
            try JSONEncoder().encode([
                RemoteDeviceProfile(
                    id: UUID(), model: .rc001, bluetoothIdentifier: bluetoothIdentifier,
                    hidFingerprint: "same-hid",
                    mappings: Self.mappings(
                        shortcuts: [.down: Self.shortcut(12, "B"), .volumeDown: Self.shortcut(13, "C")],
                        appIDs: [.menu: UUID(), .power: UUID()]
                    )
                ),
            ]),
            forKey: "remoteDeviceProfilesMergeBackup"
        )

        let settings = AppSettings(defaults: defaults)
        let restored = try #require(settings.remoteDeviceProfiles.first { $0.id == currentID })
        #expect(restored.mappings.parsedButtonShortcuts[.down] == ownShortcut)
        #expect(restored.mappings.parsedButtonShortcuts[.volumeDown] != nil)
        #expect(restored.mappings.parsedButtonApplicationProfileIDs[.menu] == ownAppID)
        #expect(restored.mappings.parsedButtonApplicationProfileIDs[.power] != nil)
    }

    @Test func recoveryIsNotRepeatedAfterTheUserResetsAValue() throws {
        let (defaults, name) = try Self.isolatedDefaults("marker")
        defer { defaults.removePersistentDomain(forName: name) }

        let bluetoothIdentifier = UUID()
        let currentID = UUID()
        defaults.set(
            try JSONEncoder().encode([
                RemoteDeviceProfile(
                    id: currentID, model: .rc001, bluetoothIdentifier: bluetoothIdentifier,
                    hidFingerprint: "marker-hid", mappings: Self.mappings()
                ),
            ]),
            forKey: "remoteDeviceProfiles"
        )
        defaults.set(
            try JSONEncoder().encode([
                RemoteDeviceProfile(
                    id: UUID(), model: .rc001, bluetoothIdentifier: bluetoothIdentifier,
                    hidFingerprint: "marker-hid",
                    mappings: Self.mappings(shortcuts: [.down: Self.shortcut()])
                ),
            ]),
            forKey: "remoteDeviceProfilesMergeBackup"
        )

        let first = AppSettings(defaults: defaults)
        #expect(first.remoteDeviceProfiles.first?.mappings.parsedButtonShortcuts[.down] != nil)

        var profiles = first.remoteDeviceProfiles
        profiles[0].mappings.buttonShortcuts = [:]
        defaults.set(try JSONEncoder().encode(profiles), forKey: "remoteDeviceProfiles")

        let relaunched = AppSettings(defaults: defaults)
        #expect(relaunched.remoteDeviceProfiles.first?.mappings.parsedButtonShortcuts.isEmpty == true)
    }

    /// 两台设备都有稳定硬件身份且不同，排除法不能把它们配对。
    @Test func eliminationRejectsProfilesWithDifferentStableIdentity() throws {
        let (defaults, name) = try Self.isolatedDefaults("elimination-identity")
        defer { defaults.removePersistentDomain(forName: name) }

        let activeID = UUID()
        defaults.set(
            try JSONEncoder().encode([
                RemoteDeviceProfile(
                    id: activeID, model: .rc001,
                    bluetoothIdentifier: UUID(), hidFingerprint: "active-hid",
                    hardwareIdentity: "serial-active",
                    mappings: Self.mappings()
                ),
            ]),
            forKey: "remoteDeviceProfiles"
        )
        defaults.set(
            try JSONEncoder().encode([
                RemoteDeviceProfile(
                    id: UUID(), model: .rc001,
                    bluetoothIdentifier: UUID(), hidFingerprint: "old-hid",
                    hardwareIdentity: "serial-old",
                    mappings: Self.mappings(bindings: [.home: .openCodex])
                ),
            ]),
            forKey: "remoteDeviceProfilesMergeBackup"
        )

        let settings = AppSettings(defaults: defaults)
        let active = try #require(settings.remoteDeviceProfiles.first { $0.id == activeID })
        #expect(active.mappings.parsedButtonBindings[.home] == AppSettings.defaultBindings[.home])
        #expect(defaults.stringArray(forKey: AppSettings.mappingRecoveryEvaluatedKey) == nil)
    }

    /// 排除法唯一配对成立即记录已评估，即使当前没有字段需要补写。
    @Test func eliminationMarksCandidateEvaluatedWithoutWriting() throws {
        let (defaults, name) = try Self.isolatedDefaults("evaluated-without-write")
        defer { defaults.removePersistentDomain(forName: name) }

        let activeID = UUID()
        let candidateID = UUID()
        let customHome = Self.mappings(bindings: [.home: .openCodex])
        defaults.set(
            try JSONEncoder().encode([
                RemoteDeviceProfile(id: activeID, model: .rc001, mappings: customHome),
            ]),
            forKey: "remoteDeviceProfiles"
        )
        defaults.set(
            try JSONEncoder().encode([
                RemoteDeviceProfile(id: candidateID, model: .rc001, mappings: customHome),
            ]),
            forKey: "remoteDeviceProfilesMergeBackup"
        )

        let settings = AppSettings(defaults: defaults)
        #expect(
            defaults.stringArray(forKey: AppSettings.mappingRecoveryEvaluatedKey)?
                .contains(candidateID.uuidString) == true
        )

        settings.resetBindings()

        let relaunched = AppSettings(defaults: defaults)
        let active = try #require(relaunched.remoteDeviceProfiles.first { $0.id == activeID })
        #expect(active.mappings.parsedButtonBindings[.home] == AppSettings.defaultBindings[.home])
    }

    /// 快照中一条无法解码的档案不能阻塞其他档案的恢复。
    @Test func unknownSnapshotEntryDoesNotBlockKnownProfile() throws {
        let (defaults, name) = try Self.isolatedDefaults("unknown-snapshot-entry")
        defer { defaults.removePersistentDomain(forName: name) }

        let activeID = UUID()
        let identity = "restore-serial"
        defaults.set(
            try JSONEncoder().encode([
                RemoteDeviceProfile(
                    id: activeID, model: .rc001,
                    hardwareIdentity: identity,
                    mappings: Self.mappings()
                ),
            ]),
            forKey: "remoteDeviceProfiles"
        )
        let known = RemoteDeviceProfile(
            id: UUID(), model: .rc001,
            hardwareIdentity: identity,
            mappings: Self.mappings(bindings: [.home: .openCodex])
        )
        var elements = try #require(
            try JSONSerialization.jsonObject(
                with: JSONEncoder().encode([known])
            ) as? [Any]
        )
        elements.append([
            "id": UUID().uuidString,
            "model": "future_model",
            "mappings": [String: Any](),
        ])
        defaults.set(
            try JSONSerialization.data(withJSONObject: elements),
            forKey: "remoteDeviceProfilesMergeBackup"
        )

        let settings = AppSettings(defaults: defaults)
        let active = try #require(settings.remoteDeviceProfiles.first { $0.id == activeID })
        #expect(active.mappings.parsedButtonBindings[.home] == .openCodex)
    }

    /// 排除法只比较候选和实际目标；已恢复的设备不参与身份冲突判断。
    @Test func eliminationComparesCandidateWithActualTarget() throws {
        let (defaults, name) = try Self.isolatedDefaults("elimination-target")
        defer { defaults.removePersistentDomain(forName: name) }

        let firstID = UUID()
        let secondID = UUID()
        let firstIdentity = "serial-first"
        defaults.set(
            try JSONEncoder().encode([
                RemoteDeviceProfile(
                    id: firstID, model: .rc001,
                    bluetoothIdentifier: UUID(), hidFingerprint: "first-hid",
                    hardwareIdentity: firstIdentity,
                    mappings: Self.mappings()
                ),
                RemoteDeviceProfile(
                    id: secondID, model: .rc001,
                    bluetoothIdentifier: UUID(), hidFingerprint: "second-hid",
                    hardwareIdentity: "serial-second",
                    mappings: Self.mappings()
                ),
            ]),
            forKey: "remoteDeviceProfiles"
        )
        defaults.set(
            try JSONEncoder().encode([
                RemoteDeviceProfile(
                    id: UUID(), model: .rc001,
                    bluetoothIdentifier: UUID(), hidFingerprint: "first-hid",
                    hardwareIdentity: firstIdentity,
                    mappings: Self.mappings(shortcuts: [.down: Self.shortcut()])
                ),
                RemoteDeviceProfile(
                    id: UUID(), model: .rc001,
                    bluetoothIdentifier: UUID(), hidFingerprint: "old-hid",
                    hardwareIdentity: "serial-old",
                    mappings: Self.mappings(bindings: [.home: .openCodex])
                ),
            ]),
            forKey: "remoteDeviceProfilesMergeBackup"
        )

        let settings = AppSettings(defaults: defaults)
        let first = try #require(settings.remoteDeviceProfiles.first { $0.id == firstID })
        let second = try #require(settings.remoteDeviceProfiles.first { $0.id == secondID })
        #expect(first.mappings.parsedButtonShortcuts[.down] != nil)
        #expect(second.mappings.parsedButtonBindings[.home] == AppSettings.defaultBindings[.home])
    }

    /// 身份匹配成功即占用目标，即使没有字段需要补写，也不阻塞另一台设备的恢复。
    @Test func matchedDeviceWithoutWriteClaimsTarget() throws {
        let (defaults, name) = try Self.isolatedDefaults("claim-without-write")
        defer { defaults.removePersistentDomain(forName: name) }

        let firstID = UUID()
        let secondID = UUID()
        let firstIdentity = "serial-first"
        let firstMappings = Self.mappings(bindings: [.home: .openCodex])
        defaults.set(
            try JSONEncoder().encode([
                RemoteDeviceProfile(
                    id: firstID, model: .rc001,
                    bluetoothIdentifier: UUID(), hidFingerprint: "first-hid",
                    hardwareIdentity: firstIdentity, mappings: firstMappings
                ),
                RemoteDeviceProfile(
                    id: secondID, model: .rc001,
                    bluetoothIdentifier: UUID(), hidFingerprint: "second-hid",
                    hardwareIdentity: "serial-second", mappings: Self.mappings()
                ),
            ]),
            forKey: "remoteDeviceProfiles"
        )
        defaults.set(
            try JSONEncoder().encode([
                RemoteDeviceProfile(
                    id: UUID(), model: .rc001,
                    bluetoothIdentifier: UUID(), hidFingerprint: "first-hid",
                    hardwareIdentity: firstIdentity, mappings: firstMappings
                ),
                RemoteDeviceProfile(
                    id: UUID(), model: .rc001,
                    mappings: Self.mappings(bindings: [.menu: .openWeChat])
                ),
            ]),
            forKey: "remoteDeviceProfilesMergeBackup"
        )

        let settings = AppSettings(defaults: defaults)
        let first = try #require(settings.remoteDeviceProfiles.first { $0.id == firstID })
        let second = try #require(settings.remoteDeviceProfiles.first { $0.id == secondID })
        #expect(first.mappings.parsedButtonBindings[.home] == .openCodex)
        #expect(second.mappings.parsedButtonBindings[.menu] == .openWeChat)
    }

    /// 恢复鼠标移动动作时同时恢复移动距离。
    @Test func recoveryRestoresMouseMoveDistance() throws {
        let (defaults, name) = try Self.isolatedDefaults("mouse-distance")
        defer { defaults.removePersistentDomain(forName: name) }

        let currentID = UUID()
        let identity = "mouse-serial"
        defaults.set(
            try JSONEncoder().encode([
                RemoteDeviceProfile(
                    id: currentID, model: .rc001,
                    hardwareIdentity: identity, mappings: Self.mappings()
                ),
            ]),
            forKey: "remoteDeviceProfiles"
        )
        var recovered = Self.mappings(bindings: [.down: .mouseMoveDown])
        recovered.buttonMouseMoveDistances = ["down": 88]
        defaults.set(
            try JSONEncoder().encode([
                RemoteDeviceProfile(
                    id: UUID(), model: .rc001,
                    hardwareIdentity: identity, mappings: recovered
                ),
            ]),
            forKey: "remoteDeviceProfilesMergeBackup"
        )

        let settings = AppSettings(defaults: defaults)
        let profile = try #require(settings.remoteDeviceProfiles.first { $0.id == currentID })
        #expect(profile.mappings.parsedButtonBindings[.down] == .mouseMoveDown)
        #expect(profile.mappings.parsedButtonMouseMoveDistances[.down] == 88)
    }

    /// 旧档案把序列号存成设备名时，排除法也要识别出身份冲突。
    @Test func eliminationRejectsLegacySerialStoredAsDeviceName() throws {
        let (defaults, name) = try Self.isolatedDefaults("elimination-legacy-serial")
        defer { defaults.removePersistentDomain(forName: name) }

        let activeID = UUID()
        defaults.set(
            try JSONEncoder().encode([
                RemoteDeviceProfile(
                    id: activeID, model: .rc001,
                    bluetoothIdentifier: UUID(), hidFingerprint: "active-hid",
                    hardwareIdentity: "active-serial",
                    mappings: Self.mappings()
                ),
            ]),
            forKey: "remoteDeviceProfiles"
        )
        defaults.set(
            try JSONEncoder().encode([
                RemoteDeviceProfile(
                    id: UUID(), model: .rc001,
                    customName: "SN12345678",
                    bluetoothIdentifier: UUID(), hidFingerprint: "old-hid",
                    mappings: Self.mappings(bindings: [.home: .openCodex])
                ),
            ]),
            forKey: "remoteDeviceProfilesMergeBackup"
        )

        let settings = AppSettings(defaults: defaults)
        let active = try #require(settings.remoteDeviceProfiles.first { $0.id == activeID })
        #expect(active.mappings.parsedButtonBindings[.home] == AppSettings.defaultBindings[.home])
    }
}
