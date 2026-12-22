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
            onboardingComplete: true
        ))
        #expect(!SiriRemoteActivationPolicy.shouldRevalidateAtStartup(
            enabled: false,
            onboardingComplete: true
        ))
        #expect(!SiriRemoteActivationPolicy.shouldRevalidateAtStartup(
            enabled: true,
            onboardingComplete: false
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
    }

    @Test @MainActor func readyStatusClearsStaleAuthorizationFlag() throws {
        let suite = "SiriActivation.\(UUID().uuidString)"
        let defaults = try #require(TestUserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let settings = AppSettings(defaults: defaults)
        settings.siriRemoteEnabled = true
        settings.siriRemoteNeedsUserAction = true
        let model = BridgeAppModel(settings: settings)
        #expect(model.siriRemoteAudioStatus == "unavailable:authorization_user_action_required")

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
        #expect(startupSource.contains("onboardingComplete: settings.onboardingStep == .complete"))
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

        let statusStart = try #require(source.range(of: "func handleSiriRemoteAudioStatus"))
        let statusEnd = try #require(source.range(
            of: "private func",
            range: statusStart.upperBound..<source.endIndex
        ))
        let statusSource = source[statusStart.lowerBound..<statusEnd.lowerBound]
        #expect(statusSource.contains("SiriRemoteActivationPolicy.clearsNeedsUserAction(onStatus: status)"))
        #expect(statusSource.contains("settings.siriRemoteNeedsUserAction = false"))
        #expect(statusSource.contains("retryPendingAppleRemoteVoiceCaptureIfNeeded()"))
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
