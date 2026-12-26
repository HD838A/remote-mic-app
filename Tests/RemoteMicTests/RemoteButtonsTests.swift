import AppKit
import CoreGraphics
import Foundation
import Testing
@testable import RemoteMic

@Suite("Remote buttons")
struct RemoteButtonsTests {
    @Test func exclusiveHIDAccessUsesASeparateUserFacingFailure() {
        #expect(HIDRemoteMonitor.deviceOpenFailureMessageKey(
            result: kIOReturnExclusiveAccess,
            karabinerElementsInstalled: false
        ) == "button_mapping.error.exclusive_access")
        #expect(HIDRemoteMonitor.deviceOpenFailureMessageKey(
            result: kIOReturnExclusiveAccess,
            karabinerElementsInstalled: true
        ) == "button_mapping.error.exclusive_access.karabiner")
        #expect(HIDRemoteMonitor.deviceOpenFailureMessageKey(
            result: kIOReturnSuccess,
            karabinerElementsInstalled: true
        ) == nil)
    }

    @Test func ioReturnCodesAreNamedInDiagnostics() {
        #expect(HIDRemoteMonitor.ioReturnSymbol(kIOReturnNotPermitted) == "not_permitted")
        #expect(HIDRemoteMonitor.ioReturnSymbol(kIOReturnNotPrivileged) == "not_privileged")
        #expect(HIDRemoteMonitor.ioReturnSymbol(kIOReturnExclusiveAccess) == "exclusive_access")
        #expect(HIDRemoteMonitor.ioReturnSymbol(kIOReturnSuccess) == "success")
        #expect(HIDRemoteMonitor.ioReturnSymbol(-12345) == "unknown")
    }

    @Test func karabinerInstallationDetectionIsBestEffortAndDoesNotRequireItToBeRunning() {
        #expect(HIDRemoteMonitor.isKarabinerElementsInstalled(
            applicationURL: URL(fileURLWithPath: "/custom/Karabiner-Elements.app"),
            fileExists: { _ in false }
        ))
        #expect(HIDRemoteMonitor.isKarabinerElementsInstalled(
            applicationURL: nil,
            fileExists: { path in
                path == "/Applications/Karabiner-Elements.app"
            }
        ))
        #expect(!HIDRemoteMonitor.isKarabinerElementsInstalled(
            applicationURL: nil,
            fileExists: { _ in false }
        ))
    }

    @Test func karabinerRunningDetectionUsesOnlyPublicApplicationIdentifiers() {
        #expect(HIDRemoteMonitor.isKarabinerElementsRunning(
            bundleIdentifiers: ["org.pqrs.Karabiner-Elements"]
        ))
        #expect(HIDRemoteMonitor.isKarabinerElementsRunning(
            bundleIdentifiers: ["org.pqrs.karabiner.karabiner_grabber"]
        ))
        #expect(!HIDRemoteMonitor.isKarabinerElementsRunning(
            bundleIdentifiers: ["com.example.OtherHIDTool"]
        ))
    }

    @Test func voiceKeyCompatibilityWarningDistinguishesKarabinerFromOtherHIDTools() {
        #expect(BridgeAppModel.voiceKeyCompatibilityWarning(
            remoteConnected: true,
            usesPrivateAdapter: false,
            customMappingEnabled: true,
            hidStatusKey: "button_mapping.error.exclusive_access.karabiner",
            voiceShortcutStatusKey: "voice_button.status.fn_enabled",
            karabinerRunning: true
        ) == .karabiner)
        #expect(BridgeAppModel.voiceKeyCompatibilityWarning(
            remoteConnected: true,
            usesPrivateAdapter: false,
            customMappingEnabled: true,
            hidStatusKey: "button_mapping.error.exclusive_access",
            voiceShortcutStatusKey: "voice_button.status.fn_enabled",
            karabinerRunning: false
        ) == .otherInputTool)
        #expect(BridgeAppModel.voiceKeyCompatibilityWarning(
            remoteConnected: true,
            usesPrivateAdapter: false,
            customMappingEnabled: true,
            hidStatusKey: "button_mapping.error.exclusive_access.karabiner",
            voiceShortcutStatusKey: "voice_button.status.fn_enabled",
            karabinerRunning: false
        ) == .otherInputTool)
        #expect(BridgeAppModel.voiceKeyCompatibilityWarning(
            remoteConnected: true,
            usesPrivateAdapter: false,
            customMappingEnabled: true,
            hidStatusKey: "button_mapping.status.connected",
            voiceShortcutStatusKey: "voice_button.status.waiting",
            karabinerRunning: true
        ) == .karabiner)
        #expect(BridgeAppModel.voiceKeyCompatibilityWarning(
            remoteConnected: true,
            usesPrivateAdapter: false,
            customMappingEnabled: true,
            hidStatusKey: "button_mapping.status.disconnected",
            voiceShortcutStatusKey: "voice_button.status.fn_enabled",
            karabinerRunning: true
        ) == .karabiner)
        #expect(BridgeAppModel.voiceKeyCompatibilityWarning(
            remoteConnected: true,
            usesPrivateAdapter: false,
            customMappingEnabled: true,
            hidStatusKey: "button_mapping.status.connected",
            voiceShortcutStatusKey: "voice_button.status.fn_enabled",
            karabinerRunning: true
        ) == nil)
        #expect(BridgeAppModel.voiceKeyCompatibilityWarning(
            remoteConnected: false,
            usesPrivateAdapter: false,
            customMappingEnabled: true,
            hidStatusKey: "button_mapping.error.exclusive_access",
            voiceShortcutStatusKey: "voice_button.status.fn_enabled",
            karabinerRunning: true
        ) == nil)
    }

    @Test func discoveryProbesMatchedDevicesWithoutBindingTheEnumerationWinner() {
        #expect(HIDRemoteMonitor.deviceMatchDecision(
            reportingFingerprint: "unbound-remote",
            activeFingerprint: nil,
            targetFingerprint: nil,
            excludedFingerprints: []
        ) == .probe)
        #expect(HIDRemoteMonitor.deviceMatchDecision(
            reportingFingerprint: "bound-remote",
            activeFingerprint: nil,
            targetFingerprint: "bound-remote",
            excludedFingerprints: []
        ) == .activate("bound-remote"))
        #expect(HIDRemoteMonitor.deviceMatchDecision(
            reportingFingerprint: "already-owned",
            activeFingerprint: nil,
            targetFingerprint: nil,
            excludedFingerprints: ["already-owned"]
        ) == .rejected("excluded_fingerprint"))
        #expect(HIDRemoteMonitor.deviceMatchDecision(
            reportingFingerprint: nil,
            activeFingerprint: nil,
            targetFingerprint: nil,
            excludedFingerprints: []
        ) == .rejected("fingerprint_unavailable"))
        #expect(HIDRemoteMonitor.deviceMatchDecision(
            reportingFingerprint: "other-remote",
            activeFingerprint: "active-remote",
            targetFingerprint: nil,
            excludedFingerprints: []
        ) == .rejected("active_device_exists"))
    }

    @Test func discoveryRoutesTheRemoteThatWasActuallyPressed() {
        #expect(HIDRemoteMonitor.resolvedFingerprintForReport(
            reportingFingerprint: "pressed-remote",
            activeFingerprint: nil,
            targetFingerprint: nil,
            excludedFingerprints: []
        ) == "pressed-remote")
    }

    @Test func discoveryPromotesOnlyAReportContainingAKnownRemoteButton() {
        #expect(!HIDRemoteMonitor.shouldPromoteDiscoveryReport(usages: []))
        #expect(!HIDRemoteMonitor.shouldPromoteDiscoveryReport(usages: [0xFFFF]))
        #expect(HIDRemoteMonitor.shouldPromoteDiscoveryReport(usages: [RemoteButton.ok.hidUsage]))
    }

    @Test func discoveryRejectsAlreadyBoundRemotesAndDedicatedMonitorsStayIsolated() {
        #expect(HIDRemoteMonitor.resolvedFingerprintForReport(
            reportingFingerprint: "already-bound",
            activeFingerprint: nil,
            targetFingerprint: nil,
            excludedFingerprints: ["already-bound"]
        ) == nil)
        #expect(HIDRemoteMonitor.resolvedFingerprintForReport(
            reportingFingerprint: "remote-b",
            activeFingerprint: "remote-a",
            targetFingerprint: "remote-a",
            excludedFingerprints: []
        ) == nil)
        #expect(HIDRemoteMonitor.resolvedFingerprintForReport(
            reportingFingerprint: "remote-a",
            activeFingerprint: "remote-a",
            targetFingerprint: "remote-a",
            excludedFingerprints: ["remote-a"]
        ) == "remote-a")
    }

    @Test func HIDReportRoutingExplainsEveryFingerprintRejection() {
        #expect(HIDRemoteMonitor.reportRoutingDecision(
            reportingFingerprint: nil,
            activeFingerprint: nil,
            targetFingerprint: nil,
            excludedFingerprints: []
        ) == .rejected("fingerprint_unavailable"))
        #expect(HIDRemoteMonitor.reportRoutingDecision(
            reportingFingerprint: "remote-b",
            activeFingerprint: "remote-a",
            targetFingerprint: nil,
            excludedFingerprints: []
        ) == .rejected("active_fingerprint_mismatch"))
        #expect(HIDRemoteMonitor.reportRoutingDecision(
            reportingFingerprint: "remote-a",
            activeFingerprint: nil,
            targetFingerprint: nil,
            excludedFingerprints: ["remote-a"]
        ) == .rejected("excluded_fingerprint"))
        #expect(HIDRemoteMonitor.reportRoutingDecision(
            reportingFingerprint: "remote-b",
            activeFingerprint: nil,
            targetFingerprint: "remote-a",
            excludedFingerprints: []
        ) == .rejected("target_fingerprint_mismatch"))
    }

    @Test func presetApplicationsHaveExpectedNamesAndBundleIdentifiers() {
        let localization = LocalizationStore(settings: AppSettings(defaults: .standard))
        let mappings = Dictionary(uniqueKeysWithValues: PresetApplication.allCases.map {
            ($0.displayName(using: localization), $0.bundleIdentifier)
        })
        #expect(mappings == [
            localization.text("app.name"): "com.hd838a.RemoteMic",
            "Codex": "com.openai.codex",
            "WorkBuddy": "com.tencent.workbuddy.mac",
            "Claude": "com.anthropic.claudefordesktop",
            "cmux": "com.cmuxterm.app",
            localization.text("application.wechat"): "com.tencent.xinWeChat",
            "Cursor": "com.todesktop.230313mzl4w4u92",
            "Xcode": "com.apple.dt.Xcode",
            "Slack": "com.tinyspeck.slackmacgap",
            localization.text("application.wecom"): "com.tencent.WeWorkMac",
            localization.text("application.netease_music"): "com.netease.163music",
            "Chrome": "com.google.Chrome",
            "Safari": "com.apple.Safari",
            "Zed": "dev.zed.Zed",
            "DimAgent": "com.dimcode.app",
        ])
        #expect(Set(ButtonAction.allCases.compactMap(\.presetApplication)) == Set(PresetApplication.allCases))
    }

    @Test func onlySupportedApplicationsHaveAutomaticFocusStrategies() {
        #expect(PresetApplication.codex.focusStrategy == .accessibilityComposer)
        #expect(PresetApplication.workBuddy.focusStrategy == .accessibilityComposer)
        #expect(PresetApplication.claude.focusStrategy == .accessibilityComposer)
        #expect(PresetApplication.dimAgent.focusStrategy == .accessibilityComposer)
        #expect(PresetApplication.cmux.focusStrategy == .cmuxSurfaceAPI)
        #expect(PresetApplication.allCases.filter { $0.focusStrategy == nil } == [
            .remoteMic, .weChat, .cursor, .xcode, .slack, .weCom, .neteaseMusic, .chrome, .safari, .zed,
        ])
    }

    @Test func remoteMicApplicationActionIsAlwaysAvailable() {
        let localization = LocalizationStore(settings: AppSettings(defaults: .standard))
        #expect(PresetApplication.installedBundleIdentifiers.contains(
            PresetApplication.remoteMic.bundleIdentifier
        ))
        #expect(ButtonAction.pickerActions(
            installedBundleIdentifiers: PresetApplication.installedBundleIdentifiers,
            current: .escape,
            experimentalContinuousRecordingEnabled: false
        ).contains(.openRemoteMic))
        #expect(
            ButtonAction.openRemoteMic.displayName(using: localization) ==
                localization.text("action.open_remote_mic")
        )
    }

    @Test func pickerHidesUnavailableApplicationsAndPreservesCurrentMissingSelection() {
        let installed = Set([PresetApplication.codex.bundleIdentifier])
        let normalSelection = ButtonAction.pickerActions(
            installedBundleIdentifiers: installed,
            current: .escape,
            experimentalContinuousRecordingEnabled: false
        )
        #expect(normalSelection.contains(.openCodex))
        #expect(!normalSelection.contains(.openClaude))

        let missingSelection = ButtonAction.pickerActions(
            installedBundleIdentifiers: installed,
            current: .openClaude,
            experimentalContinuousRecordingEnabled: false
        )
        #expect(missingSelection.contains(.openClaude))
        #expect(!missingSelection.contains(.openXcode))
    }

    @Test func workBuddyIsSelectableWithoutACustomApplicationProfile() throws {
        let actions = ButtonAction.pickerActions(
            installedBundleIdentifiers: ["com.tencent.workbuddy.mac"],
            current: .escape,
            experimentalContinuousRecordingEnabled: false
        )
        #expect(actions.contains(.openWorkBuddy))
        #expect(!actions.contains(.openCodex))
        #expect(actions.firstIndex(of: .openWorkBuddy)! < actions.firstIndex(of: .openCustomApplication)!)
        let configured = ConfiguredButtonAction(action: .openWorkBuddy, shortcut: nil)
        let restored = try JSONDecoder().decode(
            ConfiguredButtonAction.self, from: JSONEncoder().encode(configured)
        )
        #expect(restored == configured)
        #expect(restored.applicationProfileID == nil)
    }

    /// 未安装 DimAgent 时不应在「打开具体 APP」里多出卡片；已配置过的绑定仍然保留。
    @Test func dimAgentActionOnlyAppearsWhenInstalled() {
        let notInstalled = ButtonAction.pickerActions(
            installedBundleIdentifiers: [PresetApplication.safari.bundleIdentifier],
            current: .escape,
            experimentalContinuousRecordingEnabled: false
        )
        #expect(!notInstalled.contains(.openDimAgent))
        #expect(!notInstalled.contains(.openWorkBuddy))

        let installed = ButtonAction.pickerActions(
            installedBundleIdentifiers: [PresetApplication.dimAgent.bundleIdentifier],
            current: .escape,
            experimentalContinuousRecordingEnabled: false
        )
        #expect(installed.contains(.openDimAgent))
        #expect(!installed.contains(.openSafari))

        let configuredThenRemoved = ButtonAction.pickerActions(
            installedBundleIdentifiers: [PresetApplication.safari.bundleIdentifier],
            current: .openDimAgent,
            experimentalContinuousRecordingEnabled: false
        )
        #expect(configuredThenRemoved.contains(.openDimAgent))
    }

    @Test func applicationActionsNeverRepeat() {
        let applicationActions = ButtonAction.allCases.filter { $0.presetApplication != nil }
        #expect(applicationActions.count == PresetApplication.allCases.count)
        #expect(applicationActions.allSatisfy { !$0.allowsRepeat })
        #expect(!ButtonAction.openCustomApplication.allowsRepeat)
    }

    @Test func buttonActionsAreSeparatedIntoClearFlatCategories() {
        #expect(ButtonAction.escape.category == .basicKeys)
        #expect(ButtonAction.commandReturn.category == .basicKeys)
        #expect(ButtonAction.commandCopy.category == .basicKeys)
        #expect(ButtonAction.commandClose.category == .basicKeys)
        #expect(ButtonAction.commandUndo.category == .basicKeys)
        #expect(ButtonAction.commandDelete.category == .basicKeys)
        // 窗口与标签页动作是纯按键组合，和既有关闭/退出同属基础按键。
        #expect(ButtonAction.commandMinimize.category == .basicKeys)
        #expect(ButtonAction.toggleFullScreen.category == .basicKeys)
        #expect(ButtonAction.commandNewTab.category == .basicKeys)
        #expect(ButtonAction.commandPreviousTab.category == .basicKeys)
        #expect(ButtonAction.commandNextTab.category == .basicKeys)
        #expect(ButtonAction.commandNextWindow.category == .basicKeys)
        #expect(ButtonAction.commandHide.category == .basicKeys)
        #expect(ButtonAction.commandNew.category == .basicKeys)
        // 系统窗口管理手势归「系统与媒体」，与显示桌面、切换 App 同级。
        #expect(ButtonAction.missionControl.category == .systemAndMedia)
        #expect(ButtonAction.applicationWindows.category == .systemAndMedia)
        #expect(ButtonAction.spaceLeft.category == .systemAndMedia)
        #expect(ButtonAction.spaceRight.category == .systemAndMedia)
        #expect(ButtonAction.lockScreen.category == .systemAndMedia)
        #expect(ButtonAction.screenshot.category == .systemAndMedia)
        #expect(ButtonAction.toggleDarkMode.category == .systemAndMedia)
        #expect(ButtonAction.volumeUp.category == .systemAndMedia)
        #expect(ButtonAction.previousCommandLeft.category == .systemAndMedia)
        #expect(ButtonAction.nextCommandRight.category == .systemAndMedia)
        // 自定义快捷键拥有紧接基础按键的独立分类。
        #expect(ButtonAction.customShortcut.category == .customShortcuts)
        #expect(Array(ButtonActionCategory.allCases.prefix(2)) == [.basicKeys, .customShortcuts])
        #expect(ButtonAction.focusInput.category == .custom)
        // 组合动作是独立分类，和「常用语」同级。
        #expect(ButtonAction.combinationAction.category == .combinations)
        #expect(ButtonAction.openCustomApplication.category == .applications)
        #expect(ButtonAction.openCodex.category == .applications)
        #expect(ButtonAction.openCommonPhrases.category == .commonPhrases)
        let applications = ButtonAction.pickerActions(
            installedBundleIdentifiers: Set(PresetApplication.allCases.map(\.bundleIdentifier)),
            current: .disabled, experimentalContinuousRecordingEnabled: false
        ).filter { $0.category == .applications }
        #expect(applications.last == .openCustomApplication)
        #expect(Set(ButtonAction.allCases.map(\.category)) == Set(ButtonActionCategory.allCases))
    }

    @Test func mouseMoveActionsHaveTheirOwnCategoryAndRepeat() throws {
        let actions: [ButtonAction] = [
            .mouseMoveUp, .mouseMoveDown, .mouseMoveLeft, .mouseMoveRight,
        ]
        #expect(actions.allSatisfy { $0.category == .mouse })
        #expect(ButtonActionCategory.allCases.last == .mouse)
        #expect(actions.allSatisfy { $0.allowsRepeat })
        #expect(actions.allSatisfy { $0.mouseMoveDirection != nil })
        #expect(ButtonAction.arrowUp.mouseMoveDirection == nil)

        let configured = ConfiguredButtonAction(
            action: .mouseMoveRight,
            shortcut: nil,
            mouseMoveDistance: 33
        )
        let data = try JSONEncoder().encode(configured)
        let decoded = try JSONDecoder().decode(ConfiguredButtonAction.self, from: data)
        #expect(decoded == configured)
        #expect(decoded.resolvedMouseMoveDistance == 33)
    }

    @Test func customShortcutsRepeatOnlyForUnmodifiedBackspaceAndDirections() {
        #expect(!ButtonAction.customShortcut.allowsRepeat)
        #expect(!ButtonAction.commandReturn.allowsRepeat)
        #expect(!ButtonAction.shiftReturn.allowsRepeat)
        #expect(!ButtonAction.commandCopy.allowsRepeat)
        #expect(!ButtonAction.commandPaste.allowsRepeat)
        #expect(!ButtonAction.commandClose.allowsRepeat)
        #expect(!ButtonAction.commandQuit.allowsRepeat)
        #expect(!ButtonAction.commandCut.allowsRepeat)
        #expect(!ButtonAction.commandSelectAll.allowsRepeat)
        #expect(!ButtonAction.commandUndo.allowsRepeat)
        #expect(!ButtonAction.commandRedo.allowsRepeat)
        #expect(!ButtonAction.commandFind.allowsRepeat)
        #expect(!ButtonAction.commandSave.allowsRepeat)
        #expect(!ButtonAction.commandDelete.allowsRepeat)
        // 按住不放不应该反复最小化窗口或连开标签页。
        #expect(!ButtonAction.commandMinimize.allowsRepeat)
        #expect(!ButtonAction.toggleFullScreen.allowsRepeat)
        #expect(!ButtonAction.commandNewTab.allowsRepeat)
        #expect(!ButtonAction.commandPreviousTab.allowsRepeat)
        #expect(!ButtonAction.commandNextTab.allowsRepeat)
        #expect(!ButtonAction.commandNextWindow.allowsRepeat)
        #expect(!ButtonAction.commandHide.allowsRepeat)
        #expect(!ButtonAction.commandNew.allowsRepeat)
        #expect(!ButtonAction.missionControl.allowsRepeat)
        #expect(!ButtonAction.applicationWindows.allowsRepeat)
        #expect(!ButtonAction.spaceLeft.allowsRepeat)
        #expect(!ButtonAction.spaceRight.allowsRepeat)
        #expect(!ButtonAction.lockScreen.allowsRepeat)
        #expect(!ButtonAction.screenshot.allowsRepeat)
        #expect(!ButtonAction.toggleDarkMode.allowsRepeat)
        #expect(!ButtonAction.previousCommandLeft.allowsRepeat)
        #expect(!ButtonAction.nextCommandRight.allowsRepeat)
        #expect(ButtonAction.arrowUp.allowsRepeat)
        #expect(ButtonAction.volumeDown.allowsRepeat)
        #expect(ButtonAction.deleteBackward.allowsRepeat)
        let backspace = CustomKeyboardShortcut(keyCode: 51, modifierFlags: [], keyLabel: "")
        let left = CustomKeyboardShortcut(keyCode: 123, modifierFlags: [], keyLabel: "")
        let commandBackspace = CustomKeyboardShortcut(keyCode: 51, modifierFlags: [.command], keyLabel: "")
        #expect(ConfiguredButtonAction(action: .customShortcut, shortcut: backspace).allowsSingleClickRepeat)
        #expect(ConfiguredButtonAction(action: .customShortcut, shortcut: left).allowsSingleClickRepeat)
        #expect(!ConfiguredButtonAction(action: .customShortcut, shortcut: commandBackspace).allowsSingleClickRepeat)
    }

    @Test func electronComposerFocusWaitsLongEnoughForTheManualAccessibilityTree() {
        // 真机上 Electron 收到 AXManualAccessibility 后约 1~2 秒才建好 web 内容树。
        #expect(KeyboardInjector.manualAccessibilityAttribute == "AXManualAccessibility")
        #expect(KeyboardInjector.enhancedUserInterfaceAttribute == "AXEnhancedUserInterface")
        #expect(KeyboardInjector.composerFocusMaximumAttempts == 12)
        #expect(KeyboardInjector.composerFocusRetryMilliseconds == 250)
        let retryWindow =
            (KeyboardInjector.composerFocusMaximumAttempts - 1) *
            KeyboardInjector.composerFocusRetryMilliseconds
        #expect(retryWindow >= 2_000)
    }

    @Test func manualAccessibilityFailuresAreNamedAndLoggedOnlyWhenTheyAddInformation() {
        #expect(KeyboardInjector.manualAccessibilityResultName(.success) == "success")
        #expect(
            KeyboardInjector.manualAccessibilityResultName(.attributeUnsupported)
                == "attribute_unsupported"
        )
        #expect(KeyboardInjector.manualAccessibilityResultName(.cannotComplete) == "cannot_complete")
        #expect(KeyboardInjector.manualAccessibilityResultName(.apiDisabled) == "api_disabled")
        #expect(KeyboardInjector.manualAccessibilityResultName(.actionUnsupported).hasPrefix("error_"))

        // Chromium 私有属性成功时不尝试降级；只有 attribute_unsupported 才会走
        // AXEnhancedUserInterface，日志必须说明是哪个属性回答的。
        #expect(KeyboardInjector.manualAccessibilityResultToken(
            primary: .success,
            fallback: nil
        ) == "success")
        #expect(KeyboardInjector.manualAccessibilityResultToken(
            primary: .attributeUnsupported,
            fallback: .success
        ) == "fallback_enhanced_success")
        #expect(KeyboardInjector.manualAccessibilityResultToken(
            primary: .attributeUnsupported,
            fallback: .cannotComplete
        ) == "fallback_enhanced_cannot_complete")
        #expect(KeyboardInjector.manualAccessibilityResultToken(
            primary: .attributeUnsupported,
            fallback: .attributeUnsupported
        ) == "fallback_enhanced_attribute_unsupported")
        #expect(KeyboardInjector.manualAccessibilityResultToken(
            primary: .cannotComplete,
            fallback: nil
        ) == "cannot_complete")

        #expect(KeyboardInjector.manualAccessibilityEffectiveResult(
            primary: .success,
            fallback: nil
        ) == .success)
        #expect(KeyboardInjector.manualAccessibilityEffectiveResult(
            primary: .attributeUnsupported,
            fallback: .success
        ) == .success)
        #expect(KeyboardInjector.manualAccessibilityEffectiveResult(
            primary: .attributeUnsupported,
            fallback: .attributeUnsupported
        ) == .attributeUnsupported)
        #expect(KeyboardInjector.manualAccessibilityEffectiveResult(
            primary: .cannotComplete,
            fallback: nil
        ) == .cannotComplete)

        // 首次尝试总是记录一行，之后只记录第一次真正建树成功。
        #expect(KeyboardInjector.shouldLogManualAccessibility(
            result: .attributeUnsupported,
            attempt: 0,
            alreadyLoggedSuccess: false
        ))
        #expect(!KeyboardInjector.shouldLogManualAccessibility(
            result: .attributeUnsupported,
            attempt: 4,
            alreadyLoggedSuccess: false
        ))
        #expect(KeyboardInjector.shouldLogManualAccessibility(
            result: .success,
            attempt: 4,
            alreadyLoggedSuccess: false
        ))
        #expect(!KeyboardInjector.shouldLogManualAccessibility(
            result: .success,
            attempt: 4,
            alreadyLoggedSuccess: true
        ))
    }

    @Test func scrollActionsStayWithTheBasicKeysAndKeepRepeatingWhileHeld() {
        #expect(ButtonAction.scrollUp.category == .basicKeys)
        #expect(ButtonAction.scrollDown.category == .basicKeys)
        #expect(ButtonAction.scrollUp.allowsRepeat)
        #expect(ButtonAction.scrollDown.allowsRepeat)
        #expect(HIDRemoteMonitor.shouldRepeat(
            action: .scrollUp,
            frontmostBundleIdentifier: PresetApplication.claude.bundleIdentifier
        ))
        #expect(HIDRemoteMonitor.shouldRepeat(
            action: .scrollDown,
            frontmostBundleIdentifier: PresetApplication.claude.bundleIdentifier
        ))
        #expect(HIDRemoteTiming.repeatIntervalMilliseconds(for: .up) == 100)
        #expect(HIDRemoteTiming.repeatIntervalMilliseconds(for: .down) == 100)
    }

    @Test func focusInputIsANonRepeatingCustomAction() {
        #expect(ButtonAction.focusInput.category == .custom)
        #expect(!ButtonAction.focusInput.allowsRepeat)
        #expect(ButtonAction(rawValue: "focusInput") == .focusInput)
    }

    @Test func focusInputUsesFrontmostComposerFocuser() {
        var called = false
        let handled = KeyboardInjector.send(
            .focusInput,
            frontmostComposerFocuser: { completion in
                called = true
                completion(true)
                return true
            },
            accessibilityTrusted: { true }
        )

        #expect(handled)
        #expect(called)
    }

    @Test func focusInputReportsFinalComposerResultThroughCompletion() {
        var results: [Bool] = []
        let handled = KeyboardInjector.send(
            .focusInput,
            frontmostComposerFocuser: { completion in
                completion(false)
                return true
            },
            accessibilityTrusted: { true },
            completion: { results.append($0) }
        )

        #expect(handled)
        #expect(results == [false])
    }

    @Test func focusInputRequiresAccessibilityPermission() {
        var called = false
        let handled = KeyboardInjector.send(
            .focusInput,
            frontmostComposerFocuser: { _ in
                called = true
                return true
            },
            accessibilityTrusted: { false }
        )

        #expect(!handled)
        #expect(!called)
    }

    @Test func scrollActionsKeepTheirStoredIdentifiers() throws {
        #expect(ButtonAction.scrollUp.rawValue == "scrollUp")
        #expect(ButtonAction.scrollDown.rawValue == "scrollDown")
        #expect(ButtonAction(rawValue: "scrollUp") == .scrollUp)
        #expect(ButtonAction(rawValue: "scrollDown") == .scrollDown)

        for action in [ButtonAction.scrollUp, .scrollDown] {
            let encoded = try JSONEncoder().encode([action])
            let decoded = try JSONDecoder().decode([ButtonAction].self, from: encoded)
            #expect(String(data: encoded, encoding: .utf8) == "[\"\(action.rawValue)\"]")
            #expect(decoded == [action])
        }

        let suiteName = "RemoteButtonsTests.scrollActions.\(UUID().uuidString)"
        let defaults = try #require(TestUserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }
        AppSettings(defaults: defaults).setAction(.scrollUp, for: .up)
        AppSettings(defaults: defaults).setAction(.scrollDown, for: .down)
        #expect(AppSettings(defaults: defaults).action(for: .up) == .scrollUp)
        #expect(AppSettings(defaults: defaults).action(for: .down) == .scrollDown)
    }

    @Test func scrollActionsPostLineWheelTicksInsteadOfArrowKeys() {
        var scrolled: [Int32] = []
        var posted: [(CGKeyCode, CGEventFlags)] = []

        #expect(KeyboardInjector.send(
            .scrollUp,
            accessibilityTrusted: { true },
            keyPoster: { code, flags in
                posted.append((code, flags))
                return true
            },
            scrollPoster: { scrolled.append($0) }
        ))
        // 按上键看到更早的消息：正的行数把内容滚回对话开头。
        #expect(scrolled == [KeyboardInjector.scrollLineCount])
        #expect(posted.isEmpty)

        scrolled.removeAll()
        #expect(KeyboardInjector.send(
            .scrollDown,
            accessibilityTrusted: { true },
            keyPoster: { code, flags in
                posted.append((code, flags))
                return true
            },
            scrollPoster: { scrolled.append($0) }
        ))
        #expect(scrolled == [-KeyboardInjector.scrollLineCount])
        #expect(posted.isEmpty)

        scrolled.removeAll()
        #expect(!KeyboardInjector.send(
            .scrollUp,
            accessibilityTrusted: { false },
            scrollPoster: { scrolled.append($0) }
        ))
        #expect(scrolled.isEmpty)
    }

    @Test func pageActionsPassFullAndHalfSteps() {
        var calls: [String] = []
        let poster: (ScrollPageDirection, ScrollPageStep) -> ScrollPageOutcome = { direction, step in
            calls.append("\(direction)-\(step.logName)")
            return .scrolledByPixelWheel
        }

        for action in [ButtonAction.pageUp, .pageDown, .pageUpHalf, .pageDownHalf] {
            #expect(KeyboardInjector.send(
                action,
                accessibilityTrusted: { true },
                scrollPagePoster: poster
            ))
        }
        #expect(calls == ["up-full", "down-full", "up-half", "down-half"])
    }

    @Test func scrollEventsAimAtTheFrontmostWindowAndFallBackToTheCursor() {
        let cursor = CGPoint(x: 12, y: 34)
        #expect(KeyboardInjector.scrollTargetLocation(
            windowFrame: CGRect(x: 100, y: 200, width: 800, height: 600),
            mouseLocation: cursor
        ) == CGPoint(x: 500, y: 500))
        #expect(KeyboardInjector.scrollTargetLocation(
            windowFrame: nil,
            mouseLocation: cursor
        ) == cursor)
        #expect(KeyboardInjector.scrollTargetLocation(
            windowFrame: CGRect(x: 10, y: 10, width: 0, height: 0),
            mouseLocation: cursor
        ) == cursor)
    }

    @Test func frontmostWindowLookupPicksTheLargestOrdinaryWindowOfThatProcess() {
        func entry(
            processIdentifier: pid_t,
            layer: Int,
            bounds: CGRect
        ) -> [String: Any] {
            [
                kCGWindowOwnerPID as String: NSNumber(value: processIdentifier),
                kCGWindowLayer as String: NSNumber(value: layer),
                kCGWindowBounds as String: [
                    "X": bounds.origin.x,
                    "Y": bounds.origin.y,
                    "Width": bounds.width,
                    "Height": bounds.height,
                ] as NSDictionary,
            ]
        }

        let windowInfo: [[String: Any]] = [
            entry(
                processIdentifier: 501,
                layer: 0,
                bounds: CGRect(x: 0, y: 0, width: 400, height: 300)
            ),
            entry(
                processIdentifier: 501,
                layer: 0,
                bounds: CGRect(x: 100, y: 50, width: 1_200, height: 800)
            ),
            entry(
                processIdentifier: 501,
                layer: 25,
                bounds: CGRect(x: 0, y: 0, width: 2_000, height: 2_000)
            ),
            entry(
                processIdentifier: 777,
                layer: 0,
                bounds: CGRect(x: 0, y: 0, width: 1_600, height: 1_200)
            ),
            entry(
                processIdentifier: 501,
                layer: 0,
                bounds: CGRect(x: 0, y: 0, width: 0, height: 800)
            ),
        ]

        #expect(KeyboardInjector.frontmostWindowFrame(
            windowInfo: windowInfo,
            processIdentifier: 501
        ) == CGRect(x: 100, y: 50, width: 1_200, height: 800))
        #expect(KeyboardInjector.frontmostWindowFrame(
            windowInfo: windowInfo,
            processIdentifier: 999
        ) == nil)
        #expect(KeyboardInjector.frontmostWindowFrame(
            windowInfo: [],
            processIdentifier: 501
        ) == nil)
        #expect(KeyboardInjector.ordinaryWindowCount(
            windowInfo: windowInfo,
            processIdentifier: 501
        ) == 2)
        #expect(KeyboardInjector.ordinaryWindowCount(
            windowInfo: windowInfo,
            processIdentifier: 999
        ) == 0)
    }

    @Test func appVisibilityRequiresActiveNonhiddenProcessAndOnscreenWindow() {
        let visible = KeyboardInjector.ApplicationVisibilitySnapshot(
            bundleIdentifier: "com.example.visible",
            processActive: true,
            processHidden: false,
            processTerminated: false,
            activationPolicy: "regular",
            ordinaryWindowCount: 2,
            onscreenWindowCount: 1
        )
        #expect(visible.hasVisibleWindow == true)
        #expect(visible.isUserVisible == true)

        let hidden = KeyboardInjector.ApplicationVisibilitySnapshot(
            bundleIdentifier: "com.example.hidden",
            processActive: true,
            processHidden: true,
            processTerminated: false,
            activationPolicy: "regular",
            ordinaryWindowCount: 1,
            onscreenWindowCount: 1
        )
        #expect(hidden.hasVisibleWindow == true)
        #expect(hidden.isUserVisible == false)

        let noWindow = KeyboardInjector.ApplicationVisibilitySnapshot(
            bundleIdentifier: "com.example.no-window",
            processActive: true,
            processHidden: false,
            processTerminated: false,
            activationPolicy: "regular",
            ordinaryWindowCount: 1,
            onscreenWindowCount: 0
        )
        #expect(noWindow.hasVisibleWindow == false)
        #expect(noWindow.isUserVisible == false)
    }

    @Test func siriAppSwitcherDiagnosticsAreCorrelatedAndPrivacySafe() throws {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let modelSource = try String(
            contentsOf: root.appendingPathComponent("Sources/RemoteMic/BridgeAppModel.swift"),
            encoding: .utf8
        )
        let injectorSource = try String(
            contentsOf: root.appendingPathComponent("Sources/RemoteMic/KeyboardInjector.swift"),
            encoding: .utf8
        )

        #expect(HIDRemoteTiming.appSwitcherVisibilityProbeMilliseconds == [0, 150, 500, 1_000])
        #expect(modelSource.contains("beginAppleRemoteAppSwitcherDiagnostics()"))
        #expect(modelSource.contains("operation_id=\\(appleRemoteAppSwitcherOperationLabel)"))
        #expect(modelSource.contains("touch_navigation_steps="))
        #expect(modelSource.contains("button_confirmation_count="))
        #expect(modelSource.contains("phase=visibility_probe"))
        #expect(modelSource.contains("phase=terminal terminal_result="))
        #expect(modelSource.contains("diagnostic_boundary=window_content_unavailable"))
        #expect(injectorSource.contains("applicationVisibilitySnapshot("))
        #expect(!injectorSource.contains("kCGWindowName"))
    }

    @Test func hidReportsRouteOnlyToTheirActivePhysicalRemote() {
        #expect(HIDRemoteMonitor.acceptsReport(
            reportingFingerprint: "remote-a",
            activeFingerprint: "remote-a"
        ))
        #expect(!HIDRemoteMonitor.acceptsReport(
            reportingFingerprint: "remote-a",
            activeFingerprint: "remote-b"
        ))
        #expect(!HIDRemoteMonitor.acceptsReport(
            reportingFingerprint: nil,
            activeFingerprint: "remote-a"
        ))
    }

    @Test func partiallySuppressedHIDOnlyAcceptsSafeDeviceLocations() {
        #expect(HIDRemoteMonitor.isLocationAllowed(
            locationID: 202,
            allowedLocationIDs: Set([202])
        ))
        #expect(!HIDRemoteMonitor.isLocationAllowed(
            locationID: 101,
            allowedLocationIDs: Set([202])
        ))
        #expect(!HIDRemoteMonitor.isLocationAllowed(
            locationID: nil,
            allowedLocationIDs: Set([202])
        ))
        #expect(HIDRemoteMonitor.isLocationAllowed(
            locationID: nil,
            allowedLocationIDs: nil
        ))
    }

    @Test func rawHardwareRepeatStaysLatchedUntilAStableRelease() throws {
        let suiteName = "RemoteButtonsTests.rawHardwareRepeat.\(UUID().uuidString)"
        let defaults = try #require(TestUserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let monitor = HIDRemoteMonitor(settings: AppSettings(defaults: defaults))

        let otherApp = PresetApplication.codex.bundleIdentifier
        #expect(monitor.shouldAcceptRawPress(
            button: .up,
            action: .customShortcut,
            frontmostBundleIdentifier: otherApp
        ))
        #expect(!monitor.shouldAcceptRawPress(
            button: .up,
            action: .customShortcut,
            frontmostBundleIdentifier: otherApp
        ))
        monitor.finishNonRepeatablePress(.up)
        #expect(monitor.shouldAcceptRawPress(
            button: .up,
            action: .customShortcut,
            frontmostBundleIdentifier: otherApp
        ))
        #expect(monitor.shouldAcceptRawPress(
            button: .up,
            action: .arrowUp,
            frontmostBundleIdentifier: otherApp
        ))
        #expect(monitor.shouldAcceptRawPress(
            button: .up,
            action: .arrowUp,
            frontmostBundleIdentifier: otherApp
        ))
    }

    @Test func mappingResetWhileVolumeKeyIsHeldDoesNotLeaveRepeatRunning() throws {
        let suiteName = "RemoteButtonsTests.volumeResetRepeat.\(UUID().uuidString)"
        let defaults = try #require(TestUserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let settings = AppSettings(defaults: defaults)
        settings.customMappingEnabled = true
        settings.setHoldMode(.repeatSingle, for: .volumeUp)
        let profileID = try #require(settings.selectedRemoteProfileID)
        var performedActions: [ButtonAction] = []
        let scheduler = RemoteButtonsTestScheduler()
        let monitor = HIDRemoteMonitor(
            settings: settings,
            profileID: profileID,
            ownsEventSuppressor: false,
            scheduler: scheduler,
            runtimePermissions: { true },
            actionPerformer: { _, _, configured in
                performedActions.append(configured.action)
                return true
            },
            frontmostBundleIdentifier: { "com.example.other" },
            diagnosticLogger: { _ in }
        )
        // 模拟按下音量键时设备档案切换导致的映射重载。修复前这里会清空
        // activeUsages，松键不再被识别，repeatSingle 会永久运行。
        monitor.onButtonPressed = { _, _, _ in
            monitor.cancelMappingInteractions()
            return (profileID, true)
        }
        #expect(monitor.connectSimulatedDevice(fingerprint: "volume-reset", profileID: profileID))
        let press = Data([0x80, 0, 0, 0, 0, 0])
        let release = Data(repeating: 0, count: press.count)

        monitor.handleSimulatedReport(reportID: 1, data: press)
        scheduler.advance(toMilliseconds: 500)
        let actionsBeforeRelease = performedActions.count
        #expect(actionsBeforeRelease >= 2)

        monitor.handleSimulatedReport(reportID: 1, data: release)
        scheduler.advance(toMilliseconds: 1_500)
        #expect(performedActions.count == actionsBeforeRelease)
    }

    @Test func physicalPressWhoseReleaseNeverArrivesIsClearedByDeviceRemoval() throws {
        // `cancelMappingInteractions` 保留物理边沿，等松键来收尾。松键永远不到达时
        // （遥控器关机、蓝牙断开、电池拔出），保留的边沿必须由设备移除 / stop 的完整重置
        // 清掉；否则 activeUsages 永久非空，重复计时器和下一次按下都会被这条陈旧状态影响。
        let suiteName = "RemoteButtonsTests.noReleaseCleanup.\(UUID().uuidString)"
        let defaults = try #require(TestUserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let settings = AppSettings(defaults: defaults)
        settings.customMappingEnabled = true
        settings.setHoldMode(.repeatSingle, for: .volumeUp)
        let profileID = try #require(settings.selectedRemoteProfileID)
        var performedActions: [ButtonAction] = []
        var activeButtonSnapshots: [Set<RemoteButton>] = []
        let scheduler = RemoteButtonsTestScheduler()
        let monitor = HIDRemoteMonitor(
            settings: settings,
            profileID: profileID,
            ownsEventSuppressor: false,
            scheduler: scheduler,
            runtimePermissions: { true },
            actionPerformer: { _, _, configured in
                performedActions.append(configured.action)
                return true
            },
            frontmostBundleIdentifier: { "com.example.other" },
            diagnosticLogger: { _ in }
        )
        monitor.onActiveButtons = { _, buttons in activeButtonSnapshots.append(buttons) }
        monitor.onButtonPressed = { _, _, _ in
            monitor.cancelMappingInteractions()
            return (profileID, true)
        }
        #expect(monitor.connectSimulatedDevice(fingerprint: "no-release", profileID: profileID))
        let press = Data([0x80, 0, 0, 0, 0, 0])

        monitor.handleSimulatedReport(reportID: 1, data: press)
        scheduler.advance(toMilliseconds: 500)
        let actionsWhileHeld = performedActions.count
        #expect(actionsWhileHeld >= 2)

        // 松键没有到达，设备直接消失。
        monitor.disconnectSimulatedDevice()
        #expect(activeButtonSnapshots.last == [])
        let actionsAfterRemoval = performedActions.count
        scheduler.advance(toMilliseconds: 2_000)
        #expect(performedActions.count == actionsAfterRemoval)

        // 重新连接后按下仍要生效，证明陈旧边沿没有留下来。
        #expect(monitor.connectSimulatedDevice(fingerprint: "no-release", profileID: profileID))
        monitor.handleSimulatedReport(reportID: 1, data: press)
        scheduler.advance(toMilliseconds: 2_400)
        #expect(performedActions.count > actionsAfterRemoval)
    }

    @Test func stableReleaseDiagnosticsSeparateDeviceBounceFromSwallowedPress() throws {
        final class Clock {
            var milliseconds: UInt64 = 0
        }

        let suiteName = "RemoteButtonsTests.stableReleaseTiming.\(UUID().uuidString)"
        let defaults = try #require(TestUserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let settings = AppSettings(defaults: defaults)
        settings.customMappingEnabled = true
        // A shortcut-only binding must carry recorded keys; an empty one is "not set".
        settings.setAction(.customShortcut, for: .home)
        settings.setShortcut(
            CustomKeyboardShortcut(keyCode: 36, modifierFlags: [.command], keyLabel: "Return"),
            for: .home
        )
        let profileID = try #require(settings.selectedRemoteProfileID)
        let clock = Clock()
        var diagnostics: [String] = []
        var performedActions: [ButtonAction] = []
        let monitor = HIDRemoteMonitor(
            settings: settings,
            profileID: profileID,
            ownsEventSuppressor: false,
            runtimePermissions: { true },
            actionPerformer: { _, _, configured in
                performedActions.append(configured.action)
                return true
            },
            diagnosticLogger: { diagnostics.append($0) },
            monotonicNow: { clock.milliseconds * 1_000_000 }
        )
        #expect(monitor.connectSimulatedDevice(fingerprint: "stable-release", profileID: profileID))

        // 主页键（usage 0x4A）：按住 412ms，松开 108ms 后再按一次又被松开 10ms。
        let press = Data([0x4A, 0, 0, 0, 0, 0])
        let release = Data(repeating: 0, count: press.count)
        monitor.handleSimulatedReport(reportID: 1, data: press)
        clock.milliseconds = 412
        monitor.handleSimulatedReport(reportID: 1, data: release)
        clock.milliseconds = 520
        monitor.handleSimulatedReport(reportID: 1, data: press)
        clock.milliseconds = 530
        monitor.handleSimulatedReport(reportID: 1, data: release)

        let edges = diagnostics.filter { $0.contains("HID EDGE") }
        #expect(edges.count == 4)
        #expect(edges[0].contains("pressed=home"))
        #expect(!edges[0].contains("since_release_ms"))
        #expect(edges[1].contains("hold_ms=home:412"))
        #expect(edges[2].contains("since_release_ms=home:108"))
        #expect(edges[3].contains("hold_ms=home:10"))

        #expect(diagnostics.contains {
            $0.contains("HID PRESS rejected button=home") &&
                $0.contains("since_release_ms=108") &&
                $0.contains("latch_remaining_ms=492")
        })
        #expect(performedActions == [.customShortcut])
    }

    @Test func runtimeButtonCarriesTheReportTimestampNotTheProcessingTime() throws {
        final class Clock {
            var milliseconds: UInt64 = 0
        }

        let suiteName = "RemoteButtonsTests.reportTimestamp.\(UUID().uuidString)"
        let defaults = try #require(TestUserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let settings = AppSettings(defaults: defaults)
        settings.customMappingEnabled = true
        let profileID = try #require(settings.selectedRemoteProfileID)
        let clock = Clock()
        var received: [(RemoteButton, RemoteButtonPhase, Int)] = []
        let monitor = HIDRemoteMonitor(
            settings: settings,
            profileID: profileID,
            ownsEventSuppressor: false,
            runtimePermissions: { true },
            actionPerformer: { _, _, _ in true },
            diagnosticLogger: { _ in },
            monotonicNow: { clock.milliseconds * 1_000_000 }
        )
        monitor.onRuntimeButton = { _, button, phase, milliseconds in
            received.append((button, phase, milliseconds))
            return true
        }
        #expect(monitor.connectSimulatedDevice(fingerprint: "report-timestamp", profileID: profileID))

        let press = Data([UInt8(RemoteButton.ok.hidUsage), 0, 0, 0, 0, 0])
        let release = Data(repeating: 0, count: press.count)
        monitor.handleSimulatedReport(
            reportID: 1,
            data: press,
            timestampNanoseconds: 5_000 * 1_000_000
        )
        // 主线程被界面更新占住 4 秒，松手报告晚到这里才被处理。
        clock.milliseconds = 9_000
        monitor.handleSimulatedReport(
            reportID: 1,
            data: release,
            timestampNanoseconds: 5_284 * 1_000_000
        )

        #expect(received.count == 2)
        #expect(received[0].2 == 5_000)
        // 必须是报告到达的 5 284 ms，不是处理时刻的 9 000 ms。
        #expect(received[1].2 == 5_284)
    }

    @Test func hidReportClockConvertsMachTicksToUptimeNanoseconds() {
        // 无论 timebase 是多少，零时刻都必须落在零，且换算单调不减。
        #expect(HIDReportClock.uptimeNanoseconds(fromMachTime: 0) == 0)
        #expect(HIDReportClock.milliseconds(fromUptimeNanoseconds: 5_284_000_000) == 5_284)
    }

    @Test func rapidPressOptInLetsNonRepeatableActionsFireOnEveryRawPress() throws {
        let suiteName = "RemoteButtonsTests.rapidPress.\(UUID().uuidString)"
        let defaults = try #require(TestUserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let monitor = HIDRemoteMonitor(settings: AppSettings(defaults: defaults))
        let otherApp = PresetApplication.codex.bundleIdentifier

        #expect(monitor.shouldAcceptRawPress(
            button: .volumeDown,
            action: .customShortcut,
            allowsRapidPress: false,
            frontmostBundleIdentifier: otherApp
        ))
        #expect(!monitor.shouldAcceptRawPress(
            button: .volumeDown,
            action: .customShortcut,
            allowsRapidPress: false,
            frontmostBundleIdentifier: otherApp
        ))

        for _ in 0..<5 {
            #expect(monitor.shouldAcceptRawPress(
                button: .volumeDown,
                action: .customShortcut,
                allowsRapidPress: true,
                frontmostBundleIdentifier: otherApp
            ))
        }

        #expect(monitor.shouldAcceptRawPress(
            button: .up,
            action: .customShortcut,
            allowsRapidPress: false,
            frontmostBundleIdentifier: otherApp
        ))
        #expect(!monitor.shouldAcceptRawPress(
            button: .up,
            action: .customShortcut,
            allowsRapidPress: false,
            frontmostBundleIdentifier: otherApp
        ))
        #expect(monitor.shouldAcceptRawPress(
            button: .up,
            action: .customShortcut,
            allowsRapidPress: true,
            frontmostBundleIdentifier: otherApp
        ))

        #expect(monitor.shouldAcceptRawPress(
            button: .volumeDown,
            action: .commandQuit,
            allowsRapidPress: false,
            frontmostBundleIdentifier: otherApp
        ))
        #expect(!monitor.shouldAcceptRawPress(
            button: .volumeDown,
            action: .commandQuit,
            allowsRapidPress: false,
            frontmostBundleIdentifier: otherApp
        ))
    }

    @Test func rapidPressOptInDefaultsOffAndPersistsWithMappings() throws {
        let suiteName = "RemoteButtonsTests.rapidPressSettings.\(UUID().uuidString)"
        let defaults = try #require(TestUserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let settings = AppSettings(defaults: defaults)
        #expect(!settings.allowsRapidPress(for: .volumeDown))
        #expect(settings.buttonRapidPressEnabled.isEmpty)

        settings.setAllowsRapidPress(true, for: .volumeDown)
        #expect(settings.allowsRapidPress(for: .volumeDown))
        #expect(!settings.allowsRapidPress(for: .up))
        #expect(AppSettings(defaults: defaults).allowsRapidPress(for: .volumeDown))

        let mappings = try #require(settings.selectedRemoteProfile?.mappings)
        #expect(mappings.buttonRapidPressEnabled?["volume_down"] == true)
        #expect(mappings.parsedButtonRapidPressEnabled[.volumeDown] == true)

        settings.setAllowsRapidPress(false, for: .volumeDown)
        #expect(!settings.allowsRapidPress(for: .volumeDown))
        #expect(settings.selectedRemoteProfile?.mappings.buttonRapidPressEnabled == nil)
        #expect(!AppSettings(defaults: defaults).allowsRapidPress(for: .volumeDown))

        settings.setAllowsRapidPress(true, for: .volumeDown)
        settings.resetBindings()
        #expect(!settings.allowsRapidPress(for: .volumeDown))
    }

    @Test func rapidPressOptInTravelsWithExportedConfigurationAndToleratesOlderFiles() throws {
        let sourceSuiteName = "RemoteButtonsTests.rapidPressExport.\(UUID().uuidString)"
        let sourceDefaults = try #require(TestUserDefaults(suiteName: sourceSuiteName))
        defer { sourceDefaults.removePersistentDomain(forName: sourceSuiteName) }
        let source = AppSettings(defaults: sourceDefaults)
        source.setAllowsRapidPress(true, for: .volumeDown)
        let exported = try source.exportedConfigurationData()

        let targetSuiteName = "RemoteButtonsTests.rapidPressImport.\(UUID().uuidString)"
        let targetDefaults = try #require(TestUserDefaults(suiteName: targetSuiteName))
        defer { targetDefaults.removePersistentDomain(forName: targetSuiteName) }
        let target = AppSettings(defaults: targetDefaults)
        try target.importConfiguration(from: exported)
        #expect(target.allowsRapidPress(for: .volumeDown))
        #expect(!target.allowsRapidPress(for: .up))

        var legacyObject = try #require(
            JSONSerialization.jsonObject(with: exported) as? [String: Any]
        )
        legacyObject.removeValue(forKey: "buttonRapidPressEnabled")
        try target.importConfiguration(
            from: try JSONSerialization.data(withJSONObject: legacyObject)
        )
        #expect(!target.allowsRapidPress(for: .volumeDown))
    }

    @Test func navigationRepeatStopsOnlyWhileRemoteMicIsFrontmost() throws {
        let remoteMic = PresetApplication.remoteMic.bundleIdentifier
        for action in [
            ButtonAction.arrowUp, .arrowDown, .arrowLeft, .arrowRight,
        ] {
            #expect(!HIDRemoteMonitor.shouldRepeat(
                action: action,
                frontmostBundleIdentifier: remoteMic
            ))
            #expect(HIDRemoteMonitor.shouldRepeat(
                action: action,
                frontmostBundleIdentifier: PresetApplication.codex.bundleIdentifier
            ))
        }
        #expect(HIDRemoteMonitor.shouldRepeat(
            action: .volumeDown,
            frontmostBundleIdentifier: remoteMic
        ))

        #expect(HIDRemoteMonitor.shouldRepeat(action: .deleteBackward,
            frontmostBundleIdentifier: remoteMic))
        for configured in [
            ConfiguredButtonAction(action: .deleteBackward, shortcut: nil),
            ConfiguredButtonAction(action: .customShortcut,
                shortcut: CustomKeyboardShortcut(keyCode: 51, modifierFlags: [], keyLabel: "Delete")),
        ] {
            #expect(HIDRemoteMonitor.shouldRepeat(configured: configured,
                frontmostBundleIdentifier: remoteMic))
        }

        let suiteName = "RemoteButtonsTests.frontmostRepeat.\(UUID().uuidString)"
        let defaults = try #require(TestUserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let monitor = HIDRemoteMonitor(settings: AppSettings(defaults: defaults))
        #expect(monitor.shouldAcceptRawPress(
            button: .left,
            action: .arrowLeft,
            frontmostBundleIdentifier: remoteMic
        ))
        #expect(!monitor.shouldAcceptRawPress(
            button: .left,
            action: .arrowLeft,
            frontmostBundleIdentifier: remoteMic
        ))
    }

    @Test func continuousRecordingIsInternalAndNeverRepeats() {
        #expect(ButtonAction.toggleLongRecording.isAppInternal)
        #expect(!ButtonAction.toggleLongRecording.allowsRepeat)
        #expect(!ButtonAction.escape.isAppInternal)
        #expect(!ButtonAction.toggleLongRecording.isEnabled(
            experimentalContinuousRecordingEnabled: false
        ))
        #expect(ButtonAction.toggleLongRecording.isEnabled(
            experimentalContinuousRecordingEnabled: true
        ))
    }

    @Test func pickerRequiresContinuousRecordingExperimentButPreservesLegacySelection() {
        let installed = Set<String>()
        let disabled = ButtonAction.pickerActions(
            installedBundleIdentifiers: installed,
            current: .escape,
            experimentalContinuousRecordingEnabled: false
        )
        #expect(!disabled.contains(.toggleLongRecording))

        let enabled = ButtonAction.pickerActions(
            installedBundleIdentifiers: installed,
            current: .escape,
            experimentalContinuousRecordingEnabled: true
        )
        #expect(enabled.contains(.toggleLongRecording))

        let legacySelection = ButtonAction.pickerActions(
            installedBundleIdentifiers: installed,
            current: .toggleLongRecording,
            experimentalContinuousRecordingEnabled: false
        )
        #expect(legacySelection.contains(.toggleLongRecording))
    }

    @Test func buttonActionsKeepRawValueCodableCompatibility() throws {
        let legacy = try JSONDecoder().decode(ButtonAction.self, from: Data(#""appSwitcher""#.utf8))
        #expect(legacy == .appSwitcher)

        let custom = try JSONDecoder().decode(ButtonAction.self, from: Data(#""customShortcut""#.utf8))
        #expect(custom == .customShortcut)

        for action in ButtonAction.allCases {
            let encoded = try JSONEncoder().encode(action)
            #expect(try JSONDecoder().decode(ButtonAction.self, from: encoded) == action)
        }

        let legacyConfigured = try JSONDecoder().decode(
            ConfiguredButtonAction.self,
            from: Data(#"{"action":"openCodex","shortcut":null}"#.utf8)
        )
        #expect(legacyConfigured.applicationProfileID == nil)
    }

    @Test func customShortcutNormalizesDisplaysAndConvertsModifiers() throws {
        let localization = LocalizationStore(settings: AppSettings(defaults: .standard))
        let shortcut = CustomKeyboardShortcut(
            keyCode: 40,
            modifierFlags: [.capsLock, .shift, .command],
            keyLabel: "K"
        )

        #expect(shortcut.displayName(using: localization) == "⇧⌘K")
        #expect(shortcut.modifierFlags == [.shift, .command])
        #expect(shortcut.cgEventFlags == [.maskShift, .maskCommand])
        #expect(try JSONDecoder().decode(
            CustomKeyboardShortcut.self,
            from: JSONEncoder().encode(shortcut)
        ) == shortcut)
    }

    @Test func buttonMappingUsesCompactShortcutSymbolsWithFullTooltipNames() {
        let localization = LocalizationStore(
            settings: AppSettings(defaults: .standard),
            resourceBundle: RemoteMicResourceBundle.mainOrDevelopment
        )
        localization.select(.english)

        #expect(ButtonAction.commandRedo.visualDisplayName(using: localization) == "⇧⌘Z")
        #expect(ButtonAction.commandRedo.detailedDisplayName(using: localization) == "Shift + Command + Z")
        #expect(ButtonAction.commandDelete.visualDisplayName(using: localization) == "⌘⌫")
        #expect(ButtonAction.commandDelete.detailedDisplayName(using: localization) == "Command + Delete")
        #expect(ButtonAction.arrowLeft.visualDisplayName(using: localization) == "←")
        #expect(ButtonAction.arrowLeft.detailedDisplayName(using: localization) == "Left")
        #expect(ButtonAction.volumeUp.visualDisplayName(using: localization) == "Volume Up")
        #expect(ButtonAction.commandMinimize.visualDisplayName(using: localization) == "⌘M")
        #expect(ButtonAction.commandMinimize.detailedDisplayName(using: localization) == "Command + M")
        #expect(ButtonAction.toggleFullScreen.visualDisplayName(using: localization) == "⌃⌘F")
        #expect(ButtonAction.commandNewTab.visualDisplayName(using: localization) == "⌘T")
        #expect(ButtonAction.commandPreviousTab.visualDisplayName(using: localization) == "⇧⌘[")
        #expect(ButtonAction.commandNextTab.visualDisplayName(using: localization) == "⇧⌘]")
        #expect(ButtonAction.commandNextWindow.visualDisplayName(using: localization) == "⌘`")
        #expect(ButtonAction.commandHide.visualDisplayName(using: localization) == "⌘H")
        #expect(ButtonAction.commandNew.visualDisplayName(using: localization) == "⌘N")
        #expect(ButtonAction.missionControl.visualDisplayName(using: localization) == "⌃↑")
        #expect(ButtonAction.applicationWindows.visualDisplayName(using: localization) == "⌃↓")
        #expect(ButtonAction.spaceLeft.visualDisplayName(using: localization) == "⌃←")
        #expect(ButtonAction.spaceRight.visualDisplayName(using: localization) == "⌃→")
        #expect(ButtonAction.lockScreen.visualDisplayName(using: localization) == "⌃⌘Q")
        #expect(ButtonAction.screenshot.visualDisplayName(using: localization) == "⇧⌘3")
        #expect(ButtonAction.toggleDarkMode.visualDisplayName(using: localization) == "Toggle Dark Mode")
        #expect(ButtonAction.toggleDarkMode.detailedDisplayName(using: localization) == "Toggle Dark Mode")

        #expect(ButtonAction.commandCopy.mappingShortcutHint(using: localization) == "⌘C")
        #expect(ButtonAction.commandRedo.mappingShortcutHint(using: localization) == "⇧⌘Z")
        #expect(ButtonAction.commandDelete.mappingShortcutHint(using: localization) == "⌘⌫")
        #expect(ButtonAction.commandNextWindow.mappingShortcutHint(using: localization) == "⌘`")
        #expect(ButtonAction.missionControl.mappingShortcutHint(using: localization) == "⌃↑")
        #expect(ButtonAction.screenshot.mappingShortcutHint(using: localization) == "⇧⌘3")
        for action in [
            ButtonAction.escape, .returnKey, .commandReturn, .shiftReturn,
            .arrowUp, .arrowDown, .arrowLeft, .arrowRight, .deleteBackward,
            .showDesktop, .appSwitcher, .scrollUp, .contextMenu, .volumeUp,
            .toggleDarkMode,
        ] {
            #expect(action.mappingShortcutHint(using: localization) == nil)
        }
    }

    @Test func customShortcutPreservesRightCommandDeviceSide() {
        let localization = LocalizationStore(
            settings: AppSettings(defaults: .standard),
            resourceBundle: RemoteMicResourceBundle.mainOrDevelopment
        )
        localization.select(.english)
        let rightCommandMask = NSEvent.ModifierFlags(rawValue: 0x10)
        let shortcut = CustomKeyboardShortcut(
            keyCode: 43,
            modifierFlags: [.command, rightCommandMask],
            keyLabel: ","
        )

        #expect(shortcut.modifierFlags.contains(.command))
        #expect(shortcut.modifierFlags.contains(rightCommandMask))
        #expect(shortcut.cgEventFlags.contains(.maskCommand))
        #expect(shortcut.cgEventFlags.contains(CGEventFlags(rawValue: 0x10)))
        #expect(shortcut.visualDisplayName(using: localization) == "R⌘,")
        #expect(shortcut.detailedDisplayName(using: localization) == "R Command + ,")
    }

    @Test func customShortcutUsesIconDisplayAndFullTooltipNames() {
        let localization = LocalizationStore(settings: AppSettings(defaults: .standard))
        localization.select(.english)

        let shortcut = CustomKeyboardShortcut(
            keyCode: 123,
            modifierFlags: [.control, .option, .shift, .command],
            keyLabel: "←"
        )

        #expect(shortcut.visualDisplayName(using: localization) == "⌃⌥⇧⌘←")
        #expect(shortcut.detailedDisplayName(using: localization) == [
            localization.text("shortcut.modifier.control"),
            localization.text("shortcut.modifier.option"),
            localization.text("shortcut.modifier.shift"),
            localization.text("shortcut.modifier.command"),
            localization.text("keyboard.key.left"),
        ].joined(separator: " + "))

        let specialKeys: [(UInt16, String, String, String)] = [
            (36, "Return", "⏎", "keyboard.key.return"),
            (48, "Tab", "⇥", "keyboard.key.tab"),
            (51, "⌫", "⌫", "keyboard.key.delete"),
            (123, "←", "←", "keyboard.key.left"),
        ]
        for (keyCode, keyLabel, visual, detailedKey) in specialKeys {
            let value = CustomKeyboardShortcut(
                keyCode: keyCode,
                modifierFlags: [],
                keyLabel: keyLabel
            )
            #expect(value.visualDisplayName(using: localization) == visual)
            #expect(value.detailedDisplayName(using: localization) == localization.text(detailedKey))
        }
    }

    @Test func arrowShortcutIgnoresSystemFunctionMarkerWhenRecordedOrLoaded() throws {
        let event = try #require(CGEvent(
            keyboardEventSource: CGEventSource(stateID: .hidSystemState),
            virtualKey: 123,
            keyDown: true
        ))
        event.flags = [.maskCommand, .maskSecondaryFn]
        let recorded = try #require(NSEvent(cgEvent: event))
        let shortcut = CustomKeyboardShortcut(event: recorded)

        #expect(shortcut.modifierFlags == .command)
        #expect(shortcut.cgEventFlags == .maskCommand)

        let legacy = CustomKeyboardShortcut(
            keyCode: 123,
            modifierFlags: [.command, .function],
            keyLabel: "←"
        )
        #expect(legacy.modifierFlags == .command)
        #expect(legacy.cgEventFlags == .maskCommand)
    }

    @Test func extendedNavigationShortcutsIgnoreSystemFunctionMarkerWhenRecordedLoadedOrSent() throws {
        let suiteName = "navigation-shortcut-pseudo-fn-\(UUID().uuidString)"
        let defaults = try #require(TestUserDefaults(suiteName: suiteName))
        defer { TestUserDefaults.cleanupForTesting(suiteName) }
        let localization = LocalizationStore(
            settings: AppSettings(defaults: defaults),
            resourceBundle: RemoteMicResourceBundle.mainOrDevelopment
        )
        localization.select(.english)
        let cases: [(UInt16, String)] = [
            (114, "Help"),
            (115, "Home"),
            (116, "Page Up"),
            (117, "⌦"),
            (119, "End"),
            (121, "Page Down"),
        ]

        for (keyCode, keyLabel) in cases {
            let bareEvent = try #require(CGEvent(
                keyboardEventSource: CGEventSource(stateID: .hidSystemState),
                virtualKey: keyCode,
                keyDown: true
            ))
            bareEvent.flags = [.maskSecondaryFn]
            let recordedBare = CustomKeyboardShortcut(event: try #require(NSEvent(cgEvent: bareEvent)))
            #expect(recordedBare.keyCode == keyCode)
            #expect(recordedBare.modifierFlags.isEmpty)
            #expect(recordedBare.cgEventFlags.isEmpty)
            #expect(!recordedBare.visualDisplayName(using: localization).hasPrefix("fn "))

            let commandEvent = try #require(CGEvent(
                keyboardEventSource: CGEventSource(stateID: .hidSystemState),
                virtualKey: keyCode,
                keyDown: true
            ))
            commandEvent.flags = [.maskCommand, .maskSecondaryFn]
            let recordedCommand = CustomKeyboardShortcut(event: try #require(NSEvent(cgEvent: commandEvent)))
            #expect(recordedCommand.modifierFlags == .command)
            #expect(recordedCommand.cgEventFlags == .maskCommand)

            let legacyJSON = """
            {"keyCode":\(keyCode),"modifierFlagsRawValue":\(NSEvent.ModifierFlags.function.rawValue),"keyLabel":"\(keyLabel)"}
            """
            let legacy = try JSONDecoder().decode(
                CustomKeyboardShortcut.self,
                from: Data(legacyJSON.utf8)
            )
            #expect(legacy.modifierFlags.isEmpty)
            #expect(legacy.cgEventFlags.isEmpty)
            #expect(!legacy.visualDisplayName(using: localization).hasPrefix("fn "))

            var postedEvents: [(CGEventType, CGKeyCode, CGEventFlags)] = []
            #expect(KeyboardInjector.send(
                .customShortcut,
                shortcut: legacy,
                accessibilityTrusted: { true },
                keyPoster: { _, _ in Issue.record("Expected shared shortcut transaction") },
                shortcutEventPoster: { event in
                    postedEvents.append((
                        event.type,
                        CGKeyCode(event.getIntegerValueField(.keyboardEventKeycode)),
                        event.flags
                    ))
                    return true
                },
                shortcutHardwareFlags: { [] }
            ))
            #expect(postedEvents.count == 2)
            #expect(postedEvents.allSatisfy { $0.1 == keyCode })
            #expect(postedEvents.allSatisfy { !$0.2.contains(.maskSecondaryFn) })
        }
    }

    @Test func shortcutPresetsAndStandardKeyboardExposeReservedAndUnpressableChoices() throws {
        let spotlight = KeyboardShortcutPreset.spotlight.shortcut
        #expect(spotlight.keyCode == 49)
        #expect(spotlight.modifierFlags == .command)

        let forceQuit = KeyboardShortcutPreset.forceQuit.shortcut
        #expect(forceQuit.keyCode == 53)
        #expect(forceQuit.modifierFlags == [.option, .command])

        let allKeys = StandardKeyboardKey.allKeys
        #expect(Set(allKeys.map(\.id)).count == allKeys.count)
        #expect(allKeys.contains { $0.keyCode == 122 && $0.keyLabel == "F1" })
        #expect(allKeys.contains { $0.keyCode == 90 && $0.keyLabel == "F20" })
        #expect(allKeys.contains { $0.keyCode == 117 && $0.keyLabel == "⌦" })
        #expect(allKeys.contains { $0.keyCode == 76 && $0.keyLabel == "Enter" })
        #expect(allKeys.contains { $0.keyCode == 123 && $0.keyLabel == "←" })

        let f20 = try #require(allKeys.first { $0.keyCode == 90 && $0.keyLabel == "F20" })
        let commandF20 = f20.shortcut(modifierFlags: [.command, .function])
        #expect(commandF20.modifierFlags == [.command, .function])
        #expect(commandF20.keyCode == 90)
    }

    @Test func standaloneLeftAndRightModifiersPreserveSideAndReleaseCleanly() throws {
        let leftOption = StandaloneKeyboardModifier.leftOption.shortcut
        let rightOption = StandaloneKeyboardModifier.rightOption.shortcut

        #expect(leftOption.keyCode == 58)
        #expect(rightOption.keyCode == 61)
        #expect(leftOption.modifierFlags == .option)
        #expect(rightOption.modifierFlags == .option)
        #expect(leftOption.standaloneModifier == .leftOption)
        #expect(rightOption.standaloneModifier == .rightOption)
        #expect(try JSONDecoder().decode(
            CustomKeyboardShortcut.self,
            from: JSONEncoder().encode(rightOption)
        ) == rightOption)

        var postedKeys: [(CGKeyCode, CGEventFlags)] = []
        var postedStates: [(CGKeyCode, Bool, CGEventFlags)] = []
        #expect(KeyboardInjector.send(
            .customShortcut,
            shortcut: rightOption,
            accessibilityTrusted: { true },
            keyPoster: { code, flags in
                postedKeys.append((code, flags))
                return true
            },
            keyStatePoster: {
                postedStates.append(($0, $1, $2))
                return true
            }
        ))

        #expect(postedKeys.isEmpty)
        #expect(postedStates.count == 2)
        #expect(postedStates[0].0 == 61)
        #expect(postedStates[0].1)
        #expect(postedStates[0].2 == CGEventFlags(rawValue: 0x80040))
        #expect(postedStates[1].0 == 61)
        #expect(!postedStates[1].1)
        #expect(postedStates[1].2.isEmpty)
    }

    @Test func standaloneModifiersAddDeviceSideOnlyWhenPostedWithoutChangingLegacySettings() throws {
        let cases: [(StandaloneKeyboardModifier, UInt16, UInt64, UInt64)] = [
            (.leftCommand, 55, 0x100000, 0x08),
            (.rightCommand, 54, 0x100000, 0x10),
            (.leftOption, 58, 0x080000, 0x20),
            (.rightOption, 61, 0x080000, 0x40),
            (.leftControl, 59, 0x040000, 0x01),
            (.rightControl, 62, 0x040000, 0x2000),
            (.leftShift, 56, 0x020000, 0x02),
            (.rightShift, 60, 0x020000, 0x04),
            (.function, 63, 0x800000, 0),
        ]

        for (modifier, keyCode, genericFlags, deviceFlag) in cases {
            let legacyJSON = """
            {"keyCode":\(keyCode),"modifierFlagsRawValue":\(genericFlags),"keyLabel":"Legacy"}
            """
            let shortcut = try JSONDecoder().decode(
                CustomKeyboardShortcut.self,
                from: Data(legacyJSON.utf8)
            )
            #expect(shortcut.standaloneModifier == modifier)
            #expect(shortcut.modifierFlagsRawValue == UInt(genericFlags))
            #expect(shortcut.cgEventFlags.rawValue == genericFlags)
            #expect(modifier.shortcut.modifierFlagsRawValue == UInt(genericFlags))
            #expect(try JSONDecoder().decode(
                CustomKeyboardShortcut.self,
                from: JSONEncoder().encode(shortcut)
            ) == shortcut)

            var posted: [(CGKeyCode, Bool, CGEventFlags)] = []
            #expect(KeyboardInjector.send(
                .customShortcut,
                shortcut: shortcut,
                accessibilityTrusted: { true },
                keyPoster: { _, _ in
                    Issue.record("Standalone modifiers must use paired states")
                    return true
                },
                keyStatePoster: { code, isDown, flags in
                    posted.append((code, isDown, flags))
                    return true
                },
                shortcutEventPoster: { _ in
                    Issue.record("Standalone modifiers must keep their dedicated injection path")
                    return false
                }
            ))
            try #require(posted.count == 2)
            #expect(posted[0].0 == keyCode)
            #expect(posted[0].1)
            #expect(posted[0].2.rawValue == genericFlags | deviceFlag)
            #expect(posted[1].0 == keyCode)
            #expect(!posted[1].1)
            #expect(posted[1].2.isEmpty)
        }
    }

    @Test func standaloneModifierPermissionDenialDoesNotPostEvents() {
        var posted = false
        #expect(!KeyboardInjector.send(
            .customShortcut,
            shortcut: StandaloneKeyboardModifier.rightOption.shortcut,
            accessibilityTrusted: { false },
            keyStatePoster: { _, _, _ in
                posted = true
                return true
            }
        ))
        #expect(!posted)
    }

    @Test func standaloneModifierPostingFailuresStillAttemptReleaseAndAllowTheNextCall() throws {
        for (pressSucceeds, releaseSucceeds) in [(false, true), (true, false), (false, false)] {
            var posted: [(Bool, CGEventFlags)] = []
            #expect(!KeyboardInjector.send(
                .customShortcut,
                shortcut: StandaloneKeyboardModifier.rightOption.shortcut,
                accessibilityTrusted: { true },
                keyStatePoster: { _, isDown, flags in
                    posted.append((isDown, flags))
                    return isDown ? pressSucceeds : releaseSucceeds
                }
            ))
            try #require(posted.count == 2)
            #expect(posted[0].0)
            #expect(!posted[1].0)
            #expect(posted[1].1.isEmpty)

            var recovered: [(Bool, CGEventFlags)] = []
            #expect(KeyboardInjector.send(
                .customShortcut,
                shortcut: StandaloneKeyboardModifier.rightOption.shortcut,
                accessibilityTrusted: { true },
                keyStatePoster: { _, isDown, flags in
                    recovered.append((isDown, flags))
                    return true
                }
            ))
            try #require(recovered.count == 2)
            #expect(recovered[0].1.rawValue == 0x80040)
            #expect(recovered[1].1.isEmpty)
        }
    }

    @Test func standaloneModifierLogsCorrelateOneTerminalResultWithoutExposingTheShortcut() throws {
        let cases: [(Bool, Bool, Bool, String, String)] = [
            (true, true, true, "submitted", "none"),
            (true, false, true, "failed", "press_not_submitted"),
            (true, true, false, "failed", "release_not_submitted"),
            (true, false, false, "failed", "press_not_submitted"),
            (false, true, true, "rejected", "accessibility_denied"),
        ]
        for (trusted, pressSucceeds, releaseSucceeds, result, reason) in cases {
            var logs: [String] = []
            var postCount = 0
            let shortcut = CustomKeyboardShortcut(
                keyCode: 61,
                modifierFlags: .option,
                keyLabel: "Private shortcut label"
            )
            let submitted = KeyboardInjector.send(
                .customShortcut,
                shortcut: shortcut,
                accessibilityTrusted: { trusted },
                keyStatePoster: { _, isDown, _ in
                    postCount += 1
                    return isDown ? pressSucceeds : releaseSucceeds
                },
                logger: { logs.append($0) }
            )
            #expect(submitted == (trusted && pressSucceeds && releaseSucceeds))
            #expect(postCount == (trusted ? 2 : 0))
            try #require(logs.count == 2)
            #expect(logs[0].contains("phase=requested standalone=true"))
            #expect(logs.filter { $0.contains("phase=completed") }.count == 1)
            #expect(logs[1].contains("result=\(result) reason=\(reason)"))
            #expect(logs[1].contains("elapsed_ms="))
            #expect(logs[1].contains("user_visible_result=unknown"))
            if trusted {
                #expect(logs[1].contains("press_submitted=\(pressSucceeds)"))
                #expect(logs[1].contains("release_submitted=\(releaseSucceeds)"))
            }
            let operationIDs = logs.compactMap { line in
                line.split(separator: " ").first { $0.hasPrefix("operation_id=") }
            }
            #expect(operationIDs.count == 2)
            #expect(Set(operationIDs).count == 1)
            for line in logs {
                #expect(!line.contains("key_code="))
                #expect(!line.contains("modifier_flags="))
                #expect(!line.contains(shortcut.keyLabel))
            }
        }
    }

    @Test func appSwitcherSessionKeepsCommandHeldAcrossTabSelections() {
        var posted: [(CGKeyCode, Bool, CGEventFlags)] = []
        let session = KeyboardInjector.AppSwitcherSession(
            keyStatePoster: { code, isDown, flags in
                posted.append((code, isDown, flags))
                return true
            },
            scheduler: { _, event in event(); return nil }
        )

        #expect(session.trigger())
        #expect(session.isActive)
        #expect(session.trigger())
        #expect(session.moveSelection(left: true))
        #expect(session.moveSelection(left: false))
        #expect(session.confirm())
        #expect(!session.isActive)
        #expect(session.cancel())
        #expect(!session.moveSelection(left: true))

        #expect(posted.count == 12)
        #expect(posted[0].0 == KeyboardInjector.leftCommandKeyCode)
        #expect(posted[0].1)
        #expect(posted[0].2 == .maskCommand)
        #expect(posted[1].0 == 48)
        #expect(posted[1].1)
        #expect(posted[1].2 == .maskCommand)
        #expect(posted[2].0 == 48)
        #expect(!posted[2].1)
        #expect(posted[2].2 == .maskCommand)
        #expect(posted[3].0 == 48)
        #expect(posted[3].1)
        #expect(posted[3].2 == .maskCommand)
        #expect(posted[4].0 == 48)
        #expect(!posted[4].1)
        #expect(posted[4].2 == .maskCommand)
        #expect(posted[5].0 == 123)
        #expect(posted[5].1)
        #expect(posted[6].0 == 123)
        #expect(!posted[6].1)
        #expect(posted[7].0 == 124)
        #expect(posted[7].1)
        #expect(posted[8].0 == 124)
        #expect(!posted[8].1)
        #expect(posted[5].2 == .maskCommand)
        #expect(posted[6].2 == .maskCommand)
        #expect(posted[7].2 == .maskCommand)
        #expect(posted[8].2 == .maskCommand)
        #expect(posted[9].0 == KeyboardInjector.leftOptionKeyCode)
        #expect(posted[9].1)
        #expect(posted[9].2 == [.maskCommand, .maskAlternate])
        #expect(posted[10].0 == KeyboardInjector.leftCommandKeyCode)
        #expect(!posted[10].1)
        #expect(posted[10].2 == .maskAlternate)
        #expect(posted[11].0 == KeyboardInjector.leftOptionKeyCode)
        #expect(!posted[11].1)
        #expect(posted[11].2.isEmpty)
    }

    @Test func chromecastSwitcherConsumesTriggerNavigationAndOKBeforeTheirBindings() {
        var posted: [(CGKeyCode, Bool, CGEventFlags)] = []
        let scheduler = RemoteButtonsTestScheduler()
        let session = KeyboardInjector.AppSwitcherSession(
            keyStatePoster: { posted.append(($0, $1, $2)); return true },
            scheduler: { _, event in event(); return nil }
        )
        let switcher = ChromecastAppSwitcher(
            session: session, scheduler: scheduler, logger: { _ in }, observeMouseDismiss: { _ in nil }
        )

        #expect(switcher.start(button: .input))
        #expect(switcher.handle(.release, button: .input, isSwitcherBinding: true))
        #expect(switcher.handle(.press, button: .input, isSwitcherBinding: true))
        #expect(switcher.handle(.release, button: .input, isSwitcherBinding: true))
        #expect(posted.map(\.0) == [55, 48, 48, 48, 48])
        #expect(switcher.handle(.press, button: .left, isSwitcherBinding: false))
        #expect(switcher.handle(.release, button: .left, isSwitcherBinding: false))
        #expect(switcher.handle(.press, button: .right, isSwitcherBinding: false))
        #expect(switcher.handle(.release, button: .right, isSwitcherBinding: false))
        #expect(posted.count == 9)
        #expect(posted[5].2.contains(.maskCommand))
        #expect(posted[7].2.contains(.maskCommand))
        #expect(switcher.handle(.press, button: .ok, isSwitcherBinding: false))
        #expect(switcher.handle(.release, button: .ok, isSwitcherBinding: false))
        #expect(posted.suffix(3).map(\.0) == [58, 55, 58])
        #expect(!posted[10].1)
        #expect(!switcher.handle(.press, button: .ok, isSwitcherBinding: false))
    }

    @Test func chromecastSwitcherTimeoutReleasesCommandAndConsumesLateRelease() {
        var posted: [(CGKeyCode, Bool)] = []
        let scheduler = RemoteButtonsTestScheduler()
        let session = KeyboardInjector.AppSwitcherSession(
            keyStatePoster: { code, down, _ in posted.append((code, down)); return true }
        )
        let switcher = ChromecastAppSwitcher(
            session: session, scheduler: scheduler, logger: { _ in }, observeMouseDismiss: { _ in nil }
        )

        #expect(switcher.start(button: .input))
        #expect(switcher.handle(.press, button: .input, isSwitcherBinding: true))
        scheduler.advance(toMilliseconds: HIDRemoteTiming.appSwitcherTimeoutMilliseconds)
        #expect(!session.isActive)
        #expect(posted.suffix(3).map(\.0) == [53, 53, 55])
        #expect(posted.last?.1 == false)
        #expect(switcher.handle(.release, button: .input, isSwitcherBinding: true))
    }

    @Test func forcingModifierReleaseInvalidatesOldConfirmationTasks() {
        var posted: [(CGKeyCode, Bool)] = []
        var scheduled: [() -> Void] = []
        let session = KeyboardInjector.AppSwitcherSession(
            keyStatePoster: { code, down, _ in posted.append((code, down)); return true },
            scheduler: { _, action in scheduled.append(action); return nil }
        )

        #expect(session.trigger())
        #expect(session.confirm())
        #expect(session.forceReleaseModifiersIfNeeded())
        #expect(session.trigger())
        let eventCount = posted.count
        scheduled.first?()
        #expect(posted.count == eventCount)
        #expect(session.isActive)
        #expect(session.cancel())
    }

    /// 切换器里松开 ⌘ 就是确认高亮 App；取消必须先在 ⌘ 仍按住时发 Escape。
    @Test func appSwitcherSessionCancelSendsEscapeBeforeReleasingCommand() {
        var posted: [(CGKeyCode, Bool, CGEventFlags)] = []
        let session = KeyboardInjector.AppSwitcherSession(
            keyStatePoster: { code, isDown, flags in
                posted.append((code, isDown, flags))
                return true
            },
            scheduler: { _, event in event(); return nil }
        )

        #expect(session.trigger())
        #expect(session.moveSelection(left: false))
        #expect(session.cancel())
        #expect(!session.isActive)
        #expect(!session.isWindowPickerActive)

        // ⌘ down、Tab down/up、→ down/up、Esc down/up、⌘ up
        #expect(posted.count == 8)
        #expect(posted[5].0 == 53)
        #expect(posted[5].1)
        #expect(posted[5].2 == .maskCommand)
        #expect(posted[6].0 == 53)
        #expect(!posted[6].1)
        #expect(posted[6].2 == .maskCommand)
        #expect(posted[7].0 == KeyboardInjector.leftCommandKeyCode)
        #expect(!posted[7].1)
        #expect(posted[7].2.isEmpty)
    }

    /// 系统已自己关掉切换器（鼠标点了别处）时不能再补 Escape，否则它会落到被点击的 App 上。
    @Test func appSwitcherSessionCancelWithoutDismissalOnlyReleasesCommand() {
        var posted: [(CGKeyCode, Bool, CGEventFlags)] = []
        let session = KeyboardInjector.AppSwitcherSession(
            keyStatePoster: { code, isDown, flags in
                posted.append((code, isDown, flags))
                return true
            },
            scheduler: { _, event in event(); return nil }
        )

        #expect(session.trigger())
        #expect(session.cancel(dismissSwitcher: false))
        #expect(!session.isActive)
        #expect(posted.count == 4)
        #expect(!posted.contains { $0.0 == 53 })
        #expect(posted.last?.0 == KeyboardInjector.leftCommandKeyCode)
        #expect(posted.last?.1 == false)
    }

    /// 窗口层里系统自己关掉切换器时同样不能补 Escape。
    @Test func appSwitcherSessionCancelInWindowPickerWithoutDismissalOnlyReleasesCommand() {
        var posted: [(CGKeyCode, Bool, CGEventFlags)] = []
        let session = KeyboardInjector.AppSwitcherSession(
            keyStatePoster: { code, isDown, flags in
                posted.append((code, isDown, flags))
                return true
            },
            scheduler: { _, event in event(); return nil }
        )

        #expect(session.trigger())
        #expect(session.moveWindowSelection(up: true))
        posted.removeAll()
        #expect(session.cancel(dismissSwitcher: false))
        #expect(!session.isActive)
        #expect(!session.isWindowPickerActive)
        // 窗口层的 ⌘ 已在进入时释放，这里既不能补 Escape，也不应再重复投递 ⌘。
        #expect(posted.isEmpty)
    }

    /// Escape 发送失败也不能把 ⌘ 留在按下状态，否则之后所有按键都会变成快捷键。
    @Test func appSwitcherSessionCancelReleasesCommandWhenEscapeFails() {
        var posted: [(CGKeyCode, Bool, CGEventFlags)] = []
        let session = KeyboardInjector.AppSwitcherSession(
            keyStatePoster: { code, isDown, flags in
                posted.append((code, isDown, flags))
                return code != 53
            },
            scheduler: { _, event in event(); return nil }
        )

        #expect(session.trigger())
        #expect(!session.cancel())
        #expect(!session.isActive)
        #expect(posted.last?.0 == KeyboardInjector.leftCommandKeyCode)
        #expect(posted.last?.1 == false)
    }

    @Test func appSwitcherSessionForceReleasesModifiersWhenScheduledReleaseIsLost() {
        var posted: [(CGKeyCode, Bool, CGEventFlags)] = []
        let session = KeyboardInjector.AppSwitcherSession(
            keyStatePoster: { code, isDown, flags in
                posted.append((code, isDown, flags))
                return true
            },
            scheduler: { _, _ in nil }
        )

        #expect(session.trigger())
        #expect(session.confirm())
        #expect(session.hasPendingRelease)
        #expect(posted.count == 4)
        #expect(session.forceReleaseModifiersIfNeeded())
        #expect(!session.hasPendingRelease)
        #expect(session.forceReleaseModifiersIfNeeded())
        #expect(posted.count == 6)
        #expect(posted[4].0 == KeyboardInjector.leftCommandKeyCode)
        #expect(!posted[4].1)
        #expect(posted[4].2.isEmpty)
        #expect(posted[5].0 == KeyboardInjector.leftOptionKeyCode)
        #expect(!posted[5].1)
        #expect(posted[5].2.isEmpty)
    }

    @Test func appSwitcherWindowSelectionEntersExposeThenUsesPlainKeys() {
        var posted: [(CGKeyCode, Bool, CGEventFlags)] = []
        let session = KeyboardInjector.AppSwitcherSession(
            keyStatePoster: { code, isDown, flags in
                posted.append((code, isDown, flags))
                return true
            },
            scheduler: { _, event in event(); return nil }
        )

        #expect(session.trigger())
        #expect(session.moveWindowSelection(up: false))
        #expect(session.moveWindowSelection(up: false))
        #expect(session.moveSelection(left: false))
        #expect(session.confirm())
        #expect(!session.isActive)

        #expect(posted.map { $0.0 } == [
            KeyboardInjector.leftCommandKeyCode, 48, 48,
            125, 125, KeyboardInjector.leftCommandKeyCode,
            125, 125, 124, 124, 36, 36,
        ])
        #expect(posted[3].2 == .maskCommand)
        #expect(posted[4].2 == .maskCommand)
        #expect(posted[5].2.isEmpty)
        #expect(posted[6].2.isEmpty)
        #expect(posted[7].2.isEmpty)
        #expect(posted[8].2.isEmpty)
        #expect(posted[9].2.isEmpty)
        #expect(posted[10].2.isEmpty)
        #expect(posted[11].2.isEmpty)
    }

    @Test func appSwitcherWindowSelectionCancelSendsEscape() {
        var posted: [(CGKeyCode, Bool, CGEventFlags)] = []
        let session = KeyboardInjector.AppSwitcherSession(
            keyStatePoster: { code, isDown, flags in
                posted.append((code, isDown, flags))
                return true
            },
            scheduler: { _, event in event(); return nil }
        )

        #expect(session.trigger())
        #expect(session.moveWindowSelection(up: true))
        #expect(session.cancel())
        #expect(!session.isActive)
        #expect(Array(posted.suffix(2).map { $0.0 }) == [53, 53])
        #expect(posted.suffix(2).allSatisfy { $0.2.isEmpty })
    }

    @Test func appSwitcherConfirmReleasesCommandWithoutOptionWhenOptionCannotBePressed() {
        var posted: [(CGKeyCode, Bool, CGEventFlags)] = []
        let session = KeyboardInjector.AppSwitcherSession(
            keyStatePoster: { code, isDown, flags in
                if code == KeyboardInjector.leftOptionKeyCode, isDown { return false }
                posted.append((code, isDown, flags))
                return true
            },
            scheduler: { _, event in event(); return nil }
        )

        #expect(session.trigger())
        #expect(session.confirm())
        #expect(!session.isActive)
        #expect(posted.last?.0 == KeyboardInjector.leftCommandKeyCode)
        #expect(posted.last?.1 == false)
        #expect(posted.last?.2.isEmpty == true)
        #expect(!posted.contains { $0.0 == KeyboardInjector.leftOptionKeyCode })
    }

    @Test func appleRemoteCircularNavigationAccumulatesNoiseAndPreservesDirection() {
        var accumulator = AppleRemoteCircularNavigationAccumulator()

        #expect(accumulator.consume(8) == 0)
        #expect(accumulator.consume(9) == 0)
        #expect(accumulator.consume(1) == 1)
        #expect(accumulator.pendingPixels == 0)
        #expect(accumulator.consume(-18) == -1)
    }

    @Test func appleRemoteCircularNavigationDropsOppositeDirectionRemainder() {
        var accumulator = AppleRemoteCircularNavigationAccumulator()

        #expect(accumulator.consume(12) == 0)
        #expect(accumulator.consume(-7) == 0)
        #expect(accumulator.pendingPixels == -7)
        #expect(accumulator.consume(-11) == -1)
    }

    @Test func appleRemoteCircularNavigationCapsBurstAndCanReset() {
        var accumulator = AppleRemoteCircularNavigationAccumulator()

        #expect(accumulator.consume(AppleRemoteCircularNavigationAccumulator.stepThreshold * 5) == 3)
        #expect(accumulator.pendingPixels == AppleRemoteCircularNavigationAccumulator.stepThreshold * 2)
        accumulator.reset()
        #expect(accumulator.pendingPixels == 0)
    }

    @Test func appleRemoteCircularNavigationMapsClickWheelDirectionToAppSwitcher() {
        #expect(!AppleRemoteCircularNavigationAccumulator.movesLeft(for: -1))
        #expect(AppleRemoteCircularNavigationAccumulator.movesLeft(for: 1))
    }

    @Test func appSwitcherSingleWindowConfirmActivatesTheOnlyWindow() throws {
        let suiteName = "RemoteButtonsTests.appSwitcherSingleWindow.\(UUID().uuidString)"
        let defaults = try #require(TestUserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let settings = AppSettings(defaults: defaults)
        settings.customMappingEnabled = true
        settings.setAction(.appSwitcher, for: .menu)
        let profileID = try #require(settings.selectedRemoteProfileID)
        let scheduler = RemoteButtonsTestScheduler()
        // 前台是另一个 App：表示这次直达没有落地。
        var frontmost = PresetApplication.codex.bundleIdentifier
        var posted: [(CGKeyCode, Bool, CGEventFlags)] = []
        var activatedPids: [pid_t] = []
        let monitor = HIDRemoteMonitor(
            settings: settings,
            profileID: profileID,
            ownsEventSuppressor: false,
            scheduler: scheduler,
            runtimePermissions: { true },
            frontmostBundleIdentifier: { frontmost },
            diagnosticLogger: { _ in },
            appSwitcherKeyStatePoster: { code, isDown, flags in
                posted.append((code, isDown, flags))
                return true
            },
            windowCounter: { _ in 1 },
            windowActivator: { pid in
                activatedPids.append(pid)
                return true
            },
            appSwitcherSelectedApplication: {
                KeyboardInjector.AppSwitcherSelection(
                    processIdentifier: 4321,
                    bundleIdentifier: PresetApplication.safari.bundleIdentifier
                )
            },
            frontmostProcessIdentifier: { 9999 }
        )
        monitor.connectSimulatedDevice(
            fingerprint: "app-switcher-single-window", profileID: profileID
        )

        func press(_ button: RemoteButton) {
            monitor.handleSimulatedReport(
                reportID: 1, data: Data([UInt8(button.hidUsage), 0, 0, 0, 0, 0])
            )
            monitor.handleSimulatedReport(reportID: 1, data: Data(repeating: 0, count: 6))
        }

        press(.menu)
        press(.down)
        // 单窗口直达：松开 ⌘ 让切换器激活目标，不进窗口层。
        #expect(posted.contains { $0.0 == 55 && !$0.1 })
        #expect(!posted.contains { $0.0 == 125 })
        scheduler.advance(
            toMilliseconds: HIDRemoteTiming
                .appSwitcherSingleWindowDirectRestoreMilliseconds
        )
        #expect(activatedPids == [4321])

        // 600ms 的重申兜底：前台不是目标进程时再补一次。
        scheduler.advance(
            toMilliseconds: HIDRemoteTiming
                .appSwitcherSingleWindowDirectRestoreMilliseconds
                + HIDRemoteTiming.appSwitcherSingleWindowReassertMilliseconds
        )
        #expect(activatedPids == [4321, 4321])

        // 直达没有落地时（前台不是目标进程），返回键补 Esc。
        press(.back)
        #expect(posted.contains { $0.0 == 53 })
    }

    @Test func appSwitcherConfirmedWindowLayerCanBeClosedWithBack() throws {
        let suiteName = "RemoteButtonsTests.appSwitcherBackEscape.\(UUID().uuidString)"
        let defaults = try #require(TestUserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let settings = AppSettings(defaults: defaults)
        settings.customMappingEnabled = true
        settings.setAction(.appSwitcher, for: .menu)
        let profileID = try #require(settings.selectedRemoteProfileID)
        let scheduler = RemoteButtonsTestScheduler()
        var frontmost = PresetApplication.codex.bundleIdentifier
        var posted: [(CGKeyCode, Bool, CGEventFlags)] = []
        let monitor = HIDRemoteMonitor(
            settings: settings,
            profileID: profileID,
            ownsEventSuppressor: false,
            scheduler: scheduler,
            runtimePermissions: { true },
            frontmostBundleIdentifier: { frontmost },
            diagnosticLogger: { _ in },
            appSwitcherKeyStatePoster: { code, isDown, flags in
                posted.append((code, isDown, flags))
                return true
            },
            windowCounter: { _ in 2 },
            appSwitcherSelectedApplication: {
                KeyboardInjector.AppSwitcherSelection(
                    processIdentifier: 4321,
                    bundleIdentifier: PresetApplication.safari.bundleIdentifier
                )
            },
            frontmostProcessIdentifier: { 9999 }
        )
        monitor.connectSimulatedDevice(
            fingerprint: "app-switcher-back-escape", profileID: profileID
        )

        func press(_ button: RemoteButton) {
            monitor.handleSimulatedReport(
                reportID: 1, data: Data([UInt8(button.hidUsage), 0, 0, 0, 0, 0])
            )
            monitor.handleSimulatedReport(reportID: 1, data: Data(repeating: 0, count: 6))
        }

        press(.menu)
        press(.down)
        press(.ok)
        // 确认没生效：前台仍是原 App，窗口层还开着。
        frontmost = PresetApplication.codex.bundleIdentifier
        press(.back)
        #expect(posted.contains { $0.0 == 53 })
    }

    @Test func appSwitcherEnsuresForegroundAfterMultiWindowConfirm() throws {
        let suiteName = "RemoteButtonsTests.appSwitcherEnsureFront.\(UUID().uuidString)"
        let defaults = try #require(TestUserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let settings = AppSettings(defaults: defaults)
        settings.customMappingEnabled = true
        settings.setAction(.appSwitcher, for: .menu)
        let profileID = try #require(settings.selectedRemoteProfileID)
        let scheduler = RemoteButtonsTestScheduler()
        var frontmost = PresetApplication.codex.bundleIdentifier
        var frontPid: pid_t = 9999
        var activatedPids: [pid_t] = []
        let monitor = HIDRemoteMonitor(
            settings: settings,
            profileID: profileID,
            ownsEventSuppressor: false,
            scheduler: scheduler,
            runtimePermissions: { true },
            frontmostBundleIdentifier: { frontmost },
            diagnosticLogger: { _ in },
            appSwitcherKeyStatePoster: { _, _, _ in true },
            windowCounter: { _ in 2 },
            applicationActivator: { pid in
                activatedPids.append(pid)
                return true
            },
            appSwitcherSelectedApplication: {
                KeyboardInjector.AppSwitcherSelection(
                    processIdentifier: 4321,
                    bundleIdentifier: PresetApplication.safari.bundleIdentifier
                )
            },
            frontmostProcessIdentifier: { frontPid }
        )
        monitor.connectSimulatedDevice(
            fingerprint: "app-switcher-ensure-front", profileID: profileID
        )

        func press(_ button: RemoteButton) {
            monitor.handleSimulatedReport(
                reportID: 1, data: Data([UInt8(button.hidUsage), 0, 0, 0, 0, 0])
            )
            monitor.handleSimulatedReport(reportID: 1, data: Data(repeating: 0, count: 6))
        }

        press(.menu)
        press(.down)
        press(.down) // 选中一个窗口：OK 才会响应
        press(.ok)
        // 确认后前台仍是原 App：300ms 时应该补一次 App 激活。
        scheduler.advance(
            toMilliseconds: HIDRemoteTiming.appSwitcherForegroundEnsureMilliseconds
        )
        #expect(activatedPids == [4321])

        // 切换成功时不应再打扰。
        press(.menu)
        press(.down)
        press(.down)
        frontmost = PresetApplication.safari.bundleIdentifier
        frontPid = 4321
        press(.ok)
        scheduler.advance(
            toMilliseconds: HIDRemoteTiming.appSwitcherForegroundEnsureMilliseconds * 2
        )
        #expect(activatedPids.count == 1)
    }

    @Test func appSwitcherIgnoresOKUntilWindowHighlighted() throws {
        let suiteName = "RemoteButtonsTests.appSwitcherOKGate.\(UUID().uuidString)"
        let defaults = try #require(TestUserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let settings = AppSettings(defaults: defaults)
        settings.customMappingEnabled = true
        settings.setAction(.appSwitcher, for: .menu)
        let profileID = try #require(settings.selectedRemoteProfileID)
        let scheduler = RemoteButtonsTestScheduler()
        var posted: [(CGKeyCode, Bool, CGEventFlags)] = []
        let monitor = HIDRemoteMonitor(
            settings: settings,
            profileID: profileID,
            ownsEventSuppressor: false,
            scheduler: scheduler,
            runtimePermissions: { true },
            frontmostBundleIdentifier: { PresetApplication.codex.bundleIdentifier },
            diagnosticLogger: { _ in },
            appSwitcherKeyStatePoster: { code, isDown, flags in
                posted.append((code, isDown, flags))
                return true
            },
            windowCounter: { _ in 2 },
            appSwitcherSelectedApplication: {
                KeyboardInjector.AppSwitcherSelection(
                    processIdentifier: 4321,
                    bundleIdentifier: PresetApplication.safari.bundleIdentifier
                )
            },
            frontmostProcessIdentifier: { 9999 }
        )
        monitor.connectSimulatedDevice(
            fingerprint: "app-switcher-ok-gate", profileID: profileID
        )

        func press(_ button: RemoteButton) {
            monitor.handleSimulatedReport(
                reportID: 1, data: Data([UInt8(button.hidUsage), 0, 0, 0, 0, 0])
            )
            monitor.handleSimulatedReport(reportID: 1, data: Data(repeating: 0, count: 6))
        }

        press(.menu)
        press(.down)
        press(.ok)
        // 没有高亮：OK 不响应，会话保持。
        #expect(!posted.contains { $0.0 == 36 })
        press(.up)
        // 有高亮后：OK 发 Return。
        press(.ok)
        #expect(posted.contains { $0.0 == 36 })
    }

    @Test func appSwitcherUpArrowAlsoEntersWindowLayer() throws {
        let suiteName = "RemoteButtonsTests.appSwitcherUpEnter.\(UUID().uuidString)"
        let defaults = try #require(TestUserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let settings = AppSettings(defaults: defaults)
        settings.customMappingEnabled = true
        settings.setAction(.appSwitcher, for: .menu)
        let profileID = try #require(settings.selectedRemoteProfileID)
        let scheduler = RemoteButtonsTestScheduler()
        var posted: [(CGKeyCode, Bool, CGEventFlags)] = []
        let monitor = HIDRemoteMonitor(
            settings: settings,
            profileID: profileID,
            ownsEventSuppressor: false,
            scheduler: scheduler,
            runtimePermissions: { true },
            frontmostBundleIdentifier: { PresetApplication.codex.bundleIdentifier },
            diagnosticLogger: { _ in },
            appSwitcherKeyStatePoster: { code, isDown, flags in
                posted.append((code, isDown, flags))
                return true
            },
            windowCounter: { _ in 2 },
            appSwitcherSelectedApplication: {
                KeyboardInjector.AppSwitcherSelection(
                    processIdentifier: 4321,
                    bundleIdentifier: PresetApplication.safari.bundleIdentifier
                )
            },
            frontmostProcessIdentifier: { 9999 }
        )
        monitor.connectSimulatedDevice(
            fingerprint: "app-switcher-up-enter", profileID: profileID
        )

        func press(_ button: RemoteButton) {
            monitor.handleSimulatedReport(
                reportID: 1, data: Data([UInt8(button.hidUsage), 0, 0, 0, 0, 0])
            )
            monitor.handleSimulatedReport(reportID: 1, data: Data(repeating: 0, count: 6))
        }

        press(.menu)
        press(.up)
        // 上键进入窗口层：进入动作也是 ⌘↓。
        #expect(posted.contains { $0.0 == 125 && $0.1 && $0.2.contains(.maskCommand) })
        #expect(posted.contains { $0.0 == 125 && !$0.1 && $0.2.contains(.maskCommand) })
        let countAfterEntry = posted.count
        press(.up)
        // 之后的上键是普通方向键；第一次还会先释放 ⌘。
        #expect(posted.contains { $0.0 == 126 && !$0.2.contains(.maskCommand) })
        #expect(posted.count == countAfterEntry + 3)
    }

    @Test func appSwitcherSessionEndsOnUnboundButtonsWithoutPerformingThem() throws {
        let suiteName = "RemoteButtonsTests.appSwitcherSwallow.\(UUID().uuidString)"
        let defaults = try #require(TestUserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let settings = AppSettings(defaults: defaults)
        settings.customMappingEnabled = true
        settings.setAction(.appSwitcher, for: .menu)
        let profileID = try #require(settings.selectedRemoteProfileID)
        let scheduler = RemoteButtonsTestScheduler()
        var posted: [(CGKeyCode, Bool, CGEventFlags)] = []
        var performedActions: [ButtonAction] = []
        var diagnostics: [String] = []
        let monitor = HIDRemoteMonitor(
            settings: settings,
            profileID: profileID,
            ownsEventSuppressor: false,
            scheduler: scheduler,
            runtimePermissions: { true },
            actionPerformer: { _, _, configured in
                performedActions.append(configured.action)
                return true
            },
            frontmostBundleIdentifier: { PresetApplication.codex.bundleIdentifier },
            diagnosticLogger: { diagnostics.append($0) },
            appSwitcherKeyStatePoster: { code, isDown, flags in
                posted.append((code, isDown, flags))
                return true
            },
            windowCounter: { _ in 2 },
            appSwitcherSelectedApplication: {
                KeyboardInjector.AppSwitcherSelection(
                    processIdentifier: 4321,
                    bundleIdentifier: PresetApplication.safari.bundleIdentifier
                )
            },
            frontmostProcessIdentifier: { 9999 }
        )
        monitor.connectSimulatedDevice(
            fingerprint: "app-switcher-swallow", profileID: profileID
        )

        func press(_ button: RemoteButton) {
            monitor.handleSimulatedReport(
                reportID: 1, data: Data([UInt8(button.hidUsage), 0, 0, 0, 0, 0])
            )
            monitor.handleSimulatedReport(reportID: 1, data: Data(repeating: 0, count: 6))
        }

        press(.menu)
        let countAfterEntry = posted.count
        // 未绑定「切换 App」的按键结束会话：Esc 后释放 ⌘，自身动作不执行。
        press(.volumeUp)

        #expect(posted.count == countAfterEntry + 3)
        #expect(posted.suffix(3).map { $0.0 } == [
            53, 53, KeyboardInjector.leftCommandKeyCode,
        ])
        #expect(posted.suffix(3).map { $0.1 } == [true, false, false])
        #expect(performedActions.isEmpty)
        #expect(diagnostics.contains { $0.contains("ended_by button=volume_up phase=session") })
        #expect(diagnostics.contains { $0.contains("ended reason=unrelated_button_volume_up") })
    }

    @Test func appSwitcherBoundButtonActsAsTabDuringSession() throws {
        let suiteName = "RemoteButtonsTests.appSwitcherTabBtn.\(UUID().uuidString)"
        let defaults = try #require(TestUserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let settings = AppSettings(defaults: defaults)
        settings.customMappingEnabled = true
        settings.setAction(.appSwitcher, for: .menu)
        settings.setAction(.appSwitcher, for: .tv)
        let profileID = try #require(settings.selectedRemoteProfileID)
        let scheduler = RemoteButtonsTestScheduler()
        var posted: [(CGKeyCode, Bool, CGEventFlags)] = []
        let monitor = HIDRemoteMonitor(
            settings: settings,
            profileID: profileID,
            ownsEventSuppressor: false,
            scheduler: scheduler,
            runtimePermissions: { true },
            frontmostBundleIdentifier: { PresetApplication.codex.bundleIdentifier },
            diagnosticLogger: { _ in },
            appSwitcherKeyStatePoster: { code, isDown, flags in
                posted.append((code, isDown, flags))
                return true
            },
            windowCounter: { _ in 2 },
            appSwitcherSelectedApplication: {
                KeyboardInjector.AppSwitcherSelection(
                    processIdentifier: 4321,
                    bundleIdentifier: PresetApplication.safari.bundleIdentifier
                )
            },
            frontmostProcessIdentifier: { 9999 }
        )
        monitor.connectSimulatedDevice(
            fingerprint: "app-switcher-tab-btn", profileID: profileID
        )

        func press(_ button: RemoteButton) {
            monitor.handleSimulatedReport(
                reportID: 1, data: Data([UInt8(button.hidUsage), 0, 0, 0, 0, 0])
            )
            monitor.handleSimulatedReport(reportID: 1, data: Data(repeating: 0, count: 6))
        }

        press(.menu)
        press(.tv)
        // 会话中绑定了切换器的 TV 键等价于菜单键：发 Tab 切到下一个 App。
        #expect(posted.contains { $0.0 == 48 && $0.1 })
        #expect(posted.contains { $0.0 == 48 && !$0.1 })
    }

    @Test func appSwitcherKeepsSessionRegardlessOfAccessibilityState() throws {
        let suiteName = "RemoteButtonsTests.appSwitcherHudWatch.\(UUID().uuidString)"
        let defaults = try #require(TestUserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let settings = AppSettings(defaults: defaults)
        settings.customMappingEnabled = true
        settings.setAction(.appSwitcher, for: .menu)
        let profileID = try #require(settings.selectedRemoteProfileID)
        let scheduler = RemoteButtonsTestScheduler()
        var hudState: KeyboardInjector.AppSwitcherHudState = .visible(
            selectedBundleIdentifier: PresetApplication.safari.bundleIdentifier
        )
        var posted: [(CGKeyCode, Bool, CGEventFlags)] = []
        let monitor = HIDRemoteMonitor(
            settings: settings,
            profileID: profileID,
            ownsEventSuppressor: false,
            scheduler: scheduler,
            runtimePermissions: { true },
            frontmostBundleIdentifier: { PresetApplication.codex.bundleIdentifier },
            diagnosticLogger: { _ in },
            appSwitcherKeyStatePoster: { code, isDown, flags in
                posted.append((code, isDown, flags))
                return true
            },
            windowCounter: { _ in 2 },
            appSwitcherHudState: { hudState }
        )
        monitor.connectSimulatedDevice(
            fingerprint: "app-switcher-hud-watch", profileID: profileID
        )

        func press(_ button: RemoteButton) {
            monitor.handleSimulatedReport(
                reportID: 1, data: Data([UInt8(button.hidUsage), 0, 0, 0, 0, 0])
            )
            monitor.handleSimulatedReport(reportID: 1, data: Data(repeating: 0, count: 6))
        }

        press(.menu)
        let poll = HIDRemoteTiming.appSwitcherFrontmostPollMilliseconds
        // HUD 可见：会话保持。
        scheduler.advance(toMilliseconds: poll * 4)
        #expect(!posted.contains { $0.0 == 55 && !$0.1 })
        // 读不到 HUD 状态：不能当成关闭。
        hudState = .unreadable
        scheduler.advance(toMilliseconds: poll * 6)
        #expect(!posted.contains { $0.0 == 55 && !$0.1 })
        // 辅助功能说 HUD 已经消失：仍然不能结束会话。
        // macOS 13 真机日志里这个信号会在切换器明明开着时随机出现，
        // 据此收尾会让切换器一闪而过并直接切到附近的 App。
        hudState = .absent
        scheduler.advance(toMilliseconds: poll * 12)
        #expect(!posted.contains { $0.0 == 55 && !$0.1 })
    }

    @Test func appSwitcherFallsBackToTabCycleWhenArrowDoesNotMoveHighlight() throws {
        let suiteName = "RemoteButtonsTests.appSwitcherCycle.\(UUID().uuidString)"
        let defaults = try #require(TestUserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let settings = AppSettings(defaults: defaults)
        settings.customMappingEnabled = true
        settings.setAction(.appSwitcher, for: .menu)
        let profileID = try #require(settings.selectedRemoteProfileID)
        let scheduler = RemoteButtonsTestScheduler()
        var posted: [(CGKeyCode, Bool, CGEventFlags)] = []
        var diagnostics: [String] = []
        // 高亮标题始终不变：模拟“方向键不移动高亮”的系统。
        let monitor = HIDRemoteMonitor(
            settings: settings,
            profileID: profileID,
            ownsEventSuppressor: false,
            scheduler: scheduler,
            runtimePermissions: { true },
            frontmostBundleIdentifier: { PresetApplication.codex.bundleIdentifier },
            diagnosticLogger: { diagnostics.append($0) },
            appSwitcherKeyStatePoster: { code, isDown, flags in
                posted.append((code, isDown, flags))
                return true
            },
            windowCounter: { _ in 2 },
            appSwitcherHighlightedTitle: { "Safari" }
        )
        monitor.connectSimulatedDevice(
            fingerprint: "app-switcher-cycle", profileID: profileID
        )

        func press(_ button: RemoteButton) {
            monitor.handleSimulatedReport(
                reportID: 1, data: Data([UInt8(button.hidUsage), 0, 0, 0, 0, 0])
            )
            monitor.handleSimulatedReport(reportID: 1, data: Data(repeating: 0, count: 6))
        }

        press(.menu)
        let tabPressesAfterOpen = posted.filter { $0.0 == 48 && $0.1 }.count
        press(.right)
        // 第一次仍然先发方向键。
        #expect(posted.contains { $0.0 == 124 && $0.1 })
        // 核对后发现高亮没动：补一次 Tab 循环。
        scheduler.advance(
            toMilliseconds: HIDRemoteTiming.appSwitcherArrowNavigationCheckMilliseconds
        )
        #expect(posted.filter { $0.0 == 48 && $0.1 }.count == tabPressesAfterOpen + 1)
        #expect(diagnostics.contains { $0.contains("arrow_nav supported=false") })

        // 判定之后方向键直接走 Tab 循环，不再发方向键。
        posted.removeAll()
        press(.right)
        #expect(!posted.contains { $0.0 == 124 })
        #expect(posted.contains { $0.0 == 48 && $0.1 })
    }

    @Test func appSwitcherKeepsArrowNavigationWhenHighlightMoves() throws {
        let suiteName = "RemoteButtonsTests.appSwitcherArrowNav.\(UUID().uuidString)"
        let defaults = try #require(TestUserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let settings = AppSettings(defaults: defaults)
        settings.customMappingEnabled = true
        settings.setAction(.appSwitcher, for: .menu)
        let profileID = try #require(settings.selectedRemoteProfileID)
        let scheduler = RemoteButtonsTestScheduler()
        var posted: [(CGKeyCode, Bool, CGEventFlags)] = []
        var diagnostics: [String] = []
        var highlight = "Safari"
        let monitor = HIDRemoteMonitor(
            settings: settings,
            profileID: profileID,
            ownsEventSuppressor: false,
            scheduler: scheduler,
            runtimePermissions: { true },
            frontmostBundleIdentifier: { PresetApplication.codex.bundleIdentifier },
            diagnosticLogger: { diagnostics.append($0) },
            appSwitcherKeyStatePoster: { code, isDown, flags in
                posted.append((code, isDown, flags))
                return true
            },
            windowCounter: { _ in 2 },
            appSwitcherHighlightedTitle: { highlight }
        )
        monitor.connectSimulatedDevice(
            fingerprint: "app-switcher-arrow-nav", profileID: profileID
        )

        func press(_ button: RemoteButton) {
            monitor.handleSimulatedReport(
                reportID: 1, data: Data([UInt8(button.hidUsage), 0, 0, 0, 0, 0])
            )
            monitor.handleSimulatedReport(reportID: 1, data: Data(repeating: 0, count: 6))
        }

        press(.menu)
        let tabPressesAfterOpen = posted.filter { $0.0 == 48 && $0.1 }.count
        press(.right)
        #expect(posted.contains { $0.0 == 124 && $0.1 && $0.2.contains(.maskCommand) })
        // 高亮确实移动了：不再补 Tab 循环。
        highlight = "Chrome"
        scheduler.advance(
            toMilliseconds: HIDRemoteTiming.appSwitcherArrowNavigationCheckMilliseconds
        )
        #expect(diagnostics.contains { $0.contains("arrow_nav supported=true") })
        #expect(posted.filter { $0.0 == 48 && $0.1 }.count == tabPressesAfterOpen)
    }

    @Test func appSwitcherRetriesOpeningWhenSwitcherDidNotAppear() throws {
        let suiteName = "RemoteButtonsTests.appSwitcherOpenRetry.\(UUID().uuidString)"
        let defaults = try #require(TestUserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let settings = AppSettings(defaults: defaults)
        settings.customMappingEnabled = true
        settings.setAction(.appSwitcher, for: .menu)
        let profileID = try #require(settings.selectedRemoteProfileID)
        let scheduler = RemoteButtonsTestScheduler()
        var posted: [(CGKeyCode, Bool, CGEventFlags)] = []
        var diagnostics: [String] = []
        // Dock 窗口数一直不变：切换器没有出现。
        let monitor = HIDRemoteMonitor(
            settings: settings,
            profileID: profileID,
            ownsEventSuppressor: false,
            scheduler: scheduler,
            runtimePermissions: { true },
            frontmostBundleIdentifier: { PresetApplication.codex.bundleIdentifier },
            diagnosticLogger: { diagnostics.append($0) },
            appSwitcherKeyStatePoster: { code, isDown, flags in
                posted.append((code, isDown, flags))
                return true
            },
            windowCounter: { _ in 2 },
            appSwitcherHudState: { .absent },
            appSwitcherDockWindowCount: { 3 }
        )
        monitor.connectSimulatedDevice(
            fingerprint: "app-switcher-open-retry", profileID: profileID
        )

        func press(_ button: RemoteButton) {
            monitor.handleSimulatedReport(
                reportID: 1, data: Data([UInt8(button.hidUsage), 0, 0, 0, 0, 0])
            )
            monitor.handleSimulatedReport(reportID: 1, data: Data(repeating: 0, count: 6))
        }

        press(.menu)
        let tabPressesAfterOpen = posted.filter { $0.0 == 48 && $0.1 }.count
        scheduler.advance(
            toMilliseconds: HIDRemoteTiming.appSwitcherOpenVerificationMilliseconds
        )
        // 没打开就补发一次 Tab。
        #expect(posted.filter { $0.0 == 48 && $0.1 }.count == tabPressesAfterOpen + 1)
        #expect(diagnostics.contains { $0.contains("switcher_open retried=true") })
    }

    @Test func appSwitcherReopensSwitcherThatClosedByItself() throws {
        let suiteName = "RemoteButtonsTests.appSwitcherReopen.\(UUID().uuidString)"
        let defaults = try #require(TestUserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let settings = AppSettings(defaults: defaults)
        settings.customMappingEnabled = true
        settings.setAction(.appSwitcher, for: .menu)
        let profileID = try #require(settings.selectedRemoteProfileID)
        let scheduler = RemoteButtonsTestScheduler()
        var posted: [(CGKeyCode, Bool, CGEventFlags)] = []
        var diagnostics: [String] = []
        // 切换器打开时 Dock 多一个窗口，随后又自己关掉了。
        var dockWindows = 3
        let monitor = HIDRemoteMonitor(
            settings: settings,
            profileID: profileID,
            ownsEventSuppressor: false,
            scheduler: scheduler,
            runtimePermissions: { true },
            frontmostBundleIdentifier: { PresetApplication.codex.bundleIdentifier },
            diagnosticLogger: { diagnostics.append($0) },
            appSwitcherKeyStatePoster: { code, isDown, flags in
                posted.append((code, isDown, flags))
                return true
            },
            windowCounter: { _ in 2 },
            appSwitcherHudState: { .absent },
            appSwitcherDockWindowCount: { dockWindows }
        )
        monitor.connectSimulatedDevice(
            fingerprint: "app-switcher-reopen", profileID: profileID
        )

        func press(_ button: RemoteButton) {
            monitor.handleSimulatedReport(
                reportID: 1, data: Data([UInt8(button.hidUsage), 0, 0, 0, 0, 0])
            )
            monitor.handleSimulatedReport(reportID: 1, data: Data(repeating: 0, count: 6))
        }

        press(.menu)
        let poll = HIDRemoteTiming.appSwitcherFrontmostPollMilliseconds
        let tabPressesAfterOpen = posted.filter { $0.0 == 48 && $0.1 }.count
        // 切换器打开。
        dockWindows = 4
        scheduler.advance(toMilliseconds: poll * 2)
        #expect(!diagnostics.contains { $0.contains("switcher_reopen") })
        // 它又自己关掉了：补发一次 Tab 把它拉回来。
        dockWindows = 3
        scheduler.advance(toMilliseconds: poll * 4)
        #expect(posted.filter { $0.0 == 48 && $0.1 }.count == tabPressesAfterOpen + 1)
        #expect(diagnostics.contains { $0.contains("switcher_reopen attempt=1") })
    }

    @Test func appSwitcherKeepsSelectionWhenSwitcherClosesAfterNavigating() throws {
        let suiteName = "RemoteButtonsTests.appSwitcherReopenGuard.\(UUID().uuidString)"
        let defaults = try #require(TestUserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let settings = AppSettings(defaults: defaults)
        settings.customMappingEnabled = true
        settings.setAction(.appSwitcher, for: .menu)
        let profileID = try #require(settings.selectedRemoteProfileID)
        let scheduler = RemoteButtonsTestScheduler()
        var posted: [(CGKeyCode, Bool, CGEventFlags)] = []
        var diagnostics: [String] = []
        var dockWindows = 3
        let monitor = HIDRemoteMonitor(
            settings: settings,
            profileID: profileID,
            ownsEventSuppressor: false,
            scheduler: scheduler,
            runtimePermissions: { true },
            frontmostBundleIdentifier: { PresetApplication.codex.bundleIdentifier },
            diagnosticLogger: { diagnostics.append($0) },
            appSwitcherKeyStatePoster: { code, isDown, flags in
                posted.append((code, isDown, flags))
                return true
            },
            windowCounter: { _ in 2 },
            appSwitcherHudState: { .absent },
            appSwitcherHighlightedTitle: { "Safari" },
            appSwitcherDockWindowCount: { dockWindows }
        )
        monitor.connectSimulatedDevice(
            fingerprint: "app-switcher-reopen-guard", profileID: profileID
        )

        func press(_ button: RemoteButton) {
            monitor.handleSimulatedReport(
                reportID: 1, data: Data([UInt8(button.hidUsage), 0, 0, 0, 0, 0])
            )
            monitor.handleSimulatedReport(reportID: 1, data: Data(repeating: 0, count: 6))
        }

        press(.menu)
        let poll = HIDRemoteTiming.appSwitcherFrontmostPollMilliseconds
        dockWindows = 4
        scheduler.advance(toMilliseconds: poll * 2)
        // 用户已经用方向键选过东西（高亮标题固定不变，方向键核对会补一次循环）。
        press(.right)
        scheduler.advance(
            toMilliseconds: poll * 2
                + HIDRemoteTiming.appSwitcherArrowNavigationCheckMilliseconds
        )
        let tabPressesAfterNavigation = posted.filter { $0.0 == 48 && $0.1 }.count
        // 切换器这时自己关掉了：不能再补 Tab，否则会冲掉用户选好的高亮。
        dockWindows = 3
        scheduler.advance(toMilliseconds: poll * 6)
        #expect(posted.filter { $0.0 == 48 && $0.1 }.count == tabPressesAfterNavigation)
        #expect(!diagnostics.contains { $0.contains("switcher_reopen") })
    }

    @Test func appSwitcherHeldDirectionRepeatsSelection() throws {
        let suiteName = "RemoteButtonsTests.appSwitcherRepeat.\(UUID().uuidString)"
        let defaults = try #require(TestUserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let settings = AppSettings(defaults: defaults)
        settings.customMappingEnabled = true
        settings.setAction(.appSwitcher, for: .menu)
        let profileID = try #require(settings.selectedRemoteProfileID)
        let scheduler = RemoteButtonsTestScheduler()
        var posted: [(CGKeyCode, Bool, CGEventFlags)] = []
        var diagnostics: [String] = []
        let monitor = HIDRemoteMonitor(
            settings: settings,
            profileID: profileID,
            ownsEventSuppressor: false,
            scheduler: scheduler,
            runtimePermissions: { true },
            frontmostBundleIdentifier: { PresetApplication.codex.bundleIdentifier },
            diagnosticLogger: { diagnostics.append($0) },
            appSwitcherKeyStatePoster: { code, isDown, flags in
                posted.append((code, isDown, flags))
                return true
            },
            // 固定 HUD 状态与 Dock 窗口数：本用例只关心连发与收尾汇总，
            // 不该让 500ms 轮询去查真实辅助功能树。
            appSwitcherHudState: { .absent },
            appSwitcherDockWindowCount: { 3 }
        )
        monitor.connectSimulatedDevice(
            fingerprint: "app-switcher-repeat", profileID: profileID
        )

        func press(_ button: RemoteButton) {
            monitor.handleSimulatedReport(
                reportID: 1, data: Data([UInt8(button.hidUsage), 0, 0, 0, 0, 0])
            )
            monitor.handleSimulatedReport(reportID: 1, data: Data(repeating: 0, count: 6))
        }

        press(.menu)
        monitor.handleSimulatedReport(
            reportID: 1, data: Data([UInt8(RemoteButton.left.hidUsage), 0, 0, 0, 0, 0])
        )
        #expect(posted.filter { $0.0 == 123 }.count == 2)

        scheduler.advance(toMilliseconds: HIDRemoteTiming.repeatStartMilliseconds)
        #expect(posted.filter { $0.0 == 123 }.count == 4)

        scheduler.advance(toMilliseconds: HIDRemoteTiming.repeatStartMilliseconds + 100)
        #expect(posted.filter { $0.0 == 123 }.count == 6)

        monitor.handleSimulatedReport(reportID: 1, data: Data(repeating: 0, count: 6))
        scheduler.advance(toMilliseconds: HIDRemoteTiming.repeatStartMilliseconds + 500)
        #expect(posted.filter { $0.0 == 123 }.count == 6)
        // 连发只累加计数：会话期间不再逐次写日志，否则按住不放会一直刷。
        #expect(!diagnostics.contains { $0.contains("phase=repeat") })

        // 超时收尾那一行必须带着本会话的连发次数与方向，否则「按住移动了多少次」
        // 这条信息就丢了。上面推进了两次，各触发一次连发。
        let sessionEnd = HIDRemoteTiming.repeatStartMilliseconds + 500
            + HIDRemoteTiming.appSwitcherTimeoutMilliseconds + 600
        scheduler.advance(toMilliseconds: sessionEnd)
        let ended = try #require(diagnostics.last { $0.contains("HID APP SWITCHER ended") })
        #expect(ended.contains("reason=timeout"))
        #expect(ended.contains("repeat_count=2"))
        #expect(ended.contains("repeat_buttons=left:2"))
    }

    @Test(arguments: [true, false])
    func appSwitcherRemoteControlsNavigateConfirmAndReportFinalFrontmostApp(isSeized: Bool) throws {
        let suiteName = "RemoteButtonsTests.appSwitcherControls.\(UUID().uuidString)"
        let defaults = try #require(TestUserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let settings = AppSettings(defaults: defaults)
        settings.customMappingEnabled = true
        settings.setAction(.appSwitcher, for: .menu)
        let profileID = try #require(settings.selectedRemoteProfileID)
        let scheduler = RemoteButtonsTestScheduler()
        var frontmost = PresetApplication.codex.bundleIdentifier
        var posted: [(CGKeyCode, Bool, CGEventFlags)] = []
        var diagnostics: [String] = []
        var restoreCalls: [(String?, String?)] = []
        let suppressor = KeyboardEventSuppressor()
        let monitor = HIDRemoteMonitor(
            settings: settings,
            profileID: profileID,
            eventSuppressor: suppressor,
            ownsEventSuppressor: false,
            scheduler: scheduler,
            runtimePermissions: { true },
            frontmostBundleIdentifier: { frontmost },
            diagnosticLogger: { diagnostics.append($0) },
            appSwitcherKeyStatePoster: { code, isDown, flags in
                posted.append((code, isDown, flags))
                return true
            },
            minimizedWindowRestorer: { bundle, origin in
                restoreCalls.append((bundle, origin))
                return .skippedVisibleWindow
            }
        )
        monitor.connectSimulatedDevice(
            fingerprint: "app-switcher-controls", profileID: profileID, isSeized: isSeized
        )

        func press(_ button: RemoteButton) throws {
            let report = Data([UInt8(button.hidUsage), 0, 0, 0, 0, 0])
            monitor.handleSimulatedReport(reportID: 1, data: report)
            if button == .left || button == .right {
                let nativeDown = try #require(CGEvent(
                    keyboardEventSource: nil,
                    virtualKey: button == .left ? 123 : 124,
                    keyDown: true
                ))
                nativeDown.setIntegerValueField(.keyboardEventKeyboardType, value: 40)
                #expect(suppressor.handle(type: .keyDown, event: nativeDown))
            }
            monitor.handleSimulatedReport(reportID: 1, data: Data(repeating: 0, count: 6))
            if button == .left || button == .right {
                let nativeUp = try #require(CGEvent(
                    keyboardEventSource: nil,
                    virtualKey: button == .left ? 123 : 124,
                    keyDown: false
                ))
                nativeUp.setIntegerValueField(.keyboardEventKeyboardType, value: 40)
                #expect(suppressor.handle(type: .keyUp, event: nativeUp))
            }
        }

        try press(.menu)
        try press(.right)
        try press(.left)
        try press(.ok)
        #expect(posted.count == 8)
        #expect(posted.last?.0 == KeyboardInjector.leftOptionKeyCode)
        #expect(posted.last?.1 == true)
        scheduler.advance(
            toMilliseconds: KeyboardInjector.AppSwitcherSession.optionHoldMilliseconds
        )
        #expect(posted.count == 9)
        #expect(posted.last?.0 == KeyboardInjector.leftCommandKeyCode)
        #expect(posted.last?.1 == false)
        #expect(posted.last?.2 == .maskAlternate)
        scheduler.advance(
            toMilliseconds: KeyboardInjector.AppSwitcherSession.optionHoldMilliseconds
                + KeyboardInjector.AppSwitcherSession.optionReleaseMilliseconds
        )
        #expect(posted.count == 10)
        #expect(posted.last?.0 == KeyboardInjector.leftOptionKeyCode)
        #expect(posted.last?.2.isEmpty == true)
        frontmost = PresetApplication.safari.bundleIdentifier
        scheduler.advance(
            toMilliseconds: HIDRemoteTiming.appSwitcherMinimizedRestoreProbeMilliseconds
        )

        #expect(restoreCalls.count == 1)
        #expect(restoreCalls.first?.0 == PresetApplication.safari.bundleIdentifier)
        #expect(restoreCalls.first?.1 == PresetApplication.codex.bundleIdentifier)
        #expect(diagnostics.contains { $0.contains("restore attempt=0") })
        scheduler.advance(
            toMilliseconds: HIDRemoteTiming.appSwitcherModifierWatchdogMilliseconds
        )
        #expect(!diagnostics.contains { $0.contains("watchdog") })

        #expect(posted.map { $0.0 } == [
            KeyboardInjector.leftCommandKeyCode, 48, 48,
            124, 124, 123, 123,
            KeyboardInjector.leftOptionKeyCode,
            KeyboardInjector.leftCommandKeyCode,
            KeyboardInjector.leftOptionKeyCode,
        ])
        #expect(posted.map { $0.1 } == [
            true, true, false, true, false, true, false, true, false, false,
        ])
        #expect(diagnostics.contains { $0.contains("ended reason=confirmed confirmed=true") })
        #expect(diagnostics.contains {
            $0.contains("selection bundle_id=\(PresetApplication.safari.bundleIdentifier)")
        })
        #expect(scheduler.pendingTaskCount == 0)
    }

    @Test func appSwitcherBackTimeoutAndFrontmostChangeReleaseCommand() throws {
        let suiteName = "RemoteButtonsTests.appSwitcherCancellation.\(UUID().uuidString)"
        let defaults = try #require(TestUserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let settings = AppSettings(defaults: defaults)
        settings.customMappingEnabled = true
        settings.setAction(.appSwitcher, for: .menu)
        let profileID = try #require(settings.selectedRemoteProfileID)

        func runCancellation(
            advanceMilliseconds: UInt64? = nil,
            pressBack: Bool = false,
            dismissExternally: Bool = false,
            hudState: KeyboardInjector.AppSwitcherHudState = .visible(
                selectedBundleIdentifier: PresetApplication.safari.bundleIdentifier
            )
        ) -> (posted: [(CGKeyCode, Bool, CGEventFlags)], diagnostics: [String]) {
            let scheduler = RemoteButtonsTestScheduler()
            var frontmost = PresetApplication.codex.bundleIdentifier
            var posted: [(CGKeyCode, Bool, CGEventFlags)] = []
            var diagnostics: [String] = []
            var dismissHandler: (() -> Void)?
            let monitor = HIDRemoteMonitor(
                settings: settings,
                profileID: profileID,
                ownsEventSuppressor: false,
                scheduler: scheduler,
                runtimePermissions: { true },
                frontmostBundleIdentifier: { frontmost },
                diagnosticLogger: { diagnostics.append($0) },
                appSwitcherKeyStatePoster: { code, isDown, flags in
                    posted.append((code, isDown, flags))
                    return true
                },
                appSwitcherHudState: { hudState },
                appSwitcherDismissObserverInstaller: { handler in
                    dismissHandler = handler
                    return {}
                }
            )
            monitor.connectSimulatedDevice(fingerprint: UUID().uuidString, profileID: profileID)

            func press(_ button: RemoteButton) {
                let report = Data([UInt8(button.hidUsage), 0, 0, 0, 0, 0])
                monitor.handleSimulatedReport(reportID: 1, data: report)
                monitor.handleSimulatedReport(reportID: 1, data: Data(repeating: 0, count: 6))
            }

            press(.menu)
            if pressBack { press(.back) }
            if dismissExternally { dismissHandler?() }
            if let advanceMilliseconds {
                scheduler.advance(toMilliseconds: advanceMilliseconds)
            }
            return (posted, diagnostics)
        }

        let back = runCancellation(pressBack: true)
        #expect(back.posted.last?.0 == KeyboardInjector.leftCommandKeyCode)
        #expect(back.posted.last?.1 == false)
        // 取消必须在 Command 仍按住时先发 Escape：只松 Command 会被系统当成确认高亮 App。
        let backTail = back.posted.suffix(3).map { $0.0 }
        #expect(Array(backTail) == [53, 53, KeyboardInjector.leftCommandKeyCode])
        #expect(back.diagnostics.contains { $0.contains("ended reason=back") })

        let timeout = runCancellation(
            advanceMilliseconds: HIDRemoteTiming.appSwitcherTimeoutMilliseconds
        )
        #expect(timeout.posted.last?.0 == KeyboardInjector.leftCommandKeyCode)
        #expect(timeout.posted.last?.1 == false)
        #expect(timeout.diagnostics.contains { $0.contains("ended reason=timeout") })

        // 用户在切换器外点了鼠标（切换器被系统关掉）：只释放 ⌘，不能补 Escape。
        let dismissed = runCancellation(dismissExternally: true)
        #expect(dismissed.posted.last?.0 == KeyboardInjector.leftCommandKeyCode)
        #expect(dismissed.posted.last?.1 == false)
        #expect(!dismissed.posted.contains { $0.0 == 53 })
        #expect(dismissed.diagnostics.contains {
            $0.contains("ended reason=mouse_click")
        })

        // 辅助功能说 HUD 消失了：不结束会话（macOS 13 上这个信号不可靠）。
        let hudAbsent = runCancellation(
            advanceMilliseconds: HIDRemoteTiming.appSwitcherFrontmostPollMilliseconds * 4,
            hudState: .absent
        )
        #expect(!hudAbsent.diagnostics.contains { $0.contains("ended reason=") })
        #expect(!hudAbsent.posted.contains { $0.0 == 55 && !$0.1 })

        // HUD 还在：会话保持，⌘ 不释放。
        let hudVisible = runCancellation(
            advanceMilliseconds: HIDRemoteTiming.appSwitcherFrontmostPollMilliseconds * 4
        )
        #expect(!hudVisible.diagnostics.contains { $0.contains("ended reason=hud_dismissed") })
    }

    @Test func appSwitcherSessionUnboundKeyEndsSessionWithoutPerformingItsAction() throws {
        let suiteName = "RemoteButtonsTests.appSwitcherUnboundExit.\(UUID().uuidString)"
        let defaults = try #require(TestUserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let settings = AppSettings(defaults: defaults)
        settings.customMappingEnabled = true
        settings.setAction(.appSwitcher, for: .ok)
        settings.setAction(.escape, for: .tv)
        let profileID = try #require(settings.selectedRemoteProfileID)
        let scheduler = RemoteButtonsTestScheduler()
        var posted: [(CGKeyCode, Bool, CGEventFlags)] = []
        var performedActions: [ButtonAction] = []
        var diagnostics: [String] = []
        let monitor = HIDRemoteMonitor(
            settings: settings,
            profileID: profileID,
            ownsEventSuppressor: false,
            scheduler: scheduler,
            runtimePermissions: { true },
            actionPerformer: { _, _, configured in
                performedActions.append(configured.action)
                return true
            },
            frontmostBundleIdentifier: { PresetApplication.codex.bundleIdentifier },
            diagnosticLogger: { diagnostics.append($0) },
            appSwitcherKeyStatePoster: { code, isDown, flags in
                posted.append((code, isDown, flags))
                return true
            },
            appSwitcherDismissObserverInstaller: { _ in {} }
        )
        monitor.connectSimulatedDevice(fingerprint: UUID().uuidString, profileID: profileID)

        func press(_ button: RemoteButton) {
            monitor.handleSimulatedReport(
                reportID: 1,
                data: Data([UInt8(button.hidUsage), 0, 0, 0, 0, 0])
            )
            monitor.handleSimulatedReport(reportID: 1, data: Data(repeating: 0, count: 6))
        }

        press(.ok)
        // 未绑定「切换 App」的按键只结束会话，不执行 TV 保存的 Escape。
        press(.tv)

        #expect(performedActions.isEmpty)
        #expect(posted.map { $0.0 } == [
            KeyboardInjector.leftCommandKeyCode, 48, 48, 53, 53,
            KeyboardInjector.leftCommandKeyCode,
        ])
        #expect(posted.map { $0.1 } == [true, true, false, true, false, false])
        #expect(posted[3].2 == .maskCommand)
        #expect(posted[4].2 == .maskCommand)
        #expect(posted[5].2.isEmpty)
        #expect(diagnostics.contains { $0.contains("ended_by button=tv phase=session") })
        #expect(diagnostics.contains { $0.contains("ended reason=unrelated_button_tv") })
    }

    @Test func appSwitcherSessionBindingsIgnoreDoubleAndLongTriggers() throws {
        let suiteName = "RemoteButtonsTests.appSwitcherTriggers.\(UUID().uuidString)"
        let defaults = try #require(TestUserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let settings = AppSettings(defaults: defaults)
        settings.customMappingEnabled = true
        settings.setAction(.appSwitcher, for: .menu)
        settings.setAction(.escape, for: .menu, trigger: .doubleClick)
        settings.setAction(.returnKey, for: .menu, trigger: .longPress)
        let profileID = try #require(settings.selectedRemoteProfileID)
        let scheduler = RemoteButtonsTestScheduler()
        var posted: [(CGKeyCode, Bool, CGEventFlags)] = []
        var performedActions: [ButtonAction] = []
        let monitor = HIDRemoteMonitor(
            settings: settings,
            profileID: profileID,
            ownsEventSuppressor: false,
            scheduler: scheduler,
            runtimePermissions: { true },
            actionPerformer: { _, _, configured in
                performedActions.append(configured.action)
                return true
            },
            frontmostBundleIdentifier: { PresetApplication.codex.bundleIdentifier },
            appSwitcherKeyStatePoster: { code, isDown, flags in
                posted.append((code, isDown, flags))
                return true
            },
            appSwitcherDismissObserverInstaller: { _ in {} }
        )
        monitor.connectSimulatedDevice(fingerprint: UUID().uuidString, profileID: profileID)

        func press(_ button: RemoteButton) {
            monitor.handleSimulatedReport(
                reportID: 1,
                data: Data([UInt8(button.hidUsage), 0, 0, 0, 0, 0])
            )
            monitor.handleSimulatedReport(reportID: 1, data: Data(repeating: 0, count: 6))
        }

        press(.menu)
        // 配置了双击后，单击动作要等双击窗口结束才提交，会话此时才真正打开。
        scheduler.advance(toMilliseconds: HIDRemoteTiming.doubleClickMilliseconds)
        press(.menu)

        #expect(performedActions.isEmpty)
        #expect(posted.map { $0.0 } == [
            KeyboardInjector.leftCommandKeyCode, 48, 48, 48, 48,
        ])
        #expect(posted.map { $0.1 } == [true, true, false, true, false])
        #expect(posted.allSatisfy { $0.2.contains(.maskCommand) })
    }

    @Test func appSwitcherSessionTVAdvancesOnlyWhenBoundToSwitcher() throws {
        let suiteName = "RemoteButtonsTests.appSwitcherTV.\(UUID().uuidString)"
        let defaults = try #require(TestUserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let settings = AppSettings(defaults: defaults)
        settings.customMappingEnabled = true
        settings.setAction(.appSwitcher, for: .ok)
        settings.setAction(.appSwitcher, for: .tv)
        let profileID = try #require(settings.selectedRemoteProfileID)
        let scheduler = RemoteButtonsTestScheduler()
        var posted: [(CGKeyCode, Bool, CGEventFlags)] = []
        let monitor = HIDRemoteMonitor(
            settings: settings,
            profileID: profileID,
            ownsEventSuppressor: false,
            scheduler: scheduler,
            runtimePermissions: { true },
            actionPerformer: { _, _, _ in true },
            frontmostBundleIdentifier: { PresetApplication.codex.bundleIdentifier },
            appSwitcherKeyStatePoster: { code, isDown, flags in
                posted.append((code, isDown, flags))
                return true
            },
            appSwitcherDismissObserverInstaller: { _ in {} }
        )
        monitor.connectSimulatedDevice(fingerprint: UUID().uuidString, profileID: profileID)

        func press(_ button: RemoteButton) {
            monitor.handleSimulatedReport(
                reportID: 1,
                data: Data([UInt8(button.hidUsage), 0, 0, 0, 0, 0])
            )
            monitor.handleSimulatedReport(reportID: 1, data: Data(repeating: 0, count: 6))
        }

        press(.ok)
        press(.tv)

        #expect(posted.map { $0.0 } == [
            KeyboardInjector.leftCommandKeyCode, 48, 48, 48, 48,
        ])
        #expect(posted.map { $0.1 } == [true, true, false, true, false])
        #expect(posted.allSatisfy { $0.2.contains(.maskCommand) })
    }

    @Test func appSwitcherSessionEndsOnDelayedActionFromBeforeSession() throws {
        let suiteName = "RemoteButtonsTests.appSwitcherLateAction.\(UUID().uuidString)"
        let defaults = try #require(TestUserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let settings = AppSettings(defaults: defaults)
        settings.customMappingEnabled = true
        settings.setAction(.appSwitcher, for: .menu)
        settings.setAction(.showDesktop, for: .home)
        settings.setAction(.escape, for: .home, trigger: .doubleClick)
        let profileID = try #require(settings.selectedRemoteProfileID)
        let scheduler = RemoteButtonsTestScheduler()
        var posted: [(CGKeyCode, Bool, CGEventFlags)] = []
        var performedActions: [ButtonAction] = []
        var diagnostics: [String] = []
        let monitor = HIDRemoteMonitor(
            settings: settings,
            profileID: profileID,
            ownsEventSuppressor: false,
            scheduler: scheduler,
            runtimePermissions: { true },
            actionPerformer: { _, _, configured in
                performedActions.append(configured.action)
                return true
            },
            frontmostBundleIdentifier: { PresetApplication.codex.bundleIdentifier },
            diagnosticLogger: { diagnostics.append($0) },
            appSwitcherKeyStatePoster: { code, isDown, flags in
                posted.append((code, isDown, flags))
                return true
            },
            appSwitcherDismissObserverInstaller: { _ in {} }
        )
        monitor.connectSimulatedDevice(fingerprint: UUID().uuidString, profileID: profileID)

        func press(_ button: RemoteButton) {
            monitor.handleSimulatedReport(
                reportID: 1,
                data: Data([UInt8(button.hidUsage), 0, 0, 0, 0, 0])
            )
            monitor.handleSimulatedReport(reportID: 1, data: Data(repeating: 0, count: 6))
        }

        // home 配置了双击，单击要等双击窗口结束才提交；在此之前切换器会话已经打开。
        press(.home)
        press(.menu)
        let countAfterEntry = posted.count
        scheduler.advance(toMilliseconds: HIDRemoteTiming.doubleClickMilliseconds)

        // 迟到动作只结束会话，不执行 home 的 showDesktop。
        #expect(performedActions.isEmpty)
        #expect(posted.count == countAfterEntry + 3)
        #expect(posted.suffix(3).map { $0.0 } == [
            53, 53, KeyboardInjector.leftCommandKeyCode,
        ])
        #expect(diagnostics.contains {
            $0.contains("ended reason=unrelated_action_\(ButtonAction.showDesktop.rawValue)")
        })
    }

    @Test func customShortcutPostsRecordedCombinationAndSingleKeyAndRequiresAccessibility() {
        let shortcut = CustomKeyboardShortcut(
            keyCode: 40,
            modifierFlags: [.control, .option],
            keyLabel: "K"
        )
        var posted: (CGKeyCode, CGEventFlags)?

        #expect(KeyboardInjector.send(
            .customShortcut,
            shortcut: shortcut,
            accessibilityTrusted: { true },
            keyPoster: { _, _ in
                Issue.record("Custom shortcut must use the shared transaction")
                return true
            },
            shortcutEventPoster: { event in
                if event.type == .keyDown {
                    posted = (CGKeyCode(event.getIntegerValueField(.keyboardEventKeycode)), event.flags)
                }
                return true
            },
            shortcutHardwareFlags: { [] }
        ))
        #expect(posted?.0 == 40)
        #expect(posted?.1.contains([.maskControl, .maskAlternate]) == true)

        let singleKey = CustomKeyboardShortcut(
            keyCode: 49,
            modifierFlags: [],
            keyLabel: "Space"
        )
        posted = nil
        #expect(KeyboardInjector.send(
            .customShortcut,
            shortcut: singleKey,
            accessibilityTrusted: { true },
            keyPoster: { _, _ in
                Issue.record("Bare shortcut must use the shared transaction")
                return true
            },
            shortcutEventPoster: { event in
                if event.type == .keyDown {
                    posted = (CGKeyCode(event.getIntegerValueField(.keyboardEventKeycode)), event.flags)
                }
                return true
            },
            shortcutHardwareFlags: { [] }
        ))
        #expect(posted?.0 == 49)
        #expect(posted?.1.isEmpty == true)

        posted = nil
        #expect(!KeyboardInjector.send(
            .customShortcut,
            shortcut: shortcut,
            accessibilityTrusted: { false },
            keyPoster: { code, flags in
                posted = (code, flags)
                return true
            }
        ))
        #expect(posted == nil)
    }

    @Test func fixedCompoundShortcutsPostExpectedKeyCodesAndModifiers() {
        let expected: [(ButtonAction, CGKeyCode, CGEventFlags)] = [
            (.commandReturn, 36, .maskCommand),
            (.shiftReturn, 36, .maskShift),
            (.commandCopy, 8, .maskCommand),
            (.commandPaste, 9, .maskCommand),
            (.commandClose, 13, .maskCommand),
            (.commandQuit, 12, .maskCommand),
            (.commandCut, 7, .maskCommand),
            (.commandSelectAll, 0, .maskCommand),
            (.commandUndo, 6, .maskCommand),
            (.commandRedo, 6, [.maskCommand, .maskShift]),
            (.commandFind, 3, .maskCommand),
            (.commandSave, 1, .maskCommand),
            (.commandDelete, 51, .maskCommand),
            (.commandMinimize, 46, .maskCommand),
            (.toggleFullScreen, 3, [.maskControl, .maskCommand]),
            (.commandNewTab, 17, .maskCommand),
            (.commandPreviousTab, 33, [.maskShift, .maskCommand]),
            (.commandNextTab, 30, [.maskShift, .maskCommand]),
            (.commandNextWindow, 50, .maskCommand),
            (.commandHide, 4, .maskCommand),
            (.commandNew, 45, .maskCommand),
        ]

        for (action, keyCode, modifiers) in expected {
            var events: [ShortcutLifecycleTests.Edge] = []
            #expect(KeyboardInjector.send(
                action,
                accessibilityTrusted: { true },
                keyPoster: { _, _ in
                    Issue.record("Built-in combinations must use the shared physical sequence")
                    return true
                },
                shortcutEventPoster: { events.append(ShortcutLifecycleTests.Edge($0)); return true },
                shortcutHardwareFlags: { [] }
            ))
            let primary = events.filter { $0.type == .keyDown || $0.type == .keyUp }
            #expect(primary.map(\.code) == [keyCode, keyCode])
            #expect(primary.map(\.type) == [.keyDown, .keyUp])
            #expect(primary.allSatisfy { $0.flags.contains(modifiers) })
            let modifierCount = [
                CGEventFlags.maskControl,
                .maskAlternate,
                .maskShift,
                .maskCommand,
                .maskSecondaryFn,
            ].filter { modifiers.contains($0) }.count
            #expect(events.count == modifierCount * 2 + 2)
            #expect(events.prefix(modifierCount).allSatisfy { $0.type == .flagsChanged })
            #expect(events.suffix(modifierCount).allSatisfy { $0.type == .flagsChanged })
            #expect(
                events.prefix(modifierCount).map(\.code) ==
                    Array(events.suffix(modifierCount).map(\.code).reversed())
            )
            #expect(events.last?.flags.isEmpty == true)
        }

        var systemTypes: [Int32] = []
        for action in [ButtonAction.playPause, .previousCommandLeft, .nextCommandRight] {
            #expect(KeyboardInjector.send(
                action,
                accessibilityTrusted: { true },
                systemKeyPoster: { systemTypes.append($0) }
            ))
        }
        #expect(systemTypes == [16, 18, 17])
    }

    /// 调度中心等 WindowServer 符号快捷键不认箭头事件上的 flags，必须显式投递
    /// Control 的按下/抬起边沿，并让箭头带 Fn + NumericPad（真实键盘恒带）。
    /// 四个动作的序列必须是：Control down → arrow down → arrow up → Control up。
    @Test func systemWindowGesturesPostControlEdgesAroundTheArrow() {
        let expected: [(ButtonAction, CGKeyCode)] = [
            (.missionControl, 126),
            (.applicationWindows, 125),
            (.spaceLeft, 123),
            (.spaceRight, 124),
        ]
        let arrowFlags: CGEventFlags = [.maskControl, .maskSecondaryFn, .maskNumericPad]

        for (action, arrow) in expected {
            var events: [(CGKeyCode, Bool, CGEventFlags)] = []
            #expect(KeyboardInjector.send(
                action,
                accessibilityTrusted: { true },
                keyPoster: { _, _ in
                    Issue.record("\(action) 不应走单键注入路径")
                    return true
                },
                keyStatePoster: { code, isDown, flags in
                    events.append((code, isDown, flags))
                    return true
                }
            ))
            #expect(events.map(\.0) == [59, arrow, arrow, 59])
            #expect(events.map(\.1) == [true, true, false, false])
            #expect(events[0].2 == .maskControl)
            #expect(events[1].2 == arrowFlags)
            #expect(events[2].2 == arrowFlags)
            #expect(events[3].2 == [])
        }
    }

    /// 锁屏与系统截屏同样是 WindowServer 符号快捷键，必须按真实键入顺序
    /// 先按下全部修饰键、再按目标键、最后逆序抬起。
    @Test func lockScreenAndScreenshotPostModifierEdgesInTypingOrder() {
        var lockEvents: [(CGKeyCode, Bool, CGEventFlags)] = []
        #expect(KeyboardInjector.send(
            .lockScreen,
            accessibilityTrusted: { true },
            keyPoster: { _, _ in
                Issue.record("锁屏不应走单键注入路径")
                return true
            },
            keyStatePoster: { code, isDown, flags in
                lockEvents.append((code, isDown, flags))
                return true
            }
        ))
        #expect(lockEvents.map(\.0) == [59, 55, 12, 12, 55, 59])
        #expect(lockEvents.map(\.1) == [true, true, true, false, false, false])
        #expect(lockEvents[0].2 == .maskControl)
        #expect(lockEvents[1].2 == [.maskControl, .maskCommand])
        #expect(lockEvents[2].2 == [.maskControl, .maskCommand])
        #expect(lockEvents[4].2 == .maskControl)
        #expect(lockEvents[5].2 == [])

        var shotEvents: [(CGKeyCode, Bool, CGEventFlags)] = []
        #expect(KeyboardInjector.send(
            .screenshot,
            accessibilityTrusted: { true },
            keyPoster: { _, _ in
                Issue.record("截屏不应走单键注入路径")
                return true
            },
            keyStatePoster: { code, isDown, flags in
                shotEvents.append((code, isDown, flags))
                return true
            }
        ))
        #expect(shotEvents.map(\.0) == [55, 56, 20, 20, 56, 55])
        #expect(shotEvents.map(\.1) == [true, true, true, false, false, false])
        #expect(shotEvents[0].2 == .maskCommand)
        #expect(shotEvents[1].2 == [.maskCommand, .maskShift])
        #expect(shotEvents[2].2 == [.maskCommand, .maskShift])
        #expect(shotEvents[4].2 == .maskCommand)
        #expect(shotEvents[5].2 == [])
    }

    @Test func phoneVoicePostsFunctionKeyDownAndUp() {
        var posted: [(CGKeyCode, Bool, CGEventFlags)] = []
        let poster: KeyboardInjector.KeyStatePoster = { code, isDown, flags in
            posted.append((code, isDown, flags))
            return true
        }

        #expect(KeyboardInjector.setFunctionKeyPressed(
            true,
            accessibilityTrusted: { true },
            keyStatePoster: poster
        ))
        #expect(KeyboardInjector.setFunctionKeyPressed(
            false,
            accessibilityTrusted: { true },
            keyStatePoster: poster
        ))
        #expect(posted.count == 2)
        #expect(posted[0].0 == KeyboardInjector.functionKeyCode)
        #expect(posted[0].1)
        #expect(posted[0].2 == .maskSecondaryFn)
        #expect(posted[1].0 == KeyboardInjector.functionKeyCode)
        #expect(!posted[1].1)
        #expect(posted[1].2.isEmpty)
    }

    @Test func phoneVoiceFunctionKeyRequiresAccessibility() {
        var didPost = false
        #expect(!KeyboardInjector.setFunctionKeyPressed(
            true,
            accessibilityTrusted: { false },
            keyStatePoster: { _, _, _ in
                didPost = true
                return true
            }
        ))
        #expect(!didPost)
    }

    @Test func mouseMoveActionSendsConfiguredDistance() {
        var moves: [(MouseMoveDirection, Int)] = []
        let handled = KeyboardInjector.send(
            .mouseMoveRight,
            mouseMoveDistance: 37,
            accessibilityTrusted: { true },
            mouseMovePoster: { direction, distance in
                moves.append((direction, distance))
                return true
            }
        )
        #expect(handled)
        #expect(moves.count == 1)
        #expect(moves.first?.0 == .right)
        #expect(moves.first?.1 == 37)

        var defaultDistance = 0
        _ = KeyboardInjector.send(
            .mouseMoveUp,
            accessibilityTrusted: { true },
            mouseMovePoster: { _, distance in
                defaultDistance = distance
                return true
            }
        )
        #expect(defaultDistance == ConfiguredButtonAction.defaultMouseMoveDistance)
    }

    @Test func unconfiguredCustomShortcutDoesNotReportPermissionFailure() {
        #expect(KeyboardInjector.send(
            .customShortcut,
            accessibilityTrusted: { false }
        ))
    }

    @Test func missingApplicationIsHandledWithoutPermissionFailure() {
        #expect(KeyboardInjector.send(.openCodex, applicationURL: { _ in nil }))
        #expect(KeyboardInjector.send(.openCustomApplication))
    }

    @Test func reportsFinalResultThroughCompletion() {
        struct LaunchFailure: Error {}
        let appURL = URL(fileURLWithPath: "/Applications/Codex.app")
        var failedResults: [Bool] = []
        _ = KeyboardInjector.send(
            .openCodex,
            applicationURL: { _ in appURL },
            applicationOpener: { _, _, completion in
                completion(nil, LaunchFailure())
            },
            frontmostApplication: { nil },
            completion: { failedResults.append($0) }
        )
        #expect(failedResults == [false])

        var openedResults: [Bool] = []
        _ = KeyboardInjector.send(
            .openCodex,
            applicationURL: { _ in appURL },
            applicationOpener: { _, _, completion in
                completion(4_242, nil)
            },
            frontmostApplication: { nil },
            completion: { openedResults.append($0) }
        )
        #expect(openedResults == [true])

        var missingResults: [Bool] = []
        _ = KeyboardInjector.send(
            .openCodex,
            applicationURL: { _ in nil },
            completion: { missingResults.append($0) }
        )
        #expect(missingResults == [false])

        var keyResults: [Bool] = []
        _ = KeyboardInjector.send(
            .commandCopy,
            accessibilityTrusted: { true },
            keyPoster: { _, _ in
                Issue.record("Built-in copy must use the shared physical sequence")
                return true
            },
            shortcutEventPoster: { _ in true },
            shortcutHardwareFlags: { [] },
            completion: { keyResults.append($0) }
        )
        #expect(keyResults == [true])

        var failedKeyResults: [Bool] = []
        _ = KeyboardInjector.send(
            .commandCopy,
            accessibilityTrusted: { true },
            shortcutEventPoster: { $0.type != .keyDown },
            shortcutHardwareFlags: { [] },
            completion: { failedKeyResults.append($0) }
        )
        #expect(failedKeyResults == [false])

        var deniedResults: [Bool] = []
        _ = KeyboardInjector.send(
            .commandCopy,
            accessibilityTrusted: { false },
            completion: { deniedResults.append($0) }
        )
        #expect(deniedResults == [false])
    }

    @Test func toggleDarkModeKeepsItsNameCategoryAndBoundaries() throws {
        let suiteName = "RemoteButtonsTests.toggleDarkMode.\(UUID().uuidString)"
        let defaults = try #require(TestUserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let settings = AppSettings(defaults: defaults)

        #expect(ButtonAction.toggleDarkMode.rawValue == "toggleDarkMode")
        #expect(ButtonAction.toggleDarkMode.category == .systemAndMedia)
        #expect(!ButtonAction.toggleDarkMode.allowsRepeat)
        #expect(!ButtonAction.toggleDarkMode.isAppInternal)
        #expect(ButtonAction.toggleDarkMode.presetApplication == nil)
        #expect(!ButtonAction.toggleDarkMode.requiresAccessibilityForAction)
        #expect(ConfiguredButtonAction(action: .toggleDarkMode, shortcut: nil).showsActionSuccessFeedback)
        #expect(ButtonAction.pickerActions(
            installedBundleIdentifiers: [],
            current: .disabled,
            experimentalContinuousRecordingEnabled: false
        ).contains(.toggleDarkMode))

        let chinese = LocalizationStore(
            settings: settings,
            resourceBundle: RemoteMicResourceBundle.mainOrDevelopment
        )
        chinese.select(.simplifiedChinese)
        #expect(ButtonAction.toggleDarkMode.displayName(using: chinese) == "切换深色模式")

        let english = LocalizationStore(
            settings: settings,
            resourceBundle: RemoteMicResourceBundle.mainOrDevelopment
        )
        english.select(.english)
        #expect(ButtonAction.toggleDarkMode.displayName(using: english) == "Toggle Dark Mode")
    }

    @Test func toggleDarkModeUsesAppearanceToggleWithoutAccessibility() {
        var completed: [Bool] = []
        var operationID: String?
        var toggleCalls = 0
        let handled = KeyboardInjector.send(
            .toggleDarkMode,
            accessibilityTrusted: { false },
            keyPoster: { _, _ in
                Issue.record("外观切换不应走键盘注入路径")
                return false
            },
            appearanceToggle: { id, completion in
                operationID = id
                toggleCalls += 1
                completion(.toggled(isDark: true))
            },
            completion: { completed.append($0) }
        )
        #expect(handled)
        #expect(toggleCalls == 1)
        #expect(operationID?.isEmpty == false)
        #expect(completed == [true])

        completed = []
        let failedHandled = KeyboardInjector.send(
            .toggleDarkMode,
            accessibilityTrusted: { false },
            appearanceToggle: { _, completion in completion(.permissionDenied) },
            completion: { completed.append($0) }
        )
        #expect(failedHandled)
        #expect(completed == [false])
    }

    @Test func keyPosterFailureReturnsFalseAndLogsStableReason() {
        var results: [Bool] = []
        var logs: [String] = []
        let handled = KeyboardInjector.send(
            .returnKey,
            accessibilityTrusted: { true },
            keyPoster: { _, _ in false },
            logger: { logs.append($0) },
            completion: { results.append($0) }
        )
        #expect(!handled)
        #expect(results == [false])
        #expect(logs == [
            "KEYBOARD INJECT phase=completed result=failed reason=event_create_failed " +
                "key_code=36 user_visible_result=unknown"
        ])
    }

    @Test func postFlagsOnlyKeyRetriesWithDefaultSourceAfterIncompleteEventPair() throws {
        var eventFactoryCalls = 0
        var posted: [CGEvent] = []
        let submitted = KeyboardInjector.postFlagsOnlyKey(
            code: 36,
            flags: [.maskCommand],
            sourceCandidates: [nil, nil],
            eventFactory: { source, code, isDown in
                eventFactoryCalls += 1
                // 首选事件源无法完整创建按键对，必须尝试下一个事件源。
                if eventFactoryCalls == 1 { return nil }
                return CGEvent(keyboardEventSource: source, virtualKey: code, keyDown: isDown)
            },
            eventPoster: { posted.append($0) }
        )
        #expect(submitted)
        #expect(eventFactoryCalls == 3)
        #expect(posted.count == 2)
        let down = try #require(posted.first)
        let up = try #require(posted.last)
        #expect(down.type == .keyDown)
        #expect(up.type == .keyUp)
        #expect(CGKeyCode(down.getIntegerValueField(.keyboardEventKeycode)) == 36)
        #expect(CGKeyCode(up.getIntegerValueField(.keyboardEventKeycode)) == 36)
        #expect(down.flags == [.maskCommand])
        #expect(up.flags == [.maskCommand])
        #expect(
            down.getIntegerValueField(.eventSourceUserData)
                == KeyboardInjector.syntheticEventMarker
        )
        #expect(
            up.getIntegerValueField(.eventSourceUserData)
                == KeyboardInjector.syntheticEventMarker
        )
    }

    @Test func postFlagsOnlyKeyPostsNothingAndReturnsFalseWhenEverySourceFails() {
        var eventFactoryCalls = 0
        var posted = 0
        let submitted = KeyboardInjector.postFlagsOnlyKey(
            code: 36,
            sourceCandidates: [nil, nil],
            eventFactory: { _, _, isDown in
                eventFactoryCalls += 1
                // 首选事件源只创建出按下事件，不能向系统投递半对事件。
                if eventFactoryCalls == 1, isDown {
                    return CGEvent(keyboardEventSource: nil, virtualKey: 36, keyDown: true)
                }
                return nil
            },
            eventPoster: { _ in posted += 1 }
        )
        #expect(!submitted)
        #expect(posted == 0)
        #expect(eventFactoryCalls == 3)
    }

    @Test func customApplicationLaunchUsesTheSelectedProfileAndFocusStrategy() {
        let profile = CustomApplicationProfile(
            displayName: "Example Agent",
            bundleIdentifier: "com.example.agent",
            applicationPath: "/Applications/Example Agent.app",
            focusStrategy: .recordedAccessibility,
            accessibilityTarget: AccessibilityFocusTarget(
                role: "AXTextArea",
                identifier: "composer",
                title: "",
                description: "Message input",
                help: "",
                placeholder: "Ask anything",
                context: "conversation composer",
                windowTitle: "Example Agent",
                normalizedFrame: nil
            )
        )
        let applicationURL = URL(fileURLWithPath: profile.applicationPath)
        var openedProfile: CustomApplicationProfile?
        var focusedProfile: CustomApplicationProfile?
        var focusedPID: pid_t?

        #expect(KeyboardInjector.send(
            .openCustomApplication,
            applicationProfile: profile,
            frontmostApplication: { nil },
            customApplicationURL: { _ in applicationURL },
            customApplicationOpener: { _, application, completion in
                openedProfile = application
                completion(4_242, nil)
            },
            customApplicationFocuser: { application, processIdentifier, _ in
                focusedProfile = application
                focusedPID = processIdentifier
            }
        ))
        #expect(openedProfile == profile)
        #expect(focusedProfile == profile)
        #expect(focusedPID == 4_242)
    }

    @Test func anonymousComposerLearningRetainsItsKnownWindowContext() {
        let context = KeyboardInjector.recordedAccessibilityContext(
            ancestorParts: [], windowSemanticText: "WorkBuddy")
        let target = AccessibilityFocusTarget(role: "AXTextArea", identifier: "", title: "",
            description: "", help: "", placeholder: "", context: context, windowTitle: "WorkBuddy",
            normalizedFrame: .init(x: 0.2, y: 0.7, width: 0.7, height: 0.15))
        let candidate = KeyboardInjector.AccessibilityTextCandidate(role: "AXTextArea",
            identifier: "", title: "", description: "", help: "", placeholder: "",
            context: "WorkBuddy WorkBuddy", frame: CGRect(x: 200, y: 560, width: 700, height: 120),
            enabled: true)
        #expect(!context.isEmpty)
        #expect(KeyboardInjector.recordedAccessibilityCandidateScore(candidate, target: target,
            windowTitle: "WorkBuddy", windowFrame: CGRect(x: 0, y: 0, width: 1000, height: 800)) != nil)
        #expect(KeyboardInjector.recordedAccessibilityContext(
            ancestorParts: ["conversation composer"], windowSemanticText: "WorkBuddy") == "conversation composer")
        #expect(KeyboardInjector.recordedAccessibilityContext(
            ancestorParts: [], windowSemanticText: "").isEmpty)
    }

    @Test func recordedAccessibilityMatchingPrefersRecordedSemanticsAndRejectsSensitiveFields() {
        let target = AccessibilityFocusTarget(
            role: "AXTextArea",
            identifier: "prompt-editor",
            title: "",
            description: "Message input",
            help: "",
            placeholder: "Ask anything",
            context: "conversation composer",
            windowTitle: "Agent",
            normalizedFrame: NormalizedAccessibilityFrame(
                x: 0.2,
                y: 0.7,
                width: 0.7,
                height: 0.15
            )
        )
        let exact = KeyboardInjector.AccessibilityTextCandidate(
            role: "AXTextArea",
            identifier: "prompt-editor",
            title: "",
            description: "Message input",
            help: "",
            placeholder: "Ask anything",
            context: "conversation composer",
            frame: CGRect(x: 200, y: 560, width: 700, height: 120),
            enabled: true
        )
        let unrelated = KeyboardInjector.AccessibilityTextCandidate(
            role: "AXTextArea",
            identifier: "notes",
            title: "Notes",
            description: "",
            help: "",
            placeholder: "Write notes",
            context: "sidebar notes",
            frame: CGRect(x: 20, y: 80, width: 240, height: 500),
            enabled: true
        )
        let password = KeyboardInjector.AccessibilityTextCandidate(
            role: "AXTextArea",
            identifier: "prompt-editor",
            title: "Password",
            description: "Message input",
            help: "",
            placeholder: "Ask anything",
            context: "secret token",
            frame: exact.frame,
            enabled: true
        )
        let windowFrame = CGRect(x: 0, y: 0, width: 1_000, height: 800)
        let exactScore = KeyboardInjector.recordedAccessibilityCandidateScore(
            exact,
            target: target,
            windowTitle: "Agent",
            windowFrame: windowFrame
        )
        let unrelatedScore = KeyboardInjector.recordedAccessibilityCandidateScore(
            unrelated,
            target: target,
            windowTitle: "Agent",
            windowFrame: windowFrame
        )
        #expect(exactScore != nil)
        #expect(exactScore ?? 0 > unrelatedScore ?? 0)
        #expect(KeyboardInjector.recordedAccessibilityCandidateScore(
            password,
            target: target,
            windowTitle: "Agent",
            windowFrame: windowFrame
        ) == nil)
    }

    @Test func applicationLaunchFailureIsHandledWithoutPermissionFailure() {
        struct LaunchFailure: Error {}
        var attemptedApplication: PresetApplication?
        var focusAttempted = false

        let handled = KeyboardInjector.send(
            .openCodex,
            applicationURL: { _ in URL(fileURLWithPath: "/Applications/Codex.app") },
            applicationOpener: { _, application, completion in
                attemptedApplication = application
                completion(nil, LaunchFailure())
            },
            applicationFocuser: { _, _, _, _ in focusAttempted = true },
            frontmostApplication: { nil }
        )

        #expect(handled)
        #expect(attemptedApplication == .codex)
        #expect(!focusAttempted)
    }

    @Test func openingSayAllReopensItsWindowEvenWhenAlreadyFrontmost() {
        let bundleURL = URL(fileURLWithPath: "/Applications/SayAll.app")
        var opened: PresetApplication?
        let handled = KeyboardInjector.send(
            .openRemoteMic,
            applicationURL: { _ in bundleURL },
            applicationOpener: { url, application, completion in
                #expect(url == bundleURL)
                opened = application
                completion(123, nil)
            },
            frontmostApplication: { (PresetApplication.remoteMic.bundleIdentifier, 123) }
        )

        #expect(handled)
        #expect(opened == .remoteMic)
    }

    @Test func alreadyFrontmostPresetApplicationSkipsReactivationAndFocusesRunningInstance() {
        let applicationURL = URL(fileURLWithPath: "/Applications/WorkBuddy.app")
        var openerCalled = false
        var focusedURL: URL?
        var focusedPID: pid_t?

        let handled = KeyboardInjector.send(
            .openWorkBuddy,
            applicationURL: { _ in applicationURL },
            applicationOpener: { _, _, completion in
                openerCalled = true
                completion(nil, nil)
            },
            applicationFocuser: { url, _, processIdentifier, _ in
                focusedURL = url
                focusedPID = processIdentifier
            },
            frontmostApplication: { (bundleIdentifier: PresetApplication.workBuddy.bundleIdentifier, processIdentifier: pid_t(4_244)) }
        )

        #expect(handled)
        #expect(!openerCalled)
        #expect(focusedURL == applicationURL)
        #expect(focusedPID == 4_244)
    }

    @Test func alreadyFrontmostCustomApplicationSkipsReactivationAndFocusesRunningInstance() {
        let profile = CustomApplicationProfile(
            displayName: "Example Agent",
            bundleIdentifier: "com.example.agent",
            applicationPath: "/Applications/Example Agent.app",
            focusStrategy: .recordedAccessibility,
            accessibilityTarget: nil
        )
        let applicationURL = URL(fileURLWithPath: profile.applicationPath)
        var openerCalled = false
        var focusedPID: pid_t?

        #expect(KeyboardInjector.send(
            .openCustomApplication,
            applicationProfile: profile,
            frontmostApplication: { (bundleIdentifier: "com.example.agent", processIdentifier: pid_t(4_242)) },
            customApplicationURL: { _ in applicationURL },
            customApplicationOpener: { _, _, completion in
                openerCalled = true
                completion(nil, nil)
            },
            customApplicationFocuser: { _, processIdentifier, _ in
                focusedPID = processIdentifier
            }
        ))
        #expect(!openerCalled)
        #expect(focusedPID == 4_242)
    }

    @Test func successfulComposerApplicationLaunchesPassURLApplicationAndPIDToFocuser() {
        let cases: [(ButtonAction, PresetApplication, pid_t)] = [
            (.openCodex, .codex, 4_242),
            (.openWorkBuddy, .workBuddy, 4_244),
            (.openClaude, .claude, 4_243),
        ]

        for (action, expectedApplication, expectedProcessIdentifier) in cases {
            let applicationURL = URL(fileURLWithPath: "/Applications/\(expectedApplication.rawValue).app")
            var focusedApplication: PresetApplication?
            var focusedURL: URL?
            var focusedProcessIdentifier: pid_t?

            let handled = KeyboardInjector.send(
                action,
                applicationURL: { _ in applicationURL },
                applicationOpener: { _, _, completion in completion(expectedProcessIdentifier, nil) },
                applicationFocuser: { url, application, processIdentifier, _ in
                    focusedURL = url
                    focusedApplication = application
                    focusedProcessIdentifier = processIdentifier
                },
                frontmostApplication: { nil }
            )

            #expect(handled)
            #expect(focusedURL == applicationURL)
            #expect(focusedApplication == expectedApplication)
            #expect(focusedProcessIdentifier == expectedProcessIdentifier)
        }
    }

    @Test func applicationsWithoutFocusStrategyOnlyActivate() {
        var focusAttempted = false
        #expect(KeyboardInjector.send(
            .openSafari,
            applicationURL: { _ in URL(fileURLWithPath: "/Applications/Safari.app") },
            applicationOpener: { _, _, completion in completion(123, nil) },
            applicationFocuser: { _, _, _, _ in focusAttempted = true },
            frontmostApplication: { nil }
        ))
        #expect(!focusAttempted)
    }

    @Test func newerApplicationFocusRequestInvalidatesOlderRequest() {
        let gate = ApplicationFocusRequestGate()
        let first = gate.begin()
        #expect(gate.isCurrent(first))

        let second = gate.begin()
        #expect(!gate.isCurrent(first))
        #expect(gate.isCurrent(second))
    }

    @Test func composerCandidateRankingAllowsSearchAndTerminalButRejectsSensitiveFields() {
        let windowFrame = CGRect(x: 0, y: 0, width: 1_000, height: 800)
        let candidates = [
            KeyboardInjector.AccessibilityTextCandidate(
                role: "AXTextField",
                identifier: "global-search",
                title: "Search",
                description: "",
                help: "",
                placeholder: "Search conversations",
                context: "",
                frame: CGRect(x: 100, y: 60, width: 500, height: 36),
                enabled: true
            ),
            KeyboardInjector.AccessibilityTextCandidate(
                role: "AXTextField",
                identifier: "api-key",
                title: "",
                description: "",
                help: "",
                placeholder: "API Key",
                context: "Settings",
                frame: CGRect(x: 100, y: 500, width: 700, height: 36),
                enabled: true
            ),
            KeyboardInjector.AccessibilityTextCandidate(
                role: "AXTextArea",
                identifier: "prompt-editor",
                title: "",
                description: "Message input",
                help: "",
                placeholder: "Ask anything",
                context: "conversation composer",
                frame: CGRect(x: 100, y: 620, width: 800, height: 120),
                enabled: true
            ),
            KeyboardInjector.AccessibilityTextCandidate(
                role: "AXTextArea",
                identifier: "notes",
                title: "",
                description: "",
                help: "",
                placeholder: "",
                context: "",
                frame: CGRect(x: 100, y: 100, width: 800, height: 300),
                enabled: true
            ),
        ]

        #expect(KeyboardInjector.bestComposerCandidateIndex(candidates, windowFrame: windowFrame) == 2)
        #expect(KeyboardInjector.composerCandidateScore(candidates[0], windowFrame: windowFrame) != nil)
        #expect(KeyboardInjector.composerCandidateScore(candidates[1], windowFrame: windowFrame) == nil)

        let terminal = KeyboardInjector.AccessibilityTextCandidate(
            role: "AXTextArea",
            identifier: "terminal-input",
            title: "Terminal",
            description: "Shell console",
            help: "",
            placeholder: "",
            context: "terminal panel",
            frame: CGRect(x: 50, y: 200, width: 900, height: 500),
            enabled: true
        )
        #expect(KeyboardInjector.composerCandidateScore(terminal, windowFrame: windowFrame) != nil)

        let settingsField = KeyboardInjector.AccessibilityTextCandidate(
            role: "AXTextField",
            identifier: "settings-value",
            title: "Settings",
            description: "Preferences",
            help: "",
            placeholder: "Value",
            context: "",
            frame: CGRect(x: 100, y: 500, width: 700, height: 36),
            enabled: true
        )
        #expect(KeyboardInjector.composerCandidateScore(settingsField, windowFrame: windowFrame) != nil)
    }

    @Test func anonymousWorkBuddyComposerNeedsNoLearnedTarget() {
        let windowFrame = CGRect(x: 0, y: 0, width: 1_000, height: 800)
        let candidates = [
            KeyboardInjector.AccessibilityTextCandidate(
                role: "AXTextField", identifier: "", title: "", description: "",
                help: "", placeholder: "搜索", context: "WorkBuddy",
                frame: CGRect(x: 100, y: 60, width: 500, height: 36), enabled: true
            ),
            KeyboardInjector.AccessibilityTextCandidate(
                role: "AXTextArea", identifier: "", title: "", description: "",
                help: "", placeholder: "", context: "WorkBuddy WorkBuddy",
                frame: CGRect(x: 200, y: 560, width: 700, height: 120), enabled: true
            ),
            KeyboardInjector.AccessibilityTextCandidate(
                role: "AXTextArea", identifier: "", title: "", description: "",
                help: "", placeholder: "API Key", context: "WorkBuddy",
                frame: CGRect(x: 200, y: 560, width: 700, height: 120), enabled: true
            ),
        ]
        #expect(KeyboardInjector.bestComposerCandidateIndex(candidates, windowFrame: windowFrame) == 1)
        #expect(KeyboardInjector.composerCandidateScore(candidates[2], windowFrame: windowFrame) == nil)
    }

    /// DimAgent 的输入框与滚动区域都随 App 发布：用户不学习也能用。
    @Test func dimAgentShipsBuiltInInputTargetAndScrollRegion() throws {
        let target = try #require(
            AccessibilityFocusPreset.target(for: PresetApplication.dimAgent.bundleIdentifier)
        )
        #expect(target.role == "AXTextArea")
        #expect(target.normalizedFrame != nil)
        #expect(AccessibilityFocusPreset.target(for: "com.example.unknown") == nil)

        let region = try #require(
            ScrollRegionPreset.rule(for: PresetApplication.dimAgent.bundleIdentifier)
        )
        #expect(region.placement == .windowRect)
        #expect(region.strategy == .lineWheel)
    }

    /// 内置记录必须能被现有的记录匹配路径命中；否则「内置」只是一张不会被读到的表。
    @Test func builtInDimAgentTargetMatchesTheRecordedGeometry() throws {
        let windowFrame = CGRect(x: 0, y: 0, width: 1_000, height: 800)
        let target = try #require(
            AccessibilityFocusPreset.target(for: PresetApplication.dimAgent.bundleIdentifier)
        )
        let normalized = try #require(target.normalizedFrame)
        let candidate = KeyboardInjector.AccessibilityTextCandidate(
            role: target.role,
            identifier: "",
            title: "",
            description: "",
            help: "",
            placeholder: "",
            context: target.context,
            frame: CGRect(
                x: normalized.x * windowFrame.width,
                y: normalized.y * windowFrame.height,
                width: normalized.width * windowFrame.width,
                height: normalized.height * windowFrame.height
            ),
            enabled: true
        )
        #expect(KeyboardInjector.recordedAccessibilityCandidateScore(
            candidate,
            target: target,
            windowTitle: target.windowTitle,
            windowFrame: windowFrame
        ) != nil)

        // 同窗口里位置不同的另一个输入框不得抢走记录。
        let decoy = KeyboardInjector.AccessibilityTextCandidate(
            role: target.role,
            identifier: "",
            title: "",
            description: "",
            help: "",
            placeholder: "",
            context: target.context,
            frame: CGRect(x: 200, y: 120, width: 740, height: 60),
            enabled: true
        )
        let recordedScore = try #require(KeyboardInjector.recordedAccessibilityCandidateScore(
            candidate,
            target: target,
            windowTitle: target.windowTitle,
            windowFrame: windowFrame
        ))
        let decoyScore = KeyboardInjector.recordedAccessibilityCandidateScore(
            decoy,
            target: target,
            windowTitle: target.windowTitle,
            windowFrame: windowFrame
        ) ?? 0
        #expect(recordedScore - decoyScore >= 40)
    }

    /// 记录失效时回退到 composer 启发式：DimAgent 的无语义输入框也要能被扫到。
    @Test func dimAgentComposerIsReachableWithoutAnyLearnedTarget() {
        let windowFrame = CGRect(x: 0, y: 0, width: 1_000, height: 800)
        let candidates = [
            KeyboardInjector.AccessibilityTextCandidate(
                role: "AXTextField", identifier: "", title: "", description: "",
                help: "", placeholder: "搜索", context: "DimAgent",
                frame: CGRect(x: 120, y: 60, width: 480, height: 32), enabled: true
            ),
            KeyboardInjector.AccessibilityTextCandidate(
                role: "AXTextArea", identifier: "", title: "", description: "",
                help: "", placeholder: "", context: "DimAgent",
                frame: CGRect(x: 232, y: 634, width: 738, height: 61), enabled: true
            ),
        ]
        #expect(KeyboardInjector.bestComposerCandidateIndex(candidates, windowFrame: windowFrame) == 1)
    }

    @Test func codexComposerSemanticsAndTraversalPriorityReachTheVisibleEditor() {
        let codexComposer = KeyboardInjector.AccessibilityTextCandidate(
            role: "AXTextArea",
            identifier: "",
            title: "Message ChatGPT",
            description: "",
            help: "",
            placeholder: "Message ChatGPT",
            context: "",
            frame: nil,
            enabled: true
        )
        #expect(KeyboardInjector.composerCandidateScore(codexComposer, windowFrame: nil) == 120)

        let windowFrame = CGRect(x: 0, y: 0, width: 1_000, height: 800)
        let transcriptPriority = KeyboardInjector.accessibilityTraversalPriority(
            role: "AXGroup",
            frame: CGRect(x: 200, y: 80, width: 700, height: 520),
            windowFrame: windowFrame
        )
        let composerPriority = KeyboardInjector.accessibilityTraversalPriority(
            role: "AXTextArea",
            frame: CGRect(x: 200, y: 650, width: 700, height: 100),
            windowFrame: windowFrame
        )
        #expect(composerPriority > transcriptPriority)
        #expect(KeyboardInjector.maximumAccessibilityTraversalCount > 1_500)
        #expect(KeyboardInjector.accessibilityChildAttributes == [
            "AXChildrenInNavigationOrder", "AXVisibleChildren", "AXContents", "AXChildren",
        ])
    }

    @Test func cmuxTerminalRankingRequiresItsExplicitEditableAccessibilityElement() {
        let windowFrame = CGRect(x: 0, y: 0, width: 1_000, height: 800)
        let sidebar = KeyboardInjector.AccessibilityTextCandidate(
            role: "AXTextArea",
            identifier: "sidebar-note",
            title: "Terminal notes",
            description: "",
            help: "",
            placeholder: "",
            context: "sidebar",
            frame: CGRect(x: 800, y: 100, width: 180, height: 500),
            enabled: true,
            selectedContext: true
        )
        let terminal = KeyboardInjector.AccessibilityTextCandidate(
            role: "AXTextArea",
            identifier: "",
            title: "",
            description: "",
            help: "Terminal content area",
            placeholder: "",
            context: "",
            frame: CGRect(x: 100, y: 100, width: 680, height: 600),
            enabled: true,
            selectedContext: true
        )

        #expect(KeyboardInjector.cmuxTerminalCandidateScore(sidebar, windowFrame: windowFrame) == nil)
        #expect(KeyboardInjector.bestCmuxTerminalCandidateIndex(
            [sidebar, terminal],
            windowFrame: windowFrame
        ) == 1)
    }

    @Test func cmuxFocusRequiresTheApplicationFocusedElementToMatchTheTerminal() {
        #expect(!KeyboardInjector.accessibilityFocusIsConfirmed(
            elementFocused: true,
            applicationFocusedElementMatches: false,
            requiresApplicationFocusedElement: true
        ))
        #expect(KeyboardInjector.accessibilityFocusIsConfirmed(
            elementFocused: false,
            applicationFocusedElementMatches: true,
            requiresApplicationFocusedElement: true
        ))
        #expect(KeyboardInjector.accessibilityFocusIsConfirmed(
            elementFocused: true,
            applicationFocusedElementMatches: false,
            requiresApplicationFocusedElement: false
        ))
    }

    @Test func composerCaretStoreRemembersOffsetsPerBundle() {
        let store = ComposerCaretStore()
        #expect(store.rememberedRange(forKey: "com.example.app") == nil)
        store.remember(CFRange(location: 12, length: 0), forKey: "com.example.app")
        let remembered = store.rememberedRange(forKey: "com.example.app")
        #expect(remembered?.location == 12 && remembered?.length == 0)
        // 非法偏移不记忆，避免恢复时制造越界写。
        store.remember(CFRange(location: -1, length: 0), forKey: "com.example.other")
        #expect(store.rememberedRange(forKey: "com.example.other") == nil)
        // 同一 App 手动移动光标后覆盖旧记忆。
        store.remember(CFRange(location: 30, length: 0), forKey: "com.example.app")
        let updated = store.rememberedRange(forKey: "com.example.app")
        #expect(updated?.location == 30 && updated?.length == 0)
    }

    @Test func composerCaretUsesTheStandardEndOfDocumentKey() {
        // Cmd+Down 是 macOS 文本域“移到文档末尾”的标准键，空输入框下是天然无操作，
        // 不依赖各宿主不可信的 AXNumberOfCharacters，也不写入选区。
        #expect(KeyboardInjector.composerCaretEndKey.keyCode == 125)
        #expect(KeyboardInjector.composerCaretEndKey.flags == .maskCommand)
    }

    @Test func cmuxFocusRecoveryUsesCmuxOwnedForceFocusShortcuts() {
        let terminalFrame = CGRect(x: 300, y: 100, width: 600, height: 600)
        let textBoxFrame = CGRect(x: 320, y: 620, width: 560, height: 60)
        let leftSidebarFrame = CGRect(x: 40, y: 100, width: 240, height: 600)
        let rightSidebarFrame = CGRect(x: 920, y: 100, width: 240, height: 600)

        #expect(KeyboardInjector.cmuxFocusRecoveryShortcutKeyCode(
            focusedRole: "AXTextArea", focusedFrame: textBoxFrame, terminalFrame: terminalFrame
        ) == 0)
        #expect(KeyboardInjector.cmuxFocusRecoveryShortcutKeyCode(
            focusedRole: "AXOutline", focusedFrame: rightSidebarFrame, terminalFrame: terminalFrame
        ) == 14)
        #expect(KeyboardInjector.cmuxFocusRecoveryShortcutKeyCode(
            focusedRole: "AXTable", focusedFrame: leftSidebarFrame, terminalFrame: terminalFrame
        ) == nil)
        #expect(KeyboardInjector.cmuxFocusRecoveryShortcutKeyCode(
            focusedRole: "AXWindow", focusedFrame: nil, terminalFrame: terminalFrame
        ) == nil)
    }

    @Test func liveCmuxFrontmostFocusUsesTheProductionOpenAction() async throws {
        guard ProcessInfo.processInfo.environment["REMOTEMIC_LIVE_CMUX_TEST"] == "1" else { return }
        let application = try #require(
            NSRunningApplication.runningApplications(withBundleIdentifier: PresetApplication.cmux.bundleIdentifier).first
        )
        #expect(KeyboardInjector.send(.openCmux))
        try await Task.sleep(for: .seconds(2))
        #expect(KeyboardInjector.cmuxTerminalIsApplicationFocused(
            processIdentifier: application.processIdentifier
        ))
    }

    @Test func liveWorkBuddyFocusUsesTheProductionOpenActionWithoutLearning() async throws {
        guard ProcessInfo.processInfo.environment["REMOTEMIC_LIVE_WORKBUDDY_TEST"] == "1" else { return }
        #expect(KeyboardInjector.send(.openWorkBuddy))
        try await Task.sleep(for: .seconds(3))
        let application = try #require(NSWorkspace.shared.frontmostApplication)
        #expect(application.bundleIdentifier == PresetApplication.workBuddy.bundleIdentifier)
        var focusedValue: CFTypeRef?
        let result = AXUIElementCopyAttributeValue(
            AXUIElementCreateApplication(application.processIdentifier),
            kAXFocusedUIElementAttribute as CFString,
            &focusedValue
        )
        #expect(result == .success)
        let focused = try #require(focusedValue)
        #expect(CFGetTypeID(focused) == AXUIElementGetTypeID())
        var role: CFTypeRef?
        #expect(AXUIElementCopyAttributeValue(
            unsafeBitCast(focused, to: AXUIElement.self), kAXRoleAttribute as CFString, &role
        ) == .success)
        #expect(role as? String == kAXTextAreaRole as String)
    }

    /// 真机验收：DimAgent 没有任何学习记录时，打开动作应自己把焦点落到输入框。
    /// 需要辅助功能权限，且会切换前台 App，因此默认不跑。
    @Test func liveDimAgentFocusUsesTheBuiltInRecordWithoutLearning() async throws {
        guard ProcessInfo.processInfo.environment["REMOTEMIC_LIVE_DIMAGENT_TEST"] == "1" else { return }
        #expect(KeyboardInjector.send(.openDimAgent))
        try await Task.sleep(for: .seconds(3))
        let application = try #require(NSWorkspace.shared.frontmostApplication)
        #expect(application.bundleIdentifier == PresetApplication.dimAgent.bundleIdentifier)
        var focusedValue: CFTypeRef?
        #expect(AXUIElementCopyAttributeValue(
            AXUIElementCreateApplication(application.processIdentifier),
            kAXFocusedUIElementAttribute as CFString,
            &focusedValue
        ) == .success)
        let focused = try #require(focusedValue)
        #expect(CFGetTypeID(focused) == AXUIElementGetTypeID())
        var role: CFTypeRef?
        #expect(AXUIElementCopyAttributeValue(
            unsafeBitCast(focused, to: AXUIElement.self), kAXRoleAttribute as CFString, &role
        ) == .success)
        #expect(role as? String == kAXTextAreaRole as String)
    }

    @Test func cmuxFocusUsesCurrentTerminalSurfaceThenFocusesIt() throws {
        let surfaceID = UUID().uuidString
        var commands: [[String]] = []
        var focusedSurfaceID: String?
        let result = KeyboardInjector.focusCmux(
            applicationURL: URL(fileURLWithPath: "/Applications/cmux.app"),
            cliURL: URL(fileURLWithPath: "/Applications/cmux.app/Contents/bin/cmux"),
            runner: { _, arguments, _ in
                commands.append(arguments)
                if arguments[1] == "surface.current" {
                    return KeyboardInjector.CmuxCommandResult(
                        terminationStatus: 0,
                        standardOutput: Data(#"{"surface_id":"\#(surfaceID)","surface_type":"terminal","focused":true}"#.utf8),
                        timedOut: false
                    )
                }
                return KeyboardInjector.CmuxCommandResult(
                    terminationStatus: 0,
                    standardOutput: Data(#"{"surface_id":"\#(surfaceID)"}"#.utf8),
                    timedOut: false
                )
            },
            terminalFocuser: {
                focusedSurfaceID = $0
                return true
            }
        )

        #expect(result)
        #expect(focusedSurfaceID == surfaceID)
        #expect(commands.count == 2)
        #expect(commands[0] == ["rpc", "surface.current", "{}"])
        #expect(commands[1][0...1] == ["rpc", "surface.focus"])
        let focusParameters = try #require(
            JSONSerialization.jsonObject(with: Data(commands[1][2].utf8)) as? [String: String]
        )
        #expect(focusParameters == ["surface_id": surfaceID])
    }

    @Test func cmuxFocusStopsForNonTerminalInvalidOrCancelledCurrentSurface() {
        let surfaceID = UUID().uuidString
        var commandCount = 0
        let nonTerminal = KeyboardInjector.focusCmux(
            applicationURL: URL(fileURLWithPath: "/Applications/cmux.app"),
            cliURL: URL(fileURLWithPath: "/tmp/cmux"),
            runner: { _, _, _ in
                commandCount += 1
                return KeyboardInjector.CmuxCommandResult(
                    terminationStatus: 0,
                    standardOutput: Data(#"{"surface_id":"\#(surfaceID)","surface_type":"browser"}"#.utf8),
                    timedOut: false
                )
            }
        )
        #expect(!nonTerminal)
        #expect(commandCount == 1)

        var active = true
        commandCount = 0
        let cancelled = KeyboardInjector.focusCmux(
            applicationURL: URL(fileURLWithPath: "/Applications/cmux.app"),
            cliURL: URL(fileURLWithPath: "/tmp/cmux"),
            runner: { _, _, _ in
                commandCount += 1
                active = false
                return KeyboardInjector.CmuxCommandResult(
                    terminationStatus: 0,
                    standardOutput: Data(#"{"surface_id":"\#(surfaceID)","surface_type":"terminal"}"#.utf8),
                    timedOut: false
                )
            },
            canContinue: { active }
        )
        #expect(!cancelled)
        #expect(commandCount == 1)
    }

    @Test func cmuxFocusSafelyStopsOnTimeoutAndInvalidJSON() {
        var commandCount = 0
        let timedOut = KeyboardInjector.focusCmux(
            applicationURL: URL(fileURLWithPath: "/Applications/cmux.app"),
            cliURL: URL(fileURLWithPath: "/tmp/cmux"),
            runner: { _, _, _ in
                commandCount += 1
                return KeyboardInjector.CmuxCommandResult(
                    terminationStatus: -1,
                    standardOutput: Data(),
                    timedOut: true
                )
            }
        )
        #expect(!timedOut)
        #expect(commandCount == 1)

        commandCount = 0
        let invalidJSON = KeyboardInjector.focusCmux(
            applicationURL: URL(fileURLWithPath: "/Applications/cmux.app"),
            cliURL: URL(fileURLWithPath: "/tmp/cmux"),
            runner: { _, _, _ in
                commandCount += 1
                return KeyboardInjector.CmuxCommandResult(
                    terminationStatus: 0,
                    standardOutput: Data("not-json".utf8),
                    timedOut: false
                )
            }
        )
        #expect(!invalidJSON)
        #expect(commandCount == 1)
    }

    @Test func tvDefaultRemainsAppSwitcher() {
        #expect(AppSettings.defaultBindings[.tv] == .appSwitcher)
    }

    @Test func powerDefaultRemainsEscapeWhileExperimentIsUnavailable() {
        #expect(AppSettings.defaultBindings[.power] == .escape)
    }

    @Test func mapsActiveUsagesToButtonsForUIFeedback() {
        #expect(RemoteButton.buttons(for: [0x52, 0x65, 0xFFFF]) == Set<RemoteButton>([.up, .menu]))
    }

    @Test func HIDReportCallbacksRegisterNativeEventsBeforeAnyMainThreadHop() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let source = try String(contentsOf: root.appendingPathComponent("Sources/RemoteMic/HIDReportSession.swift"), encoding: .utf8)
        // 报告回调必须先在当前线程同步登记原生事件，再回主线程做解析、界面和动作。
        // 整条链路都排在主线程时，登记会落后系统原生音量事件 200 ms 以上。
        let reportStart = try #require(source.range(of: "fileprivate func handleReport("))
        let reportEnd = try #require(source.range(of: "private func prearmManagedNativeEvents("))
        let reportBody = source[reportStart.upperBound..<reportEnd.lowerBound]
        let registration = try #require(reportBody.range(of: "prearmManagedNativeEvents(from:"))
        let hop = try #require(reportBody.range(of: "output.yield(.report("))
        #expect(registration.lowerBound < hop.lowerBound)

        // 登记函数本身不得再切线程，否则等于没有提前。
        let prearmStart = try #require(source.range(of: "private func prearmManagedNativeEvents("))
        let prearmEnd = try #require(source.range(of: "fileprivate func reportCallbackRejected("))
        let prearmBody = source[prearmStart.upperBound..<prearmEnd.lowerBound]
        #expect(!prearmBody.contains("DispatchQueue"))

        // 提前登记必须复用主线程的同一套门禁。缺少这些判定时，被排除的设备、
        // 非目标设备或映射关闭状态下的报告也会登记拦截，吞掉真实键盘按键。
        for gate in [
            "prearmSession.current()",
            "isLocationAllowed(",
            "reportRoutingDecision(",
            "needsEventLevelArm(",
            "routing.permissionsGranted",
            // 方向键的提前登记必须走与主线程共用的判据，不能各自写一份。
            "prearmsNativeEvent(",
        ] {
            #expect(prearmBody.contains(gate), "prearm is missing the \(gate) gate")
        }
        // 报告线程不得直接查 TCC：两个查询都是同步 IPC，会重新引入本次要消除的延迟。
        #expect(!prearmBody.contains("runtimePermissionsAreValid()"))
        #expect(!prearmBody.contains("IOHIDCheckAccess"))

        let routing = try #require(prearmBody.range(of: "reportRoutingDecision("))
        let prearmCall = try #require(prearmBody.range(of: "eventSuppressor.prearm("))
        #expect(routing.lowerBound < prearmCall.lowerBound)

        // 会话代数校验与写入必须由同一个调用完成：只在上面读过快照就写入时，
        // 共享 suppressor（`ownsEventSuppressor: false`）会在本监视器 `stop()`
        // 之后仍然收下陈旧记录，留下吞掉实体键盘音量键的窗口。
        let sessionGate = try #require(prearmBody.range(of: "prearmSession.perform("))
        #expect(sessionGate.lowerBound < prearmCall.lowerBound)
    }

    @Test func hidReportDeduplicationDropsOnlyTheSameReportWithinTheWindow() {
        var cache = HIDReportDeduplicationCache()
        let press = HIDReportDeduplicationKey(
            devicePointer: 42,
            reportID: 1,
            data: Data([0x4A, 0, 0, 0, 0, 0])
        )
        let release = HIDReportDeduplicationKey(
            devicePointer: 42,
            reportID: 1,
            data: Data(repeating: 0, count: 6)
        )

        let firstPress = cache.shouldDrop(key: press, timestampNanoseconds: 1_000_000_000)
        #expect(!firstPress)
        // manager 与 device 对同一份物理报告的到达时刻只差几毫秒。
        let managerCopy = cache.shouldDrop(key: press, timestampNanoseconds: 1_010_000_000)
        #expect(managerCopy)
        // 同一按键的松开报告内容不同，不能被当成重复。
        let releaseReport = cache.shouldDrop(key: release, timestampNanoseconds: 1_012_000_000)
        #expect(!releaseReport)
        // 超过去重窗口后，同一份报告必须重新处理。
        let repeatedAfterWindow = cache.shouldDrop(key: press, timestampNanoseconds: 1_060_000_000)
        #expect(!repeatedAfterWindow)
    }

    @Test func hidReportDeduplicationSeparatesDevicesAndReportIDs() {
        var cache = HIDReportDeduplicationCache()
        let first = HIDReportDeduplicationKey(
            devicePointer: 1,
            reportID: 1,
            data: Data([0x4A, 0, 0, 0, 0, 0])
        )
        let secondDevice = HIDReportDeduplicationKey(
            devicePointer: 2,
            reportID: 1,
            data: Data([0x4A, 0, 0, 0, 0, 0])
        )
        let secondReportID = HIDReportDeduplicationKey(
            devicePointer: 1,
            reportID: 2,
            data: Data([0x4A, 0, 0, 0, 0, 0])
        )

        let firstDropped = cache.shouldDrop(key: first, timestampNanoseconds: 1_000_000_000)
        let secondDeviceDropped = cache.shouldDrop(
            key: secondDevice,
            timestampNanoseconds: 1_005_000_000
        )
        let secondReportIDDropped = cache.shouldDrop(
            key: secondReportID,
            timestampNanoseconds: 1_010_000_000
        )
        #expect(!firstDropped)
        #expect(!secondDeviceDropped)
        #expect(!secondReportIDDropped)
    }

    @Test func hidReportDeduplicationBoundsRetainedEntries() {
        var cache = HIDReportDeduplicationCache()
        for index in 0 ..< 12 {
            let key = HIDReportDeduplicationKey(
                devicePointer: UInt(index),
                reportID: 1,
                data: Data([UInt8(index), 0, 0, 0, 0, 0])
            )
            let dropped = cache.shouldDrop(
                key: key,
                timestampNanoseconds: 1_000_000_000 + UInt64(index) * 1_000_000
            )
            #expect(!dropped)
        }
        #expect(cache.entries.count <= 8)
    }

    @Test func hidPathHealthUsesManagerFallbackWhenOwningDeviceCallbackIsSilent() {
        var health = HIDReportPathHealth()
        let firstWindowEvents = driveManagerOnlyWindow(&health, startingAt: 1_000_000_000)
        #expect(firstWindowEvents.contains(.managerFallback))
        let firstWindow = firstWindowEvents.compactMap { event -> HIDReportPathWindow? in
            if case let .window(window) = event { return window }
            return nil
        }.first
        #expect(firstWindow?.deviceReports == 0)
        #expect((firstWindow?.managerReports ?? 0) > 0)
        #expect((firstWindow?.fallbackReports ?? 0) > 0)
        #expect(firstWindow?.deviceHealthy == false)
        #expect(!firstWindowEvents.contains { event in
            if case .recoveryCandidate = event { return true }
            return false
        })

        let secondWindowEvents = driveManagerOnlyWindow(&health, startingAt: 11_000_000_000)
        let candidates = secondWindowEvents.compactMap { event -> (Int, Int)? in
            if case let .recoveryCandidate(attempt, managerReports) = event {
                return (attempt, managerReports)
            }
            return nil
        }
        #expect(candidates.map { $0.0 } == [1])
    }

    @Test func hidPathHealthConfirmsDeviceDeliveryAndRecoversAfterManagerFallback() {
        var health = HIDReportPathHealth()
        let confirmed = health.record(
            path: .device,
            duplicate: false,
            nowNanoseconds: 1_000_000_000,
            recoveryEnabled: true
        )
        #expect(confirmed == [.deviceDeliveryConfirmed])

        let recentManager = health.record(
            path: .manager,
            duplicate: false,
            nowNanoseconds: 2_000_000_000,
            recoveryEnabled: true
        )
        #expect(!recentManager.contains(.managerFallback))

        let fallback = health.record(
            path: .manager,
            duplicate: false,
            nowNanoseconds: 4_000_000_000,
            recoveryEnabled: true
        )
        #expect(fallback.contains(.managerFallback))

        let recovered = health.record(
            path: .device,
            duplicate: false,
            nowNanoseconds: 4_500_000_000,
            recoveryEnabled: true
        )
        #expect(recovered.contains(.deviceDeliveryRecovered))
    }

    @Test func hidPathHealthDoesNotCountDuplicateManagerReportsAsFallback() {
        var health = HIDReportPathHealth()
        _ = health.record(
            path: .manager,
            duplicate: false,
            nowNanoseconds: 1_000_000_000,
            recoveryEnabled: true
        )
        let duplicate = health.record(
            path: .manager,
            duplicate: true,
            nowNanoseconds: 2_000_000_000,
            recoveryEnabled: true
        )
        #expect(!duplicate.contains(.managerFallback))

        let windowEvents = health.record(
            path: .manager,
            duplicate: false,
            nowNanoseconds: 11_000_000_000,
            recoveryEnabled: true
        )
        let window = windowEvents.compactMap { event -> HIDReportPathWindow? in
            if case let .window(window) = event { return window }
            return nil
        }.first
        #expect(window?.duplicateReports == 1)
        #expect(window?.fallbackReports == 2)
    }

    @Test func hidPathHealthThrottlesAndBoundsDeviceCallbackRecovery() {
        var health = HIDReportPathHealth()
        var events = driveManagerOnlyWindow(&health, startingAt: 1_000_000_000)
        events += driveManagerOnlyWindow(&health, startingAt: 11_000_000_000)

        var start: UInt64 = 21_000_000_000
        for _ in 0 ..< 6 {
            events += driveManagerOnlyWindow(&health, startingAt: start)
            start += 10_000_000_000
        }
        start = 81_000_000_000
        for _ in 0 ..< 6 {
            events += driveManagerOnlyWindow(&health, startingAt: start)
            start += 10_000_000_000
        }
        start = 141_000_000_000
        for _ in 0 ..< 6 {
            events += driveManagerOnlyWindow(&health, startingAt: start)
            start += 10_000_000_000
        }

        let attempts = events.compactMap { event -> Int? in
            if case let .recoveryCandidate(attempt, _) = event { return attempt }
            return nil
        }
        #expect(attempts == [1, 2, 3])
        #expect(events.contains { event in
            if case .recoveryExhausted = event { return true }
            return false
        })
    }

    @Test func hidMonitorNeverDropsManagerReportsSolelyBecauseDeviceCallbackExists() throws {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let source = try String(
            contentsOf: root.appendingPathComponent("Sources/RemoteMic/HIDReportSession.swift"),
            encoding: .utf8
        )
        #expect(!source.contains("path == .device || !hasDeviceCallback"))
        #expect(!source.contains("static func shouldAcceptReport("))
        #expect(source.contains("pathHealth.record("))
    }

    private func driveManagerOnlyWindow(
        _ health: inout HIDReportPathHealth,
        startingAt start: UInt64
    ) -> [HIDReportPathHealthEvent] {
        var events = health.record(
            path: .manager,
            duplicate: false,
            nowNanoseconds: start,
            recoveryEnabled: true
        )
        events += health.record(
            path: .manager,
            duplicate: false,
            nowNanoseconds: start + 5_000_000_000,
            recoveryEnabled: true
        )
        events += health.record(
            path: .manager,
            duplicate: false,
            nowNanoseconds: start + 10_000_000_000,
            recoveryEnabled: true
        )
        return events
    }

    @Test func monitorStopEndsThePrearmSessionBeforeReleasingSharedResources() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let source = try String(contentsOf: root.appendingPathComponent("Sources/RemoteMic/HIDRemoteMonitor.swift"), encoding: .utf8)
        let start = try #require(source.range(of: "    func stop() {"))
        let end = try #require(source.range(of: "    deinit { session?.cancel()"))
        let stopBody = source[start.upperBound..<end.lowerBound]
        let cancel = try #require(stopBody.range(of: "session?.cancel()"))
        let suppressorStop = try #require(stopBody.range(of: "eventSuppressor.stop()"))
        #expect(cancel.lowerBound < suppressorStop.lowerBound)

        let session = try String(
            contentsOf: root.appendingPathComponent("Sources/RemoteMic/HIDReportSession.swift"), encoding: .utf8
        )
        let sessionEnd = try #require(session.range(of: "prearmSession.end()"))
        let unregister = try #require(session.range(of: "IOHIDManagerUnscheduleFromRunLoop"))
        #expect(sessionEnd.lowerBound < unregister.lowerBound)
        #expect(!source.contains("IOHIDManagerClose("))
        #expect(!source.contains("IOHIDDeviceOpen("))
        #expect(!source.contains("passRetained(device)"))
    }

    @Test func prearmAndMainThreadShareOneEventLevelArmDecision() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let source = try String(contentsOf: root.appendingPathComponent("Sources/RemoteMic/HIDRemoteMonitor.swift"), encoding: .utf8)

        // 两条路径必须调用同一个判定，避免报告线程比主线程多登记一次。
        let armStart = try #require(source.range(of: "private func shouldArmNativeEvent("))
        let armEnd = try #require(source.range(of: "func prepareNativeKeyMapping("))
        let armBody = source[armStart.upperBound..<armEnd.lowerBound]
        #expect(armBody.contains("needsEventLevelArm("))
        #expect(!armBody.contains("!activeDeviceIsSeized || !nativeKeysNeutralized"))
    }

    @Test func powerSuppressionIsArmedBeforeButtonCallbacksAndMonitoring() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let monitor = try String(contentsOf: root.appendingPathComponent("Sources/RemoteMic/HIDRemoteMonitor.swift"), encoding: .utf8)
        let model = try String(contentsOf: root.appendingPathComponent("Sources/RemoteMic/BridgeAppModel.swift"), encoding: .utf8)
        let arm = try #require(monitor.range(of: "eventSuppressor.arm(button: button, edge: .down)"))
        let callback = try #require(monitor.range(of: "onButtonPressed?(profileID, deviceFingerprint, button)"))
        let applySettingsStart = try #require(model.range(of: "func applyHIDSettings("))
        let applySettingsEnd = try #require(
            model.range(
                of: "func setExperimentalContinuousRecordingEnabled",
                range: applySettingsStart.upperBound..<model.endIndex
            )
        )
        let applySettings = model[applySettingsStart.lowerBound..<applySettingsEnd.lowerBound]
        let map = try #require(
            applySettings.range(of: "powerKeySuppressed = applyVoiceFunctionMapping(neutralizeVoiceKey: true)")
        )
        let start = try #require(
            applySettings.range(of: "startHIDMonitors(powerKeySuppressed: powerKeySuppressed)")
        )
        #expect(arm.lowerBound < callback.lowerBound)
        #expect(map.lowerBound < start.lowerBound)
    }

    @Test func parsesXiaomiRC001RC003ReportOneUsages() {
        let data = Data([0xF1, 0x00, 0x80, 0x00, 0x00, 0x00])
        #expect(RemoteHIDReportParser.usages(reportID: 1, data: data) == Set([UInt16(0xF1), UInt16(0x80)]))
    }

    @Test func acceptsFirmwareReportWithIncludedID() {
        let data = Data([0x01, 0x35, 0x00, 0x00, 0x00, 0x00, 0x00])
        #expect(RemoteHIDReportParser.usages(reportID: 1, data: data) == Set([UInt16(0x35)]))
    }

    @Test func rejectsOtherReportsAndMalformedPayloads() {
        #expect(RemoteHIDReportParser.usages(reportID: 2, data: Data([0, 0])) == nil)
        #expect(RemoteHIDReportParser.usages(reportID: 1, data: Data()) == nil)
        #expect(RemoteHIDReportParser.usages(reportID: 1, data: Data([1])) == nil)
    }

    @Test func everyKnownUsageHasDefaultBinding() {
        for button in Set(RemoteButton.usageMap.values) {
            #expect(AppSettings.defaultBindings[button] != nil, Comment(rawValue: button.rawValue))
        }
    }

    @Test func usesVerifiedXiaomiRC001RC003UsageTable() {
        #expect(RemoteButton.usageMap == [
            0x28: .ok,
            0x35: .tv,
            0x4A: .home,
            0x4F: .right,
            0x50: .left,
            0x51: .down,
            0x52: .up,
            0x65: .menu,
            0x66: .power,
            0x80: .volumeUp,
            0x81: .volumeDown,
            0xF1: .back,
        ])
    }

    @Test func HIDPermissionGateFailsClosed() {
        #expect(!HIDPermissionGate.canMonitor(
            mappingEnabled: true,
            inputMonitoringGranted: false,
            accessibilityGranted: true,
            powerKeySuppressed: true
        ))
        #expect(!HIDPermissionGate.canMonitor(
            mappingEnabled: true,
            inputMonitoringGranted: true,
            accessibilityGranted: false,
            powerKeySuppressed: true
        ))
        #expect(!HIDPermissionGate.canMonitor(
            mappingEnabled: true,
            inputMonitoringGranted: true,
            accessibilityGranted: true,
            powerKeySuppressed: false
        ))
        #expect(HIDPermissionGate.canMonitor(
            mappingEnabled: true,
            inputMonitoringGranted: true,
            accessibilityGranted: true,
            powerKeySuppressed: true
        ))
    }

    @Test func HIDPermissionRequestsAreSequentialAndOptIn() {
        #expect(HIDPermissionGate.nextPermissionRequest(
            mappingEnabled: false,
            inputMonitoringGranted: false,
            accessibilityGranted: false
        ) == .none)
        #expect(HIDPermissionGate.nextPermissionRequest(
            mappingEnabled: true,
            inputMonitoringGranted: false,
            accessibilityGranted: false
        ) == .inputMonitoring)
        #expect(HIDPermissionGate.nextPermissionRequest(
            mappingEnabled: true,
            inputMonitoringGranted: true,
            accessibilityGranted: false
        ) == .accessibility)
        #expect(HIDPermissionGate.nextPermissionRequest(
            mappingEnabled: true,
            inputMonitoringGranted: true,
            accessibilityGranted: true
        ) == .none)
        #expect(HIDPermissionGate.nextPermissionRequest(
            mappingEnabled: false,
            voiceFnTapModeEnabled: true,
            inputMonitoringGranted: false,
            accessibilityGranted: false
        ) == .accessibility)
        #expect(HIDPermissionGate.nextPermissionRequest(
            mappingEnabled: false,
            voiceFnTapModeEnabled: true,
            inputMonitoringGranted: false,
            accessibilityGranted: true
        ) == .none)
    }

    @Test func savedBindingsMergeWithDefaults() throws {
        let suiteName = "RemoteMicTests.\(UUID().uuidString)"
        let defaults = try #require(TestUserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let saved = try JSONEncoder().encode([RemoteButton.back.rawValue: ButtonAction.disabled])
        defaults.set(saved, forKey: "buttonBindings")
        let settings = AppSettings(defaults: defaults)

        #expect(settings.action(for: .back) == .disabled)
        #expect(settings.action(for: .up) == .arrowUp)
    }

    @Test func legacyBindingsMigrateIntoFirstPhysicalRemoteProfile() throws {
        let suiteName = "RemoteMicTests.\(UUID().uuidString)"
        let defaults = try #require(TestUserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let legacyIdentifier = UUID()
        defaults.set(legacyIdentifier.uuidString, forKey: "peripheralIdentifier")
        defaults.set(
            try JSONEncoder().encode([RemoteButton.menu.rawValue: ButtonAction.openCodex]),
            forKey: "buttonBindings"
        )

        let settings = AppSettings(defaults: defaults)
        let profile = try #require(settings.selectedRemoteProfile)
        #expect(settings.remoteDeviceProfiles.count == 1)
        #expect(profile.bluetoothIdentifier == legacyIdentifier)
        #expect(settings.action(for: .menu) == .openCodex)
    }

    @Test func physicalRemoteProfilesPersistIndependentMappingsAndBindings() throws {
        let suiteName = "RemoteMicTests.\(UUID().uuidString)"
        let defaults = try #require(TestUserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let settings = AppSettings(defaults: defaults)
        let firstBluetoothID = UUID()
        let secondBluetoothID = UUID()
        let firstProfileID = settings.registerBluetoothRemote(identifier: firstBluetoothID)
        settings.updateRemoteProfile(firstProfileID, model: .rc001, customName: "办公")
        settings.bindHIDFingerprint("hid-one", to: firstProfileID)
        settings.selectRemoteProfile(firstProfileID)
        settings.setAction(.openCodex, for: .menu)

        let secondProfileID = settings.registerBluetoothRemote(identifier: secondBluetoothID)
        settings.updateRemoteProfile(secondProfileID, model: .rc003, customName: "剪辑")
        settings.bindHIDFingerprint("hid-two", to: secondProfileID)
        settings.selectRemoteProfile(secondProfileID)
        settings.setAction(.showDesktop, for: .menu)

        #expect(settings.configuredAction(
            for: .menu,
            trigger: .singleClick,
            profileID: firstProfileID
        ).action == .openCodex)
        #expect(settings.configuredAction(
            for: .menu,
            trigger: .singleClick,
            profileID: secondProfileID
        ).action == .showDesktop)

        let restored = AppSettings(defaults: defaults)
        #expect(restored.remoteDeviceProfiles.count == 2)
        #expect(restored.profileID(forBluetoothIdentifier: firstBluetoothID) == firstProfileID)
        #expect(restored.profileID(forHIDFingerprint: "hid-two") == secondProfileID)
        #expect(restored.configuredAction(
            for: .menu,
            trigger: .singleClick,
            profileID: firstProfileID
        ).action == .openCodex)
        #expect(restored.configuredAction(
            for: .menu,
            trigger: .singleClick,
            profileID: secondProfileID
        ).action == .showDesktop)
    }

    @Test func additionalBluetoothRemoteStartsWithIndependentMappings() throws {
        let suiteName = "RemoteMicTests.\(UUID().uuidString)"
        let defaults = try #require(TestUserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let settings = AppSettings(defaults: defaults)
        let firstProfileID = settings.registerBluetoothRemote(identifier: UUID())
        settings.updateRemoteProfileModel(firstProfileID, model: .rc003)
        settings.selectRemoteProfile(firstProfileID)
        let shortcut = CustomKeyboardShortcut(
            keyCode: 40,
            modifierFlags: [.command, .shift],
            keyLabel: "K"
        )
        settings.setAction(.customShortcut, for: .menu)
        settings.setShortcut(shortcut, for: .menu)
        settings.setAction(.showDesktop, for: .tv, trigger: .doubleClick)

        let secondProfileID = settings.registerBluetoothRemote(identifier: UUID())
        settings.updateRemoteProfileModel(secondProfileID, model: .rc003)

        #expect(settings.configuredAction(
            for: .menu,
            trigger: .singleClick,
            profileID: secondProfileID
        ).action == AppSettings.defaultBindings[.menu])
        #expect(settings.configuredAction(
            for: .menu,
            trigger: .singleClick,
            profileID: secondProfileID
        ).shortcut == nil)
        #expect(settings.configuredAction(
            for: .tv,
            trigger: .doubleClick,
            profileID: secondProfileID
        ).action == .disabled)

        settings.selectRemoteProfile(secondProfileID)
        settings.setAction(.openCodex, for: .menu)
        #expect(settings.configuredAction(
            for: .menu,
            trigger: .singleClick,
            profileID: firstProfileID
        ).action == .customShortcut)
    }

    @Test func anotherModelDoesNotInheritTheSelectedRemotesMappings() throws {
        let suiteName = "RemoteMicTests.\(UUID().uuidString)"
        let defaults = try #require(TestUserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let settings = AppSettings(defaults: defaults)
        let rc003ProfileID = settings.registerBluetoothRemote(identifier: UUID())
        settings.updateRemoteProfileModel(rc003ProfileID, model: .rc003)
        settings.selectRemoteProfile(rc003ProfileID)
        settings.setAction(.openCodex, for: .menu)
        settings.setAction(.showDesktop, for: .tv, trigger: .doubleClick)

        let rc001ProfileID = settings.registerBluetoothRemote(identifier: UUID())
        #expect(settings.configuredAction(
            for: .menu,
            trigger: .singleClick,
            profileID: rc001ProfileID
        ).action == AppSettings.defaultBindings[.menu])
        settings.updateRemoteProfileModel(rc001ProfileID, model: .rc001)

        #expect(settings.configuredAction(
            for: .menu,
            trigger: .singleClick,
            profileID: rc001ProfileID
        ).action == AppSettings.defaultBindings[.menu])
        #expect(settings.configuredAction(
            for: .tv,
            trigger: .doubleClick,
            profileID: rc001ProfileID
        ).action == .disabled)
    }

    @Test func HIDRemotesAreAutomaticallyAssignedAndKeepIndependentProfiles() throws {
        let suiteName = "RemoteMicTests.\(UUID().uuidString)"
        let defaults = try #require(TestUserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let settings = AppSettings(defaults: defaults)
        settings.setAction(.openCodex, for: .menu)

        let firstProfileID = settings.registerHIDRemote(fingerprint: "hid-one")
        settings.updateRemoteProfileModel(firstProfileID, model: .rc003)
        let secondProfileID = settings.registerHIDRemote(fingerprint: "hid-two")
        settings.updateRemoteProfileModel(secondProfileID, model: .rc003)

        #expect(firstProfileID != secondProfileID)
        #expect(settings.profileID(forHIDFingerprint: "hid-one") == firstProfileID)
        #expect(settings.profileID(forHIDFingerprint: "hid-two") == secondProfileID)
        #expect(settings.configuredAction(
            for: .menu,
            trigger: .singleClick,
            profileID: secondProfileID
        ).action == AppSettings.defaultBindings[.menu])

        settings.selectRemoteProfile(secondProfileID)
        settings.setAction(.showDesktop, for: .menu)
        #expect(settings.configuredAction(
            for: .menu,
            trigger: .singleClick,
            profileID: firstProfileID
        ).action == .openCodex)
    }

    @Test func automaticHIDAssignmentDoesNotConsumeTheFirstButtonPress() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let source = try String(
            contentsOf: root.appendingPathComponent("Sources/RemoteMic/BridgeAppModel.swift"),
            encoding: .utf8
        )
        #expect(source.contains("settings.registerHIDRemote(fingerprint: fingerprint)"))
        #expect(source.contains("!self.macroFeature.isEditorActive &&"))
        #expect(source.contains("!suppressConfiguredAction &&"))
        #expect(source.contains("!holdConfiguredActionForPendingIdentity"))
        #expect(!source.contains("pendingHIDBindingProfileID"))
    }

    @Test func unavailableContinuousRecordingExperimentDoesNotReplacePowerShortcut() throws {
        let suiteName = "RemoteMicTests.\(UUID().uuidString)"
        let defaults = try #require(TestUserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let settings = AppSettings(defaults: defaults)
        let shortcut = CustomKeyboardShortcut(
            keyCode: 40,
            modifierFlags: [.command],
            keyLabel: "K"
        )
        settings.setAction(.customShortcut, for: .power, trigger: .singleClick)
        settings.setShortcut(shortcut, for: .power, trigger: .singleClick)

        settings.setExperimentalContinuousRecordingEnabled(true)
        #expect(!settings.experimentalContinuousRecordingEnabled)
        #expect(settings.action(for: .power) == .customShortcut)
        #expect(settings.shortcut(for: .power) == shortcut)
        #expect(!settings.customMappingEnabled)
    }

    @Test func unavailableContinuousRecordingExperimentRestoresStalePowerBinding() throws {
        let suiteName = "RemoteMicTests.\(UUID().uuidString)"
        let defaults = try #require(TestUserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }
        defaults.set(true, forKey: "experimentalContinuousRecordingEnabled")
        defaults.set(
            try JSONEncoder().encode([
                RemoteButton.power.rawValue: ButtonAction.toggleLongRecording,
            ]),
            forKey: "buttonBindings"
        )
        defaults.set(
            try JSONEncoder().encode(ConfiguredButtonAction(
                action: .showDesktop,
                shortcut: nil
            )),
            forKey: "continuousRecordingPowerBindingBackup"
        )
        let restored = AppSettings(defaults: defaults)
        #expect(!restored.experimentalContinuousRecordingEnabled)
        #expect(restored.action(for: .power) == .showDesktop)

        defaults.removePersistentDomain(forName: suiteName)
        defaults.set(
            try JSONEncoder().encode([
                RemoteButton.power.rawValue: ButtonAction.toggleLongRecording,
            ]),
            forKey: "buttonBindings"
        )
        let migrated = AppSettings(defaults: defaults)
        #expect(!migrated.experimentalContinuousRecordingEnabled)
        #expect(migrated.action(for: .power) == .escape)
    }

    @Test func importedContinuousRecordingExperimentIsDisabledAndRestoresBackup() throws {
        let sourceSuiteName = "RemoteMicTests.\(UUID().uuidString)"
        let sourceDefaults = try #require(TestUserDefaults(suiteName: sourceSuiteName))
        defer { sourceDefaults.removePersistentDomain(forName: sourceSuiteName) }
        let source = AppSettings(defaults: sourceDefaults)
        let shortcut = CustomKeyboardShortcut(
            keyCode: 8,
            modifierFlags: [.control, .option],
            keyLabel: "C"
        )
        source.setAction(.customShortcut, for: .power, trigger: .singleClick)
        source.setShortcut(shortcut, for: .power, trigger: .singleClick)
        var configuration = try #require(
            JSONSerialization.jsonObject(with: source.exportedConfigurationData()) as? [String: Any]
        )
        var bindings = try #require(configuration["buttonBindings"] as? [String: Any])
        bindings[RemoteButton.power.rawValue] = ButtonAction.toggleLongRecording.rawValue
        configuration["buttonBindings"] = bindings
        configuration["experimentalContinuousRecordingEnabled"] = true
        configuration["continuousRecordingPowerBindingBackup"] = try JSONSerialization.jsonObject(
            with: JSONEncoder().encode(ConfiguredButtonAction(
                action: .customShortcut,
                shortcut: shortcut
            ))
        )
        let exported = try JSONSerialization.data(withJSONObject: configuration)

        let targetSuiteName = "RemoteMicTests.\(UUID().uuidString)"
        let targetDefaults = try #require(TestUserDefaults(suiteName: targetSuiteName))
        defer { targetDefaults.removePersistentDomain(forName: targetSuiteName) }
        let target = AppSettings(defaults: targetDefaults)
        try target.importConfiguration(from: exported)
        #expect(!target.experimentalContinuousRecordingEnabled)
        #expect(target.action(for: .power) == .customShortcut)
        #expect(target.shortcut(for: .power) == shortcut)

        var legacyObject = try #require(
            JSONSerialization.jsonObject(with: exported) as? [String: Any]
        )
        legacyObject.removeValue(forKey: "experimentalContinuousRecordingEnabled")
        legacyObject.removeValue(forKey: "continuousRecordingPowerBindingBackup")
        try target.importConfiguration(
            from: try JSONSerialization.data(withJSONObject: legacyObject)
        )
        #expect(!target.experimentalContinuousRecordingEnabled)
        #expect(target.action(for: .power) == .escape)
    }

    @Test func voiceFnTapModeExportsAndLegacyImportDisablesIt() throws {
        let sourceSuite = "RemoteMicTests.\(UUID().uuidString)"
        let sourceDefaults = try #require(TestUserDefaults(suiteName: sourceSuite))
        defer { sourceDefaults.removePersistentDomain(forName: sourceSuite) }
        let source = AppSettings(defaults: sourceDefaults)
        source.voiceInputTool = .typeless
        source.voiceFnTapModeEnabled = true
        let exported = try source.exportedConfigurationData()
        let object = try #require(
            JSONSerialization.jsonObject(with: exported) as? [String: Any]
        )
        #expect(object["voiceFnTapModeEnabled"] as? Bool == true)

        let targetSuite = "RemoteMicTests.\(UUID().uuidString)"
        let targetDefaults = try #require(TestUserDefaults(suiteName: targetSuite))
        defer { targetDefaults.removePersistentDomain(forName: targetSuite) }
        let target = AppSettings(defaults: targetDefaults)
        target.voiceInputTool = .typeless
        try target.importConfiguration(from: exported)
        #expect(target.voiceFnTapModeEnabled)

        var legacyObject = object
        legacyObject.removeValue(forKey: "voiceFnTapModeEnabled")
        target.voiceFnTapModeEnabled = true
        try target.importConfiguration(
            from: try JSONSerialization.data(withJSONObject: legacyObject)
        )
        #expect(!target.voiceFnTapModeEnabled)
    }

    @Test func weChatComposerFallbackUsesTheLargestEligibleWindow() {
        let mainWindow = CGRect(x: 250, y: 40, width: 1_000, height: 1_000)
        let updateWindow = CGRect(x: 100, y: 100, width: 1_200, height: 900)
        #expect(KeyboardInjector.usesWeChatComposerFallback(
            bundleIdentifier: KeyboardInjector.weChatBundleIdentifier
        ))
        #expect(!KeyboardInjector.usesWeChatComposerFallback(
            bundleIdentifier: PresetApplication.codex.bundleIdentifier
        ))
        #expect(KeyboardInjector.weChatComposerWindowFrame(
            [
                (title: "Software Update", frame: updateWindow),
                (title: "微信", frame: mainWindow),
            ]
        ) == mainWindow)
        #expect(KeyboardInjector.weChatComposerFocusPoint(windowFrame: mainWindow) == CGPoint(
            x: 930,
            y: 890
        ))
    }

    @Test func trustedPhoneIdentitiesPersistDeduplicateAndClear() throws {
        let suiteName = "RemoteMicTests.\(UUID().uuidString)"
        let defaults = try #require(TestUserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let settings = AppSettings(defaults: defaults)
        settings.trustPhoneIdentity("identity-a")
        settings.trustPhoneIdentity("identity-a")
        settings.trustPhoneIdentity("identity-b")

        let restored = AppSettings(defaults: defaults)
        #expect(restored.trustedPhoneIdentityFingerprints == Set(["identity-a", "identity-b"]))
        #expect(restored.isPhoneIdentityTrusted("identity-a"))
        #expect(!restored.isPhoneIdentityTrusted("identity-c"))

        restored.clearTrustedPhoneIdentities()
        #expect(AppSettings(defaults: defaults).trustedPhoneIdentityFingerprints.isEmpty)
    }

    @Test func updateAndLaunchPreferencesPersistAndImportCompatibly() throws {
        let sourceSuiteName = "RemoteMicTests.\(UUID().uuidString)"
        let sourceDefaults = try #require(TestUserDefaults(suiteName: sourceSuiteName))
        defer { sourceDefaults.removePersistentDomain(forName: sourceSuiteName) }
        let sourceSettings = AppSettings(defaults: sourceDefaults)
        #expect(sourceSettings.openMainWindowAtLaunch)
        #expect(sourceSettings.showStatusBarIcon)
        #expect(!sourceSettings.checksForPreReleaseUpdates)
        sourceSettings.openMainWindowAtLaunch = false
        sourceSettings.showStatusBarIcon = false
        sourceSettings.checksForPreReleaseUpdates = true
        #expect(!AppSettings(defaults: sourceDefaults).openMainWindowAtLaunch)
        #expect(!AppSettings(defaults: sourceDefaults).showStatusBarIcon)
        #expect(AppSettings(defaults: sourceDefaults).checksForPreReleaseUpdates)

        let exportedData = try sourceSettings.exportedConfigurationData()
        let targetSuiteName = "RemoteMicTests.\(UUID().uuidString)"
        let targetDefaults = try #require(TestUserDefaults(suiteName: targetSuiteName))
        defer { targetDefaults.removePersistentDomain(forName: targetSuiteName) }
        let targetSettings = AppSettings(defaults: targetDefaults)
        try targetSettings.importConfiguration(from: exportedData)
        #expect(!targetSettings.openMainWindowAtLaunch)
        #expect(!targetSettings.showStatusBarIcon)
        #expect(targetSettings.checksForPreReleaseUpdates)

        var legacyObject = try #require(
            JSONSerialization.jsonObject(with: exportedData) as? [String: Any]
        )
        legacyObject.removeValue(forKey: "openMainWindowAtLaunch")
        legacyObject.removeValue(forKey: "showStatusBarIcon")
        legacyObject.removeValue(forKey: "checksForPreReleaseUpdates")
        targetSettings.openMainWindowAtLaunch = true
        targetSettings.showStatusBarIcon = true
        targetSettings.checksForPreReleaseUpdates = false
        try targetSettings.importConfiguration(
            from: try JSONSerialization.data(withJSONObject: legacyObject)
        )
        #expect(targetSettings.openMainWindowAtLaunch)
        #expect(targetSettings.showStatusBarIcon)
        #expect(!targetSettings.checksForPreReleaseUpdates)
    }

    @Test func localUsageStatisticsSeparatesTodayWeekAndTotalAndPersists() throws {
        let suiteName = "RemoteMicTests.\(UUID().uuidString)"
        let defaults = try #require(TestUserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try #require(TimeZone(secondsFromGMT: 0))
        calendar.firstWeekday = 2
        calendar.minimumDaysInFirstWeek = 4
        let monday = try #require(calendar.date(from: DateComponents(
            year: 2026,
            month: 8,
            day: 3,
            hour: 10
        )))
        let sunday = try #require(calendar.date(from: DateComponents(
            year: 2026,
            month: 8,
            day: 9,
            hour: 18
        )))
        let nextMonday = try #require(calendar.date(from: DateComponents(
            year: 2026,
            month: 8,
            day: 10,
            hour: 9
        )))

        let settings = AppSettings(defaults: defaults)
        settings.recordButtonPress(at: monday, calendar: calendar)
        settings.recordButtonPress(at: monday, calendar: calendar)
        settings.recordVoiceDuration(60, at: monday, calendar: calendar)
        settings.recordButtonPress(at: sunday, calendar: calendar)
        settings.recordVoiceDuration(120, at: sunday, calendar: calendar)
        settings.recordButtonPress(at: nextMonday, calendar: calendar)
        settings.recordVoiceDuration(300, at: nextMonday, calendar: calendar)

        #expect(settings.usageStatistics(for: .today, at: sunday, calendar: calendar) ==
            UsageStatistics(buttonPressCount: 1, voiceDuration: 120))
        #expect(settings.usageStatistics(for: .thisWeek, at: sunday, calendar: calendar) ==
            UsageStatistics(buttonPressCount: 3, voiceDuration: 180))
        #expect(settings.usageStatistics(for: .today, at: nextMonday, calendar: calendar) ==
            UsageStatistics(buttonPressCount: 1, voiceDuration: 300))
        #expect(settings.usageStatistics(for: .thisWeek, at: nextMonday, calendar: calendar) ==
            UsageStatistics(buttonPressCount: 1, voiceDuration: 300))
        #expect(settings.usageStatistics(for: .total, at: nextMonday, calendar: calendar) ==
            UsageStatistics(buttonPressCount: 4, voiceDuration: 480))

        let dailyBuckets = settings.dailyUsageStatistics(
            endingAt: nextMonday,
            days: 8,
            calendar: calendar
        )
        #expect(dailyBuckets.count == 8)
        #expect(dailyBuckets.first?.statistics ==
            UsageStatistics(buttonPressCount: 2, voiceDuration: 60))
        #expect(dailyBuckets[6].statistics ==
            UsageStatistics(buttonPressCount: 1, voiceDuration: 120))
        #expect(dailyBuckets.last?.statistics ==
            UsageStatistics(buttonPressCount: 1, voiceDuration: 300))

        let weeklyBuckets = settings.weeklyUsageStatistics(
            endingAt: nextMonday,
            weeks: 2,
            calendar: calendar
        )
        #expect(weeklyBuckets.count == 2)
        #expect(weeklyBuckets[0].statistics ==
            UsageStatistics(buttonPressCount: 3, voiceDuration: 180))
        #expect(weeklyBuckets[1].statistics ==
            UsageStatistics(buttonPressCount: 1, voiceDuration: 300))

        let restored = AppSettings(defaults: defaults)
        #expect(restored.usageStatistics(for: .thisWeek, at: sunday, calendar: calendar) ==
            UsageStatistics(buttonPressCount: 3, voiceDuration: 180))
        #expect(restored.usageStatistics(for: .total, at: nextMonday, calendar: calendar) ==
            UsageStatistics(buttonPressCount: 4, voiceDuration: 480))
    }

    @Test func legacyUsageTotalsRemainAvailableWithoutInventingDailyHistory() throws {
        let suiteName = "RemoteMicTests.\(UUID().uuidString)"
        let defaults = try #require(TestUserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }
        defaults.set(NSNumber(value: UInt64(42)), forKey: "usage.totalButtonPressCount")
        defaults.set(180.0, forKey: "usage.totalVoiceDuration")

        let settings = AppSettings(defaults: defaults)
        #expect(settings.usageStatistics(for: .today) ==
            UsageStatistics(buttonPressCount: 0, voiceDuration: 0))
        #expect(settings.usageStatistics(for: .total) ==
            UsageStatistics(buttonPressCount: 42, voiceDuration: 180))
    }

    @Test func localVoiceSessionRankingKeepsTheLongestTenAndPersists() throws {
        let suiteName = "RemoteMicTests.\(UUID().uuidString)"
        let defaults = try #require(TestUserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let baseDate = Date(timeIntervalSince1970: 1_800_000_000)

        let settings = AppSettings(defaults: defaults)
        for duration in 1...12 {
            settings.recordVoiceDuration(
                TimeInterval(duration),
                at: baseDate.addingTimeInterval(TimeInterval(duration))
            )
        }
        settings.recordVoiceDuration(.nan, at: baseDate)
        settings.recordVoiceDuration(0, at: baseDate)

        #expect(settings.voiceSessionRanking.count == 10)
        #expect(settings.voiceSessionRanking.map(\.duration) == [
            12, 11, 10, 9, 8, 7, 6, 5, 4, 3,
        ])
        #expect(settings.voiceSessionRanking.first?.endedAt == baseDate.addingTimeInterval(12))

        let restored = AppSettings(defaults: defaults)
        #expect(restored.voiceSessionRanking == settings.voiceSessionRanking)
    }

    @Test func localUsageMetadataPersistsSourcesControlsHoursAndVoiceSessions() throws {
        let suiteName = "RemoteMicTests.\(UUID().uuidString)"
        let defaults = try #require(TestUserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try #require(TimeZone(secondsFromGMT: 0))
        let firstButton = try #require(calendar.date(from: DateComponents(
            year: 2026,
            month: 8,
            day: 5,
            hour: 9,
            minute: 15
        )))
        let voiceStartedAt = try #require(calendar.date(from: DateComponents(
            year: 2026,
            month: 8,
            day: 5,
            hour: 14
        )))
        let voiceEndedAt = try #require(
            calendar.date(byAdding: .second, value: 120, to: voiceStartedAt)
        )

        let settings = AppSettings(defaults: defaults)
        settings.recordButtonPress(
            control: .remoteButton(.ok),
            source: .bluetoothRemote,
            at: firstButton,
            calendar: calendar
        )
        settings.recordButtonPress(
            control: .remoteButton(.menu),
            source: .webRemote,
            at: voiceStartedAt,
            calendar: calendar
        )
        settings.recordButtonPress(
            control: .voice,
            source: .nearbyPhone,
            at: voiceStartedAt,
            calendar: calendar
        )
        settings.recordVoiceDuration(
            120,
            startedAt: voiceStartedAt,
            source: .nearbyPhone,
            at: voiceEndedAt,
            calendar: calendar
        )

        let metadata = settings.usageMetadata(
            for: .today,
            at: voiceEndedAt,
            calendar: calendar
        )
        #expect(metadata.firstActivityAt == firstButton)
        #expect(metadata.lastActivityAt == voiceEndedAt)
        #expect(metadata.buttonPressCountBySource[.bluetoothRemote] == 1)
        #expect(metadata.buttonPressCountBySource[.webRemote] == 1)
        #expect(metadata.buttonPressCountBySource[.nearbyPhone] == 1)
        #expect(metadata.buttonPressCountByControl["button.ok"] == 1)
        #expect(metadata.buttonPressCountByControl["button.menu"] == 1)
        #expect(metadata.buttonPressCountByControl["voice"] == 1)
        #expect(metadata.buttonPressCountByHour[9] == 1)
        #expect(metadata.buttonPressCountByHour[14] == 2)
        #expect(metadata.voiceSessionCount == 1)
        #expect(metadata.voiceSessionCountBySource[.nearbyPhone] == 1)
        #expect(metadata.voiceSessionCountByEndHour[14] == 1)
        #expect(metadata.voiceDurationBySource[.nearbyPhone] == 120)
        #expect(metadata.voiceDurationByEndHour[14] == 120)
        #expect(metadata.longestVoiceSessionDuration == 120)
        #expect(metadata.longestVoiceSessionDurationBySource[.nearbyPhone] == 120)
        #expect(metadata.timeZoneIdentifiers == [calendar.timeZone.identifier])
        #expect(metadata.calendarIdentifiers == [String(describing: calendar.identifier)])
        #expect(metadata.schemaVersions == [1])
        #expect(settings.voiceSessionRanking.first?.startedAt == voiceStartedAt)
        #expect(settings.voiceSessionRanking.first?.source == .nearbyPhone)

        let restored = AppSettings(defaults: defaults)
        #expect(restored.usageMetadata(for: .total, calendar: calendar) == metadata)
        #expect(restored.voiceSessionRanking == settings.voiceSessionRanking)
    }

    @Test func legacyUsageJSONLoadsWithoutFabricatingNewMetadata() throws {
        let suiteName = "RemoteMicTests.\(UUID().uuidString)"
        let defaults = try #require(TestUserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let recordID = UUID()
        let endedAt = Date(timeIntervalSinceReferenceDate: 800_000_000)
        defaults.set(
            try JSONSerialization.data(withJSONObject: [
                "2026-08-05": [
                    "buttonPressCount": 3,
                    "voiceDuration": 45,
                ],
            ]),
            forKey: "usage.dailyStatistics"
        )
        defaults.set(
            try JSONSerialization.data(withJSONObject: [[
                "id": recordID.uuidString,
                "endedAt": endedAt.timeIntervalSinceReferenceDate,
                "duration": 45,
            ]]),
            forKey: "usage.voiceSessionRanking"
        )

        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try #require(TimeZone(secondsFromGMT: 0))
        let day = try #require(calendar.date(from: DateComponents(
            year: 2026,
            month: 8,
            day: 5,
            hour: 12
        )))
        let settings = AppSettings(defaults: defaults)

        #expect(settings.usageStatistics(for: .today, at: day, calendar: calendar) ==
            UsageStatistics(buttonPressCount: 3, voiceDuration: 45))
        #expect(settings.usageMetadata(for: .today, at: day, calendar: calendar) ==
            UsageStatisticsMetadata())
        #expect(settings.voiceSessionRanking.first?.id == recordID)
        #expect(settings.voiceSessionRanking.first?.startedAt == nil)
        #expect(settings.voiceSessionRanking.first?.source == nil)
    }

    @Test func weeklyUsageSeriesOnlyIncludesDatedHistory() throws {
        let suiteName = "RemoteMicTests.\(UUID().uuidString)"
        let defaults = try #require(TestUserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }
        defaults.set(NSNumber(value: UInt64(42)), forKey: "usage.totalButtonPressCount")
        defaults.set(180.0, forKey: "usage.totalVoiceDuration")

        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try #require(TimeZone(secondsFromGMT: 0))
        calendar.firstWeekday = 2
        let today = try #require(calendar.date(from: DateComponents(
            year: 2026,
            month: 8,
            day: 5,
            hour: 12
        )))
        let olderDate = try #require(calendar.date(byAdding: .day, value: -56, to: today))

        let settings = AppSettings(defaults: defaults)
        settings.recordButtonPress(at: olderDate, calendar: calendar)
        settings.recordVoiceDuration(30, at: olderDate, calendar: calendar)
        settings.recordButtonPress(at: today, calendar: calendar)
        settings.recordButtonPress(at: today, calendar: calendar)
        settings.recordVoiceDuration(60, at: today, calendar: calendar)

        let series = settings.weeklyUsageStatisticsSeries(
            endingAt: today,
            recentWeeks: 7,
            calendar: calendar
        )
        let weeklyStatistics = series.weeklyBuckets.reduce(
            into: UsageStatistics(buttonPressCount: 0, voiceDuration: 0)
        ) { result, bucket in
            result = UsageStatistics(
                buttonPressCount: result.buttonPressCount + bucket.statistics.buttonPressCount,
                voiceDuration: result.voiceDuration + bucket.statistics.voiceDuration
            )
        }
        let totalStatistics = settings.usageStatistics(
            for: .total,
            at: today,
            calendar: calendar
        )

        #expect(series.weeklyBuckets.count == 7)
        #expect(series.earlierStatistics ==
            UsageStatistics(buttonPressCount: 1, voiceDuration: 30))
        #expect(weeklyStatistics ==
            UsageStatistics(buttonPressCount: 2, voiceDuration: 60))
        #expect(totalStatistics == UsageStatistics(buttonPressCount: 45, voiceDuration: 270))
        #expect(series.earlierStatistics.buttonPressCount + weeklyStatistics.buttonPressCount == 3)
        #expect(series.earlierStatistics.voiceDuration + weeklyStatistics.voiceDuration == 90)
    }

    @Test func weeklyVoiceLabelsApportionWholeSecondsToMatchTheDisplayedTotal() {
        let durations = [316.465, 0, 0, 0, 0, 0, 0, 868.257]
        let displayedSeconds = UsageStatisticsPresentation.apportionedWholeSeconds(
            durations,
            totalDuration: durations.reduce(0, +)
        )

        #expect(displayedSeconds == [317, 0, 0, 0, 0, 0, 0, 868])
        #expect(displayedSeconds.reduce(0, +) ==
            UsageStatisticsPresentation.wholeSeconds(durations.reduce(0, +)))
        #expect(UsageStatisticsPresentation.apportionedWholeSeconds(
            [0.6, 0.6],
            totalDuration: 1.2
        ).reduce(0, +) == 1)
        #expect(UsageStatisticsPresentation.wholeSeconds(.nan) == 0)
        #expect(UsageStatisticsPresentation.wholeSeconds(.infinity) == .max)
    }

    @Test func completedUpdateDetectionCoversBuildIncreaseAndExistingInstallMigration() throws {
        let suiteName = "RemoteMicTests.\(UUID().uuidString)"
        let defaults = try #require(TestUserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let settings = AppSettings(defaults: defaults)

        #expect(!settings.recordLaunchAndDetectCompletedUpdate(
            currentBuild: "39",
            sparkleHadLaunchedBefore: false
        ))
        #expect(!settings.recordLaunchAndDetectCompletedUpdate(
            currentBuild: "39",
            sparkleHadLaunchedBefore: true
        ))
        #expect(settings.recordLaunchAndDetectCompletedUpdate(
            currentBuild: "40",
            sparkleHadLaunchedBefore: true
        ))

        let migrationSuiteName = "RemoteMicTests.\(UUID().uuidString)"
        let migrationDefaults = try #require(TestUserDefaults(suiteName: migrationSuiteName))
        defer { migrationDefaults.removePersistentDomain(forName: migrationSuiteName) }
        #expect(AppSettings(defaults: migrationDefaults).recordLaunchAndDetectCompletedUpdate(
            currentBuild: "39",
            sparkleHadLaunchedBefore: true
        ))
    }

    @Test func completedUpdateRecoversOnlyPersistentlyEnabledHIDMappingAfterStartup() throws {
        #expect(BridgeAppModel.shouldRecoverHIDAfterCompletedUpdate(
            completedUpdate: true,
            customMappingEnabled: true
        ))
        #expect(!BridgeAppModel.shouldRecoverHIDAfterCompletedUpdate(
            completedUpdate: false,
            customMappingEnabled: true
        ))
        #expect(!BridgeAppModel.shouldRecoverHIDAfterCompletedUpdate(
            completedUpdate: true,
            customMappingEnabled: false
        ))

        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let appSource = try String(
            contentsOf: root.appendingPathComponent("Sources/RemoteMic/RemoteMicApp.swift"),
            encoding: .utf8
        )
        let start = try #require(appSource.range(of: "model.startIfNeeded()"))
        let recovery = try #require(appSource.range(of: "model.recoverHIDAfterCompletedUpdate()"))
        #expect(start.lowerBound < recovery.lowerBound)

        let modelSource = try String(
            contentsOf: root.appendingPathComponent("Sources/RemoteMic/BridgeAppModel.swift"),
            encoding: .utf8
        )
        let recoveryStart = try #require(modelSource.range(of: "func recoverHIDAfterCompletedUpdate"))
        let recoveryEnd = try #require(modelSource.range(
            of: "func reconnect()",
            range: recoveryStart.upperBound..<modelSource.endIndex
        ))
        let recoverySource = modelSource[recoveryStart.lowerBound..<recoveryEnd.lowerBound]
        let stop = try #require(recoverySource.range(of: "stopHIDMonitors()"))
        let delayedRestart = try #require(recoverySource.range(of: "DispatchQueue.main.asyncAfter"))
        let apply = try #require(recoverySource.range(of: "self.applyHIDSettings()"))
        #expect(stop.lowerBound < apply.lowerBound)
        #expect(apply.lowerBound < delayedRestart.lowerBound)
    }

    @Test func HIDPermissionsRecoverWhenAuthorizationChangesAfterLaunch() throws {
        let denied = HIDPermissionSnapshot(
            inputMonitoringGranted: true,
            accessibilityGranted: false
        )
        let granted = HIDPermissionSnapshot(
            inputMonitoringGranted: true,
            accessibilityGranted: true
        )

        #expect(HIDPermissionRecoveryPolicy.shouldReapplySettings(
            started: true,
            customMappingEnabled: true,
            previous: denied,
            current: granted
        ))
        #expect(!HIDPermissionRecoveryPolicy.shouldReapplySettings(
            started: true,
            customMappingEnabled: true,
            previous: granted,
            current: granted
        ))
        #expect(!HIDPermissionRecoveryPolicy.shouldReapplySettings(
            started: false,
            customMappingEnabled: true,
            previous: denied,
            current: granted
        ))
        #expect(!HIDPermissionRecoveryPolicy.shouldReapplySettings(
            started: true,
            customMappingEnabled: false,
            previous: denied,
            current: granted
        ))
        #expect(!HIDPermissionRecoveryPolicy.shouldReapplySettings(
            started: true,
            customMappingEnabled: true,
            previous: nil,
            current: granted
        ))

        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let appSource = try String(
            contentsOf: root.appendingPathComponent("Sources/RemoteMic/RemoteMicApp.swift"),
            encoding: .utf8
        )
        let activeCallback = try #require(appSource.range(of: "func applicationDidBecomeActive"))
        let callbackEnd = try #require(appSource.range(
            of: "func applicationShouldHandleReopen",
            range: activeCallback.upperBound..<appSource.endIndex
        ))
        let callbackSource = appSource[activeCallback.lowerBound..<callbackEnd.lowerBound]
        #expect(callbackSource.contains("model.refreshHIDAfterPermissionChange()"))
    }

    @Test func customShortcutsPersistAndResetWithBindings() throws {
        let suiteName = "RemoteMicTests.\(UUID().uuidString)"
        let defaults = try #require(TestUserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let shortcut = CustomKeyboardShortcut(
            keyCode: 8,
            modifierFlags: [.command, .shift],
            keyLabel: "C"
        )

        let settings = AppSettings(defaults: defaults)
        settings.setAction(.customShortcut, for: .tv)
        settings.setShortcut(shortcut, for: .tv)

        let restored = AppSettings(defaults: defaults)
        #expect(restored.action(for: .tv) == .customShortcut)
        #expect(restored.shortcut(for: .tv) == shortcut)

        restored.resetBindings()
        #expect(restored.action(for: .tv) == .appSwitcher)
        #expect(restored.shortcut(for: .tv) == nil)
    }

    @Test func customShortcutsSurviveSwitchingToOtherActionsAndBack() throws {
        let suiteName = "RemoteMicTests.\(UUID().uuidString)"
        let defaults = try #require(TestUserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let shortcut = CustomKeyboardShortcut(
            keyCode: 36,
            modifierFlags: [.command],
            keyLabel: "Return"
        )
        let settings = AppSettings(defaults: defaults)
        settings.setAction(.customShortcut, for: .menu, trigger: .singleClick)
        settings.setShortcut(shortcut, for: .menu, trigger: .singleClick)
        settings.setAction(.openCodex, for: .menu, trigger: .singleClick)
        settings.setAction(.customShortcut, for: .menu, trigger: .singleClick)
        #expect(settings.configuredAction(for: .menu, trigger: .singleClick).shortcut == shortcut)

        settings.setAction(.customShortcut, for: .menu, trigger: .doubleClick)
        settings.setShortcut(shortcut, for: .menu, trigger: .doubleClick)
        settings.setAction(.openCmux, for: .menu, trigger: .doubleClick)
        settings.setAction(.disabled, for: .menu, trigger: .doubleClick)
        settings.setAction(.customShortcut, for: .menu, trigger: .doubleClick)
        #expect(settings.configuredAction(for: .menu, trigger: .doubleClick).shortcut == shortcut)

        let restored = AppSettings(defaults: defaults)
        #expect(restored.configuredAction(for: .menu, trigger: .singleClick).shortcut == shortcut)
        #expect(restored.configuredAction(for: .menu, trigger: .doubleClick).shortcut == shortcut)

        restored.resetBindings()
        #expect(restored.shortcut(for: .menu) == nil)
        #expect(restored.configuredAction(for: .menu, trigger: .doubleClick).shortcut == nil)
    }

    @Test func inactiveShortcutAndCustomApplicationConfigurationsSurviveSwitchesRestartAndImport() throws {
        let suiteName = "RemoteMicTests.\(UUID().uuidString)"
        let defaults = try #require(TestUserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let shortcut = CustomKeyboardShortcut(
            keyCode: 36,
            modifierFlags: [.command],
            keyLabel: "Return"
        )
        let focusShortcut = CustomKeyboardShortcut(
            keyCode: 40,
            modifierFlags: [.command, .shift],
            keyLabel: "K"
        )
        let target = AccessibilityFocusTarget(
            role: "AXTextArea",
            identifier: "composer",
            title: "",
            description: "Message input",
            help: "",
            placeholder: "Ask anything",
            context: "conversation composer",
            windowTitle: "Example Agent",
            normalizedFrame: nil
        )
        let profile = CustomApplicationProfile(
            displayName: "Example Agent",
            bundleIdentifier: "com.example.agent",
            applicationPath: "/Applications/Example Agent.app",
            focusStrategy: .recordedAccessibility,
            focusShortcut: focusShortcut,
            accessibilityTarget: target
        )

        let settings = AppSettings(defaults: defaults)
        settings.addCustomApplicationProfile(profile)

        for trigger in [ButtonTrigger.singleClick, .doubleClick] {
            settings.setAction(.customShortcut, for: .menu, trigger: trigger)
            settings.setShortcut(shortcut, for: .menu, trigger: trigger)
            settings.setAction(.openCustomApplication, for: .menu, trigger: trigger)
            settings.setApplicationProfileID(profile.id, for: .menu, trigger: trigger)

            settings.setAction(.customShortcut, for: .menu, trigger: trigger)
            var configured = settings.configuredAction(for: .menu, trigger: trigger)
            #expect(configured.action == .customShortcut)
            #expect(configured.shortcut == shortcut)
            #expect(configured.applicationProfileID == profile.id)

            settings.setAction(.disabled, for: .menu, trigger: trigger)
            configured = settings.configuredAction(for: .menu, trigger: trigger)
            #expect(configured.action == .disabled)
            #expect(configured.shortcut == shortcut)
            #expect(configured.applicationProfileID == profile.id)

            settings.setAction(.openCustomApplication, for: .menu, trigger: trigger)
            configured = settings.configuredAction(for: .menu, trigger: trigger)
            #expect(configured.action == .openCustomApplication)
            #expect(configured.shortcut == shortcut)
            #expect(configured.applicationProfileID == profile.id)
            #expect(settings.customApplicationProfile(id: configured.applicationProfileID) == profile)

            settings.setAction(
                trigger == .singleClick ? .customShortcut : .openCustomApplication,
                for: .menu,
                trigger: trigger
            )
        }

        let restored = AppSettings(defaults: defaults)
        for trigger in [ButtonTrigger.singleClick, .doubleClick] {
            let configured = restored.configuredAction(for: .menu, trigger: trigger)
            #expect(configured.action == (trigger == .singleClick ? .customShortcut : .openCustomApplication))
            #expect(configured.shortcut == shortcut)
            #expect(configured.applicationProfileID == profile.id)
            #expect(restored.customApplicationProfile(id: configured.applicationProfileID)?.accessibilityTarget == target)
        }

        let importedSuiteName = "RemoteMicTests.\(UUID().uuidString)"
        let importedDefaults = try #require(TestUserDefaults(suiteName: importedSuiteName))
        defer { importedDefaults.removePersistentDomain(forName: importedSuiteName) }
        let imported = AppSettings(defaults: importedDefaults)
        try imported.importConfiguration(from: restored.exportedConfigurationData())

        for trigger in [ButtonTrigger.singleClick, .doubleClick] {
            let configured = imported.configuredAction(for: .menu, trigger: trigger)
            #expect(configured.action == (trigger == .singleClick ? .customShortcut : .openCustomApplication))
            #expect(configured.shortcut == shortcut)
            #expect(configured.applicationProfileID == profile.id)
            #expect(imported.customApplicationProfile(id: configured.applicationProfileID)?.accessibilityTarget == target)

            imported.setAction(
                configured.action == .customShortcut ? .openCustomApplication : .customShortcut,
                for: .menu,
                trigger: trigger
            )
            let switched = imported.configuredAction(for: .menu, trigger: trigger)
            #expect(switched.shortcut == shortcut)
            #expect(switched.applicationProfileID == profile.id)
        }

        imported.resetBindings()
        #expect(imported.shortcut(for: .menu) == nil)
        #expect(imported.applicationProfileID(for: .menu) == nil)
        #expect(imported.configuredAction(for: .menu, trigger: .doubleClick).shortcut == nil)
        #expect(imported.configuredAction(for: .menu, trigger: .doubleClick).applicationProfileID == nil)
        #expect(imported.customApplicationProfile(id: profile.id) == profile)
    }

    @Test func customApplicationProfilesPersistPerRemoteAndRoundTripConfiguration() throws {
        let suiteName = "RemoteMicTests.\(UUID().uuidString)"
        let defaults = try #require(TestUserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let target = AccessibilityFocusTarget(
            role: "AXTextArea",
            identifier: "composer",
            title: "",
            description: "Message input",
            help: "",
            placeholder: "Ask anything",
            context: "conversation composer",
            windowTitle: "Agent",
            normalizedFrame: nil
        )
        let profile = CustomApplicationProfile(
            displayName: "Example Agent",
            bundleIdentifier: "com.example.agent",
            applicationPath: "/Applications/Example Agent.app",
            focusStrategy: .recordedAccessibility,
            accessibilityTarget: target
        )

        let settings = AppSettings(defaults: defaults)
        settings.addCustomApplicationProfile(profile)
        settings.setAction(.openCustomApplication, for: .menu, trigger: .singleClick)
        settings.setApplicationProfileID(profile.id, for: .menu, trigger: .singleClick)
        settings.setAction(.openCustomApplication, for: .tv, trigger: .doubleClick)
        settings.setApplicationProfileID(profile.id, for: .tv, trigger: .doubleClick)

        let restored = AppSettings(defaults: defaults)
        #expect(restored.customApplicationProfile(id: profile.id) == profile)
        #expect(restored.configuredAction(
            for: .menu,
            trigger: .singleClick
        ).applicationProfileID == profile.id)
        #expect(restored.configuredAction(
            for: .tv,
            trigger: .doubleClick
        ).applicationProfileID == profile.id)

        let importedSuiteName = "RemoteMicTests.\(UUID().uuidString)"
        let importedDefaults = try #require(TestUserDefaults(suiteName: importedSuiteName))
        defer { importedDefaults.removePersistentDomain(forName: importedSuiteName) }
        let imported = AppSettings(defaults: importedDefaults)
        try imported.importConfiguration(from: restored.exportedConfigurationData())
        #expect(imported.customApplicationProfile(id: profile.id) == profile)
        #expect(imported.configuredAction(
            for: .menu,
            trigger: .singleClick
        ).applicationProfileID == profile.id)

        restored.resetBindings()
        #expect(restored.configuredAction(
            for: .menu,
            trigger: .singleClick
        ).applicationProfileID == nil)
        #expect(restored.customApplicationProfile(id: profile.id) == profile)
    }

    @Test func preReleaseUpdateFeedUsesTheCloudflarePreviewChannel() {
        let selection = UpdateFeedSelection(
            stableFeedURLString: "https://download.sayall.app/mac/channels/stable/appcast.xml"
        )

        #expect(selection.feedURLString(checksForPreReleaseUpdates: true)
            == "https://download.sayall.app/mac/channels/preview/appcast.xml")
        #expect(selection.feedURLString(checksForPreReleaseUpdates: false)
            == "https://download.sayall.app/mac/channels/stable/appcast.xml")
    }

    @Test func intelUpdateSelectionUsesTheIntelAppcastNameForPreReleaseResolution() {
        let selection = UpdateFeedSelection(
            stableFeedURLString: "https://download.sayall.app/mac/channels/stable/appcast-intel.xml"
        )

        #expect(selection.appcastAssetName == "appcast-intel.xml")
        #expect(selection.feedURLString(checksForPreReleaseUpdates: true)
            == "https://download.sayall.app/mac/channels/preview/appcast-intel.xml")
    }

    @Test func secondaryTriggerActionsPersistAndResetWithoutChangingSingleClick() throws {
        let suiteName = "RemoteMicTests.\(UUID().uuidString)"
        let defaults = try #require(TestUserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let shortcut = CustomKeyboardShortcut(
            keyCode: 9,
            modifierFlags: [.control, .command],
            keyLabel: "V"
        )

        let settings = AppSettings(defaults: defaults)
        settings.setAction(.openCodex, for: .tv, trigger: .doubleClick)
        settings.setAction(.customShortcut, for: .tv, trigger: .longPress)
        settings.setShortcut(shortcut, for: .tv, trigger: .longPress)

        let restored = AppSettings(defaults: defaults)
        #expect(restored.action(for: .tv) == .appSwitcher)
        #expect(restored.configuredAction(for: .tv, trigger: .doubleClick) == ConfiguredButtonAction(
            action: .openCodex,
            shortcut: nil
        ))
        #expect(restored.configuredAction(for: .tv, trigger: .longPress) == ConfiguredButtonAction(
            action: .customShortcut,
            shortcut: shortcut
        ))
        #expect(restored.hasSecondaryAction(for: .tv))

        restored.setAction(.disabled, for: .tv, trigger: .doubleClick)
        #expect(restored.configuredAction(for: .tv, trigger: .doubleClick) == .disabled)
        #expect(restored.hasSecondaryAction(for: .tv))

        restored.resetBindings()
        #expect(restored.action(for: .tv) == .appSwitcher)
        #expect(!restored.hasSecondaryAction(for: .tv))
    }

    @Test func migratesLegacyExclusiveToggleToCustomMappingToggle() throws {
        let suiteName = "RemoteMicTests.\(UUID().uuidString)"
        let defaults = try #require(TestUserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        defaults.set(true, forKey: "exclusiveHID")
        let settings = AppSettings(defaults: defaults)

        #expect(settings.customMappingEnabled)
    }

    @Test(arguments: [false, true])
    func basicKeyHoldRepeatsFinalActionAndStopsOnRelease(sayAllFrontmost: Bool) throws {
        let cases: [(RemoteButton, Bool, Bool)] = [
            (.back, false, false), (.back, false, true), (.back, true, false), (.back, true, true),
            (.up, false, false), (.up, false, true), (.up, true, false), (.up, true, true),
            (.down, false, false), (.down, false, true), (.down, true, false), (.down, true, true),
            (.left, false, false), (.left, false, true), (.left, true, false), (.left, true, true),
            (.right, false, false), (.right, false, true), (.right, true, false), (.right, true, true),
        ]
        for (button, shortcut, profileOverride) in cases where !sayAllFrontmost || button == .back {
            let suite = "RemoteButtonsTests.finalRepeat.\(UUID().uuidString)"
            let defaults = try #require(TestUserDefaults(suiteName: suite))
            defer { defaults.removePersistentDomain(forName: suite) }
            let settings = AppSettings(defaults: defaults)
            settings.customMappingEnabled = true
            let device = try #require(settings.selectedRemoteProfileID)
            let actions: [RemoteButton: ButtonAction] = [
                .back: .deleteBackward, .up: .arrowUp, .down: .arrowDown,
                .left: .arrowLeft, .right: .arrowRight,
            ]
            let codes: [RemoteButton: UInt16] = [.back: 51, .up: 126, .down: 125, .left: 123, .right: 124]
            let key = CustomKeyboardShortcut(keyCode: try #require(codes[button]), modifierFlags: [], keyLabel: "")
            let configured = ConfiguredButtonAction(
                action: shortcut ? .customShortcut : try #require(actions[button]),
                shortcut: shortcut ? key : nil
            )
            settings.setAction(configured.action, for: button)
            if shortcut { settings.setShortcut(key, for: button) }
            settings.setAction(.disabled, for: button, trigger: .doubleClick)
            settings.setAction(.disabled, for: button, trigger: .longPress)
            settings.configuredActionOverride = { id, input, trigger in
                profileOverride && id == device && input == button && trigger == .singleClick ? configured : nil
            }
            let scheduler = RemoteButtonsTestScheduler()
            var performed: [ConfiguredButtonAction] = []
            let monitor = HIDRemoteMonitor(settings: settings, profileID: device,
                ownsEventSuppressor: false, scheduler: scheduler, runtimePermissions: { true },
                actionPerformer: { _, _, value in performed.append(value); return true },
                frontmostBundleIdentifier: { sayAllFrontmost ? PresetApplication.remoteMic.bundleIdentifier
                    : PresetApplication.safari.bundleIdentifier })
            monitor.connectSimulatedDevice(fingerprint: "repeat-test", profileID: device, isSeized: true)
            defer { monitor.disconnectSimulatedDevice() }
            let down = Data([UInt8(button.hidUsage), 0, 0, 0, 0, 0])
            monitor.handleSimulatedReport(reportID: 1, data: down)
            monitor.handleSimulatedReport(reportID: 1, data: down)
            #expect(performed == [configured])
            scheduler.advance(toMilliseconds: HIDRemoteTiming.repeatStartMilliseconds - 1)
            #expect(performed.count == 1)
            let interval: UInt64 = button == .back ? 50 : 100
            scheduler.advance(toMilliseconds: HIDRemoteTiming.repeatStartMilliseconds + 2 * interval)
            #expect(performed == Array(repeating: configured, count: 4))
            monitor.handleSimulatedReport(reportID: 1, data: Data(repeating: 0, count: 6))
            let releasedCount = performed.count
            scheduler.advance(toMilliseconds: 2_000)
            #expect(performed.count == releasedCount)
        }
    }

    @Test(arguments: 0..<8)
    func singleClickProfileAcceptsEveryCompleteRapidPress(_ variant: Int) throws {
        let inHost = variant & 1 != 0
        let inherited = variant & 2 != 0
        let command = variant & 4 != 0
        let suite = "RemoteButtonsTests.rapidProfile.\(UUID().uuidString)"
        let defaults = try #require(TestUserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let settings = AppSettings(defaults: defaults)
        settings.customMappingEnabled = true
        let device = try #require(settings.selectedRemoteProfileID)
        let shortcut = CustomKeyboardShortcut(keyCode: command ? 37 : 51,
            modifierFlags: command ? .command : [], keyLabel: "")
        let configured = ConfiguredButtonAction(action: .customShortcut, shortcut: shortcut)
        settings.setAction(.customShortcut, for: .back)
        settings.setShortcut(shortcut, for: .back)
        // The active profile disables base secondary gestures, including inherited singles.
        settings.setAction(.openXcode, for: .back, trigger: .doubleClick)
        settings.setAction(.openXcode, for: .back, trigger: .longPress)
        settings.configuredActionOverride = { _, button, trigger in
            guard button == .back else { return nil }
            return trigger == .singleClick ? (inherited ? nil : configured) : .disabled
        }
        let scheduler = RemoteButtonsTestScheduler()
        var performed: [ConfiguredButtonAction] = []
        let monitor = HIDRemoteMonitor(settings: settings, profileID: device,
            ownsEventSuppressor: false, scheduler: scheduler, runtimePermissions: { true },
            actionPerformer: { _, _, value in performed.append(value); return true },
            frontmostBundleIdentifier: {
                inHost ? PresetApplication.remoteMic.bundleIdentifier : PresetApplication.safari.bundleIdentifier
            })
        monitor.connectSimulatedDevice(fingerprint: "rapid-profile", profileID: device, isSeized: true)
        defer { monitor.disconnectSimulatedDevice() }
        for index in 0..<4 {
            scheduler.advance(toMilliseconds: UInt64(index * 100))
            monitor.handleSimulatedReport(reportID: 1, data: Data([UInt8(RemoteButton.back.hidUsage), 0, 0, 0, 0, 0]))
            #expect(performed.count == index + 1)
            monitor.handleSimulatedReport(reportID: 1, data: Data(repeating: 0, count: 6))
        }
        #expect(performed == Array(repeating: configured, count: 4))
        // A non-repeatable Command shortcut must not become a held repeat.
        if command {
            monitor.handleSimulatedReport(reportID: 1, data: Data([UInt8(RemoteButton.back.hidUsage), 0, 0, 0, 0, 0]))
            let initial = performed.count
            scheduler.advance(toMilliseconds: 2_000)
            #expect(performed.count == initial)
        }
    }

    @Test func nativeEventDescriptorsCoverPotentialDuplicateEvents() {
        #expect(RemoteButton.up.nativeEvent == .keyboard(keyCode: 126))
        #expect(RemoteButton.ok.nativeEvent == .keyboard(keyCode: 36))
        // The shared Xiaomi RC001/RC003 keyboard interface emits keyCode 10 (ISO §) for the TV key.
        #expect(RemoteButton.tv.nativeEvent == .keyboard(keyCode: 10))
        #expect(RemoteButton.tv.nativeEvents == [
            .keyboard(keyCode: 10),
            .keyboard(keyCode: 50),
        ])
        #expect(RemoteButton.power.nativeEvent == .keyboard(keyCode: 90))
        #expect(RemoteButton.menu.nativeEvent == .keyboard(keyCode: KeyboardInjector.contextualMenuKeyCode))
        #expect(RemoteButton.volumeUp.nativeEvent == .systemKey(type: 0))
        #expect(RemoteButton.back.nativeEvent == nil)
    }

    @Test(arguments: RemoteButton.xiaomiCases.filter { $0.nativeEvent != nil }, [true, false])
    func profileShortcutSuppressesNativeEvent(button: RemoteButton, seized: Bool) throws {
        let suiteName = "RemoteButtonsTests.profileNative.\(UUID().uuidString)"
        let defaults = try #require(TestUserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let settings = AppSettings(defaults: defaults)
        settings.customMappingEnabled = true
        let profileID = try #require(settings.selectedRemoteProfileID)
        let configured = ConfiguredButtonAction(action: .customShortcut,
            shortcut: CustomKeyboardShortcut(keyCode: button == .volumeDown ? 121 : 116,
                modifierFlags: [], keyLabel: button == .volumeDown ? "Page Down" : "Page Up"))
        settings.configuredActionOverride = { device, key, trigger in
            device == profileID && key == button && trigger == .singleClick ? configured : nil
        }
        let suppressor = KeyboardEventSuppressor()
        var performed: [ConfiguredButtonAction] = []
        let monitor = HIDRemoteMonitor(settings: settings, profileID: profileID,
            eventSuppressor: suppressor, ownsEventSuppressor: false,
            scheduler: RemoteButtonsTestScheduler(), runtimePermissions: { true },
            actionPerformer: { _, _, action in performed.append(action); return true })
        monitor.connectSimulatedDevice(fingerprint: "profile-native", profileID: profileID, isSeized: seized)
        defer { monitor.disconnectSimulatedDevice() }
        func nativeEvent(_ descriptor: RemoteNativeEvent, down: Bool, repeating: Bool = false) throws -> CGEvent {
            switch descriptor {
            case .keyboard(let keyCode):
                let event = try #require(CGEvent(keyboardEventSource: nil, virtualKey: keyCode, keyDown: down))
                event.setIntegerValueField(.keyboardEventAutorepeat, value: repeating ? 1 : 0)
                return event
            case .systemKey(let type):
                return try #require(NSEvent.otherEvent(with: .systemDefined, location: .zero,
                    modifierFlags: [], timestamp: 0, windowNumber: 0, context: nil, subtype: 8,
                    data1: (Int(type) << 16) | ((down ? 0xA : 0xB) << 8), data2: -1)?.cgEvent)
            }
        }
        let report = Data([UInt8(button.hidUsage), 0, 0, 0, 0, 0])
        monitor.handleSimulatedReport(reportID: 1, data: report)
        monitor.handleSimulatedReport(reportID: 1, data: report)
        #expect(performed == [configured])
        for descriptor in button.nativeEvents {
            let down = try nativeEvent(descriptor, down: true)
            #expect(suppressor.handle(type: down.type, event: down))
            let repeated = try nativeEvent(descriptor, down: true, repeating: true)
            #expect(suppressor.handle(type: repeated.type, event: repeated))
            let synthetic = try nativeEvent(descriptor, down: true)
            synthetic.setIntegerValueField(.eventSourceUserData, value: KeyboardInjector.syntheticEventMarker)
            #expect(!suppressor.handle(type: synthetic.type, event: synthetic))
        }
        monitor.handleSimulatedReport(reportID: 1, data: Data(repeating: 0, count: 6))
        for descriptor in button.nativeEvents {
            let up = try nativeEvent(descriptor, down: false)
            #expect(suppressor.handle(type: up.type, event: up))
            let down = try nativeEvent(descriptor, down: true)
            #expect(!suppressor.handle(type: down.type, event: down))
            // Close the physical baseline pair before the next remote press.
            // An escaped volume down must retain its up, including during a new raw press.
            let physicalUp = try nativeEvent(descriptor, down: false)
            #expect(!suppressor.handle(type: physicalUp.type, event: physicalUp))
        }
        // Disconnect while held must release every armed descriptor, including media keys.
        monitor.handleSimulatedReport(reportID: 1, data: report)
        for descriptor in button.nativeEvents {
            let down = try nativeEvent(descriptor, down: true)
            #expect(suppressor.handle(type: down.type, event: down))
        }
        monitor.disconnectSimulatedDevice()
        for descriptor in button.nativeEvents {
            let down = try nativeEvent(descriptor, down: true, repeating: true)
            #expect(!suppressor.handle(type: down.type, event: down))
        }
    }

    @Test(arguments: [RemoteButton.left, .right], [true, false])
    func profileSingleClickOwnsMonitoredArrow(button: RemoteButton, unified: Bool) throws {
        let suiteName = "RemoteButtonsTests.profileArrow.\(UUID().uuidString)"
        let defaults = try #require(TestUserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let settings = AppSettings(defaults: defaults)
        settings.customMappingEnabled = true
        let profileID = try #require(settings.selectedRemoteProfileID)
        let configured = ConfiguredButtonAction(
            action: button == .left ? .arrowLeft : .arrowRight, shortcut: nil
        )
        var bindingActive = true
        settings.configuredActionOverride = { device, key, trigger in
            guard unified, bindingActive, device == profileID,
                  key == button, trigger == .singleClick else { return nil }
            return configured
        }
        let scheduler = RemoteButtonsTestScheduler()
        let suppressor = KeyboardEventSuppressor()
        var performed: [ConfiguredButtonAction] = []
        var legacyTriggers: [ButtonTrigger] = []
        var diagnostics: [String] = []
        let monitor = HIDRemoteMonitor(
            settings: settings, profileID: profileID,
            eventSuppressor: suppressor, ownsEventSuppressor: false,
            scheduler: scheduler, runtimePermissions: { true },
            actionPerformer: { _, _, action in performed.append(action); return true },
            overrideActionPerformer: { device, key, trigger in
                guard !unified, bindingActive, device == profileID,
                      key == button, trigger == .singleClick else { return false }
                legacyTriggers.append(trigger)
                return true
            },
            hasOverrideBinding: { device, key, trigger in
                !unified && bindingActive && device == profileID &&
                    key == button && trigger == .singleClick
            },
            frontmostBundleIdentifier: { PresetApplication.safari.bundleIdentifier },
            diagnosticLogger: { diagnostics.append($0) }
        )
        monitor.connectSimulatedDevice(
            fingerprint: "profile-arrow", profileID: profileID, isSeized: false
        )
        defer { monitor.disconnectSimulatedDevice() }

        func click(expectSuppression: Bool) throws {
            let report = Data([UInt8(button.hidUsage), 0, 0, 0, 0, 0])
            monitor.handleSimulatedReport(reportID: 1, data: report)
            // Duplicate HID reports must not execute the binding twice.
            monitor.handleSimulatedReport(reportID: 1, data: report)
            let down = try #require(CGEvent(keyboardEventSource: nil,
                virtualKey: button == .left ? 123 : 124, keyDown: true))
            down.setIntegerValueField(.keyboardEventKeyboardType, value: 40)
            #expect(suppressor.handle(type: .keyDown, event: down) == expectSuppression)
            if expectSuppression {
                scheduler.advance(toMilliseconds: HIDRemoteTiming.repeatStartMilliseconds + 200)
                down.setIntegerValueField(.keyboardEventAutorepeat, value: 1)
                #expect(suppressor.handle(type: .keyDown, event: down))
            }
            monitor.handleSimulatedReport(reportID: 1, data: Data(repeating: 0, count: 6))
            let up = try #require(CGEvent(keyboardEventSource: nil,
                virtualKey: button == .left ? 123 : 124, keyDown: false))
            up.setIntegerValueField(.keyboardEventKeyboardType, value: 40)
            #expect(suppressor.handle(type: .keyUp, event: up) == expectSuppression)
        }

        try click(expectSuppression: true)
        #expect(performed == (unified ? Array(repeating: configured, count: 4) : []))
        #expect(legacyTriggers == (unified ? [] : [.singleClick]))
        #expect(diagnostics.contains { $0.contains("HID GESTURE") && $0.contains("path=raw") })
        #expect(diagnostics.contains {
            $0 == "HID ROUTE button=\(button.rawValue) trigger=singleClick " +
                "path=configured reason=single_click_override override_present=true"
        })
        #expect(!diagnostics.contains { $0.contains("HID NATIVE PASSTHROUGH") })
        #expect(scheduler.pendingTaskCount == 0)

        // Removing the active binding restores ordinary native arrows immediately.
        bindingActive = false
        try click(expectSuppression: false)
        #expect(performed == (unified ? Array(repeating: configured, count: 4) : []))
        #expect(legacyTriggers == (unified ? [] : [.singleClick]))
        #expect(diagnostics.contains { $0.contains("HID NATIVE PASSTHROUGH") })
    }

    @Test(arguments: [RemoteButton.left, .right], [true, false])
    func discoveredProfileSingleClickRepeatsFinalAction(button: RemoteButton, unified: Bool) throws {
        let suiteName = "RemoteButtonsTests.discoveryArrow.\(UUID().uuidString)"
        let defaults = try #require(TestUserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let settings = AppSettings(defaults: defaults)
        settings.customMappingEnabled = true
        let profileID = try #require(settings.selectedRemoteProfileID)
        let configured = ConfiguredButtonAction(
            action: button == .left ? .arrowLeft : .arrowRight, shortcut: nil
        )
        settings.configuredActionOverride = { device, key, trigger in
            unified && device == profileID && key == button && trigger == .singleClick
                ? configured : nil
        }
        let scheduler = RemoteButtonsTestScheduler()
        let suppressor = KeyboardEventSuppressor()
        var performed: [ConfiguredButtonAction] = []
        var legacyTriggers: [ButtonTrigger] = []
        var diagnostics: [String] = []
        let monitor = HIDRemoteMonitor(settings: settings,
            eventSuppressor: suppressor, ownsEventSuppressor: false,
            scheduler: scheduler, runtimePermissions: { true },
            actionPerformer: { _, _, action in performed.append(action); return true },
            overrideActionPerformer: { device, key, trigger in
                guard !unified, device == profileID, key == button,
                      trigger == .singleClick else { return false }
                legacyTriggers.append(trigger)
                return true
            },
            hasOverrideBinding: { device, key, trigger in
                !unified && device == profileID && key == button && trigger == .singleClick
            },
            frontmostBundleIdentifier: { PresetApplication.safari.bundleIdentifier },
            diagnosticLogger: { diagnostics.append($0) })
        // Match discovery: the first physical press binds the selected unbound device.
        monitor.onButtonPressed = { device, fingerprint, _ in
            #expect(device == nil)
            return (settings.registerHIDRemote(fingerprint: fingerprint), true)
        }
        monitor.connectSimulatedDevice(fingerprint: "discovery-arrow", profileID: nil, isSeized: false)
        defer { monitor.disconnectSimulatedDevice() }
        let report = Data([UInt8(button.hidUsage), 0, 0, 0, 0, 0])
        monitor.handleSimulatedReport(reportID: 1, data: report)
        monitor.handleSimulatedReport(reportID: 1, data: report)
        #expect(monitor.profileID == profileID)
        let down = try #require(CGEvent(keyboardEventSource: nil,
            virtualKey: button == .left ? 123 : 124, keyDown: true))
        down.setIntegerValueField(.keyboardEventKeyboardType, value: 40)
        #expect(suppressor.handle(type: .keyDown, event: down))
        scheduler.advance(toMilliseconds: HIDRemoteTiming.repeatStartMilliseconds + 200)
        down.setIntegerValueField(.keyboardEventAutorepeat, value: 1)
        #expect(suppressor.handle(type: .keyDown, event: down))
        monitor.handleSimulatedReport(reportID: 1, data: Data(repeating: 0, count: 6))
        let up = try #require(CGEvent(keyboardEventSource: nil,
            virtualKey: button == .left ? 123 : 124, keyDown: false))
        up.setIntegerValueField(.keyboardEventKeyboardType, value: 40)
        #expect(suppressor.handle(type: .keyUp, event: up))
        #expect(performed == (unified ? Array(repeating: configured, count: 4) : []))
        #expect(legacyTriggers == (unified ? [] : [.singleClick]))
        #expect(scheduler.pendingTaskCount == 0)
        #expect(diagnostics.contains {
            $0.contains("HID ROUTE") && $0.contains("reason=single_click_override")
        })
        #expect(!diagnostics.contains { $0.contains("HID NATIVE PASSTHROUGH") })
    }

    @Test(arguments: [RemoteButton.left, .right])
    func unrelatedProfileBindingKeepsMonitoredArrowNative(button: RemoteButton) throws {
        let suiteName = "RemoteButtonsTests.unboundArrow.\(UUID().uuidString)"
        let defaults = try #require(TestUserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let settings = AppSettings(defaults: defaults)
        settings.customMappingEnabled = true
        let profileID = try #require(settings.selectedRemoteProfileID)
        let otherDevice = UUID()
        settings.configuredActionOverride = { device, _, _ in
            device == otherDevice ? .disabled : nil
        }
        let suppressor = KeyboardEventSuppressor()
        var attempts = 0
        let monitor = HIDRemoteMonitor(settings: settings, profileID: profileID,
            eventSuppressor: suppressor, ownsEventSuppressor: false,
            scheduler: RemoteButtonsTestScheduler(), runtimePermissions: { true },
            actionPerformer: { _, _, _ in attempts += 1; return true },
            frontmostBundleIdentifier: { PresetApplication.safari.bundleIdentifier })
        monitor.connectSimulatedDevice(fingerprint: "unbound-arrow", profileID: profileID, isSeized: false)
        defer { monitor.disconnectSimulatedDevice() }
        monitor.handleSimulatedReport(reportID: 1,
            data: Data([UInt8(button.hidUsage), 0, 0, 0, 0, 0]))
        let down = try #require(CGEvent(keyboardEventSource: nil,
            virtualKey: button == .left ? 123 : 124, keyDown: true))
        down.setIntegerValueField(.keyboardEventKeyboardType, value: 40)
        #expect(!suppressor.handle(type: .keyDown, event: down))
        down.setIntegerValueField(.keyboardEventAutorepeat, value: 1)
        #expect(!suppressor.handle(type: .keyDown, event: down))
        monitor.handleSimulatedReport(reportID: 1, data: Data(repeating: 0, count: 6))
        let up = try #require(CGEvent(keyboardEventSource: nil,
            virtualKey: button == .left ? 123 : 124, keyDown: false))
        up.setIntegerValueField(.keyboardEventKeyboardType, value: 40)
        #expect(!suppressor.handle(type: .keyUp, event: up))
        #expect(attempts == 0)
    }

    @Test(arguments: [RemoteButton.left, .right], [ButtonAction.customShortcut, .disabled])
    func explicitArrowShortcutOrDisabledNeverInherits(button: RemoteButton, action: ButtonAction) throws {
        let suiteName = "RemoteButtonsTests.explicitArrow.\(UUID().uuidString)"
        let defaults = try #require(TestUserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let settings = AppSettings(defaults: defaults)
        settings.customMappingEnabled = true
        let profileID = try #require(settings.selectedRemoteProfileID)
        let configured = ConfiguredButtonAction(action: action,
            shortcut: action == .customShortcut ? CustomKeyboardShortcut(
                keyCode: button == .left ? 123 : 124, modifierFlags: [], keyLabel: ""
            ) : nil)
        settings.configuredActionOverride = { device, key, trigger in
            device == profileID && key == button && trigger == .singleClick ? configured : nil
        }
        let suppressor = KeyboardEventSuppressor()
        var performed: [ConfiguredButtonAction] = []
        let monitor = HIDRemoteMonitor(settings: settings, profileID: profileID,
            eventSuppressor: suppressor, ownsEventSuppressor: false,
            scheduler: RemoteButtonsTestScheduler(), runtimePermissions: { true },
            actionPerformer: { _, _, binding in performed.append(binding); return true },
            frontmostBundleIdentifier: { PresetApplication.safari.bundleIdentifier })
        monitor.connectSimulatedDevice(fingerprint: "explicit-arrow", profileID: profileID, isSeized: false)
        defer { monitor.disconnectSimulatedDevice() }
        monitor.handleSimulatedReport(reportID: 1,
            data: Data([UInt8(button.hidUsage), 0, 0, 0, 0, 0]))
        let down = try #require(CGEvent(keyboardEventSource: nil,
            virtualKey: button == .left ? 123 : 124, keyDown: true))
        down.setIntegerValueField(.keyboardEventKeyboardType, value: 40)
        #expect(suppressor.handle(type: .keyDown, event: down))
        monitor.handleSimulatedReport(reportID: 1, data: Data(repeating: 0, count: 6))
        let up = try #require(CGEvent(keyboardEventSource: nil,
            virtualKey: button == .left ? 123 : 124, keyDown: false))
        up.setIntegerValueField(.keyboardEventKeyboardType, value: 40)
        #expect(suppressor.handle(type: .keyUp, event: up))
        #expect(performed == [configured])
    }

    @Test func disabledMappingBackIgnoresStoredMappingsOverridesAndOtherButtons() throws {
        let suiteName = "RemoteButtonsTests.backOnly.\(UUID().uuidString)"
        let defaults = try #require(TestUserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let settings = AppSettings(defaults: defaults)
        settings.customMappingEnabled = false
        settings.setAction(.escape, for: .back)
        settings.setAction(.openCodex, for: .back, trigger: .doubleClick)
        settings.setAction(.openClaude, for: .back, trigger: .longPress)
        let profileID = try #require(settings.selectedRemoteProfileID)
        let scheduler = RemoteButtonsTestScheduler()
        var performed: [(RemoteButton, ButtonTrigger, ButtonAction)] = []
        var overrideTriggers: [ButtonTrigger] = []
        let monitor = HIDRemoteMonitor(
            settings: settings,
            profileID: profileID,
            ownsEventSuppressor: false,
            scheduler: scheduler,
            runtimePermissions: { true },
            actionPerformer: { button, trigger, configured in
                performed.append((button, trigger, configured.action))
                return true
            },
            overrideActionPerformer: { _, button, trigger in
                guard button == .back else { return false }
                overrideTriggers.append(trigger)
                return true
            },
            hasOverrideBinding: { _, button, trigger in
                button == .back && trigger != .singleClick
            }
        )
        monitor.connectSimulatedDevice(fingerprint: "back-only", profileID: profileID, isSeized: false)

        let backDown = Data([UInt8(RemoteButton.back.hidUsage), 0, 0, 0, 0, 0])
        let upDown = Data([UInt8(RemoteButton.up.hidUsage), 0, 0, 0, 0, 0])
        let release = Data(repeating: 0, count: 6)
        monitor.handleSimulatedBackOnlyReport(reportID: 1, data: backDown)
        monitor.handleSimulatedBackOnlyReport(reportID: 1, data: backDown)
        scheduler.advance(toMilliseconds: HIDRemoteTiming.longPressMilliseconds)
        monitor.handleSimulatedBackOnlyReport(reportID: 1, data: release)
        monitor.handleSimulatedBackOnlyReport(reportID: 1, data: upDown)
        monitor.handleSimulatedBackOnlyReport(reportID: 1, data: release)

        #expect(performed.count == 1)
        #expect(performed.first?.0 == .back)
        #expect(performed.first?.1 == .singleClick)
        #expect(performed.first?.2 == .deleteBackward)
        #expect(overrideTriggers.isEmpty)
        #expect(scheduler.pendingTaskCount == 0)
    }

    @Test(arguments: [UInt16(10), UInt16(50)])
    func tvNativeEventIsSuppressedForISOAndANSIKeyboardLayouts(_ keyCode: UInt16) throws {
        let suppressor = KeyboardEventSuppressor()
        let down = try #require(CGEvent(
            keyboardEventSource: nil,
            virtualKey: CGKeyCode(keyCode),
            keyDown: true
        ))
        let up = try #require(CGEvent(
            keyboardEventSource: nil,
            virtualKey: CGKeyCode(keyCode),
            keyDown: false
        ))

        suppressor.arm(button: .tv, edge: .down)
        #expect(suppressor.handle(type: .keyDown, event: down))
        suppressor.arm(button: .tv, edge: .up)
        #expect(suppressor.handle(type: .keyUp, event: up))
        #expect(!suppressor.handle(type: .keyDown, event: down))
    }

    @Test func seizedTVConfiguredActionSuppressesNativePunctuationEvent() throws {
        let suiteName = "RemoteButtonsTests.tvSeizedSuppression.\(UUID().uuidString)"
        let defaults = try #require(TestUserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let settings = AppSettings(defaults: defaults)
        settings.customMappingEnabled = true
        let profileID = try #require(settings.selectedRemoteProfileID)
        settings.setAction(.openCustomApplication, for: .tv)

        let suppressor = KeyboardEventSuppressor()
        var performed: [ConfiguredButtonAction] = []
        let monitor = HIDRemoteMonitor(
            settings: settings,
            profileID: profileID,
            eventSuppressor: suppressor,
            ownsEventSuppressor: false,
            scheduler: RemoteButtonsTestScheduler(),
            runtimePermissions: { true },
            actionPerformer: { _, _, configured in
                performed.append(configured)
                return true
            },
            frontmostBundleIdentifier: { "com.tencent.xinWeChat" }
        )
        monitor.connectSimulatedDevice(fingerprint: "tv-seized", profileID: profileID, isSeized: true)
        defer { monitor.disconnectSimulatedDevice() }

        monitor.handleSimulatedReport(
            reportID: 1,
            data: Data([UInt8(RemoteButton.tv.hidUsage), 0, 0, 0, 0, 0])
        )
        let down = try #require(CGEvent(keyboardEventSource: nil, virtualKey: 10, keyDown: true))
        #expect(suppressor.handle(type: .keyDown, event: down))
        #expect(performed == [ConfiguredButtonAction(action: .openCustomApplication, shortcut: nil)])

        monitor.handleSimulatedReport(reportID: 1, data: Data(repeating: 0, count: 6))
        let up = try #require(CGEvent(keyboardEventSource: nil, virtualKey: 10, keyDown: false))
        #expect(suppressor.handle(type: .keyUp, event: up))
    }

    @Test func nativeKeyAutoRepeatIsSuppressedUntilEveryRemoteReleases() throws {
        let suppressor = KeyboardEventSuppressor()
        let down = try #require(CGEvent(
            keyboardEventSource: nil,
            virtualKey: 126,
            keyDown: true
        ))
        down.setIntegerValueField(.keyboardEventAutorepeat, value: 1)
        let up = try #require(CGEvent(
            keyboardEventSource: nil,
            virtualKey: 126,
            keyDown: false
        ))

        suppressor.arm(button: .up, edge: .down)
        #expect(suppressor.handle(type: .keyDown, event: down))
        #expect(suppressor.handle(type: .keyDown, event: down))

        suppressor.arm(button: .up, edge: .down)
        suppressor.arm(button: .up, edge: .up)
        #expect(suppressor.handle(type: .keyDown, event: down))
        #expect(suppressor.handle(type: .keyUp, event: up))

        suppressor.arm(button: .up, edge: .up)
        #expect(suppressor.handle(type: .keyUp, event: up))
        #expect(!suppressor.handle(type: .keyDown, event: down))
    }

    @Test func missingRemoteKeyUpDoesNotSuppressNextPhysicalKeyPress() throws {
        let suppressor = KeyboardEventSuppressor()
        let remoteDown = try #require(CGEvent(
            keyboardEventSource: nil,
            virtualKey: 123,
            keyDown: true
        ))
        let remoteRepeat = try #require(CGEvent(
            keyboardEventSource: nil,
            virtualKey: 123,
            keyDown: true
        ))
        remoteRepeat.setIntegerValueField(.keyboardEventAutorepeat, value: 1)
        let physicalDown = try #require(CGEvent(
            keyboardEventSource: nil,
            virtualKey: 123,
            keyDown: true
        ))
        let physicalRepeat = try #require(CGEvent(
            keyboardEventSource: nil,
            virtualKey: 123,
            keyDown: true
        ))
        physicalRepeat.setIntegerValueField(.keyboardEventAutorepeat, value: 1)

        suppressor.arm(button: .left, edge: .down)
        #expect(suppressor.handle(type: .keyDown, event: remoteDown))
        #expect(suppressor.handle(type: .keyDown, event: remoteRepeat))

        #expect(!suppressor.handle(type: .keyDown, event: physicalDown))
        #expect(!suppressor.handle(type: .keyDown, event: physicalRepeat))
    }

    @Test func remoteModelNumberIdentificationIsStrictAndCaseInsensitive() {
        #expect(XiaomiRemoteModel.identified(by: "RC001") == .rc001)
        #expect(XiaomiRemoteModel.identified(by: " rc003\n") == .rc003)
        #expect(XiaomiRemoteModel.identified(by: "RC002") == nil)
        #expect(XiaomiRemoteModel.identified(by: "2BED") == nil)
    }

    @Test func batteryLevelStatusDecodesUserFacingPowerStates() {
        #expect(RemotePowerState.decodeBatteryLevelStatus(Data([0x00, 0x61, 0x00])) == .onBattery)
        #expect(RemotePowerState.decodeBatteryLevelStatus(Data([0x00, 0x21, 0x00])) == .charging)
        #expect(RemotePowerState.decodeBatteryLevelStatus(Data([0x00, 0x63, 0x00])) == .externalPower)
        #expect(RemotePowerState.decodeBatteryLevelStatus(Data([0x00, 0x65, 0x00])) == .unknown)
        #expect(RemotePowerState.decodeBatteryLevelStatus(Data([0x00, 0x00, 0x00])) == .unknown)
        #expect(RemotePowerState.decodeBatteryLevelStatus(Data([0x00, 0x61])) == nil)
        #expect(RemotePowerState.onBattery.logValue == "on_battery")
        #expect(RemotePowerState.externalPower.logValue == "external_power")
        #expect(RemotePowerState.charging.logValue == "charging")
        #expect(RemotePowerState.unknown.logValue == "unknown")
    }

    @Test(arguments: [ButtonAction.returnKey, .combinationAction])
    func actionFailureKeepsMonitorAliveAndNextPressAccepted(_ action: ButtonAction) throws {
        let suiteName = "RemoteButtonsTests.actionFailure.\(action.rawValue).\(UUID().uuidString)"
        let defaults = try #require(TestUserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let settings = AppSettings(defaults: defaults)
        settings.customMappingEnabled = true
        settings.setAction(action, for: .ok)
        let profileID = try #require(settings.selectedRemoteProfileID)
        let suppressor = KeyboardEventSuppressor()
        suppressor.setPrearmActiveForTesting(true)
        var attempts = 0
        var diagnostics: [String] = []
        let monitor = HIDRemoteMonitor(
            settings: settings,
            profileID: profileID,
            eventSuppressor: suppressor,
            ownsEventSuppressor: true,
            runtimePermissions: { true },
            actionPerformer: { _, _, _ in
                attempts += 1
                return attempts > 1
            },
            frontmostBundleIdentifier: { PresetApplication.codex.bundleIdentifier },
            diagnosticLogger: { diagnostics.append($0) }
        )
        #expect(monitor.connectSimulatedDevice(
            fingerprint: "action-failure-\(action.rawValue)",
            profileID: profileID
        ))
        let press = Data([UInt8(RemoteButton.ok.hidUsage), 0, 0, 0, 0, 0])
        let release = Data(repeating: 0, count: press.count)

        monitor.handleSimulatedReport(reportID: 1, data: press)
        monitor.handleSimulatedReport(reportID: 1, data: release)

        #expect(attempts == 1)
        #expect(suppressor.acceptsPrearm)
        #expect(!monitor.status.key.contains("accessibility_expired"))
        #expect(diagnostics.contains {
            $0.contains("HID ACTION failed") && $0.contains("monitor_retained=true")
        })

        monitor.handleSimulatedReport(reportID: 1, data: press)
        monitor.handleSimulatedReport(reportID: 1, data: release)
        #expect(attempts == 2)
    }

    @Test func backOnlyFailureDoesNotReleasePermissionsOrStopTheMonitor() throws {
        let suiteName = "RemoteButtonsTests.backOnlyFailure.\(UUID().uuidString)"
        let defaults = try #require(TestUserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let settings = AppSettings(defaults: defaults)
        let suppressor = KeyboardEventSuppressor()
        suppressor.setPrearmActiveForTesting(true)
        var diagnostics: [String] = []
        let monitor = HIDRemoteMonitor(
            settings: settings,
            eventSuppressor: suppressor,
            ownsEventSuppressor: true,
            runtimePermissions: { true },
            actionPerformer: { _, _, _ in false },
            diagnosticLogger: { diagnostics.append($0) }
        )

        monitor.handleSimulatedBackOnlyReport(
            reportID: 1,
            data: Data([UInt8(RemoteButton.back.hidUsage), 0, 0, 0, 0, 0])
        )

        #expect(suppressor.acceptsPrearm)
        #expect(!monitor.status.key.contains("system_expired"))
        #expect(diagnostics.contains {
            $0.contains("HID ACTION failed") &&
                $0.contains("path=back_only") &&
                $0.contains("monitor_retained=true")
        })
    }

    @Test func repeatFailureCancelsRepeatWithoutStoppingTheMonitor() throws {
        let suiteName = "RemoteButtonsTests.repeatFailure.\(UUID().uuidString)"
        let defaults = try #require(TestUserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let settings = AppSettings(defaults: defaults)
        settings.customMappingEnabled = true
        settings.setAction(.scrollUp, for: .up)
        let profileID = try #require(settings.selectedRemoteProfileID)
        let scheduler = RemoteButtonsTestScheduler()
        let suppressor = KeyboardEventSuppressor()
        suppressor.setPrearmActiveForTesting(true)
        var attempts = 0
        var diagnostics: [String] = []
        let monitor = HIDRemoteMonitor(
            settings: settings,
            profileID: profileID,
            eventSuppressor: suppressor,
            ownsEventSuppressor: true,
            scheduler: scheduler,
            runtimePermissions: { true },
            actionPerformer: { _, _, _ in
                attempts += 1
                return attempts == 1
            },
            frontmostBundleIdentifier: { PresetApplication.codex.bundleIdentifier },
            diagnosticLogger: { diagnostics.append($0) }
        )
        #expect(monitor.connectSimulatedDevice(
            fingerprint: "repeat-failure",
            profileID: profileID
        ))
        monitor.handleSimulatedReport(
            reportID: 1,
            data: Data([UInt8(RemoteButton.up.hidUsage), 0, 0, 0, 0, 0])
        )
        scheduler.advance(toMilliseconds: HIDRemoteTiming.repeatStartMilliseconds)

        #expect(attempts == 2)
        #expect(suppressor.acceptsPrearm)
        #expect(!monitor.status.key.contains("accessibility_expired"))
        #expect(diagnostics.contains {
            $0.contains("HID ACTION failed") &&
                $0.contains("monitor_retained=true")
        })
    }

    @Test func hidFingerprintNeverResolvesToPrivateAdapterProfile() throws {
        let suiteName = "RemoteButtonsTests.privateFingerprint.\\(UUID().uuidString)"
        let defaults = try #require(TestUserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let settings = AppSettings(defaults: defaults)
        settings.customMappingEnabled = true
        let chromecastID = settings.registerChromecastRemote()
        settings.bindHIDFingerprint("shared-hid", to: chromecastID)
        settings.selectRemoteProfile(chromecastID)

        #expect(settings.hidRoutingProfileID(
            reportedProfileID: chromecastID,
            fingerprint: "shared-hid"
        ) == nil)

        let hidID = settings.registerHIDRemote(fingerprint: "shared-hid")
        #expect(hidID != chromecastID)
        #expect(settings.hidRoutingProfileID(
            reportedProfileID: chromecastID,
            fingerprint: "shared-hid"
        ) == hidID)
    }

    @Test func hidReportUsesSourceProfileOverStaleMonitorProfile() throws {
        let suiteName = "RemoteButtonsTests.sourceRouting.\\(UUID().uuidString)"
        let defaults = try #require(TestUserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let settings = AppSettings(defaults: defaults)
        settings.customMappingEnabled = true

        let staleID = settings.registerHIDRemote(fingerprint: "stale-device")
        settings.selectRemoteProfile(staleID)
        settings.setAction(.scrollDown, for: .down)
        let sourceID = settings.registerHIDRemote(fingerprint: "source-device")
        #expect(settings.action(for: .down, profileID: staleID) == .scrollDown)
        #expect(settings.action(for: .down, profileID: sourceID) == .arrowDown)

        var performed: [ButtonAction] = []
        let monitor = HIDRemoteMonitor(
            settings: settings,
            profileID: staleID,
            ownsEventSuppressor: false,
            scheduler: RemoteButtonsTestScheduler(),
            runtimePermissions: { true },
            actionPerformer: { _, _, configured in
                performed.append(configured.action)
                return true
            },
            frontmostBundleIdentifier: { "com.example.other" },
            diagnosticLogger: { _ in }
        )
        monitor.onButtonPressed = { _, _, _ in (sourceID, true) }
        #expect(monitor.connectSimulatedDevice(fingerprint: "source-device", profileID: staleID))
        defer { monitor.disconnectSimulatedDevice() }

        let press = Data([UInt8(RemoteButton.down.hidUsage), 0, 0, 0, 0, 0])
        monitor.handleSimulatedReport(reportID: 1, data: press)

        #expect(monitor.profileID == sourceID)
        #expect(performed.first == .arrowDown)
    }


    @Test func hidRoutingDoesNotFallBackToAnotherDevicesFingerprint() throws {
        let suiteName = "RemoteButtonsTests.fingerprintFallback.\\(UUID().uuidString)"
        let defaults = try #require(TestUserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let settings = AppSettings(defaults: defaults)

        let first = settings.registerHIDRemote(fingerprint: "fingerprint-a")
        #expect(settings.hidRoutingProfileID(
            reportedProfileID: first,
            fingerprint: "fingerprint-a"
        ) == first)
        #expect(settings.hidRoutingProfileID(
            reportedProfileID: first,
            fingerprint: "fingerprint-b"
        ) == nil)

        let second = settings.registerHIDRemote(fingerprint: "fingerprint-b")
        #expect(second != first)
        #expect(settings.hidRoutingProfileID(
            reportedProfileID: first,
            fingerprint: "fingerprint-b"
        ) == second)
    }

    @Test func hidReportLinksConnectedBLEProfileAfterPrivateProfile() throws {
        let suiteName = "RemoteButtonsTests.bleLink.\\(UUID().uuidString)"
        let defaults = try #require(TestUserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let settings = AppSettings(defaults: defaults)
        settings.customMappingEnabled = true

        let identifier = UUID()
        let bleID = settings.registerBluetoothRemote(identifier: identifier)
        settings.updateRemoteProfileModel(bleID, model: .rc001)
        let privateID = settings.registerChromecastRemote()
        settings.bindHIDFingerprint("residual-chromecast", to: privateID)
        settings.selectRemoteProfile(privateID)
        let fingerprint = RemoteIdentityFingerprint.fingerprint(for: identifier)

        let monitor = HIDRemoteMonitor(
            settings: settings,
            profileID: privateID,
            ownsEventSuppressor: false,
            scheduler: RemoteButtonsTestScheduler(),
            runtimePermissions: { true },
            actionPerformer: { _, _, _ in true },
            frontmostBundleIdentifier: { "com.example.other" },
            diagnosticLogger: { _ in }
        )
        monitor.onButtonPressed = { reportedProfileID, fingerprint, _ in
            let resolved = settings.hidRoutingProfileID(
                reportedProfileID: reportedProfileID,
                fingerprint: fingerprint
            ) ?? settings.registerHIDRemote(fingerprint: fingerprint)
            if settings.selectedRemoteProfileID != resolved {
                settings.selectRemoteProfile(resolved)
            }
            return (resolved, true)
        }
        #expect(monitor.connectSimulatedDevice(
            fingerprint: fingerprint,
            profileID: privateID
        ))
        defer { monitor.disconnectSimulatedDevice() }

        monitor.handleSimulatedReport(
            reportID: 1,
            data: Data([UInt8(RemoteButton.down.hidUsage), 0, 0, 0, 0, 0])
        )

        #expect(monitor.profileID == bleID)
        #expect(settings.remoteDeviceProfiles.first(where: { $0.id == bleID })?
            .hidFingerprint == fingerprint)
        #expect(settings.selectedRemoteProfileID == bleID)
    }

    @Test func voiceReleaseUsesTheSameProfileAsVoiceDown() throws {
        let suiteName = "RemoteButtonsTests.voiceEdges.\\(UUID().uuidString)"
        let defaults = try #require(TestUserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let settings = AppSettings(defaults: defaults)
        settings.customMappingEnabled = true
        let first = settings.registerHIDRemote(fingerprint: "voice-a")
        let second = settings.registerHIDRemote(fingerprint: "voice-b")

        var downProfiles: [UUID?] = []
        var upProfiles: [UUID?] = []
        let monitor = HIDRemoteMonitor(
            settings: settings,
            profileID: first,
            ownsEventSuppressor: false,
            scheduler: RemoteButtonsTestScheduler(),
            runtimePermissions: { true },
            actionPerformer: { _, _, _ in true },
            frontmostBundleIdentifier: { "com.example.other" },
            diagnosticLogger: { _ in }
        )
        monitor.onVoiceUsageDown = { downProfiles.append($0) }
        monitor.onVoiceUsageUp = { upProfiles.append($0) }
        monitor.onButtonPressed = { _, _, _ in (second, true) }
        #expect(monitor.connectSimulatedDevice(fingerprint: "voice-b", profileID: first))
        defer { monitor.disconnectSimulatedDevice() }

        monitor.handleSimulatedReport(
            reportID: 1,
            data: Data([0x3E, 0, 0, 0, 0, 0])
        )
        monitor.handleSimulatedReport(
            reportID: 1,
            data: Data([
                0x3E, 0,
                UInt8(RemoteButton.down.hidUsage), 0,
                0, 0
            ])
        )
        #expect(monitor.profileID == second)
        monitor.handleSimulatedReport(
            reportID: 1,
            data: Data([UInt8(RemoteButton.down.hidUsage), 0, 0, 0, 0, 0])
        )

        #expect(downProfiles == [first])
        #expect(upProfiles == [first])
    }

}

private final class RemoteButtonsTestScheduler: HIDRemoteScheduling {
    private final class Task: HIDRemoteScheduledTask {
        var deadlineMilliseconds: UInt64
        let repeatingEveryMilliseconds: UInt64?
        let order: UInt64
        let action: () -> Void
        var isCancelled = false

        init(
            deadlineMilliseconds: UInt64,
            repeatingEveryMilliseconds: UInt64?,
            order: UInt64,
            action: @escaping () -> Void
        ) {
            self.deadlineMilliseconds = deadlineMilliseconds
            self.repeatingEveryMilliseconds = repeatingEveryMilliseconds
            self.order = order
            self.action = action
        }

        func cancel() {
            isCancelled = true
        }
    }

    private var currentTimeMilliseconds: UInt64 = 0
    private var nextOrder: UInt64 = 0
    private var tasks: [Task] = []

    var pendingTaskCount: Int {
        tasks.lazy.filter { !$0.isCancelled }.count
    }

    func schedule(
        afterMilliseconds: UInt64,
        repeatingEveryMilliseconds: UInt64?,
        _ action: @escaping () -> Void
    ) -> HIDRemoteScheduledTask {
        let task = Task(
            deadlineMilliseconds: currentTimeMilliseconds + afterMilliseconds,
            repeatingEveryMilliseconds: repeatingEveryMilliseconds,
            order: nextOrder,
            action: action
        )
        nextOrder += 1
        tasks.append(task)
        return task
    }

    func advance(toMilliseconds target: UInt64) {
        precondition(target >= currentTimeMilliseconds)
        while let task = tasks
            .filter({ !$0.isCancelled && $0.deadlineMilliseconds <= target })
            .min(by: {
                ($0.deadlineMilliseconds, $0.order) < ($1.deadlineMilliseconds, $1.order)
            }) {
            currentTimeMilliseconds = task.deadlineMilliseconds
            if task.repeatingEveryMilliseconds == nil {
                task.isCancelled = true
            }
            task.action()
            if !task.isCancelled, let interval = task.repeatingEveryMilliseconds {
                task.deadlineMilliseconds += interval
            }
        }
        currentTimeMilliseconds = target
        tasks.removeAll(where: \.isCancelled)
    }
}
