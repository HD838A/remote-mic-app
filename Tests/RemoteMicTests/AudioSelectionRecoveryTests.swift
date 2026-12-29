import Foundation
import Testing
@testable import RemoteMic

private final class RecoveryTestBox<Value>: @unchecked Sendable {
    private let lock = NSLock()
    private var value: Value

    init(_ value: Value) {
        self.value = value
    }

    func withLock<Result>(_ body: (inout Value) -> Result) -> Result {
        lock.lock()
        defer { lock.unlock() }
        return body(&value)
    }
}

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

    @Test func selectionRevisionCountsEffectiveChangesIncludingDisableRoundTrip() throws {
        let suiteName = "RemoteMicTests.AudioSelectionRecovery.revision.\(UUID().uuidString)"
        let defaults = try #require(TestUserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let settings = AppSettings(defaults: defaults)
        let baseline = settings.audioSelectionRevision

        settings.selectedAudioDeviceUID = miRemote.uid
        #expect(settings.audioSelectionRevision == baseline + 1)
        settings.selectedAudioDeviceUID = miRemote.uid
        #expect(settings.audioSelectionRevision == baseline + 1)
        settings.selectedAudioDeviceUID = ""
        #expect(settings.audioSelectionRevision == baseline + 2)
        settings.selectedAudioDeviceUID = blackHole.uid
        settings.selectedAudioDeviceUID = ""
        #expect(settings.audioSelectionRevision == baseline + 4)
    }

    @Test func asyncRecoveryRejectsSelectionChangesDuringDeviceEnumeration() {
        let request = UserAudioRecoveryRequestGate.begin(generation: 1, selectionRevision: 10)
        #expect(UserAudioRecoveryRequestGate.enumerationOutcome(
            request: request,
            activeRequest: request,
            started: true,
            currentSelectionRevision: 10,
            selectedUID: "",
            isStreaming: false,
            isPlayingTestTone: false,
            systemSuspended: false
        ) == .proceed)

        // 枚举期间改选其他设备：旧请求失效，不能再次配置。
        #expect(UserAudioRecoveryRequestGate.enumerationOutcome(
            request: request,
            activeRequest: request,
            started: true,
            currentSelectionRevision: 11,
            selectedUID: blackHole.uid,
            isStreaming: false,
            isPlayingTestTone: false,
            systemSuspended: false
        ) == .cancelled(reason: "selection_changed"))

        // 改选设备后又选回“不输出语音”：选择仍为空但序号变化，旧请求同样失效。
        #expect(UserAudioRecoveryRequestGate.enumerationOutcome(
            request: request,
            activeRequest: request,
            started: true,
            currentSelectionRevision: 12,
            selectedUID: "",
            isStreaming: false,
            isPlayingTestTone: false,
            systemSuspended: false
        ) == .cancelled(reason: "selection_changed"))

        // 枚举期间启动语音：不得再触发音频配置。
        #expect(UserAudioRecoveryRequestGate.enumerationOutcome(
            request: request,
            activeRequest: request,
            started: true,
            currentSelectionRevision: 10,
            selectedUID: "",
            isStreaming: true,
            isPlayingTestTone: false,
            systemSuspended: false
        ) == .cancelled(reason: "audio_in_use"))

        // 应用停止后迟到的枚举结果直接失效。
        #expect(UserAudioRecoveryRequestGate.enumerationOutcome(
            request: request,
            activeRequest: request,
            started: false,
            currentSelectionRevision: 10,
            selectedUID: "",
            isStreaming: false,
            isPlayingTestTone: false,
            systemSuspended: false
        ) == .cancelled(reason: "app_stopped"))

        // 超时或新请求替换后，迟到的枚举结果被忽略。
        #expect(UserAudioRecoveryRequestGate.enumerationOutcome(
            request: request,
            activeRequest: nil,
            started: true,
            currentSelectionRevision: 10,
            selectedUID: "",
            isStreaming: false,
            isPlayingTestTone: false,
            systemSuspended: false
        ) == .cancelled(reason: "superseded"))
    }

    @Test func asyncRecoveryConfigurationRejectsSelectionChangesAndDisableRoundTrip() {
        let request = UserAudioRecoveryRequestGate.begin(generation: 2, selectionRevision: 10)
        #expect(UserAudioRecoveryRequestGate.restoredUIDAfterConfiguration(
            configured: true,
            candidateUID: miRemote.uid,
            candidateKind: .miRemoteV2ch,
            currentSelectedUID: "",
            currentSelectionRevision: 10,
            systemSuspended: false,
            request: request
        ) == miRemote.uid)
        #expect(UserAudioRecoveryRequestGate.restoredUIDAfterConfiguration(
            configured: true,
            candidateUID: miRemote.uid,
            candidateKind: .miRemoteV2ch,
            currentSelectedUID: blackHole.uid,
            currentSelectionRevision: 11,
            systemSuspended: false,
            request: request
        ) == nil)
        #expect(UserAudioRecoveryRequestGate.restoredUIDAfterConfiguration(
            configured: true,
            candidateUID: miRemote.uid,
            candidateKind: .miRemoteV2ch,
            currentSelectedUID: "",
            currentSelectionRevision: 12,
            systemSuspended: false,
            request: request
        ) == nil)
        #expect(UserAudioRecoveryRequestGate.restoredUIDAfterConfiguration(
            configured: true,
            candidateUID: physicalSpeaker.uid,
            candidateKind: .other,
            currentSelectedUID: "",
            currentSelectionRevision: 10,
            systemSuspended: false,
            request: request
        ) == nil)

        #expect(UserAudioRecoveryRequestGate.configurationFailureReason(
            ready: true,
            candidateUID: miRemote.uid,
            currentSelectedUID: "",
            currentSelectionRevision: 12,
            systemSuspended: false,
            request: request
        ) == "selection_changed")
        #expect(UserAudioRecoveryRequestGate.configurationFailureReason(
            ready: false,
            candidateUID: miRemote.uid,
            currentSelectedUID: "",
            currentSelectionRevision: 10,
            systemSuspended: false,
            request: request
        ) == "configure_failed")
        #expect(UserAudioRecoveryRequestGate.configurationFailureReason(
            ready: true,
            candidateUID: miRemote.uid,
            currentSelectedUID: miRemote.uid,
            currentSelectionRevision: 11,
            systemSuspended: false,
            request: request
        ) == nil)
    }

    @Test func systemSuspendCancelsRecoveryDuringEnumerationAndConfiguration() {
        let request = UserAudioRecoveryRequestGate.begin(
            generation: 3,
            selectionRevision: 8
        )
        #expect(UserAudioRecoveryRequestGate.enumerationOutcome(
            request: request,
            activeRequest: request,
            started: true,
            currentSelectionRevision: 8,
            selectedUID: "",
            isStreaming: false,
            isPlayingTestTone: false,
            systemSuspended: true
        ) == .cancelled(reason: "system_suspended"))
        #expect(UserAudioRecoveryRequestGate.restoredUIDAfterConfiguration(
            configured: true,
            candidateUID: miRemote.uid,
            candidateKind: .miRemoteV2ch,
            currentSelectedUID: "",
            currentSelectionRevision: 8,
            systemSuspended: true,
            request: request
        ) == nil)
        #expect(UserAudioRecoveryRequestGate.configurationFailureReason(
            ready: true,
            candidateUID: miRemote.uid,
            currentSelectedUID: "",
            currentSelectionRevision: 8,
            systemSuspended: true,
            request: request
        ) == "system_suspended")
    }

    @Test func nonEmptySelectionRecoveryStartsConfigurationDirectlyWithoutSelfWaiting() throws {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let modelSource = try String(
            contentsOf: root.appendingPathComponent("Sources/RemoteMic/BridgeAppModel.swift"),
            encoding: .utf8
        )
        let request = UserAudioRecoveryRequestGate.begin(
            generation: 6,
            selectionRevision: 14,
            selectedUID: miRemote.uid
        )
        // A non-empty recovery request matches the current selection, so the
        // generic ensure entry would treat it as something to wait for.
        #expect(UserAudioRecoveryRequestGate.activeRequestCanServeAudioPreparation(
            request: request,
            currentSelectedUID: miRemote.uid,
            currentSelectionRevision: 14
        ))

        let start = try #require(modelSource.range(of: "func recoverRemoteVoiceAudio() {"))
        let end = try #require(
            modelSource.range(of: "private func startEmptySelectionVoiceRecovery", range: start.upperBound..<modelSource.endIndex)
        )
        let body = String(modelSource[start.lowerBound..<end.lowerBound])
        #expect(body.contains("configureVirtualAudioOutput(reason: \"user_requested_voice_recovery\")"))
        #expect(!body.contains("ensureVirtualAudioOutputReady(reason: \"user_requested_voice_recovery\")"))
    }

    @Test func voiceStartReusesOnlyMatchingActiveRecoveryRequest() {
        let emptyRequest = UserAudioRecoveryRequestGate.begin(
            generation: 4,
            selectionRevision: 11,
            selectedUID: ""
        )
        #expect(UserAudioRecoveryRequestGate.activeRequestCanServeAudioPreparation(
            request: emptyRequest,
            currentSelectedUID: "",
            currentSelectionRevision: 11
        ))
        #expect(!UserAudioRecoveryRequestGate.activeRequestCanServeAudioPreparation(
            request: emptyRequest,
            currentSelectedUID: blackHole.uid,
            currentSelectionRevision: 12
        ))
        #expect(!UserAudioRecoveryRequestGate.activeRequestCanServeAudioPreparation(
            request: emptyRequest,
            currentSelectedUID: "",
            currentSelectionRevision: 12
        ))
        #expect(!UserAudioRecoveryRequestGate.activeRequestCanServeAudioPreparation(
            request: nil,
            currentSelectedUID: "",
            currentSelectionRevision: 11
        ))
        let selectedRequest = UserAudioRecoveryRequestGate.begin(
            generation: 5,
            selectionRevision: 13,
            selectedUID: miRemote.uid
        )
        #expect(UserAudioRecoveryRequestGate.activeRequestCanServeAudioPreparation(
            request: selectedRequest,
            currentSelectedUID: miRemote.uid,
            currentSelectionRevision: 13
        ))
    }

    @Test func asyncEnumerationSchedulerCancelsWhenSystemSuspendsDuringWait() async throws {
        let request = UserAudioRecoveryRequestGate.begin(generation: 9, selectionRevision: 5)
        let workerGate = DispatchSemaphore(value: 0)
        let finished = DispatchSemaphore(value: 0)
        let callbackQueue = DispatchQueue(label: "RemoteMicTests.voiceRecovery.suspend.callback")
        let outcomeBox = RecoveryTestBox<UserAudioRecoveryRequestGate.EnumerationOutcome?>(nil)
        let configureCountBox = RecoveryTestBox(0)
        let scheduler = UserAudioRecoveryEnumerationScheduler(
            timeout: 2,
            queueFactory: { _ in DispatchQueue(label: "RemoteMicTests.voiceRecovery.suspend.worker") },
            callbackQueue: callbackQueue
        )
        scheduler.start(
            request: request,
            enumerate: {
                workerGate.wait()
                return [self.miRemote]
            },
            onResult: { _, _ in
                let outcome = UserAudioRecoveryRequestGate.enumerationOutcome(
                    request: request,
                    activeRequest: request,
                    started: true,
                    currentSelectionRevision: 5,
                    selectedUID: "",
                    isStreaming: false,
                    isPlayingTestTone: false,
                    systemSuspended: true
                )
                if outcome == .proceed {
                    configureCountBox.withLock { $0 += 1 }
                }
                outcomeBox.withLock { $0 = outcome }
                finished.signal()
            },
            onTimeout: { _ in finished.signal() }
        )
        workerGate.signal()
        #expect(finished.wait(timeout: .now() + 2) == .success)
        scheduler.cancel()
        #expect(outcomeBox.withLock { $0 } == .cancelled(reason: "system_suspended"))
        #expect(configureCountBox.withLock { $0 } == 0)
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

        let audioSource = try String(
            contentsOf: root.appendingPathComponent("Sources/RemoteMic/AudioOutput.swift"),
            encoding: .utf8
        )
        #expect(modelSource.contains("canRestoreAudioSelection:"))
        #expect(modelSource.contains("trigger=user_recovery"))
        #expect(modelSource.contains("UserAudioRecoveryRequestGate.enumerationOutcome("))
        #expect(modelSource.contains("UserAudioRecoveryRequestGate.restoredUIDAfterConfiguration("))
        #expect(modelSource.contains("UserAudioRecoveryRequestGate.configurationFailureReason("))
        #expect(modelSource.contains("selectionOverrideUID: candidateUID"))
        #expect(modelSource.contains("userRecoverySelection: selection"))
        #expect(modelSource.contains("userRecoveryRequest: request"))
        #expect(modelSource.contains("enumerate: { CoreAudioDeviceCatalog.outputDevices() }"))
        #expect(modelSource.contains("recoverableAudioSelection(devices: outputDevices)"))
        #expect(modelSource.contains("UserAudioRecoveryEnumerationScheduler"))
        #expect(modelSource.contains("reason=device_enumeration_timeout"))
        #expect(modelSource.contains("voiceRecoveryDeviceEnumerationTimedOut"))
        #expect(modelSource.contains("AUDIO HEALTH waiting_for_user_recovery"))
        #expect(modelSource.contains("voiceRecoveryReadyWaiters"))
        #expect(modelSource.contains("cancelActiveVoiceRecoveryForSystemSuspend"))
        #expect(modelSource.contains("configure_stale_while_suspended"))
        #expect(modelSource.contains("activeRequestCanServeAudioPreparation("))
        #expect(audioSource.contains("final class UserAudioRecoveryEnumerationScheduler"))
        #expect(audioSource.contains("RemoteMic.voiceRecovery.enumerate."))
        #expect(audioSource.contains("case rememberedDeviceUnsupported = \"remembered_device_unsupported\""))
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
        #expect(configureBody.contains("restoredUIDAfterConfiguration("))
        #expect(configureBody.contains("UserAudioRecoveryRequestGate.restoredUIDAfterConfiguration("))
        let ensureStart = try #require(modelSource.range(of: "private func ensureVirtualAudioOutputReady(\n        reason: String,\n        completion:"))
        let ensureEnd = try #require(
            modelSource.range(of: "private func activeUserVoiceRecoveryCanServeAudioPreparation()", range: ensureStart.upperBound..<modelSource.endIndex)
        )
        let ensureBody = String(modelSource[ensureStart.lowerBound..<ensureEnd.lowerBound])
        let waitCall = try #require(ensureBody.range(of: "waitForActiveUserVoiceRecoveryIfNeeded("))
        let configureCall = try #require(ensureBody.range(of: "configureVirtualAudioOutput(reason: reason, completion: completion)"))
        #expect(waitCall.lowerBound < configureCall.lowerBound)
        let syncEnsureStart = try #require(modelSource.range(of: "private func ensureVirtualAudioOutputReady(reason: String) -> Bool"))
        let syncEnsureBody = String(modelSource[syncEnsureStart.lowerBound...].prefix(1_200))
        #expect(syncEnsureBody.contains("activeUserVoiceRecoveryCanServeAudioPreparation()"))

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

    @Test func asyncEnumerationSchedulerRejectsSelectionChangesDuringWait() async throws {
        let suiteName = "RemoteMicTests.AudioSelectionRecovery.asyncOrder.\(UUID().uuidString)"
        let defaults = try #require(TestUserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let settings = AppSettings(defaults: defaults)
        let request = UserAudioRecoveryRequestGate.begin(
            generation: 1,
            selectionRevision: settings.audioSelectionRevision
        )
        let workerGate = DispatchSemaphore(value: 0)
        let finished = DispatchSemaphore(value: 0)
        let callbackQueue = DispatchQueue(label: "RemoteMicTests.voiceRecovery.callback")
        let outcomeBox = RecoveryTestBox<UserAudioRecoveryRequestGate.EnumerationOutcome?>(nil)
        let configureCountBox = RecoveryTestBox(0)
        let scheduler = UserAudioRecoveryEnumerationScheduler(
            timeout: 2,
            queueFactory: { _ in DispatchQueue(label: "RemoteMicTests.voiceRecovery.worker") },
            callbackQueue: callbackQueue
        )
        scheduler.start(
            request: request,
            enumerate: {
                workerGate.wait()
                return [self.miRemote, self.blackHole]
            },
            onResult: { _, _ in
                let outcome = UserAudioRecoveryRequestGate.enumerationOutcome(
                    request: request,
                    activeRequest: request,
                    started: true,
                    currentSelectionRevision: settings.audioSelectionRevision,
                    selectedUID: settings.selectedAudioDeviceUID,
                    isStreaming: false,
                    isPlayingTestTone: false,
                    systemSuspended: false
                )
                if outcome == .proceed {
                    configureCountBox.withLock { $0 += 1 }
                }
                outcomeBox.withLock { $0 = outcome }
                finished.signal()
            },
            onTimeout: { _ in finished.signal() }
        )

        // 用户先改选 BlackHole，再切回“不输出语音”；旧恢复请求必须失效。
        settings.selectedAudioDeviceUID = blackHole.uid
        settings.selectedAudioDeviceUID = ""
        workerGate.signal()

        #expect(finished.wait(timeout: .now() + 2) == .success)
        scheduler.cancel()
        #expect(outcomeBox.withLock { $0 } == .cancelled(reason: "selection_changed"))
        #expect(configureCountBox.withLock { $0 } == 0)
    }

    @Test func asyncEnumerationSchedulerTimesOutAndLateResultCannotProceed() async throws {
        let request = UserAudioRecoveryRequestGate.begin(generation: 7, selectionRevision: 4)
        let workerGate = DispatchSemaphore(value: 0)
        let timeoutFired = DispatchSemaphore(value: 0)
        let lateResultDelivered = DispatchSemaphore(value: 0)
        let callbackQueue = DispatchQueue(label: "RemoteMicTests.voiceRecovery.timeout.callback")
        let timedOutBox = RecoveryTestBox(false)
        let progressedBox = RecoveryTestBox(false)
        let scheduler = UserAudioRecoveryEnumerationScheduler(
            timeout: 0.05,
            queueFactory: { _ in DispatchQueue(label: "RemoteMicTests.voiceRecovery.timeout.worker") },
            callbackQueue: callbackQueue
        )
        scheduler.start(
            request: request,
            enumerate: {
                workerGate.wait()
                return []
            },
            onResult: { _, _ in
                let outcome = UserAudioRecoveryRequestGate.enumerationOutcome(
                    request: request,
                    activeRequest: nil,
                    started: true,
                    currentSelectionRevision: 4,
                    selectedUID: "",
                    isStreaming: false,
                    isPlayingTestTone: false,
                    systemSuspended: false
                )
                if outcome == .proceed {
                    progressedBox.withLock { $0 = true }
                }
                lateResultDelivered.signal()
            },
            onTimeout: { _ in
                timedOutBox.withLock { $0 = true }
                timeoutFired.signal()
            }
        )

        #expect(timeoutFired.wait(timeout: .now() + 2) == .success)
        workerGate.signal()
        #expect(lateResultDelivered.wait(timeout: .now() + 2) == .success)
        scheduler.cancel()
        #expect(timedOutBox.withLock { $0 })
        #expect(!progressedBox.withLock { $0 })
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
