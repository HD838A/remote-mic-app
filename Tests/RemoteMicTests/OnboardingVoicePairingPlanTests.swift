import Foundation
import Testing
@testable import RemoteMic

@Suite("Onboarding 输入工具与控制来源配对")
struct OnboardingVoicePairingPlanTests {
    @Test func selectedRemotePhotoFollowsTheControlSource() {
        #expect(
            OnboardingRemotePhotoKind.resolve(
                source: .xiaomiRemote,
                selectedModel: nil
            ) == .bundled(resourceName: "RC003-remote-photo")
        )
        #expect(
            OnboardingRemotePhotoKind.resolve(
                source: .xiaomiRemote,
                selectedModel: .rc001
            ) == .bundled(resourceName: "RC001-remote-photo")
        )
        #expect(
            OnboardingRemotePhotoKind.resolve(
                source: .xiaomiRemote,
                selectedModel: .rc003
            ) == .bundled(resourceName: "RC003-remote-photo")
        )
        #expect(
            OnboardingRemotePhotoKind.resolve(
                source: .siriRemote,
                selectedModel: nil
            ) == .siriRemote
        )
        #expect(
            OnboardingRemotePhotoKind.resolve(
                source: .chromecastRemote,
                selectedModel: nil
            ) == .chromecastRemote
        )
        #expect(
            OnboardingRemotePhotoKind.resolve(
                source: .xiaomiRemote,
                selectedModel: .unknown
            ) == .bundled(resourceName: "RC003-remote-photo")
        )
    }

    @Test func verifiedBindingWinsDuringOnboardingRerun() throws {
        let suiteName = "RemoteMicTests.Onboarding.VerifiedBindingPriority.\(UUID().uuidString)"
        let defaults = try #require(TestUserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let settings = AppSettings(defaults: defaults)
        let learned = VoiceToolUserBinding(
            tool: .vokie,
            shortcut: .rightCommand,
            gestureMode: .toggle,
            source: .userLearned,
            validationState: .verified,
            verifiedToolVersion: nil,
            verifiedAt: Date(timeIntervalSince1970: 1)
        )
        settings.setOnboardingVoiceTool(.vokie)
        settings.setOnboardingControlSource(.chromecastRemote)

        let learnedPlan = try #require(OnboardingVoicePairingPlan.resolve(
            tool: settings.onboardingVoiceTool,
            controlSource: settings.onboardingControlSource,
            userBinding: learned
        ))
        settings.beginOnboardingVoiceTrial(learnedPlan)
        settings.verifyOnboardingVoiceBinding(at: Date(timeIntervalSince1970: 2))

        let plan = try #require(OnboardingVoicePairingPlan.resolve(
            tool: settings.onboardingVoiceTool,
            controlSource: settings.onboardingControlSource,
            userBinding: settings.verifiedVoiceToolBinding
        ))
        #expect(plan.binding.shortcut == .rightCommand)
        #expect(plan.binding.source == .userLearned)
    }

    @Test func documentedDefaultsMatchTheCapabilityMatrix() throws {
        for tool in [OnboardingVoiceTool.typeless, .vokie] {
            let profile = VoiceToolAdapterProfile.profile(for: tool)
            #expect(profile.defaultShortcutByMode[.toggle] == .function)
        }
        #expect(VoiceToolAdapterProfile.profile(for: .vokie).defaultShortcutByMode[.hold] == .function)
        let genericProfile = VoiceToolAdapterProfile.profile(for: .other)
        #expect(genericProfile.supportedModes == [.hold])
        #expect(genericProfile.defaultShortcutByMode == [.hold: .function])
        #expect(genericProfile.recommendedMode == .hold)
    }

    @Test func holdOnlyRemoteUsesNativeHoldForGenericToolAndFnConversionForToggleOnlyTools() throws {
        let genericTool = try #require(OnboardingVoicePairingPlan.resolve(
            tool: .other,
            controlSource: .xiaomiRemote
        ))
        #expect(genericTool.binding.gestureMode == .hold)
        #expect(genericTool.binding.shortcut == .function)
        #expect(!genericTool.fnTapModeEnabled)

        for tool in [OnboardingVoiceTool.typeless, .vokie] {
            let plan = try #require(OnboardingVoicePairingPlan.resolve(
                tool: tool,
                controlSource: .xiaomiRemote, preferredGesture: .toggle
            ))
            #expect(plan.binding.gestureMode == .toggle)
            #expect(plan.binding.shortcut == .function)
            #expect(plan.fnTapModeEnabled)
        }
    }

    @Test func chromecastUsesNativeHoldForGenericToolAndNativeToggleForTypeless() throws {
        let genericTool = try #require(OnboardingVoicePairingPlan.resolve(
            tool: .other,
            controlSource: .chromecastRemote
        ))
        #expect(genericTool.binding.gestureMode == .hold)
        #expect(genericTool.binding.shortcut == .function)
        #expect(!genericTool.fnTapModeEnabled)
        #expect(genericTool.chromecastVoiceMode == .hold)

        let typeless = try #require(OnboardingVoicePairingPlan.resolve(
            tool: .typeless,
            controlSource: .chromecastRemote
        ))
        #expect(typeless.binding.gestureMode == .toggle)
        #expect(typeless.binding.shortcut == .function)
        #expect(!typeless.fnTapModeEnabled)
        #expect(typeless.chromecastVoiceMode == .toggle)
    }

    @Test func appleAndWebExposeHoldAndToggle() {
        #expect(OnboardingControlSource.appleCompanion.supportedGestureModes == [.hold, .toggle])
        #expect(OnboardingControlSource.webRemote.supportedGestureModes == [.hold, .toggle])
    }

    @Test func mobileSourcesEnableFnTapForToggleBindingsWithoutNativeFnDrive() throws {
        for source in [OnboardingControlSource.appleCompanion, .webRemote] {
            for tool in [OnboardingVoiceTool.typeless, .vokie] {
                let plan = try #require(OnboardingVoicePairingPlan.resolve(
                    tool: tool,
                    controlSource: source, preferredGesture: .toggle
                ))
                #expect(plan.binding.gestureMode == .toggle)
                #expect(plan.binding.shortcut == .function)
                #expect(plan.fnTapModeEnabled)
                #expect(plan.chromecastVoiceMode == nil)
            }

            let holdTool = try #require(OnboardingVoicePairingPlan.resolve(
                tool: .other,
                controlSource: source
            ))
            #expect(holdTool.binding.gestureMode == .hold)
            #expect(!holdTool.fnTapModeEnabled)

            // 语音输入工具只支持按住/松开，即使来源支持按一次也不能生成按一次绑定。
            let genericTool = try #require(OnboardingVoicePairingPlan.resolve(
                tool: .other,
                controlSource: source,
                preferredGesture: .toggle
            ))
            #expect(genericTool.binding.gestureMode == .hold)
            #expect(!genericTool.fnTapModeEnabled)
        }
    }

    @Test func learnedBindingWinsAndIncompatibleConversionIsRejected() throws {
        let learned = VoiceToolUserBinding(
            tool: .vokie,
            shortcut: .rightCommand,
            gestureMode: .toggle,
            source: .userLearned,
            validationState: .verified,
            verifiedToolVersion: nil,
            verifiedAt: Date(timeIntervalSince1970: 1)
        )
        let chromecast = try #require(OnboardingVoicePairingPlan.resolve(
            tool: .vokie,
            controlSource: .chromecastRemote,
            userBinding: learned
        ))
        #expect(chromecast.binding == learned)

        #expect(OnboardingVoicePairingPlan.resolve(
            tool: .vokie,
            controlSource: .xiaomiRemote,
            userBinding: learned
        ) == nil)

        let legacyToggle = VoiceToolUserBinding(
            tool: .other,
            shortcut: .function,
            gestureMode: .toggle,
            source: .userLearned,
            validationState: .verified,
            verifiedToolVersion: nil,
            verifiedAt: Date(timeIntervalSince1970: 1)
        )
        #expect(OnboardingVoicePairingPlan.resolve(
            tool: .other,
            controlSource: .webRemote,
            userBinding: legacyToggle
        ) == nil)
    }

    @Test func restartDoesNotOverwriteExistingVoiceConfiguration() throws {
        let suiteName = "RemoteMicTests.Onboarding.BindingRestart.\(UUID().uuidString)"
        let defaults = try #require(TestUserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let settings = AppSettings(defaults: defaults)
        settings.voiceKeyMode = .rightOption
        settings.voiceFnTapModeEnabled = false
        settings.restartOnboarding()

        #expect(settings.voiceKeyMode == .rightOption)
        #expect(!settings.voiceFnTapModeEnabled)
    }

    @Test func stagedBindingRestoresOnFailureAndCommitsOnlyAfterVerification() throws {
        let suiteName = "RemoteMicTests.Onboarding.BindingTransaction.\(UUID().uuidString)"
        let defaults = try #require(TestUserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let settings = AppSettings(defaults: defaults)
        settings.voiceKeyMode = .rightOption
        settings.voiceFnTapModeEnabled = false
        settings.setOnboardingVoiceTool(.typeless)
        settings.setOnboardingControlSource(.xiaomiRemote)
        let plan = try #require(OnboardingVoicePairingPlan.resolve(
            tool: .typeless,
            controlSource: .xiaomiRemote
        ))
        settings.beginOnboardingVoiceTrial(plan)
        #expect(settings.voiceKeyMode == .function)
        #expect(settings.voiceFnTapModeEnabled)
        #expect(settings.verifiedVoiceToolBinding == nil)

        settings.discardOnboardingVoiceTrial()
        #expect(settings.voiceKeyMode == .rightOption)
        #expect(!settings.voiceFnTapModeEnabled)

        settings.beginOnboardingVoiceTrial(plan)
        settings.verifyOnboardingVoiceBinding(at: Date(timeIntervalSince1970: 2))
        #expect(settings.verifiedVoiceToolBinding?.validationState == .verified)
        #expect(settings.voiceKeyMode == .function)
        #expect(settings.voiceFnTapModeEnabled)

        let resumed = AppSettings(defaults: defaults)
        #expect(resumed.verifiedVoiceToolBinding?.tool == .typeless)
        #expect(resumed.voiceKeyMode == .function)
        #expect(resumed.voiceFnTapModeEnabled)
    }

    @Test func publicBuildOnlyOffersXiaomiRemote() {
        #if SAYALL_SIRI_REMOTE_ENABLED || SAYALL_CHROMECAST_ENABLED || SAYALL_MAC_REMOTE_ENABLED
        #expect(OnboardingBuildCapabilities.availableControlSources.contains(.xiaomiRemote))
        #else
        #expect(OnboardingBuildCapabilities.availableControlSources == [.xiaomiRemote])
        #endif
    }
}
