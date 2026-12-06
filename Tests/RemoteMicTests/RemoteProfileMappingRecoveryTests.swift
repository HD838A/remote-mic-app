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
}
