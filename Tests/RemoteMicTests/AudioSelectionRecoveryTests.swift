import Foundation
import Testing
@testable import RemoteMic

@Suite("Audio selection recovery")
struct AudioSelectionRecoveryTests {
    private let miRemote = AudioDeviceInfo(id: 1, uid: "MiRemoteV2ch_UID", name: "MiRemoteV 2ch")
    private let blackHole = AudioDeviceInfo(id: 2, uid: "BlackHole2ch_UID", name: "BlackHole 2ch")
    private let physicalSpeaker = AudioDeviceInfo(id: 3, uid: "BuiltInSpeakerDevice", name: "MacBook Speakers")

    @Test func currentSelectionAlwaysWins() {
        let decision = VirtualAudioSelectionRecoveryPolicy.resolve(
            selectedUID: "custom-device",
            rememberedUID: miRemote.uid,
            availableDevices: [miRemote],
            hasHistoricalConfiguration: true
        )

        #expect(decision.uid == "custom-device")
        #expect(decision.source == .currentSelection)
        #expect(decision.kind == .unavailable)
    }

    @Test func rememberedMiRemoteSelectionIsRestoredWhenAvailable() {
        let decision = VirtualAudioSelectionRecoveryPolicy.resolve(
            selectedUID: "",
            rememberedUID: miRemote.uid,
            availableDevices: [miRemote],
            hasHistoricalConfiguration: true
        )

        #expect(decision.uid == miRemote.uid)
        #expect(decision.source == .rememberedSelection)
        #expect(decision.kind == .miRemoteV2ch)
    }

    @Test func uniqueSupportedDeviceIsRestoredAfterHistoricalConfiguration() {
        let decision = VirtualAudioSelectionRecoveryPolicy.resolve(
            selectedUID: "",
            rememberedUID: "",
            availableDevices: [miRemote],
            hasHistoricalConfiguration: true
        )

        #expect(decision.uid == miRemote.uid)
        #expect(decision.source == .uniqueHistoricalCandidate)
        #expect(decision.supportedCandidateCount == 1)
    }

    @Test func multipleSupportedDevicesAreNeverGuessed() {
        let decision = VirtualAudioSelectionRecoveryPolicy.resolve(
            selectedUID: "",
            rememberedUID: "",
            availableDevices: [miRemote, blackHole],
            hasHistoricalConfiguration: true
        )

        #expect(decision.uid == nil)
        #expect(decision.source == .none)
        #expect(decision.reason == .multipleSupportedCandidates)
    }

    @Test func noHistoricalConfigurationDoesNotAutoSelect() {
        let decision = VirtualAudioSelectionRecoveryPolicy.resolve(
            selectedUID: "",
            rememberedUID: "",
            availableDevices: [miRemote],
            hasHistoricalConfiguration: false
        )

        #expect(decision.uid == nil)
        #expect(decision.reason == .noHistory)
    }

    @Test func unavailableRememberedDeviceDoesNotSwitchToAnotherCandidate() {
        let decision = VirtualAudioSelectionRecoveryPolicy.resolve(
            selectedUID: "",
            rememberedUID: "missing-device",
            availableDevices: [miRemote],
            hasHistoricalConfiguration: true
        )

        #expect(decision.uid == nil)
        #expect(decision.reason == .rememberedDeviceUnavailable)
    }

    @Test func rememberedAudioSelectionSurvivesRestartAndEmptyCurrentSelection() throws {
        let suiteName = "RemoteMicTests.AudioSelectionRecovery.\(UUID().uuidString)"
        let defaults = try #require(TestUserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let firstLaunch = AppSettings(defaults: defaults)
        firstLaunch.selectedAudioDeviceUID = miRemote.uid
        #expect(firstLaunch.lastKnownAudioDeviceUID == miRemote.uid)

        let restarted = AppSettings(defaults: defaults)
        #expect(restarted.selectedAudioDeviceUID == miRemote.uid)
        #expect(restarted.lastKnownAudioDeviceUID == miRemote.uid)

        restarted.selectedAudioDeviceUID = ""
        #expect(restarted.lastKnownAudioDeviceUID == miRemote.uid)

        let afterImport = AppSettings(defaults: defaults)
        #expect(afterImport.selectedAudioDeviceUID.isEmpty)
        #expect(afterImport.lastKnownAudioDeviceUID == miRemote.uid)
    }

    @Test func rememberedPhysicalDeviceIsNeverRestoredAsVoiceOutput() {
        let onlySpeaker = VirtualAudioSelectionRecoveryPolicy.resolve(
            selectedUID: "",
            rememberedUID: physicalSpeaker.uid,
            availableDevices: [physicalSpeaker],
            hasHistoricalConfiguration: true
        )
        #expect(onlySpeaker.uid == nil)
        #expect(onlySpeaker.source == .none)
        #expect(onlySpeaker.reason == .rememberedDeviceUnsupported)

        let speakerWithVirtualAvailable = VirtualAudioSelectionRecoveryPolicy.resolve(
            selectedUID: "",
            rememberedUID: physicalSpeaker.uid,
            availableDevices: [physicalSpeaker, miRemote],
            hasHistoricalConfiguration: true
        )
        #expect(speakerWithVirtualAvailable.uid == nil)
        #expect(speakerWithVirtualAvailable.reason == .rememberedDeviceUnsupported)
    }

    @Test func recoveryCandidateUpdatesWhenRememberedDeviceDisappearsAndReappears() {
        let missing = VirtualAudioSelectionRecoveryPolicy.resolve(
            selectedUID: "",
            rememberedUID: miRemote.uid,
            availableDevices: [physicalSpeaker],
            hasHistoricalConfiguration: true
        )
        #expect(missing.uid == nil)
        #expect(missing.reason == .rememberedDeviceUnavailable)

        let reappeared = VirtualAudioSelectionRecoveryPolicy.resolve(
            selectedUID: "",
            rememberedUID: miRemote.uid,
            availableDevices: [physicalSpeaker, miRemote],
            hasHistoricalConfiguration: true
        )
        #expect(reappeared.uid == miRemote.uid)
        #expect(reappeared.source == .rememberedSelection)
    }

    @Test func userRecoveryPersistsCandidateOnlyAfterSuccessfulConfigurationWithoutNewSelection() {
        #expect(VirtualAudioSelectionRecoveryPolicy.userRecoveryRestoredUID(
            configured: true,
            candidateUID: miRemote.uid,
            candidateKind: .miRemoteV2ch,
            currentSelectedUID: ""
        ) == miRemote.uid)
        #expect(VirtualAudioSelectionRecoveryPolicy.userRecoveryRestoredUID(
            configured: true,
            candidateUID: blackHole.uid,
            candidateKind: .blackHole2ch,
            currentSelectedUID: ""
        ) == blackHole.uid)
        #expect(VirtualAudioSelectionRecoveryPolicy.userRecoveryRestoredUID(
            configured: true,
            candidateUID: physicalSpeaker.uid,
            candidateKind: .other,
            currentSelectedUID: ""
        ) == nil)
        #expect(VirtualAudioSelectionRecoveryPolicy.userRecoveryRestoredUID(
            configured: false,
            candidateUID: miRemote.uid,
            candidateKind: .miRemoteV2ch,
            currentSelectedUID: ""
        ) == nil)
        #expect(VirtualAudioSelectionRecoveryPolicy.userRecoveryRestoredUID(
            configured: true,
            candidateUID: miRemote.uid,
            candidateKind: .miRemoteV2ch,
            currentSelectedUID: blackHole.uid
        ) == nil)
        #expect(VirtualAudioSelectionRecoveryPolicy.userRecoveryRestoredUID(
            configured: true,
            candidateUID: nil,
            candidateKind: .unavailable,
            currentSelectedUID: ""
        ) == nil)
        #expect(VirtualAudioSelectionRecoveryPolicy.userRecoveryRestoredUID(
            configured: true,
            candidateUID: "",
            candidateKind: .miRemoteV2ch,
            currentSelectedUID: ""
        ) == nil)
    }

    @Test func managedDefaultInputRestoreRequiresSelectionCommittedFirst() {
        #expect(!DefaultInputFallbackPolicy.shouldRestoreVirtualInput(
            managedVirtualUID: miRemote.uid,
            selectedVirtualUID: "",
            managedFallbackUID: "BuiltInMic",
            currentDefaultUID: "BuiltInMic"
        ))
        #expect(DefaultInputFallbackPolicy.shouldRestoreVirtualInput(
            managedVirtualUID: miRemote.uid,
            selectedVirtualUID: miRemote.uid,
            managedFallbackUID: "BuiltInMic",
            currentDefaultUID: "BuiltInMic"
        ))
        #expect(!DefaultInputFallbackPolicy.shouldRestoreVirtualInput(
            managedVirtualUID: miRemote.uid,
            selectedVirtualUID: miRemote.uid,
            managedFallbackUID: "BuiltInMic",
            currentDefaultUID: "UserChosenMic"
        ))
    }

    @Test func userRecoveryPathResolvesCandidateAndLogsObservableSelectionChanges() throws {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let modelSource = try String(
            contentsOf: root.appendingPathComponent("Sources/RemoteMic/BridgeAppModel.swift"),
            encoding: .utf8
        )
        let settingsSource = try String(
            contentsOf: root.appendingPathComponent("Sources/RemoteMic/SettingsView.swift"),
            encoding: .utf8
        )

        #expect(modelSource.contains("canRestoreAudioSelection:"))
        #expect(modelSource.contains("trigger=user_recovery"))
        #expect(modelSource.contains("VirtualAudioSelectionRecoveryPolicy.userRecoveryRestoredUID("))
        #expect(modelSource.contains("selectionOverrideUID: candidateUID"))
        #expect(modelSource.contains("userRecoverySelection: selection"))
        #expect(modelSource.contains("reason = settings.selectedAudioDeviceUID.isEmpty ? \"configure_failed\" : \"selection_changed\""))
        #expect(modelSource.contains("let outputDevices = CoreAudioDeviceCatalog.outputDevices()"))
        #expect(modelSource.contains("recoverableAudioSelection(devices: outputDevices)"))
        #expect(modelSource.contains("DISPLAY CHANGE phase=observed source=did_change_screen_parameters"))
        #expect(settingsSource.contains("AUDIO SELECTION phase=changed source=settings_picker"))
        #expect(settingsSource.contains("before_empty="))
        #expect(settingsSource.contains("after_empty="))
        #expect(settingsSource.contains("interaction="))
        #expect(settingsSource.contains("settings.selectedAudioDeviceUID.isEmpty"))

        let configureStart = try #require(modelSource.range(of: "private func configureVirtualAudioOutput("))
        let configureEnd = try #require(
            modelSource.range(of: "private func invalidatePendingAudioRecovery()", range: configureStart.upperBound..<modelSource.endIndex)
        )
        let configureBody = String(modelSource[configureStart.lowerBound..<configureEnd.lowerBound])
        let commit = try #require(configureBody.range(of: "self.settings.selectedAudioDeviceUID = restoredUID"))
        let restoreDefaultInput = try #require(configureBody.range(of: "self.restoreManagedDefaultInputIfAppropriate(reason: reason)"))
        #expect(commit.lowerBound < restoreDefaultInput.lowerBound)
        #expect(configureBody.contains("userRecoveryRestoredUID("))

        let scheduleStart = try #require(modelSource.range(of: "private func scheduleAudioRecovery("))
        let scheduleEnd = try #require(
            modelSource.range(of: "private func scheduleAudioRecoveryRetry", range: scheduleStart.upperBound..<modelSource.endIndex)
        )
        let scheduleBody = String(modelSource[scheduleStart.lowerBound..<scheduleEnd.lowerBound])
        let emptySelectionGuard = try #require(scheduleBody.range(of: "guard !self.settings.selectedAudioDeviceUID.isEmpty else {"))
        let guardBlock = String(scheduleBody[emptySelectionGuard.lowerBound...].prefix(260))
        #expect(guardBlock.contains("self.refreshAudioDevices()"))
        #expect(guardBlock.contains("no_selected_device"))
    }

    @Test func startupPathInvokesRecoveryAndLogsFailureBoundary() throws {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let source = try String(
            contentsOf: root.appendingPathComponent("Sources/RemoteMic/BridgeAppModel.swift"),
            encoding: .utf8
        )

        #expect(source.contains("VirtualAudioSelectionRecoveryPolicy.resolve("))
        #expect(source.contains("AUDIO SELECTION RECOVERY phase=\\(phase)"))
        #expect(source.contains("AUDIO SELECTION RECOVERY phase=completed result=restored"))
        #expect(source.contains("AUDIO SELECTION RECOVERY phase=failed result=not_restored"))
    }
}
