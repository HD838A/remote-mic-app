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
        defaults.set("weixin", forKey: "onboarding.voiceTool")

        let settings = AppSettings(defaults: defaults)
        #expect(settings.voiceInputTool == .other)
        #expect(settings.voiceInputMode == .dictation)
        #expect(settings.automaticInputSourceSwitchEnabled)
        #expect(settings.automaticInputSourceTargetID == "com.tencent.inputmethod.wetype.pinyin")

        settings.voiceInputTool = .vokie
        settings.voiceInputMode = .translate
        let reloaded = AppSettings(defaults: defaults)
        #expect(reloaded.voiceInputTool == .vokie)
        #expect(reloaded.voiceInputMode == .translate)
        #expect(reloaded.automaticInputSourceSwitchEnabled)
        #expect(reloaded.automaticInputSourceTargetID == "com.tencent.inputmethod.wetype.pinyin")
    }

    @Test func defaultToolPreservesOnlyVokieAndTypelessSelections() throws {
        for onboarding in [OnboardingVoiceTool.vokie, .typeless, .other, .unselected] {
            let suiteName = "VoiceInputSettingsTests.defaults.\(onboarding.rawValue).\(UUID().uuidString)"
            let defaults = try #require(TestUserDefaults(suiteName: suiteName))
            defer { defaults.removePersistentDomain(forName: suiteName) }
            defaults.set(onboarding.rawValue, forKey: "onboarding.voiceTool")

            let expected: VoiceInputTool
            switch onboarding {
            case .vokie: expected = .vokie
            case .typeless: expected = .typeless
            default: expected = .other
            }
            #expect(AppSettings(defaults: defaults).voiceInputTool == expected)
        }
    }

    @Test func storedRemovedToolFallsBackToVoiceInputTool() throws {
        let suiteName = "VoiceInputSettingsTests.removed.\(UUID().uuidString)"
        let defaults = try #require(TestUserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }
        defaults.set("doubao", forKey: "voiceInputTool")

        let settings = AppSettings(defaults: defaults)
        #expect(settings.voiceInputTool == .other)
        #expect(settings.automaticInputSourceSwitchEnabled)
        #expect(settings.automaticInputSourceTargetID == "com.bytedance.inputmethod.doubaoime.pinyin")
    }

    @Test func legacyInputMethodSelectionMigratesOnceToAutomaticInputSourceSwitch() throws {
        let cases: [(voiceInputTool: String?, onboardingVoiceTool: String?, target: String)] = [
            (nil, "doubao", "com.bytedance.inputmethod.doubaoime.pinyin"),
            (nil, "weixin", "com.tencent.inputmethod.wetype.pinyin"),
            (nil, "chatterfly", "com.tencent.inputmethod.chatterfly.pinyin"),
            ("doubao", nil, "com.bytedance.inputmethod.doubaoime.pinyin"),
            ("weixin", nil, "com.tencent.inputmethod.wetype.pinyin"),
            ("chatterfly", nil, "com.tencent.inputmethod.chatterfly.pinyin"),
            ("doubao", "other", "com.bytedance.inputmethod.doubaoime.pinyin"),
            ("chatterfly", "doubao", "com.tencent.inputmethod.chatterfly.pinyin")
        ]
        for (index, item) in cases.enumerated() {
            let suiteName = "VoiceInputSettingsTests.migration.\(index).\(UUID().uuidString)"
            let defaults = try #require(TestUserDefaults(suiteName: suiteName))
            defer { defaults.removePersistentDomain(forName: suiteName) }
            if let voiceInputTool = item.voiceInputTool {
                defaults.set(voiceInputTool, forKey: "voiceInputTool")
            }
            if let onboardingVoiceTool = item.onboardingVoiceTool {
                defaults.set(onboardingVoiceTool, forKey: "onboarding.voiceTool")
            }

            let migrated = AppSettings(defaults: defaults)
            #expect(migrated.voiceInputTool == .other)
            #expect(migrated.automaticInputSourceSwitchEnabled)
            #expect(migrated.automaticInputSourceTargetID == item.target)
            #expect(migrated.restorePreviousInputSourceEnabled)
            #expect(defaults.bool(forKey: "automaticInputSourceSwitchEnabled"))
            #expect(defaults.string(forKey: "automaticInputSourceTargetID") == item.target)

            migrated.automaticInputSourceSwitchEnabled = false
            let reloaded = AppSettings(defaults: defaults)
            #expect(!reloaded.automaticInputSourceSwitchEnabled)
            #expect(reloaded.automaticInputSourceTargetID == item.target)
        }
    }

    @Test func modernToolChoiceAndExplicitAutoSwitchSettingsDoNotMigrate() throws {
        let modernToolSuite = "VoiceInputSettingsTests.migration-modern.\(UUID().uuidString)"
        let modernToolDefaults = try #require(TestUserDefaults(suiteName: modernToolSuite))
        defer { modernToolDefaults.removePersistentDomain(forName: modernToolSuite) }
        modernToolDefaults.set("doubao", forKey: "onboarding.voiceTool")
        modernToolDefaults.set("other", forKey: "voiceInputTool")

        let modernTool = AppSettings(defaults: modernToolDefaults)
        #expect(!modernTool.automaticInputSourceSwitchEnabled)
        #expect(modernTool.automaticInputSourceTargetID == nil)

        let storedChoiceSuite = "VoiceInputSettingsTests.migration-stored.\(UUID().uuidString)"
        let storedChoiceDefaults = try #require(TestUserDefaults(suiteName: storedChoiceSuite))
        defer { storedChoiceDefaults.removePersistentDomain(forName: storedChoiceSuite) }
        storedChoiceDefaults.set("doubao", forKey: "voiceInputTool")
        storedChoiceDefaults.set(false, forKey: "automaticInputSourceSwitchEnabled")

        let storedChoice = AppSettings(defaults: storedChoiceDefaults)
        #expect(!storedChoice.automaticInputSourceSwitchEnabled)
        #expect(storedChoice.automaticInputSourceTargetID == nil)

        for raw in ["qianwen", "vokie", "typeless", "other"] {
            let suiteName = "VoiceInputSettingsTests.no-migration.\(raw).\(UUID().uuidString)"
            let defaults = try #require(TestUserDefaults(suiteName: suiteName))
            defer { defaults.removePersistentDomain(forName: suiteName) }
            defaults.set(raw, forKey: "voiceInputTool")
            let settings = AppSettings(defaults: defaults)
            #expect(!settings.automaticInputSourceSwitchEnabled)
            #expect(settings.automaticInputSourceTargetID == nil)
        }
    }

    @Test func completedUserWithoutLegacyInputMethodDefaultsToCurrentInputSourceOnLaunch() throws {
        for (index, onboardingRaw) in [
            OnboardingVoiceTool.other.rawValue,
            OnboardingVoiceTool.vokie.rawValue,
            OnboardingVoiceTool.typeless.rawValue,
            OnboardingVoiceTool.unselected.rawValue
        ].enumerated() {
            let suiteName = "VoiceInputSettingsTests.currentSource.\(index).\(UUID().uuidString)"
            let defaults = try #require(TestUserDefaults(suiteName: suiteName))
            defer { defaults.removePersistentDomain(forName: suiteName) }
            defaults.set(OnboardingStep.complete.rawValue, forKey: "onboarding.step")
            defaults.set(1, forKey: "onboarding.completedVersion")
            defaults.set(onboardingRaw, forKey: "onboarding.voiceTool")
            defaults.set("581", forKey: "launch.lastLaunchedBuild")

            let migrated = AppSettings(defaults: defaults)
            #expect(!migrated.automaticInputSourceSwitchEnabled)
            #expect(migrated.automaticInputSourceTargetID == nil)
            let completedUpdate = migrated.recordLaunchAndDetectCompletedUpdate(
                currentBuild: "650",
                sparkleHadLaunchedBefore: false,
                currentSelectableInputSourceID: { "com.example.input.current" }
            )
            #expect(completedUpdate)
            #expect(migrated.automaticInputSourceSwitchEnabled)
            #expect(migrated.automaticInputSourceTargetID == "com.example.input.current")
            #expect(defaults.bool(forKey: "automaticInputSourceSwitchEnabled"))
            #expect(defaults.string(forKey: "automaticInputSourceTargetID") == "com.example.input.current")
            #expect(defaults.integer(forKey: "voiceInput.autoSwitchMigrationVersion") == 1)

            migrated.automaticInputSourceSwitchEnabled = false
            let reloaded = AppSettings(defaults: defaults)
            _ = reloaded.recordLaunchAndDetectCompletedUpdate(
                currentBuild: "650",
                sparkleHadLaunchedBefore: false,
                currentSelectableInputSourceID: { "com.example.input.later" }
            )
            #expect(!reloaded.automaticInputSourceSwitchEnabled)
            #expect(reloaded.automaticInputSourceTargetID == "com.example.input.current")
        }
    }

    @Test func legacyInputMethodMappingTakesPriorityOverCurrentInputSourceOnUpdate() throws {
        let suiteName = "VoiceInputSettingsTests.currentSource.legacy.\(UUID().uuidString)"
        let defaults = try #require(TestUserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }
        defaults.set(1, forKey: "onboarding.completedVersion")
        defaults.set("581", forKey: "launch.lastLaunchedBuild")
        defaults.set("weixin", forKey: "onboarding.voiceTool")

        let settings = AppSettings(defaults: defaults)
        #expect(settings.automaticInputSourceSwitchEnabled)
        #expect(settings.automaticInputSourceTargetID == "com.tencent.inputmethod.wetype.pinyin")
        _ = settings.recordLaunchAndDetectCompletedUpdate(
            currentBuild: "650",
            sparkleHadLaunchedBefore: false,
            currentSelectableInputSourceID: { "com.example.input.current" }
        )
        #expect(settings.automaticInputSourceSwitchEnabled)
        #expect(settings.automaticInputSourceTargetID == "com.tencent.inputmethod.wetype.pinyin")
    }

    @Test func freshInstallAndIncompleteOnboardingDefaultAutoSwitchToCurrentInputSource() throws {
        let freshSuite = "VoiceInputSettingsTests.currentSource.fresh.\(UUID().uuidString)"
        let freshDefaults = try #require(TestUserDefaults(suiteName: freshSuite))
        defer { freshDefaults.removePersistentDomain(forName: freshSuite) }
        let fresh = AppSettings(defaults: freshDefaults)
        #expect(!fresh.recordLaunchAndDetectCompletedUpdate(
            currentBuild: "650",
            sparkleHadLaunchedBefore: false,
            currentSelectableInputSourceID: { "com.example.input.current" }
        ))
        #expect(fresh.automaticInputSourceSwitchEnabled)
        #expect(fresh.automaticInputSourceTargetID == "com.example.input.current")

        fresh.completeOnboarding()
        let freshAfterOnboarding = AppSettings(defaults: freshDefaults)
        #expect(freshAfterOnboarding.recordLaunchAndDetectCompletedUpdate(
            currentBuild: "651",
            sparkleHadLaunchedBefore: true,
            currentSelectableInputSourceID: { "com.example.input.later" }
        ))
        #expect(freshAfterOnboarding.automaticInputSourceSwitchEnabled)
        #expect(freshAfterOnboarding.automaticInputSourceTargetID == "com.example.input.current")

        let incompleteSuite = "VoiceInputSettingsTests.currentSource.incomplete.\(UUID().uuidString)"
        let incompleteDefaults = try #require(TestUserDefaults(suiteName: incompleteSuite))
        defer { incompleteDefaults.removePersistentDomain(forName: incompleteSuite) }
        incompleteDefaults.set("581", forKey: "launch.lastLaunchedBuild")
        incompleteDefaults.set(OnboardingStep.audio.rawValue, forKey: "onboarding.step")
        incompleteDefaults.set(OnboardingVoiceTool.typeless.rawValue, forKey: "onboarding.voiceTool")

        let incomplete = AppSettings(defaults: incompleteDefaults)
        #expect(incomplete.recordLaunchAndDetectCompletedUpdate(
            currentBuild: "650",
            sparkleHadLaunchedBefore: false,
            currentSelectableInputSourceID: { "com.example.input.current" }
        ))
        #expect(!incomplete.isOnboardingComplete)
        #expect(incomplete.automaticInputSourceSwitchEnabled)
        #expect(incomplete.automaticInputSourceTargetID == "com.example.input.current")
    }

    @Test func automaticInputSourceDefaultPreservesExplicitOffAndHandlesUnavailableCurrentSource() throws {
        let explicitOffSuite = "VoiceInputSettingsTests.currentSource.explicitOff.\(UUID().uuidString)"
        let explicitOffDefaults = try #require(TestUserDefaults(suiteName: explicitOffSuite))
        defer { explicitOffDefaults.removePersistentDomain(forName: explicitOffSuite) }
        explicitOffDefaults.set(1, forKey: "onboarding.completedVersion")
        explicitOffDefaults.set("581", forKey: "launch.lastLaunchedBuild")
        explicitOffDefaults.set(false, forKey: "automaticInputSourceSwitchEnabled")

        let explicitOff = AppSettings(defaults: explicitOffDefaults)
        _ = explicitOff.recordLaunchAndDetectCompletedUpdate(
            currentBuild: "650",
            sparkleHadLaunchedBefore: false,
            currentSelectableInputSourceID: { "com.example.input.current" }
        )
        #expect(!explicitOff.automaticInputSourceSwitchEnabled)
        #expect(explicitOff.automaticInputSourceTargetID == nil)

        let nonUpdateSuite = "VoiceInputSettingsTests.currentSource.nonUpdate.\(UUID().uuidString)"
        let nonUpdateDefaults = try #require(TestUserDefaults(suiteName: nonUpdateSuite))
        defer { nonUpdateDefaults.removePersistentDomain(forName: nonUpdateSuite) }
        nonUpdateDefaults.set(1, forKey: "onboarding.completedVersion")
        nonUpdateDefaults.set("650", forKey: "launch.lastLaunchedBuild")

        let nonUpdate = AppSettings(defaults: nonUpdateDefaults)
        #expect(!nonUpdate.recordLaunchAndDetectCompletedUpdate(
            currentBuild: "650",
            sparkleHadLaunchedBefore: false,
            currentSelectableInputSourceID: { "com.example.input.current" }
        ))
        #expect(nonUpdate.automaticInputSourceSwitchEnabled)
        #expect(nonUpdate.automaticInputSourceTargetID == "com.example.input.current")

        let unavailableSuite = "VoiceInputSettingsTests.currentSource.unavailable.\(UUID().uuidString)"
        let unavailableDefaults = try #require(TestUserDefaults(suiteName: unavailableSuite))
        defer { unavailableDefaults.removePersistentDomain(forName: unavailableSuite) }
        unavailableDefaults.set(1, forKey: "onboarding.completedVersion")
        unavailableDefaults.set("581", forKey: "launch.lastLaunchedBuild")

        let unavailable = AppSettings(defaults: unavailableDefaults)
        _ = unavailable.recordLaunchAndDetectCompletedUpdate(
            currentBuild: "650",
            sparkleHadLaunchedBefore: false,
            currentSelectableInputSourceID: { nil }
        )
        #expect(unavailable.automaticInputSourceSwitchEnabled)
        #expect(unavailable.automaticInputSourceTargetID == nil)
        #expect(unavailableDefaults.integer(forKey: "voiceInput.autoSwitchMigrationVersion") == 1)
    }

    @Test @MainActor func vokieOnlyPreservesAnActualSavedTapUntilExplicitlyDisabled() throws {
        let (settings, defaults, _) = try isolatedSettings("vokie-gesture")
        settings.setOnboardingVoiceTool(.vokie)
        settings.setOnboardingControlSource(.appleCompanion)
        let plan = try #require(OnboardingVoicePairingPlan.resolveForOnboarding(
            tool: .vokie, controlSource: .appleCompanion, preferredGesture: .toggle
        ))
        settings.beginOnboardingVoiceTrial(plan)
        settings.verifyOnboardingVoiceBinding()
        let saved = AppSettings(defaults: defaults)
        let model = BridgeAppModel(settings: saved)
        model.setVoiceInputTool(.vokie)
        #expect(saved.usesRestoredFnTap)
        #expect(saved.effectiveVoiceInputTriggerPlan.requiresFunctionTap)
        model.useHoldForRestoredTap()
        #expect(!saved.usesRestoredFnTap)
        let restarted = AppSettings(defaults: defaults)
        #expect(restarted.verifiedVoiceToolBinding?.gestureMode == .toggle)
        #expect(!restarted.voiceFnTapModeEnabled)
        #expect(!restarted.effectiveVoiceInputTriggerPlan.requiresFunctionTap)
    }

    @Test @MainActor func legacyGenericTapAndHoldStayInSyncWithMacMicrophone() throws {
        let (_, defaults, _) = try isolatedSettings("generic-microphone")
        defaults.set(true, forKey: "voiceFnTapModeEnabled")
        defaults.set("other", forKey: "onboarding.voiceTool")
        defaults.set(VoiceGestureMode.toggle.rawValue, forKey: "onboarding.preferredGesture")
        let model = BridgeAppModel(settings: AppSettings(defaults: defaults))
        #expect(model.macMicrophoneVoiceGesture == .toggle)
        model.useHoldForRestoredTap()
        #expect(model.macMicrophoneVoiceGesture == .hold)
        #expect(BridgeAppModel(settings: AppSettings(defaults: defaults)).macMicrophoneVoiceGesture == .hold)
    }

    @Test func legacyTapImportAndCancelledRerunPreserveMissingToolIdentity() throws {
        let (settings, defaults, _) = try isolatedSettings("legacy-import")
        var json = try #require(JSONSerialization.jsonObject(with: settings.exportedConfigurationData()) as? [String: Any])
        json.removeValue(forKey: "voiceInputTool")
        json.removeValue(forKey: "voiceInputMode")
        json["voiceFnTapModeEnabled"] = true
        try settings.importConfiguration(from: JSONSerialization.data(withJSONObject: json))
        #expect(AppSettings(defaults: defaults).voiceFnTapModeEnabled)
        settings.completeOnboarding()
        settings.restartOnboarding()
        settings.setOnboardingVoiceTool(.typeless)
        #expect(settings.cancelOnboardingRerun())
        #expect(AppSettings(defaults: defaults).voiceFnTapModeEnabled)
        let (other, target, _) = try isolatedSettings("legacy-transfer")
        other.setOnboardingVoiceTool(.typeless)
        try other.importConfiguration(from: settings.exportedConfigurationData())
        #expect(other.voiceFnTapModeEnabled)
        let restarted = AppSettings(defaults: target)
        #expect(restarted.voiceInputTool == .other)
        #expect(restarted.voiceFnTapModeEnabled)
    }

    @Test @MainActor func importingExplicitGenericOverLegacyTapChecksForActiveVoice() throws {
        let (_, defaults, _) = try isolatedSettings("preflight")
        defaults.set(true, forKey: "voiceFnTapModeEnabled")
        let settings = AppSettings(defaults: defaults)
        #expect(settings.usesRestoredFnTap)
        var json = try #require(JSONSerialization.jsonObject(with: settings.exportedConfigurationData()) as? [String: Any])
        json.removeValue(forKey: "legacyGenericFnTap")
        let explicit = try JSONSerialization.data(withJSONObject: json)
        let expected = try settings.voiceKeyConfigurationState(in: explicit)
        #expect(!expected.fnTapModeEnabled)
        #expect(throws: AppConfigurationError.unsafeVoiceKeyChange) {
            try BridgeAppModel.importConfiguration(from: explicit, into: settings, isStreaming: true, releaseVoiceKey: { true })
        }
        #expect(settings.usesRestoredFnTap)
        try settings.importConfiguration(from: explicit)
        #expect(settings.voiceKeyConfigurationState == expected)
    }

    @Test func priorPreviewPreservesStoredTapButExplicitOffWins() throws {
        let (_, defaults, _) = try isolatedSettings("preview")
        defaults.set("688", forKey: "launch.lastLaunchedBuild")
        defaults.set("vokie", forKey: "onboarding.voiceTool")
        defaults.set(true, forKey: "voiceFnTapModeEnabled")
        let settings = AppSettings(defaults: defaults)
        #expect(settings.voiceFnTapModeEnabled)
        settings.voiceFnTapModeEnabled = false
        #expect(!AppSettings(defaults: defaults).voiceFnTapModeEnabled)
    }

    @Test func legacyFnTapSurvivesUpgradeAndRelaunch() throws {
        for tool in ["other", "unselected", "vokie", "typeless"] {
            let (_, defaults, suite) = try isolatedSettings("legacy-tap")
            defer { defaults.removePersistentDomain(forName: suite) }
            defaults.set(tool, forKey: "onboarding.voiceTool")
            defaults.set(true, forKey: "voiceFnTapModeEnabled")
            defaults.set("561", forKey: "launch.lastLaunchedBuild")
            let upgraded = AppSettings(defaults: defaults)
            _ = upgraded.recordLaunchAndDetectCompletedUpdate(
                currentBuild: "688", sparkleHadLaunchedBefore: true,
                currentSelectableInputSourceID: { "com.apple.keylayout.ABC" }
            )
            #expect(upgraded.voiceFnTapModeEnabled)
            #expect(AppSettings(defaults: defaults).voiceFnTapModeEnabled)
            upgraded.voiceFnTapModeEnabled = false
            #expect(!AppSettings(defaults: defaults).voiceFnTapModeEnabled)
        }
    }

    @Test func savedVokieTapSurvivesRestartOnlyForFn() throws {
        let (settings, defaults, suite) = try isolatedSettings("vokie-tap")
        defer { defaults.removePersistentDomain(forName: suite) }
        settings.voiceInputTool = .vokie
        settings.voiceFnTapModeEnabled = true
        #expect(AppSettings(defaults: defaults).voiceFnTapModeEnabled)
        settings.voiceKeyMode = .rightOption
        let restarted = AppSettings(defaults: defaults)
        #expect(!restarted.voiceFnTapModeEnabled)
        restarted.voiceKeyMode = .function
        #expect(!AppSettings(defaults: defaults).voiceFnTapModeEnabled)
    }

    @Test func vokieTapSurvivesBothConfigurationTransfers() throws {
        let (source, sourceDefaults, sourceName) = try isolatedSettings("transfer-source")
        defer { sourceDefaults.removePersistentDomain(forName: sourceName) }
        source.voiceInputTool = .vokie
        source.voiceFnTapModeEnabled = true
        for complete in [false, true] {
            let (target, defaults, suite) = try isolatedSettings("transfer-target")
            defer { defaults.removePersistentDomain(forName: suite) }
            if complete {
                try target.applyPortableLocalSnapshot(source.portableLocalSnapshot())
            } else {
                try target.importConfiguration(from: source.exportedConfigurationData())
            }
            #expect(target.voiceFnTapModeEnabled)
            #expect(AppSettings(defaults: defaults).voiceFnTapModeEnabled)
        }
    }

    @Test func loadingGenericToolDisablesPersistedFnTapMode() throws {
        let suiteName = "VoiceInputSettingsTests.fn-tap.\(UUID().uuidString)"
        let defaults = try #require(TestUserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }
        defaults.set(VoiceInputTool.other.rawValue, forKey: "voiceInputTool")
        defaults.set(true, forKey: "voiceFnTapModeEnabled")

        let settings = AppSettings(defaults: defaults)
        #expect(settings.voiceInputTool == .other)
        #expect(settings.voiceFnTapModeEnabled == false)
    }

    @Test func genericVoiceInputToolIgnoresLegacyCustomShortcuts() throws {
        let shortcut = CustomKeyboardShortcut(keyCode: 1, modifierFlags: [.command, .shift], keyLabel: "S")
        for mode in [VoiceKeyMode.function, .leftCommand] {
            let suiteName = "VoiceInputSettingsTests.legacy-shortcut.\(mode.rawValue).\(UUID().uuidString)"
            let defaults = try #require(TestUserDefaults(suiteName: suiteName))
            defer { defaults.removePersistentDomain(forName: suiteName) }
            defaults.set(VoiceInputTool.other.rawValue, forKey: "voiceInputTool")
            defaults.set(mode.rawValue, forKey: "voiceKeyMode")
            defaults.set(try JSONEncoder().encode(shortcut), forKey: "voiceTriggerShortcut")

            let settings = AppSettings(defaults: defaults)
            #expect(settings.voiceInputTool == .other)
            #expect(settings.voiceFnTapModeEnabled == false)
            #expect(settings.effectiveVoiceInputTriggerPlan.startShortcut == nil)
        }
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

    @Test func typelessTranslateStartEmitsFnAndShiftModifierChord() {
        let shortcut = CustomKeyboardShortcut.typelessTranslateStart
        #expect(shortcut.isModifierChord)
        #expect(shortcut.cgEventFlags == [.maskSecondaryFn, .maskShift])

        var events: [(CGKeyCode, CGEventFlags, CGEventType)] = []
        let submitted = ShortcutEventSequence.send(
            keyCode: CGKeyCode(shortcut.keyCode),
            modifiers: shortcut.cgEventFlags,
            hardwareFlags: { [] },
            modifierState: ShortcutHardwareModifierState(),
            eventPoster: { event in
                events.append((
                    CGKeyCode(event.getIntegerValueField(.keyboardEventKeycode)),
                    event.flags,
                    event.type
                ))
                return true
            },
            logger: { _ in },
            emitPrimaryKey: !shortcut.isModifierChord,
            functionFirst: shortcut.modifierFlags.contains(.function)
        )

        #expect(submitted)
        #expect(events.map { $0.0 } == [63, 56, 56, 63])
        #expect(events.allSatisfy { $0.2 == .flagsChanged })
        #expect(events[0].1.contains(.maskSecondaryFn))
        #expect(events[1].1.contains(.maskSecondaryFn))
        #expect(events[1].1.contains(.maskShift))
        #expect(events[2].1 == [.maskSecondaryFn])
        #expect(events[3].1.isEmpty)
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

    @Test func genericToolUsesHoldSemanticsWithoutCustomShortcut() {
        let shortcut = CustomKeyboardShortcut(
            keyCode: 1,
            modifierFlags: [.command, .shift],
            keyLabel: "S"
        )
        let plan = VoiceInputTool.other.triggerPlan(mode: .custom, customShortcut: shortcut)
        #expect(plan.startShortcut == nil)
        #expect(!plan.stopsWithFunctionKey)
        #expect(!plan.requiresFunctionTap)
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
        #expect(!VoiceInputTool.other.requiresFunctionTap)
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

    @Test func genericVoiceInputToolUsesHoldSemantics() throws {
        let (settings, defaults, suiteName) = try isolatedSettings("generic-plan")
        defer { defaults.removePersistentDomain(forName: suiteName) }
        settings.voiceInputTool = .other
        settings.voiceKeyMode = .leftCommand
        settings.voiceFnTapModeEnabled = false
        let shortcut = CustomKeyboardShortcut(keyCode: 1, modifierFlags: [.command, .shift], keyLabel: "S")
        settings.voiceTriggerShortcut = shortcut

        #expect(settings.effectiveVoiceInputTriggerPlan.startShortcut == nil)
        #expect(!settings.effectiveVoiceInputTriggerPlan.stopsWithFunctionKey)
        #expect(!settings.effectiveVoiceInputTriggerPlan.requiresFunctionTap)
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

    @Test func toolsUsePublicInstallationProbesAndSettingsDestinations() {
        #expect(VoiceInputTool.typeless.applicationBundleIdentifier == "now.typeless.desktop")
        #expect(VoiceInputTool.vokie.applicationBundleIdentifier == "com.vokie.desktop")

        #expect(VoiceInputTool.typeless.settingsDestination == .applicationMenu)
        #expect(VoiceInputTool.vokie.settingsDestination == .applicationOnly)
        #expect(VoiceInputTool.other.settingsDestination == .manual)
    }

    @Test func settingsPageShowsVoiceInputToolFirstThenVokieAndTypeless() {
        #expect(VoiceInputTool.pageTools() == [.other, .vokie, .typeless])
        #expect(VoiceInputTool.doubao.isVisibleInSettingsPage == false)
        #expect(VoiceInputTool.weixin.isVisibleInSettingsPage == false)
        #expect(VoiceInputTool.chatterfly.isVisibleInSettingsPage == false)
        #expect(VoiceInputTool.qianwen.isVisibleInSettingsPage == false)
        #expect(VoiceInputTool(rawValue: "doubao") == .doubao)
        #expect(VoiceInputTool(rawValue: "weixin") == .weixin)
        #expect(VoiceInputTool(rawValue: "chatterfly") == .chatterfly)
    }

    @Test func installationStateUsesInjectedPublicProbes() {
        #expect(VoiceInputTool.typeless.installationState(
            applicationURL: { _ in URL(fileURLWithPath: "/Applications/Typeless.app") }
        ) == .installed)
        #expect(VoiceInputTool.vokie.installationState(
            applicationURL: { _ in nil }
        ) == .notInstalled)
        #expect(VoiceInputTool.other.installationState(
            applicationURL: { _ in nil }
        ) == .manual)
    }

    @Test func currentRemoteIndicatorRequiresTwoDifferentConnectedModelFamilies() {
        #expect(!RemoteDeviceFamily.requiresCurrentRemoteIndicator(forConnectedModels: []))
        #expect(!RemoteDeviceFamily.requiresCurrentRemoteIndicator(forConnectedModels: [.rc001]))
        #expect(!RemoteDeviceFamily.requiresCurrentRemoteIndicator(forConnectedModels: [.rc001, .rc003]))
        #expect(!RemoteDeviceFamily.requiresCurrentRemoteIndicator(
            forConnectedModels: [.appleSiriRemoteA2540, .appleSiriRemoteA2854]
        ))
        #expect(!RemoteDeviceFamily.requiresCurrentRemoteIndicator(
            forConnectedModels: [.chromecastVoiceRemote]
        ))
        #expect(RemoteDeviceFamily.requiresCurrentRemoteIndicator(
            forConnectedModels: [.rc001, .appleSiriRemoteA2854]
        ))
        #expect(RemoteDeviceFamily.requiresCurrentRemoteIndicator(
            forConnectedModels: [.rc003, .chromecastVoiceRemote]
        ))
        #expect(RemoteDeviceFamily.requiresCurrentRemoteIndicator(
            forConnectedModels: [.appleSiriRemoteA2540, .chromecastVoiceRemote]
        ))
        #expect(RemoteDeviceFamily.requiresCurrentRemoteIndicator(
            forConnectedModels: [.rc001, .appleSiriRemoteA2540, .chromecastVoiceRemote]
        ))
        #expect(RemoteDeviceFamily.requiresCurrentRemoteIndicator(
            forConnectedModels: [.unknown, .rc001]
        ))
        #expect(XiaomiRemoteModel.rc001.deviceFamily == .xiaomi)
        #expect(XiaomiRemoteModel.rc003.deviceFamily == .xiaomi)
        #expect(XiaomiRemoteModel.appleSiriRemoteA2540.deviceFamily == .apple)
        #expect(XiaomiRemoteModel.appleSiriRemoteA2854.deviceFamily == .apple)
        #expect(XiaomiRemoteModel.chromecastVoiceRemote.deviceFamily == .chromecast)
    }

}

@Suite("Automatic input source settings")
struct AutomaticInputSourceSettingsTests {
    private func isolatedSettings(_ label: String) throws -> (AppSettings, TestUserDefaults, String) {
        let suiteName = "AutomaticInputSourceSettingsTests.\(label).\(UUID().uuidString)"
        let defaults = try #require(TestUserDefaults(suiteName: suiteName))
        return (AppSettings(defaults: defaults), defaults, suiteName)
    }

    @Test func defaultEnablesAutoSwitchWithCurrentSourceAndRestoreOn() throws {
        let (settings, defaults, suiteName) = try isolatedSettings("defaults")
        defer { defaults.removePersistentDomain(forName: suiteName) }
        #expect(settings.applyAutomaticInputSourceSwitchDefaultIfNeeded(
            currentSelectableInputSourceID: "com.apple.keylayout.ABC"
        ))
        #expect(settings.automaticInputSourceSwitchEnabled)
        #expect(settings.automaticInputSourceTargetID == "com.apple.keylayout.ABC")
        #expect(settings.restorePreviousInputSourceEnabled)

        settings.automaticInputSourceSwitchEnabled = false
        #expect(!settings.applyAutomaticInputSourceSwitchDefaultIfNeeded(
            currentSelectableInputSourceID: "com.apple.keylayout.US"
        ))
        #expect(!settings.automaticInputSourceSwitchEnabled)
        #expect(settings.automaticInputSourceTargetID == "com.apple.keylayout.ABC")
    }

    @Test func defaultApplicationOnlyUsesSelectableCurrentSource() throws {
        let (settings, defaults, suiteName) = try isolatedSettings("default-filter")
        defer { defaults.removePersistentDomain(forName: suiteName) }
        #expect(settings.applyAutomaticInputSourceSwitchDefaultIfNeeded(
            currentSelectableInputSourceID: "com.example.input.missing",
            availableInputSourceIDs: ["com.apple.keylayout.ABC"]
        ))
        #expect(settings.automaticInputSourceSwitchEnabled)
        #expect(settings.automaticInputSourceTargetID == nil)
    }

    @Test func defaultApplicationPreservesExplicitValuesAndSavedTargetWithoutSwitch() throws {
        let targetSuite = "VoiceInputSettingsTests.default-target-only.\(UUID().uuidString)"
        let targetDefaults = try #require(TestUserDefaults(suiteName: targetSuite))
        defer { targetDefaults.removePersistentDomain(forName: targetSuite) }
        targetDefaults.set("com.apple.keylayout.ABC", forKey: "automaticInputSourceTargetID")
        let targetOnly = AppSettings(defaults: targetDefaults)
        #expect(!targetOnly.applyAutomaticInputSourceSwitchDefaultIfNeeded(
            currentSelectableInputSourceID: "com.apple.keylayout.US"
        ))
        #expect(!targetOnly.automaticInputSourceSwitchEnabled)
        #expect(targetOnly.automaticInputSourceTargetID == "com.apple.keylayout.ABC")

        let offSuite = "VoiceInputSettingsTests.default-explicit-off.\(UUID().uuidString)"
        let offDefaults = try #require(TestUserDefaults(suiteName: offSuite))
        defer { offDefaults.removePersistentDomain(forName: offSuite) }
        offDefaults.set(false, forKey: "automaticInputSourceSwitchEnabled")
        let explicitOff = AppSettings(defaults: offDefaults)
        #expect(!explicitOff.applyAutomaticInputSourceSwitchDefaultIfNeeded(
            currentSelectableInputSourceID: "com.apple.keylayout.US"
        ))
        #expect(!explicitOff.automaticInputSourceSwitchEnabled)
        #expect(explicitOff.automaticInputSourceTargetID == nil)
    }

    @Test func provisionalTargetSurvivesCancelledRerunAndUnavailableRestartButNotImport() throws {
        let (settings, defaults, _) = try isolatedSettings("cancel-provisional")
        defaults.set("561", forKey: "launch.lastLaunchedBuild")
        settings.completeOnboarding()
        _ = settings.recordLaunchAndDetectCompletedUpdate(
            currentBuild: "688", sparkleHadLaunchedBefore: true,
            currentSelectableInputSourceID: { "com.apple.keylayout.ABC" }
        )
        let data = try settings.exportedConfigurationData()
        settings.restartOnboarding()
        settings.automaticInputSourceTargetID = "trial"
        let rerun = AppSettings(defaults: defaults)
        #expect(rerun.cancelOnboardingRerun())
        #expect(rerun.automaticInputSourceTargetID == "com.apple.keylayout.ABC")
        rerun.resolveUpgradeInputSourceIfNeeded { nil }
        let restarted = AppSettings(defaults: defaults)
        restarted.resolveUpgradeInputSourceIfNeeded { "voice" }
        #expect(restarted.automaticInputSourceTargetID == "voice")
        defaults.set(true, forKey: "voiceInput.pendingUpgradeInputSource")
        try restarted.importConfiguration(from: data)
        restarted.resolveUpgradeInputSourceIfNeeded { "different" }
        #expect(restarted.automaticInputSourceTargetID == "com.apple.keylayout.ABC")
    }

    @Test func firstDictationRechecksOnlyProvisionalUpgradeTargets() throws {
        for initial in [nil, "com.apple.keylayout.ABC", "com.example.input.chinese"] {
            let (settings, defaults, suite) = try isolatedSettings("provisional")
            defer { defaults.removePersistentDomain(forName: suite) }
            defaults.set("561", forKey: "launch.lastLaunchedBuild")
            _ = settings.recordLaunchAndDetectCompletedUpdate(
                currentBuild: "688", sparkleHadLaunchedBefore: true,
                currentSelectableInputSourceID: { initial }
            )
            #expect(settings.automaticInputSourceSwitchEnabled)
            #expect(settings.automaticInputSourceTargetID == initial)

            let restarted = AppSettings(defaults: defaults)
            restarted.resolveUpgradeInputSourceIfNeeded { nil }
            restarted.resolveUpgradeInputSourceIfNeeded { "com.example.input.voice" }
            let expected = initial == "com.example.input.chinese" ? initial : "com.example.input.voice"
            #expect(restarted.automaticInputSourceTargetID == expected)
            let next = AppSettings(defaults: defaults)
            next.resolveUpgradeInputSourceIfNeeded {
                Issue.record("A resolved target must not be sampled again")
                return "com.apple.keylayout.US"
            }
            #expect(next.automaticInputSourceTargetID == expected)
        }
    }

    @Test @MainActor func explicitTargetOrSwitchWinsBeforeFirstDictation() throws {
        for action in ["same", "different", "off", "fresh"] {
            let (settings, defaults, suite) = try isolatedSettings("confirm-target")
            defer { defaults.removePersistentDomain(forName: suite) }
            let layout = "com.apple.keylayout.ABC"
            if action != "fresh" { defaults.set("561", forKey: "launch.lastLaunchedBuild") }
            _ = settings.recordLaunchAndDetectCompletedUpdate(
                currentBuild: "688", sparkleHadLaunchedBefore: false,
                currentSelectableInputSourceID: { layout }
            )
            let model = BridgeAppModel(settings: settings)
            switch action {
            case "same": model.setAutomaticInputSourceTargetID(layout)
            case "different": model.setAutomaticInputSourceTargetID("com.apple.keylayout.US")
            case "off":
                settings.automaticInputSourceSwitchEnabled = false
                settings.automaticInputSourceSwitchEnabled = true
            default: break
            }
            let restarted = AppSettings(defaults: defaults)
            restarted.resolveUpgradeInputSourceIfNeeded { "com.example.input.voice" }
            #expect(restarted.automaticInputSourceTargetID == (action == "different" ? "com.apple.keylayout.US" : layout))
        }
    }

    @Test func importedConfigurationWithoutAutoFieldsDoesNotReapplyDefault() throws {
        let (source, sourceDefaults, sourceSuite) = try isolatedSettings("default-import-source")
        defer { sourceDefaults.removePersistentDomain(forName: sourceSuite) }
        let exported = try source.exportedConfigurationData()
        var legacyObject = try #require(
            JSONSerialization.jsonObject(with: exported) as? [String: Any]
        )
        legacyObject.removeValue(forKey: "automaticInputSourceSwitchEnabled")
        legacyObject.removeValue(forKey: "automaticInputSourceTargetID")
        legacyObject.removeValue(forKey: "restorePreviousInputSourceEnabled")
        let legacyData = try JSONSerialization.data(withJSONObject: legacyObject)

        let (destination, destinationDefaults, destinationSuite) = try isolatedSettings("default-import-destination")
        defer { destinationDefaults.removePersistentDomain(forName: destinationSuite) }
        try destination.importConfiguration(from: legacyData)
        #expect(destinationDefaults.object(forKey: "automaticInputSourceSwitchEnabled") != nil)
        #expect(!destination.applyAutomaticInputSourceSwitchDefaultIfNeeded(
            currentSelectableInputSourceID: "com.apple.keylayout.ABC"
        ))
        #expect(!destination.automaticInputSourceSwitchEnabled)
        #expect(destination.automaticInputSourceTargetID == nil)
    }

    @Test @MainActor func enablingAutoSwitchPrefillsCurrentInputSourceThroughSharedModelMethod() throws {
        let (settings, defaults, suiteName) = try isolatedSettings("shared-enable")
        defer { defaults.removePersistentDomain(forName: suiteName) }
        settings.voiceInputTool = .other
        settings.voiceKeyMode = .leftCommand
        settings.voiceFnTapModeEnabled = false
        let model = BridgeAppModel(settings: settings)

        model.setAutomaticInputSourceSwitchEnabled(
            true,
            currentInputSourceID: "com.example.input.missing",
            availableInputSourceIDs: ["com.apple.keylayout.ABC"]
        )
        #expect(settings.automaticInputSourceSwitchEnabled)
        #expect(settings.automaticInputSourceTargetID == nil)

        model.setAutomaticInputSourceSwitchEnabled(false)
        model.setAutomaticInputSourceSwitchEnabled(
            true,
            currentInputSourceID: "com.apple.keylayout.ABC",
            availableInputSourceIDs: ["com.apple.keylayout.ABC"]
        )
        #expect(settings.automaticInputSourceSwitchEnabled)
        #expect(settings.automaticInputSourceTargetID == "com.apple.keylayout.ABC")
    }

    @Test func settingsPersistAcrossReload() throws {
        let (settings, defaults, suiteName) = try isolatedSettings("persist")
        defer { defaults.removePersistentDomain(forName: suiteName) }
        settings.automaticInputSourceSwitchEnabled = true
        settings.automaticInputSourceTargetID = "com.apple.keylayout.ABC"
        settings.restorePreviousInputSourceEnabled = false

        let reloaded = AppSettings(defaults: defaults)
        #expect(reloaded.automaticInputSourceSwitchEnabled)
        #expect(reloaded.automaticInputSourceTargetID == "com.apple.keylayout.ABC")
        #expect(!reloaded.restorePreviousInputSourceEnabled)
    }

    @Test func portableExportImportPreservesAutomaticInputSourceSettings() throws {
        let (source, sourceDefaults, sourceSuite) = try isolatedSettings("portable-export")
        defer { sourceDefaults.removePersistentDomain(forName: sourceSuite) }
        source.automaticInputSourceSwitchEnabled = true
        source.automaticInputSourceTargetID = "com.apple.keylayout.ABC"
        source.restorePreviousInputSourceEnabled = false
        let data = try source.exportedConfigurationData()

        let (destination, destinationDefaults, destinationSuite) = try isolatedSettings("portable-import")
        defer { destinationDefaults.removePersistentDomain(forName: destinationSuite) }
        try destination.importConfiguration(from: data)

        #expect(destination.automaticInputSourceSwitchEnabled)
        #expect(destination.automaticInputSourceTargetID == "com.apple.keylayout.ABC")
        #expect(!destination.restorePreviousInputSourceEnabled)
    }

    @Test func explicitSessionReportsFreshInputSourceSwitchOnlyWhenSwitched() {
        var current = "com.apple.keylayout.ABC"
        let target = "com.apple.keylayout.US"
        let monitor = PreferredInputSourceMonitor(
            currentInputSourceID: { current },
            restoreInputSource: { id in
                current = id
                return .selected
            },
            automaticTarget: {
                AutomaticInputSourceTarget(
                    inputSourceID: target,
                    restoresPrevious: true
                )
            },
            prepareAutomaticInputSource: { id in
                current = id
                return .selected
            },
            installMonitor: { _ in "monitor" },
            removeMonitor: { _ in },
            logger: { _ in }
        )

        #expect(monitor.beginVoiceSession())
        #expect(monitor.lastExplicitSessionSwitchedInputSource)
        monitor.endVoiceSession()
        monitor.finishAfterAudioDrain(reason: "test_drain")
        #expect(current == "com.apple.keylayout.ABC")

        current = target
        #expect(monitor.beginVoiceSession())
        #expect(!monitor.lastExplicitSessionSwitchedInputSource)
    }

    @Test func bareFunctionKeyDownDoesNotSwitchUntilExplicitVoiceSession() {
        var current = "com.apple.keylayout.ABC"
        var preparedTarget: String?
        var restoredTarget: String?
        var logs: [String] = []
        let monitor = PreferredInputSourceMonitor(
            currentInputSourceID: { current },
            restoreInputSource: { id in
                restoredTarget = id
                current = id
                return .selected
            },
            automaticTarget: {
                AutomaticInputSourceTarget(
                    inputSourceID: "com.apple.keylayout.US",
                    restoresPrevious: true
                )
            },
            prepareAutomaticInputSource: { id in
                preparedTarget = id
                current = id
                return .selected
            },
            installMonitor: { _ in "monitor" },
            removeMonitor: { _ in },
            logger: { logs.append($0) }
        )

        monitor.handleFunctionKeyPressed(true)
        #expect(preparedTarget == nil)
        #expect(current == "com.apple.keylayout.ABC")

        #expect(monitor.beginVoiceSession())
        #expect(preparedTarget == "com.apple.keylayout.US")
        #expect(current == "com.apple.keylayout.US")

        monitor.handleFunctionKeyPressed(false)
        #expect(restoredTarget == nil)

        monitor.endVoiceSession()
        #expect(restoredTarget == nil)
        monitor.finishAfterAudioDrain(reason: "test_drain")
        #expect(restoredTarget == "com.apple.keylayout.ABC")
        #expect(current == "com.apple.keylayout.ABC")
        #expect(logs.contains { $0.contains("mode=automatic") })
    }

    @Test func voiceSessionWithHeldFunctionKeyWaitsForFunctionKeyRelease() {
        var current = "com.apple.keylayout.ABC"
        var restoreCount = 0
        let monitor = PreferredInputSourceMonitor(
            currentInputSourceID: { current },
            restoreInputSource: { id in
                restoreCount += 1
                current = id
                return .selected
            },
            automaticTarget: {
                AutomaticInputSourceTarget(
                    inputSourceID: "com.apple.keylayout.US",
                    restoresPrevious: true
                )
            },
            prepareAutomaticInputSource: { id in
                current = id
                return .selected
            },
            installMonitor: { _ in "monitor" },
            removeMonitor: { _ in },
            logger: { _ in }
        )

        monitor.handleFunctionKeyPressed(true)
        #expect(monitor.beginVoiceSession())
        monitor.endVoiceSession()
        monitor.finishAfterAudioDrain(reason: "test_drain")
        #expect(restoreCount == 0)

        monitor.handleFunctionKeyPressed(false)
        #expect(restoreCount == 1)
        #expect(current == "com.apple.keylayout.ABC")
    }

    @Test func restoreDisabledKeepsTargetAfterDrain() {
        var current = "com.apple.keylayout.ABC"
        var restoreCount = 0
        let monitor = PreferredInputSourceMonitor(
            currentInputSourceID: { current },
            restoreInputSource: { _ in
                restoreCount += 1
                return .selected
            },
            automaticTarget: {
                AutomaticInputSourceTarget(
                    inputSourceID: "com.apple.keylayout.US",
                    restoresPrevious: false
                )
            },
            prepareAutomaticInputSource: { id in
                current = id
                return .selected
            },
            installMonitor: { _ in "monitor" },
            removeMonitor: { _ in },
            logger: { _ in }
        )

        #expect(monitor.beginVoiceSession())
        monitor.endVoiceSession()
        monitor.finishAfterAudioDrain(reason: "test_drain")
        #expect(restoreCount == 0)
        #expect(current == "com.apple.keylayout.US")
    }

    @Test func userChangedSourceDuringVoiceInputIsNotRestored() {
        var current = "com.apple.keylayout.ABC"
        var restoreCount = 0
        let monitor = PreferredInputSourceMonitor(
            currentInputSourceID: { current },
            restoreInputSource: { _ in
                restoreCount += 1
                return .selected
            },
            automaticTarget: {
                AutomaticInputSourceTarget(
                    inputSourceID: "com.apple.keylayout.US",
                    restoresPrevious: true
                )
            },
            prepareAutomaticInputSource: { id in
                current = id
                return .selected
            },
            installMonitor: { _ in "monitor" },
            removeMonitor: { _ in },
            logger: { _ in }
        )

        #expect(monitor.beginVoiceSession())
        current = "com.apple.keylayout.British"
        monitor.endVoiceSession()
        monitor.finishAfterAudioDrain(reason: "test_drain")
        #expect(restoreCount == 0)
        #expect(current == "com.apple.keylayout.British")
    }

    @Test func unavailableAutomaticTargetRejectsVoiceStart() {
        let monitor = PreferredInputSourceMonitor(
            currentInputSourceID: { "com.apple.keylayout.ABC" },
            restoreInputSource: { _ in .selected },
            automaticTarget: {
                AutomaticInputSourceTarget(
                    inputSourceID: "missing.input.source",
                    restoresPrevious: true
                )
            },
            prepareAutomaticInputSource: { _ in .unavailable },
            installMonitor: { _ in "monitor" },
            removeMonitor: { _ in },
            logger: { _ in }
        )

        #expect(!monitor.beginVoiceSession())
    }

    @Test func functionKeyWithoutVoiceSessionDoesNotSwitchInputSource() {
        var current = "com.apple.keylayout.ABC"
        var restoreCount = 0
        let monitor = PreferredInputSourceMonitor(
            currentInputSourceID: { current },
            restoreInputSource: { id in
                restoreCount += 1
                current = id
                return .selected
            },
            automaticTarget: {
                AutomaticInputSourceTarget(
                    inputSourceID: "com.apple.keylayout.US",
                    restoresPrevious: true
                )
            },
            prepareAutomaticInputSource: { id in
                current = id
                return .selected
            },
            installMonitor: { _ in "monitor" },
            removeMonitor: { _ in },
            logger: { _ in }
        )

        monitor.handleFunctionKeyPressed(true)
        #expect(current == "com.apple.keylayout.ABC")
        monitor.handleFunctionKeyPressed(false)
        #expect(restoreCount == 0)
        #expect(current == "com.apple.keylayout.ABC")
    }

    @Test func voiceSessionOwnerDefersRestoreUntilSessionEndAndDrain() {
        var current = "com.apple.keylayout.ABC"
        var restoreCount = 0
        let monitor = PreferredInputSourceMonitor(
            currentInputSourceID: { current },
            restoreInputSource: { id in
                restoreCount += 1
                current = id
                return .selected
            },
            automaticTarget: {
                AutomaticInputSourceTarget(
                    inputSourceID: "com.apple.keylayout.US",
                    restoresPrevious: true
                )
            },
            prepareAutomaticInputSource: { id in
                current = id
                return .selected
            },
            installMonitor: { _ in "monitor" },
            removeMonitor: { _ in },
            logger: { _ in }
        )

        monitor.handleFunctionKeyPressed(true)
        #expect(monitor.beginVoiceSession())
        monitor.handleFunctionKeyPressed(false)
        #expect(restoreCount == 0)

        monitor.endVoiceSession()
        #expect(restoreCount == 0)
        monitor.finishAfterAudioDrain(reason: "test_drain")
        #expect(restoreCount == 1)
        #expect(current == "com.apple.keylayout.ABC")
    }

    @Test func voiceSessionEndedBeforeFunctionKeyReleaseStillWaitsForDrain() {
        var current = "com.apple.keylayout.ABC"
        var restoreCount = 0
        let monitor = PreferredInputSourceMonitor(
            currentInputSourceID: { current },
            restoreInputSource: { id in
                restoreCount += 1
                current = id
                return .selected
            },
            automaticTarget: {
                AutomaticInputSourceTarget(
                    inputSourceID: "com.apple.keylayout.US",
                    restoresPrevious: true
                )
            },
            prepareAutomaticInputSource: { id in
                current = id
                return .selected
            },
            installMonitor: { _ in "monitor" },
            removeMonitor: { _ in },
            logger: { _ in }
        )

        monitor.handleFunctionKeyPressed(true)
        #expect(monitor.beginVoiceSession())
        monitor.endVoiceSession()
        #expect(restoreCount == 0)

        monitor.handleFunctionKeyPressed(false)
        #expect(restoreCount == 0)

        monitor.finishAfterAudioDrain(reason: "test_drain")
        #expect(restoreCount == 1)
        #expect(current == "com.apple.keylayout.ABC")
    }

    @Test func activationTimeoutRejectsStartAndRestoresImmediately() {
        var current = "com.apple.keylayout.ABC"
        var restoreCount = 0
        var logs: [String] = []
        var waitCalls = 0
        let monitor = PreferredInputSourceMonitor(
            currentInputSourceID: { current },
            restoreInputSource: { id in
                restoreCount += 1
                current = id
                return .selected
            },
            waitForInputSourceActivation: { _, _, _ in
                waitCalls += 1
                return waitCalls > 1
            },
            automaticTarget: {
                AutomaticInputSourceTarget(
                    inputSourceID: "com.apple.keylayout.US",
                    restoresPrevious: true
                )
            },
            prepareAutomaticInputSource: { id in
                current = id
                return .selected
            },
            installMonitor: { _ in "monitor" },
            removeMonitor: { _ in },
            logger: { logs.append($0) }
        )

        #expect(!monitor.beginVoiceSession())
        #expect(!monitor.lastExplicitSessionSwitchedInputSource)
        #expect(restoreCount == 1)
        #expect(current == "com.apple.keylayout.ABC")
        #expect(logs.contains { $0.contains("result=activation_timeout") })
        #expect(logs.contains { $0.contains("source_restore") && $0.contains("result=selected") })
    }

    @Test func activationFailureWhileFunctionKeyHeldRestoresWhenFunctionKeyReleased() {
        var current = "com.apple.keylayout.ABC"
        var restoreCount = 0
        let monitor = PreferredInputSourceMonitor(
            currentInputSourceID: { current },
            restoreInputSource: { id in
                restoreCount += 1
                current = id
                return .selected
            },
            waitForInputSourceActivation: { _, _, _ in false },
            automaticTarget: {
                AutomaticInputSourceTarget(
                    inputSourceID: "com.apple.keylayout.US",
                    restoresPrevious: true
                )
            },
            prepareAutomaticInputSource: { id in
                current = id
                return .selected
            },
            installMonitor: { _ in "monitor" },
            removeMonitor: { _ in },
            logger: { _ in }
        )

        monitor.handleFunctionKeyPressed(true)
        #expect(!monitor.beginVoiceSession())
        #expect(restoreCount == 0)
        #expect(current == "com.apple.keylayout.US")

        monitor.handleFunctionKeyPressed(false)
        #expect(restoreCount == 1)
        #expect(current == "com.apple.keylayout.ABC")
    }

    @Test func restoreUnconfirmedAndFailedResultsAreLogged() {
        var current = "com.apple.keylayout.ABC"
        var logs: [String] = []
        let monitor = PreferredInputSourceMonitor(
            currentInputSourceID: { current },
            restoreInputSource: { _ in .selected },
            waitForInputSourceActivation: { target, current, _ in current() == target },
            automaticTarget: {
                AutomaticInputSourceTarget(
                    inputSourceID: "com.apple.keylayout.US",
                    restoresPrevious: true
                )
            },
            prepareAutomaticInputSource: { id in
                current = id
                return .selected
            },
            installMonitor: { _ in "monitor" },
            removeMonitor: { _ in },
            logger: { logs.append($0) }
        )

        #expect(monitor.beginVoiceSession())
        monitor.endVoiceSession()
        monitor.finishAfterAudioDrain(reason: "test_drain")
        #expect(logs.contains { $0.contains("source_restore") && $0.contains("result=unconfirmed") })

        logs.removeAll()
        current = "com.apple.keylayout.ABC"
        let failedRestore = PreferredInputSourceMonitor(
            currentInputSourceID: { current },
            restoreInputSource: { _ in .failed },
            automaticTarget: {
                AutomaticInputSourceTarget(
                    inputSourceID: "com.apple.keylayout.US",
                    restoresPrevious: true
                )
            },
            prepareAutomaticInputSource: { id in
                current = id
                return .selected
            },
            installMonitor: { _ in "monitor" },
            removeMonitor: { _ in },
            logger: { logs.append($0) }
        )

        #expect(failedRestore.beginVoiceSession())
        failedRestore.endVoiceSession()
        failedRestore.finishAfterAudioDrain(reason: "test_drain")
        #expect(logs.contains { $0.contains("source_restore") && $0.contains("result=failed") })
    }

    @Test func unknownOrNonStringStoredToolFallsBackToVoiceInputTool() throws {
        let stringSuite = "VoiceInputSettingsTests.unknownTool.\(UUID().uuidString)"
        let stringDefaults = try #require(TestUserDefaults(suiteName: stringSuite))
        defer { stringDefaults.removePersistentDomain(forName: stringSuite) }
        stringDefaults.set("someFutureTool", forKey: "voiceInputTool")
        stringDefaults.set("typeless", forKey: "onboarding.voiceTool")
        #expect(AppSettings(defaults: stringDefaults).voiceInputTool == .other)

        let numberSuite = "VoiceInputSettingsTests.numberTool.\(UUID().uuidString)"
        let numberDefaults = try #require(TestUserDefaults(suiteName: numberSuite))
        defer { numberDefaults.removePersistentDomain(forName: numberSuite) }
        numberDefaults.set(42, forKey: "voiceInputTool")
        numberDefaults.set("typeless", forKey: "onboarding.voiceTool")
        #expect(AppSettings(defaults: numberDefaults).voiceInputTool == .other)
    }

    @Test func restartAfterUserSourceChangeWhileRestorePendingPreparesTargetAgain() {
        var current = "com.apple.keylayout.ABC"
        let target = "com.apple.keylayout.US"
        var prepareCount = 0
        var restoredTargets: [String] = []
        let monitor = PreferredInputSourceMonitor(
            currentInputSourceID: { current },
            restoreInputSource: { id in
                restoredTargets.append(id)
                current = id
                return .selected
            },
            automaticTarget: {
                AutomaticInputSourceTarget(
                    inputSourceID: target,
                    restoresPrevious: true
                )
            },
            prepareAutomaticInputSource: { id in
                prepareCount += 1
                current = id
                return .selected
            },
            installMonitor: { _ in "monitor" },
            removeMonitor: { _ in },
            logger: { _ in }
        )

        #expect(monitor.beginVoiceSession())
        #expect(prepareCount == 1)
        #expect(monitor.hasPendingInputSourceWork)
        monitor.endVoiceSession()
        current = "com.apple.keylayout.British"

        #expect(monitor.beginVoiceSession())
        #expect(prepareCount == 2)
        #expect(current == target)
        monitor.endVoiceSession()
        monitor.finishAfterAudioDrain(reason: "second_drain")
        #expect(restoredTargets == ["com.apple.keylayout.British"])
        #expect(current == "com.apple.keylayout.British")
        #expect(!monitor.hasPendingInputSourceWork)
    }

    @Test func rapidRestartDuringCommitWindowKeepsCommitWindowEligibility() {
        var current = "com.apple.keylayout.ABC"
        let target = "com.apple.keylayout.US"
        var prepareCount = 0
        var restoredTargets: [String] = []
        let monitor = PreferredInputSourceMonitor(
            currentInputSourceID: { current },
            restoreInputSource: { id in
                restoredTargets.append(id)
                current = id
                return .selected
            },
            automaticTarget: {
                AutomaticInputSourceTarget(
                    inputSourceID: target,
                    restoresPrevious: true
                )
            },
            prepareAutomaticInputSource: { id in
                prepareCount += 1
                current = id
                return .selected
            },
            installMonitor: { _ in "monitor" },
            removeMonitor: { _ in },
            logger: { _ in }
        )

        #expect(monitor.beginVoiceSession())
        #expect(monitor.lastExplicitSessionSwitchedInputSource)
        #expect(monitor.hasActiveManagedInputSourceSwitch)
        monitor.endVoiceSession()
        #expect(monitor.hasPendingInputSourceWork)

        // 第一会话仍在提交窗口内保持目标来源；第二会话复用同一管理会话，没有再次切换。
        #expect(monitor.beginVoiceSession())
        #expect(prepareCount == 1)
        #expect(!monitor.lastExplicitSessionSwitchedInputSource)
        #expect(monitor.hasActiveManagedInputSourceSwitch)
        #expect(SoftwareVoiceKeyReleaseWindowPolicy.shouldWait(
            mode: .function,
            softwareFnHoldRequested: true,
            switchedInputSource: monitor.lastExplicitSessionSwitchedInputSource
                || monitor.hasActiveManagedInputSourceSwitch,
            restoresPrevious: true
        ))

        monitor.endVoiceSession()
        monitor.finishAfterAudioDrain(reason: "second_drain")
        #expect(restoredTargets == ["com.apple.keylayout.ABC"])
        #expect(current == "com.apple.keylayout.ABC")
        #expect(!monitor.hasActiveManagedInputSourceSwitch)
    }

    @Test func newSessionDuringRestoreConfirmationKeepsBothSessionsRestorable() {
        var current = "com.apple.keylayout.ABC"
        let target = "com.apple.keylayout.US"
        var restoredTargets: [String] = []
        var reentrantResult: Bool?
        var reentering = false
        var monitor: PreferredInputSourceMonitor!
        monitor = PreferredInputSourceMonitor(
            currentInputSourceID: { current },
            restoreInputSource: { id in
                restoredTargets.append(id)
                if restoredTargets.count > 1 {
                    current = id
                }
                return .selected
            },
            waitForInputSourceActivation: { targetID, currentProvider, shouldContinue in
                if targetID == "com.apple.keylayout.ABC", !reentering, reentrantResult == nil {
                    reentering = true
                    current = "com.apple.keylayout.ABC"
                    reentrantResult = monitor.beginVoiceSession()
                    reentering = false
                }
                return shouldContinue() && currentProvider() == targetID
            },
            automaticTarget: {
                AutomaticInputSourceTarget(
                    inputSourceID: target,
                    restoresPrevious: true
                )
            },
            prepareAutomaticInputSource: { id in
                current = id
                return .selected
            },
            installMonitor: { _ in "monitor" },
            removeMonitor: { _ in },
            logger: { _ in }
        )

        #expect(monitor.beginVoiceSession())
        monitor.endVoiceSession()
        monitor.finishAfterAudioDrain(reason: "first_drain")
        #expect(reentrantResult == true)
        #expect(current == target)
        #expect(monitor.hasPendingInputSourceWork)

        monitor.endVoiceSession()
        monitor.finishAfterAudioDrain(reason: "second_drain")
        #expect(restoredTargets == ["com.apple.keylayout.ABC", "com.apple.keylayout.ABC"])
        #expect(current == "com.apple.keylayout.ABC")
        #expect(!monitor.hasPendingInputSourceWork)
    }

    @Test func switchHintStateDismissesPerPairForSession() {
        var state = VoiceInputSwitchHintState()
        let first = VoiceInputSwitchHint.tool(previous: .vokie, current: .typeless)
        #expect(state.activeHint == nil)
        let presentedFirst = state.present(first)
        #expect(presentedFirst)
        #expect(state.activeHint == first)
        #expect(!state.isExpanded)
        let expanded = state.toggleExpanded()
        #expect(expanded == true)
        #expect(state.isExpanded)
        let dismissed = state.dismiss()
        #expect(dismissed == first)
        #expect(state.activeHint == nil)
        #expect(!state.isExpanded)
        #expect(state.dismissedIDs.contains(first.id))
        let representedFirst = state.present(first)
        #expect(!representedFirst)
        #expect(state.activeHint == nil)

        let reverse = VoiceInputSwitchHint.tool(previous: .typeless, current: .vokie)
        let presentedReverse = state.present(reverse)
        #expect(presentedReverse)
        #expect(state.activeHint == reverse)
        #expect(!state.isExpanded)
    }

    @Test func switchHintIDsAndKindsAreStableForToolsAndInputSources() {
        let tool = VoiceInputSwitchHint.tool(previous: .other, current: .vokie)
        #expect(tool.id == "tool:other->vokie")
        #expect(tool.logKind == "tool")
        #expect(tool.previousTool == .other)
        #expect(tool.currentTool == .vokie)

        let target = VoiceInputSwitchHint.targetInputSource(
            previousID: "source.a",
            currentID: "source.b",
            previousName: "来源 A"
        )
        #expect(target.id == "target:source.a->source.b")
        #expect(target.logKind == "input_source")
        #expect(target.previousTargetName == "来源 A")
        #expect(target.previousTool == nil)
        #expect(target.currentTool == nil)
    }

    @Test func targetSwitchHintClearsOnAutoSwitchOffWithoutDismissing() {
        var state = VoiceInputSwitchHintState()
        let target = VoiceInputSwitchHint.targetInputSource(
            previousID: "source.a",
            currentID: "source.b",
            previousName: "来源 A"
        )
        let presentedTarget = state.present(target)
        #expect(presentedTarget)
        let expanded = state.toggleExpanded()
        #expect(expanded == true)
        state.clearTargetHint()
        #expect(state.activeHint == nil)
        #expect(!state.isExpanded)
        #expect(state.dismissedIDs.isEmpty)
        let presentedAgain = state.present(target)
        #expect(presentedAgain)

        let tool = VoiceInputSwitchHint.tool(previous: .vokie, current: .typeless)
        let presentedTool = state.present(tool)
        #expect(presentedTool)
        state.clearTargetHint()
        #expect(state.activeHint == tool)
    }

    @Test func screenshotFixtureProvidesNeutralInputSourceNamesAndTargets() {
        let fixture = VoiceInputSettingsScreenshotFixture(
            inputSourceNames: ["来源 A", "来源 B", "来源 C"],
            currentInputSourceIndex: 0,
            currentInputSourceNameOverride: nil,
            previousToolForHint: nil,
            previousTargetNameForHint: "来源 A",
            expandsHint: true,
            expandsInputSourceList: true
        )
        #expect(fixture.inputSources?.map(\.name) == ["来源 A", "来源 B", "来源 C"])
        #expect(fixture.currentInputSourceID == "screenshot.source.0")
        #expect(fixture.targetInputSourceID == "screenshot.source.1")
    }

    @Test func toolColumnDoesNotShowInstalledAppSummary() throws {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let voiceSource = try String(
            contentsOf: root.appendingPathComponent("Sources/RemoteMic/VoiceInputSettingsView.swift"),
            encoding: .utf8
        )
        let zh = try String(
            contentsOf: root.appendingPathComponent("Resources/zh-Hans.lproj/Localizable.strings"),
            encoding: .utf8
        )
        let en = try String(
            contentsOf: root.appendingPathComponent("Resources/en.lproj/Localizable.strings"),
            encoding: .utf8
        )

        #expect(!voiceSource.contains("toolSummary"))
        #expect(!voiceSource.contains("voice_input.tool.summary"))
        #expect(!zh.contains("voice_input.tool.summary"))
        #expect(!en.contains("voice_input.tool.summary"))
        #expect(!zh.contains("还没有安装语音工具"))
        #expect(!zh.contains("Vokie 和 Typeless 均未安装"))
        #expect(!en.contains("No voice tools installed"))
        #expect(!en.contains("Vokie and Typeless are not installed"))
    }

    @Test func switchHintUIAndLogsStayPrivacySafe() throws {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let voiceSource = try String(
            contentsOf: root.appendingPathComponent("Sources/RemoteMic/VoiceInputSettingsView.swift"),
            encoding: .utf8
        )
        #expect(voiceSource.contains("presentSwitchHint(.tool(previous: previousTool, current: tool))"))
        #expect(voiceSource.contains("presentSwitchHint(.targetInputSource("))
        #expect(voiceSource.contains("voice_input.switch_hint.vokie.title"))
        #expect(voiceSource.contains("voice_input.switch_hint.typeless.text"))
        #expect(voiceSource.contains("voice_input.switch_hint.other.title"))
        #expect(voiceSource.contains("voice_input.switch_hint.target.title"))
        #expect(voiceSource.contains("voice_input.switch_hint.show_steps"))
        #expect(voiceSource.contains("voice_input.switch_hint.hide_steps"))
        #expect(!voiceSource.contains("voice_input.switch_hint.dismissed"))
        #expect(voiceSource.contains("voice_input.switch_hint.close"))
        #expect(voiceSource.contains("voice_input.auto_switch.current"))
        #expect(!voiceSource.contains("voice_input.auto_switch.current_tag"))
        #expect(voiceSource.contains("voice_input.auto_switch.current_unknown"))
        #expect(voiceSource.contains("selectedInputSourceDidChangeNotification"))
        #expect(voiceSource.contains("OnboardingInputSourceSwitcher.currentInputSourceID()"))
        #expect(voiceSource.contains("VOICE INPUT switch_hint phase="))
        #expect(!voiceSource.contains(".popover"))

        let logStart = try #require(voiceSource.range(of: "private func logSwitchHint"))
        let logEnd = try #require(voiceSource.range(
            of: "private func switchHintCopy",
            range: logStart.upperBound..<voiceSource.endIndex
        ))
        let logSource = voiceSource[logStart.lowerBound..<logEnd.lowerBound]
        #expect(logSource.contains("VOICE INPUT switch_hint phase="))
        #expect(!logSource.contains("previousName"))
        #expect(!logSource.contains("source.id"))
        #expect(!logSource.contains("currentInputSourceDisplayName"))
    }

    @Test func switchHintCopyIsConditionalAndFollowsCurrentTriggerKey() throws {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let voiceSource = try String(
            contentsOf: root.appendingPathComponent("Sources/RemoteMic/VoiceInputSettingsView.swift"),
            encoding: .utf8
        )
        let zh = try String(
            contentsOf: root.appendingPathComponent("Resources/zh-Hans.lproj/Localizable.strings"),
            encoding: .utf8
        )
        let en = try String(
            contentsOf: root.appendingPathComponent("Resources/en.lproj/Localizable.strings"),
            encoding: .utf8
        )

        let copyStart = try #require(voiceSource.range(of: "private func switchHintCopy"))
        let copyEnd = try #require(voiceSource.range(
            of: "private func applyScreenshotFixtureIfNeeded",
            range: copyStart.upperBound..<voiceSource.endIndex
        ))
        let copySource = voiceSource[copyStart.lowerBound..<copyEnd.lowerBound]
        #expect(copySource.contains("let keyName = currentShortKeyName"))
        #expect(copySource.components(separatedBy: "keyName").count - 1 == 9)
        #expect(copySource.contains(
            "format: localization.text(\"voice_input.switch_hint.target.text\"),\n                    previousName,\n                    keyName"
        ))

        let zhVokieText = "如果 Vokie 的语音快捷键也是「%@」，请改为其他按键或取消该快捷键；如果不同，无需修改。"
        let zhTargetText = "如果「%@」的语音快捷键也是「%@」，请改为其他按键或取消该快捷键；如果不同，无需修改。"
        #expect(zh.contains("\"voice_input.switch_hint.vokie.title\" = \"检查 Vokie 的语音快捷键\";"))
        #expect(zh.contains("\"voice_input.switch_hint.vokie.text\" = \"\(zhVokieText)\";"))
        #expect(
            String(format: zhVokieText, "左 Option")
                == "如果 Vokie 的语音快捷键也是「左 Option」，请改为其他按键或取消该快捷键；如果不同，无需修改。"
        )
        #expect(zh.contains("\"voice_input.switch_hint.typeless.title\" = \"检查 Typeless 的语音快捷键\";"))
        #expect(zh.contains("\"voice_input.switch_hint.other.title\" = \"检查之前工具的语音快捷键\";"))
        #expect(zh.contains("\"voice_input.switch_hint.target.title\" = \"检查「%@」的语音快捷键\";"))
        #expect(zh.contains("\"voice_input.switch_hint.target.text\" = \"\(zhTargetText)\";"))
        #expect(
            String(format: zhTargetText, "来源 A", "Fn")
                == "如果「来源 A」的语音快捷键也是「Fn」，请改为其他按键或取消该快捷键；如果不同，无需修改。"
        )
        #expect(!zh.contains("先关闭 Vokie"))
        #expect(!zh.contains("先关闭 Typeless"))
        #expect(!zh.contains("先取消之前工具"))

        let enVokieText = "If Vokie also uses %@ to start voice input, change it to another key or turn it off; if it uses a different shortcut, no change is needed."
        let enTargetText = "If “%@” also uses %@ to start voice input, change it to another key or turn it off; if it uses a different shortcut, no change is needed."
        #expect(en.contains("\"voice_input.switch_hint.vokie.title\" = \"Check Vokie's voice shortcut\";"))
        #expect(en.contains("\"voice_input.switch_hint.vokie.text\" = \"\(enVokieText)\";"))
        #expect(
            String(format: enVokieText, "Left Option")
                == "If Vokie also uses Left Option to start voice input, change it to another key or turn it off; if it uses a different shortcut, no change is needed."
        )
        #expect(en.contains("\"voice_input.switch_hint.typeless.title\" = \"Check Typeless's voice shortcut\";"))
        #expect(en.contains("\"voice_input.switch_hint.other.title\" = \"Check the previous tool's voice shortcut\";"))
        #expect(en.contains("\"voice_input.switch_hint.target.title\" = \"Check the voice shortcut for “%@”\";"))
        #expect(en.contains("\"voice_input.switch_hint.target.text\" = \"\(enTargetText)\";"))
        #expect(
            String(format: enTargetText, "Source A", "Fn")
                == "If “Source A” also uses Fn to start voice input, change it to another key or turn it off; if it uses a different shortcut, no change is needed."
        )
        #expect(!en.contains("Turn off Vokie's Fn shortcut first"))
        #expect(!en.contains("Turn off Typeless's Fn shortcut first"))
        #expect(!en.contains("Clear the Fn shortcut from the previous tool first"))
    }

    @Test func automaticSwitchLabelAndDynamicShortcutHintFollowSelection() throws {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let voiceSource = try String(
            contentsOf: root.appendingPathComponent("Sources/RemoteMic/VoiceInputSettingsView.swift"),
            encoding: .utf8
        )
        let zh = try String(
            contentsOf: root.appendingPathComponent("Resources/zh-Hans.lproj/Localizable.strings"),
            encoding: .utf8
        )
        let en = try String(
            contentsOf: root.appendingPathComponent("Resources/en.lproj/Localizable.strings"),
            encoding: .utf8
        )

        #expect(zh.contains("\"voice_input.auto_switch.target_label\" = \"语音输入法\";"))
        #expect(en.contains("\"voice_input.auto_switch.target_label\" = \"Voice input source\";"))

        let zhTemplate = "**%@**按住说话快捷键需要是**%@**，且**%@**不能被其他应用使用"
        #expect(zh.contains("\"voice_input.auto_switch.shortcut_hint\" = \"\(zhTemplate)\";"))
        #expect(
            String(format: zhTemplate, "来源 B", "左 Option", "左 Option")
                == "**来源 B**按住说话快捷键需要是**左 Option**，且**左 Option**不能被其他应用使用"
        )
        #expect(zh.contains("\"voice_input.auto_switch.shortcut_hint_unavailable_target\" = \"所选语音输入法\";"))
        #expect(zh.contains("\"voice_input.auto_switch.failed_hint_target_label\" = \"未能确认语音输入法已选中，请重试\";"))
        #expect(voiceSource.contains("voice_input.auto_switch.failed_hint_target_label"))
        #expect(!zh.contains("\"voice_input.trigger.key.default\""))
        #expect(!en.contains("\"voice_input.trigger.key.default\""))
        #expect(!zh.contains("\"voice_input.switch_hint.dismissed\""))
        #expect(!en.contains("\"voice_input.switch_hint.dismissed\""))
        #expect(!zh.contains("我已关闭"))
        #expect(!en.contains("I've turned it off"))
        #expect(zh.contains("\"voice_input.column.instructions.title\" = \"检查并修改\";"))
        #expect(en.contains("\"voice_input.column.instructions.title\" = \"Check and adjust\";"))
        #expect(!zh.contains("\"voice_input.auto_switch.current_tag\""))
        #expect(!en.contains("\"voice_input.auto_switch.current_tag\""))
        #expect(!voiceSource.contains("voice_input.auto_switch.current_tag"))
        #expect(!voiceSource.contains("let isCurrent = source.id == currentInputSourceID"))

        let enTemplate = "**%@** hold-to-talk shortcut must be **%@**, and **%@** must not be used by other apps"
        #expect(en.contains("\"voice_input.auto_switch.shortcut_hint\" = \"\(enTemplate)\";"))
        #expect(
            String(format: enTemplate, "来源 B", "Left Option", "Left Option")
                == "**来源 B** hold-to-talk shortcut must be **Left Option**, and **Left Option** must not be used by other apps"
        )

        #expect(voiceSource.contains("Text(verbatim: localization.text(\"voice_input.auto_switch.target_label\"))"))
        #expect(voiceSource.contains("localization.text(\"voice_input.auto_switch.target_label\")"))
        #expect(voiceSource.contains("private var automaticInputSourceShortcutHint"))
        #expect(voiceSource.contains("let keyName = currentShortKeyName"))
        #expect(voiceSource.contains("voice_input.auto_switch.shortcut_hint"))
        #expect(voiceSource.contains("voice_input.auto_switch.shortcut_hint_unavailable_target"))
        #expect(voiceSource.contains("Text(attributedInstruction(automaticInputSourceShortcutHint))"))
        #expect(!voiceSource.contains("Text(automaticInputSourceShortcutHint)"))
        #expect(voiceSource.contains("Text(emphasizedText(source.name))"))
        #expect(voiceSource.contains("private var selectedVoiceInputMethodName"))
        #expect(voiceSource.contains(
            "String(format: localization.text(\"voice_input.steps.hold_shortcut\"), selectedVoiceInputMethodName)"
        ))

        #expect(voiceSource.contains("mode.triggerSymbolName"))
        #expect(voiceSource.contains("case .function: return \"globe\""))
        #expect(voiceSource.contains("case .leftCommand, .rightCommand: return \"command\""))
        #expect(voiceSource.contains("case .leftOption, .rightOption: return \"option\""))
        #expect(voiceSource.contains("Image(systemName: mode.triggerSymbolName)"))
        #expect(!voiceSource.contains("voice_input.trigger.key.default"))
        #expect(!voiceSource.contains("voice_input.switch_hint.dismissed"))
        for symbol in ["globe", "command", "option"] {
            #expect(NSImage(systemSymbolName: symbol, accessibilityDescription: nil) != nil)
        }

        let currentRowStart = try #require(voiceSource.range(of: "Text(currentInputSourceDisplayName)"))
        let currentRowEnd = try #require(voiceSource.range(
            of: "Text(verbatim: localization.text(\"voice_input.auto_switch.target_label\"))",
            range: currentRowStart.upperBound..<voiceSource.endIndex
        ))
        let currentRowSource = voiceSource[currentRowStart.lowerBound..<currentRowEnd.lowerBound]
        #expect(!currentRowSource.contains(".lineLimit(1)"))
        #expect(!currentRowSource.contains(".truncationMode(.tail)"))
        #expect(currentRowSource.contains(".multilineTextAlignment(.trailing)"))
        #expect(currentRowSource.contains(".fixedSize(horizontal: false, vertical: true)"))

        let switchHintStart = try #require(voiceSource.range(of: "private var switchHintCard"))
        let switchHintEnd = try #require(voiceSource.range(
            of: "private func switchHintActionButton",
            range: switchHintStart.upperBound..<voiceSource.endIndex
        ))
        let switchHintSource = voiceSource[switchHintStart.lowerBound..<switchHintEnd.lowerBound]
        #expect(switchHintSource.contains("HStack(alignment: .center, spacing: 10)"))
        #expect(!switchHintSource.contains(".padding(.top, 4)"))

        let instructionStart = try #require(voiceSource.range(of: "private func instructionSection"))
        let instructionEnd = try #require(voiceSource.range(
            of: "private func attributedInstruction",
            range: instructionStart.upperBound..<voiceSource.endIndex
        ))
        let instructionSource = voiceSource[instructionStart.lowerBound..<instructionEnd.lowerBound]
        #expect(instructionSource.contains(".foregroundStyle(.secondary)"))
        #expect(!instructionSource.contains(".foregroundStyle(.primary)"))
    }
}
