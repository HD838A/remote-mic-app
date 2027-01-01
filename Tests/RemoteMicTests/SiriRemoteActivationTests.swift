import Foundation
import Testing
@testable import RemoteMic

@Suite("Apple Remote explicit activation")
struct SiriRemoteActivationTests {
    @Test func installedHelperReplacesMissingInstallerReceipt() {
        #expect(!SiriRemoteActivationPolicy.needsActivation(
            enabled: true,
            needsUserAction: false,
            audioStatus: "ready",
            installerReceiptPresent: false,
            helperInstalled: true
        ))
        #expect(SiriRemoteActivationPolicy.needsActivation(
            enabled: true,
            needsUserAction: false,
            audioStatus: "ready",
            installerReceiptPresent: false,
            helperInstalled: false
        ))
    }

    @Test func activationStillSurfacesRetryAndUnavailableStates() {
        #expect(SiriRemoteActivationPolicy.needsActivation(
            enabled: true,
            needsUserAction: true,
            audioStatus: "ready",
            installerReceiptPresent: true,
            helperInstalled: true
        ))
        #expect(SiriRemoteActivationPolicy.needsActivation(
            enabled: true,
            needsUserAction: false,
            audioStatus: "unavailable:authorization_helper_upgrade_denied",
            installerReceiptPresent: true,
            helperInstalled: true
        ))
    }

    @Test func staleUserActionStateDoesNotBlockStartupOrVoiceKeyRecovery() {
        #expect(SiriRemoteActivationPolicy.shouldRevalidateAtStartup(
            enabled: true,
            needsUserAction: false,
            onboardingComplete: false
        ))
        #expect(SiriRemoteActivationPolicy.shouldRevalidateAtStartup(
            enabled: true,
            needsUserAction: true,
            onboardingComplete: true
        ))
        #expect(!SiriRemoteActivationPolicy.shouldRevalidateAtStartup(
            enabled: true,
            needsUserAction: true,
            onboardingComplete: false
        ))
        #expect(!SiriRemoteActivationPolicy.shouldRevalidateAtStartup(
            enabled: false,
            needsUserAction: false,
            onboardingComplete: true
        ))
        #expect(SiriRemoteActivationPolicy.shouldStartAudioForVoiceKey(
            enabled: true,
            onboardingComplete: true,
            activationNeeded: true
        ))
        #expect(!SiriRemoteActivationPolicy.shouldStartAudioForVoiceKey(
            enabled: false,
            onboardingComplete: true,
            activationNeeded: true
        ))
        #expect(!SiriRemoteActivationPolicy.shouldStartAudioForVoiceKey(
            enabled: true,
            onboardingComplete: true,
            activationNeeded: false
        ))
        #expect(!SiriRemoteActivationPolicy.shouldStartAudioForVoiceKey(
            enabled: true,
            onboardingComplete: false,
            activationNeeded: true
        ))
        #expect(SiriRemoteActivationPolicy.clearsNeedsUserAction(onStatus: "ready"))
        #expect(!SiriRemoteActivationPolicy.clearsNeedsUserAction(
            onStatus: "unavailable:authorization_helper_upgrade_version_mismatch"
        ))
        #expect(SiriRemoteActivationPolicy.isCaptureNotReadyStatus("unavailable:helper_not_running"))
        #expect(SiriRemoteActivationPolicy.isCaptureNotReadyStatus("unavailable:helper_not_ready"))
        #expect(SiriRemoteActivationPolicy.isCaptureNotReadyStatus("unavailable:packet_stream_not_ready"))
        #expect(SiriRemoteActivationPolicy.isCaptureNotReadyStatus("unavailable:opus_decoder_missing"))
        #expect(!SiriRemoteActivationPolicy.isCaptureNotReadyStatus("ready"))
        #expect(!SiriRemoteActivationPolicy.isCaptureNotReadyStatus(
            "unavailable:authorization_user_action_required"
        ))
    }

    @Test func completedUpdateRecoveryTargetsOnlyOutdatedHelpers() {
        #expect(SiriRemoteActivationPolicy.shouldRecoverAfterCompletedUpdate(
            enabled: true,
            onboardingComplete: true
        ))
        #expect(!SiriRemoteActivationPolicy.shouldRecoverAfterCompletedUpdate(
            enabled: false,
            onboardingComplete: true
        ))
        #expect(!SiriRemoteActivationPolicy.shouldRecoverAfterCompletedUpdate(
            enabled: true,
            onboardingComplete: false
        ))
        #expect(SiriRemoteActivationPolicy.requiresHelperUpgrade(
            "unavailable:authorization_helper_upgrade_version_mismatch"
        ))
        #expect(SiriRemoteActivationPolicy.requiresHelperUpgrade(
            "unavailable:authorization_helper_upgrade_user_action_required"
        ))
        #expect(SiriRemoteActivationPolicy.requiresHelperUpgrade(
            "unavailable:authorization_helper_upgrade_running_version_mismatch"
        ))
        #expect(SiriRemoteActivationPolicy.requiresHelperUpgrade(
            "unavailable:authorization_helper_repair_failed"
        ))
        #expect(SiriRemoteActivationPolicy.requiresHelperUpgrade(
            "unavailable:hci_helper_unreachable_4099"
        ))
        #expect(SiriRemoteActivationPolicy.requiresHelperUpgrade(
            "unavailable:hci_helper_interface_unavailable"
        ))
        #expect(SiriRemoteActivationPolicy.requiresHelperUpgrade(
            "unavailable:hci_helper_timed_out"
        ))
        #expect(!SiriRemoteActivationPolicy.requiresHelperUpgrade(
            "unavailable:authorization_user_action_required"
        ))
        #expect(!SiriRemoteActivationPolicy.requiresHelperUpgrade(
            "unavailable:helper_missing"
        ))
        #expect(!SiriRemoteActivationPolicy.requiresHelperUpgrade("ready"))
    }

    @Test func completedUpdateRecoveryIsWiredAfterStartupValidation() throws {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let appSource = try String(
            contentsOf: root.appendingPathComponent("Sources/RemoteMic/RemoteMicApp.swift"),
            encoding: .utf8
        )
        let start = try #require(appSource.range(of: "model.startIfNeeded()"))
        let recovery = try #require(appSource.range(
            of: "model.recoverSiriRemoteAfterCompletedUpdate()"
        ))
        #expect(recovery.lowerBound > start.upperBound)

        let source = try String(
            contentsOf: root.appendingPathComponent("Sources/RemoteMic/BridgeAppModel.swift"),
            encoding: .utf8
        )
        let methodStart = try #require(source.range(
            of: "func recoverSiriRemoteAfterCompletedUpdate()"
        ))
        let methodEnd = try #require(source.range(
            of: "private func prepareCompletedUpdateRecoveryIfNeeded",
            range: methodStart.upperBound..<source.endIndex
        ))
        let methodSource = source[methodStart.lowerBound..<methodEnd.lowerBound]
        #expect(methodSource.contains(
            "SiriRemoteActivationPolicy.shouldRecoverAfterCompletedUpdate("
        ))
        #expect(methodSource.contains("pendingSiriRemoteCompletedUpdateRecovery = true"))
        #expect(methodSource.contains(
            "performSiriRemoteUserInitiatedStart(source: \"completed_update\")"
        ))

        let helperStart = try #require(source.range(
            of: "private func prepareCompletedUpdateRecoveryIfNeeded"
        ))
        let helperEnd = try #require(source.range(
            of: "func handleSiriRemoteAudioStatus",
            range: helperStart.upperBound..<source.endIndex
        ))
        let helperSource = source[helperStart.lowerBound..<helperEnd.lowerBound]
        #expect(helperSource.contains(
            "SiriRemoteActivationPolicy.requiresHelperUpgrade(status)"
        ))
        #expect(helperSource.contains(
            "SiriRemoteActivationPolicy.isCaptureNotReadyStatus(status)"
        ))
        #expect(helperSource.contains(
            "pendingSiriRemoteUserActionSource = \"completed_update\""
        ))
        #expect(helperSource.contains(
            "SIRI REMOTE ACTIVATION phase=completed_update result=upgrade_requested"
        ))

        let finishStart = try #require(source.range(
            of: "private func finishSiriRemoteSilentStartIfNeeded"
        ))
        let finishEnd = try #require(source.range(
            of: "private func scheduleHIDMappingRecoveryIfNeeded",
            range: finishStart.upperBound..<source.endIndex
        ))
        let finishSource = source[finishStart.lowerBound..<finishEnd.lowerBound]
        #expect(finishSource.contains(
            "let pendingUpdateRecovery = pendingSiriRemoteCompletedUpdateRecovery"
        ))
        #expect(finishSource.contains(
            "performSiriRemoteUserInitiatedStart(source: \"completed_update\")"
        ))
    }

    @Test @MainActor func readyStatusClearsStaleAuthorizationFlag() throws {
        let suite = "SiriActivation.\(UUID().uuidString)"
        let defaults = try #require(TestUserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let settings = AppSettings(defaults: defaults)
        settings.siriRemoteEnabled = true
        let model = BridgeAppModel(settings: settings)

        model.handleSiriRemoteAudioStatus("unavailable:authorization_user_action_required")
        #expect(settings.siriRemoteNeedsUserAction)
        #expect(AppSettings(defaults: defaults).siriRemoteNeedsUserAction)

        model.handleSiriRemoteAudioStatus("ready")
        #expect(!settings.siriRemoteNeedsUserAction)
        #expect(!AppSettings(defaults: defaults).siriRemoteNeedsUserAction)
        #expect(model.siriRemoteAudioStatus == "ready")

        settings.siriRemoteNeedsUserAction = true
        model.handleSiriRemoteAudioStatus("unavailable:authorization_helper_upgrade_version_mismatch")
        #expect(settings.siriRemoteNeedsUserAction)
        #expect(model.siriRemoteAudioStatus == "unavailable:authorization_helper_upgrade_version_mismatch")

        model.handleSiriRemoteAudioStatus("ready")
        #expect(!settings.siriRemoteNeedsUserAction)
        #expect(!AppSettings(defaults: defaults).siriRemoteNeedsUserAction)
        #expect(model.siriRemoteAudioStatus == "ready")
    }

    @Test func startupRevalidationAndVoiceKeyRecoveryAreWired() throws {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let source = try String(
            contentsOf: root.appendingPathComponent("Sources/RemoteMic/BridgeAppModel.swift"),
            encoding: .utf8
        )
        let startup = try #require(source.range(of: "func startIfNeeded()"))
        let stop = try #require(source.range(
            of: "func stop()",
            range: startup.upperBound..<source.endIndex
        ))
        let startupSource = source[startup.lowerBound..<stop.lowerBound]
        #expect(startupSource.contains("SiriRemoteActivationPolicy.shouldRevalidateAtStartup("))
        #expect(startupSource.contains("needsUserAction: settings.siriRemoteNeedsUserAction"))
        #expect(startupSource.contains("onboardingComplete: settings.onboardingStep == .complete"))
        #expect(startupSource.contains("siriRemoteSilentStartInFlight = true"))
        #expect(startupSource.contains("siriRemoteFeature.start()"))
        #expect(!startupSource.contains("!settings.siriRemoteNeedsUserAction"))

        let voiceStart = try #require(source.range(of: "private func beginAppleRemoteVoice"))
        let voiceEnd = try #require(source.range(
            of: "private func endAppleRemoteVoice",
            range: voiceStart.upperBound..<source.endIndex
        ))
        let voiceSource = source[voiceStart.lowerBound..<voiceEnd.lowerBound]
        #expect(voiceSource.contains("SiriRemoteActivationPolicy.shouldStartAudioForVoiceKey("))
        #expect(voiceSource.contains("onboardingComplete: settings.onboardingStep == .complete"))
        #expect(voiceSource.contains("startSiriRemoteAudioFromUserAction(source: \"voice_key\")"))
        #expect(voiceSource.contains("appleRemoteVoiceCapturePending = true"))

        let statusStart = try #require(source.range(of: "func handleSiriRemoteAudioStatus"))
        let statusEnd = try #require(source.range(
            of: "private func",
            range: statusStart.upperBound..<source.endIndex
        ))
        let statusSource = source[statusStart.lowerBound..<statusEnd.lowerBound]
        #expect(statusSource.contains("SiriRemoteActivationPolicy.clearsNeedsUserAction(onStatus: status)"))
        #expect(statusSource.contains("SiriRemoteActivationPolicy.isCaptureNotReadyStatus(status)"))
        #expect(statusSource.contains("settings.siriRemoteNeedsUserAction = false"))
        #expect(statusSource.contains("retryPendingAppleRemoteVoiceCaptureIfNeeded()"))
        #expect(statusSource.contains("finishSiriRemoteSilentStartIfNeeded(ready: isReady)"))

        let userActionStart = try #require(source.range(of: "private func startSiriRemoteAudioFromUserAction"))
        let userActionEnd = try #require(source.range(
            of: "private func performSiriRemoteUserInitiatedStart",
            range: userActionStart.upperBound..<source.endIndex
        ))
        let userActionSource = source[userActionStart.lowerBound..<userActionEnd.lowerBound]
        #expect(userActionSource.contains("if siriRemoteSilentStartInFlight"))
        #expect(userActionSource.contains("pendingSiriRemoteUserActionSource = source"))
        #expect(userActionSource.contains("performSiriRemoteUserInitiatedStart(source: source)"))

        let retryStart = try #require(source.range(of: "private func retryPendingAppleRemoteVoiceCaptureIfNeeded"))
        let retryEnd = try #require(source.range(
            of: "private func completeAppleRemoteVoiceCaptureRetry",
            range: retryStart.upperBound..<source.endIndex
        ))
        let retrySource = source[retryStart.lowerBound..<retryEnd.lowerBound]
        #expect(retrySource.contains("guard appleRemoteVoiceCapturePending"))
        #expect(retrySource.contains("!pendingAppleRemoteVoiceStopRequested"))
        #expect(retrySource.contains("completeAppleRemoteVoiceCaptureRetry("))

        let scheduledRetryStart = try #require(source.range(of: "private func scheduleAppleRemoteVoiceCaptureRetry"))
        let scheduledRetrySource = source[scheduledRetryStart.lowerBound..<retryStart.lowerBound]
        #expect(scheduledRetrySource.contains("!self.pendingAppleRemoteVoiceStopRequested"))
        #expect(scheduledRetrySource.contains("completeAppleRemoteVoiceCaptureRetry(attempt: attempt + 1)"))
    }

    @Test @MainActor func discoveryAndOldOnboardingSelectionDoNotEnableServices() throws {
        let suite = "SiriActivation.\(UUID().uuidString)"
        let defaults = try #require(TestUserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let settings = AppSettings(defaults: defaults)
        #expect(!settings.siriRemoteEnabled)
        let profile = settings.registerAppleSiriRemote(fingerprint: "activation-test")
        settings.selectRemoteProfile(profile)
        settings.setOnboardingControlSource(.siriRemote)
        #expect(!settings.siriRemoteEnabled)
        #expect(!AppSettings(defaults: defaults).siriRemoteEnabled)
    }

    @Test @MainActor func explicitEnableWithoutMembershipSurvivesRelaunch() throws {
        let suite = "SiriActivation.\(UUID().uuidString)"
        let defaults = try #require(TestUserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        defaults.set(false, forKey: "siriRemote.enabled")
        let settings = AppSettings(defaults: defaults)
        #expect(!settings.siriRemoteEnabled)
        let membership = MembershipFeatureIntegration(configuration: nil)
        #expect(membership.buttonProfilesAccessDecision == .unavailable)
        #expect(!membership.canUseSiriRemoteVoice)
        let model = BridgeAppModel(settings: settings, membershipFeature: membership)
        model.setSiriRemoteEnabled(true)
        #expect(AppSettings(defaults: defaults).siriRemoteEnabled)
        #expect(!membership.canUseSiriRemoteVoice)
        model.setSiriRemoteEnabled(false)
        #expect(!AppSettings(defaults: defaults).siriRemoteEnabled)
        #expect(model.siriRemoteAudioStatus == "disabled")
        model.prepareSiriRemoteFromUserAction()
        #expect(model.siriRemoteAudioStatus == "disabled")
    }

    @Test @MainActor func deferredAuthorizationSurvivesRelaunchUntilUserRetries() throws {
        let suite = "SiriActivation.\(UUID().uuidString)"
        let defaults = try #require(TestUserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let settings = AppSettings(defaults: defaults)
        settings.siriRemoteEnabled = true
        settings.siriRemoteNeedsUserAction = true
        for _ in 0..<3 {
            let restored = AppSettings(defaults: defaults)
            let model = BridgeAppModel(settings: restored)
            #expect(restored.siriRemoteNeedsUserAction)
            #expect(model.siriRemoteAudioStatus == "unavailable:authorization_user_action_required")
        }
        let model = BridgeAppModel(settings: settings)
        model.prepareSiriRemoteFromUserAction()
        #if SAYALL_SIRI_REMOTE_ENABLED
        #expect(!AppSettings(defaults: defaults).siriRemoteNeedsUserAction)
        #if !canImport(SayAllSiriRemote)
        #expect(model.siriRemoteAudioStatus == "preparing_hci")
        #endif
        #else
        #expect(AppSettings(defaults: defaults).siriRemoteNeedsUserAction)
        #endif
        model.setSiriRemoteEnabled(false)
    }
}
