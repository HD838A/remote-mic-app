import AppKit
import Foundation
import Testing
@testable import RemoteMic

@Suite("Voice input settings")
struct VoiceInputSettingsTests {
    private func isolatedSettings(_ label: String) throws -> (AppSettings, TestUserDefaults, String) {
        let suiteName = "VoiceInputSettingsTests.\(label).\(UUID().uuidString)"
        let defaults = try #require(TestUserDefaults(suiteName: suiteName))
        return (AppSettings(defaults: defaults), defaults, suiteName)
    }

    @Test func defaultToolFollowsOnboardingAndPersistsExplicitSelection() throws {
        let suiteName = "VoiceInputSettingsTests.default.\(UUID().uuidString)"
        let defaults = try #require(TestUserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }
        defaults.set(OnboardingVoiceTool.weixin.rawValue, forKey: "onboarding.voiceTool")

        let settings = AppSettings(defaults: defaults)
        #expect(settings.voiceInputTool == .weixin)
        #expect(settings.voiceInputMode == .dictation)

        settings.voiceInputTool = .qianwen
        settings.voiceInputMode = .translate
        let reloaded = AppSettings(defaults: defaults)
        #expect(reloaded.voiceInputTool == .qianwen)
        #expect(reloaded.voiceInputMode == .translate)
    }

    @Test func typelessPlansUseAsymmetricFnStartAndFinish() {
        let translate = VoiceInputTool.typeless.triggerPlan(mode: .translate, customShortcut: nil)
        #expect(translate.startShortcut == .typelessTranslateStart)
        #expect(translate.startShortcut?.keyCode == 56)
        #expect(translate.stopsWithFunctionKey)
        #expect(translate.requiresFunctionTap)

        let ask = VoiceInputTool.typeless.triggerPlan(mode: .ask, customShortcut: nil)
        #expect(ask.startShortcut == .typelessAskStart)
        #expect(ask.startShortcut?.keyCode == 49)
        #expect(ask.stopsWithFunctionKey)

        let dictation = VoiceInputTool.typeless.triggerPlan(mode: .dictation, customShortcut: nil)
        #expect(dictation.startShortcut == nil)
        #expect(dictation.stopsWithFunctionKey)
    }

    @Test func customFnChordStartsWithChordAndFinishesWithFn() {
        let chord = CustomKeyboardShortcut(
            keyCode: 1,
            modifierFlags: [.function, .shift],
            keyLabel: "S"
        )
        let plan = VoiceInputTool.typeless.triggerPlan(mode: .custom, customShortcut: chord)
        #expect(plan.startShortcut == chord)
        #expect(plan.stopsWithFunctionKey)
    }

    @Test func customNonFnShortcutIsSymmetric() {
        let shortcut = CustomKeyboardShortcut(
            keyCode: 1,
            modifierFlags: [.command, .shift],
            keyLabel: "S"
        )
        let plan = VoiceInputTool.other.triggerPlan(mode: .custom, customShortcut: shortcut)
        #expect(plan.startShortcut == shortcut)
        #expect(!plan.stopsWithFunctionKey)
        #expect(plan.requiresFunctionTap)
    }

    @Test func holdToolsDoNotUseTheFnTapTrigger() {
        for tool in [VoiceInputTool.vokie, .doubao, .weixin, .qianwen, .chatterfly] {
            let plan = tool.triggerPlan(
                mode: .custom,
                customShortcut: CustomKeyboardShortcut(keyCode: 1, modifierFlags: [.function], keyLabel: "S")
            )
            #expect(plan.startShortcut == nil)
            #expect(!plan.stopsWithFunctionKey)
            #expect(!plan.requiresFunctionTap)
        }
        #expect(VoiceInputTool.other.requiresFunctionTap)
        #expect(VoiceInputTool.typeless.requiresFunctionTap)
    }

    @Test func legacyQianwenPrefersRightOptionWithoutChangingOtherTools() {
        #expect(VoiceInputTool.qianwen.preferredVoiceKeyMode == .rightOption)
        for tool in [VoiceInputTool.vokie, .doubao, .weixin, .typeless, .chatterfly, .other] {
            #expect(tool.preferredVoiceKeyMode == nil)
        }
    }

    @Test @MainActor func legacyQianwenSelectionStillWorksForStoredSettings() throws {
        let (settings, defaults, suiteName) = try isolatedSettings("qianwen-mode")
        defer { defaults.removePersistentDomain(forName: suiteName) }
        settings.voiceKeyMode = .function
        let model = BridgeAppModel(settings: settings)

        model.setVoiceInputTool(.qianwen)
        #expect(settings.voiceInputTool == .qianwen)
        #expect(settings.voiceKeyMode == .rightOption)

        // 千问已从页面隐藏；模型层保留旧配置的默认键兼容行为。
        settings.voiceKeyMode = .leftCommand
        model.setVoiceInputTool(.qianwen)
        #expect(settings.voiceKeyMode == .rightOption)

        model.setVoiceInputTool(.vokie)
        #expect(settings.voiceInputTool == .vokie)
        #expect(settings.voiceKeyMode == .rightOption)
    }

    @Test func effectivePlanRequiresFnModeAndFnTap() throws {
        let (settings, defaults, suiteName) = try isolatedSettings("gating")
        defer { defaults.removePersistentDomain(forName: suiteName) }
        settings.voiceInputTool = .typeless
        settings.voiceInputMode = .translate
        settings.voiceKeyMode = .function
        settings.voiceFnTapModeEnabled = false
        #expect(settings.effectiveVoiceInputTriggerPlan.startShortcut == nil)

        settings.voiceFnTapModeEnabled = true
        #expect(settings.effectiveVoiceInputTriggerPlan.startShortcut == .typelessTranslateStart)

        settings.voiceKeyMode = .leftCommand
        #expect(settings.effectiveVoiceInputTriggerPlan.startShortcut == nil)
    }

    @Test func handoffRequiresBothOldAndCurrentSteps() {
        var handoff = VoiceToolHandoff(oldTool: .typeless, oldKey: .function)
        #expect(handoff.completedCount == 0)
        #expect(!handoff.isComplete)
        handoff.oldConfirmed = true
        #expect(handoff.completedCount == 1)
        #expect(!handoff.isComplete)
        handoff.currentConfirmed = true
        #expect(handoff.completedCount == 2)
        #expect(handoff.isComplete)
    }

    @Test func toolsUsePublicInstallationProbesAndSettingsDestinations() {
        #expect(VoiceInputTool.doubao.inputSourceID == "com.bytedance.inputmethod.doubaoime.pinyin")
        #expect(VoiceInputTool.weixin.inputSourceID == "com.tencent.inputmethod.wetype.pinyin")
        #expect(VoiceInputTool.chatterfly.inputSourceID == "com.tencent.inputmethod.chatterfly.pinyin")
        #expect(VoiceInputTool.typeless.applicationBundleIdentifier == "now.typeless.desktop")
        #expect(VoiceInputTool.vokie.applicationBundleIdentifier == "com.vokie.desktop")

        #expect(VoiceInputTool.typeless.settingsDestination == .applicationMenu)
        #expect(VoiceInputTool.vokie.settingsDestination == .applicationOnly)
        #expect(VoiceInputTool.doubao.settingsDestination == .keyboardSettings)
        #expect(VoiceInputTool.weixin.settingsDestination == .keyboardSettings)
        #expect(VoiceInputTool.chatterfly.settingsDestination == .keyboardSettings)
        #expect(VoiceInputTool.other.settingsDestination == .manual)
    }

    @Test func missingInputMethodsAreHiddenButAppToolsRemainVisible() {
        let tools = VoiceInputTool.pageTools { tool in
            switch tool {
            case .doubao, .chatterfly:
                return .installed
            case .weixin:
                return .notInstalled
            case .vokie, .typeless, .qianwen, .other:
                return .manual
            }
        }

        #expect(tools == [.vokie, .typeless, .doubao, .chatterfly, .other])
        #expect(!tools.contains(.qianwen))
    }

    @Test func installationStateUsesInjectedPublicProbes() {
        #expect(VoiceInputTool.typeless.installationState(
            inputSourceInstalled: { _ in false },
            applicationURL: { _ in URL(fileURLWithPath: "/Applications/Typeless.app") }
        ) == .installed)
        #expect(VoiceInputTool.doubao.installationState(
            inputSourceInstalled: { _ in true },
            applicationURL: { _ in nil }
        ) == .installed)
        #expect(VoiceInputTool.weixin.installationState(
            inputSourceInstalled: { _ in false },
            applicationURL: { _ in nil }
        ) == .notInstalled)
        #expect(VoiceInputTool.other.installationState(
            inputSourceInstalled: { _ in false },
            applicationURL: { _ in nil }
        ) == .manual)
    }

}
