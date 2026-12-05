import Foundation
import CoreGraphics
import IOKit.hidsystem
import Testing
@testable import RemoteMic

@Suite("Voice key modes")
struct VoiceKeyModeTests {
    @Test func keepsFnAsTheLegacyDefaultAndUsesDistinctCommandCodes() {
        #expect(VoiceKeyMode(rawValue: "") == nil)
        #expect(VoiceKeyMode.function.rawValue == "fn")
        #expect(VoiceKeyMode.function.keyCode == 63)
        #expect(VoiceKeyMode.leftCommand.keyCode == 55)
        #expect(VoiceKeyMode.rightCommand.keyCode == 54)
        #expect(VoiceKeyMode.leftOption.rawValue == "left_option")
        #expect(VoiceKeyMode.leftOption.keyCode == 58)
        #expect(VoiceKeyMode.rightOption.rawValue == "right_option")
        #expect(VoiceKeyMode.rightOption.keyCode == 61)
        #expect(!VoiceKeyMode.function.requiresAccessibility)
        #expect(VoiceKeyMode.leftCommand.requiresAccessibility)
        #expect(VoiceKeyMode.rightCommand.requiresAccessibility)
        #expect(VoiceKeyMode.leftOption.requiresAccessibility)
        #expect(VoiceKeyMode.rightOption.requiresAccessibility)
        #expect(VoiceKeyMode.function.usesHardwareMapping)
        #expect(!VoiceKeyMode.leftCommand.usesHardwareMapping)
        #expect(VoiceKeyMode.function.localizationKey == "connection.voice_key.mode.fn")
        #expect(VoiceKeyMode.functionSoftware.rawValue == "fn_software")
        #expect(VoiceKeyMode.functionSoftware.keyCode == 63)
        #expect(VoiceKeyMode.functionSoftware.eventFlags == .maskSecondaryFn)
        #expect(VoiceKeyMode.functionSoftware.requiresAccessibility)
        #expect(!VoiceKeyMode.functionSoftware.usesHardwareMapping)
        #expect(VoiceKeyMode.functionSoftware.injectsFunctionKey)
        #expect(VoiceKeyMode.function.injectsFunctionKey)
        #expect(!VoiceKeyMode.rightOption.injectsFunctionKey)
        #expect(!VoiceKeyMode.functionSoftware.showsTargetShortcutMismatchNotice)
        #expect(!VoiceKeyMode.function.showsTargetShortcutMismatchNotice)
        #expect(VoiceKeyMode.rightOption.showsTargetShortcutMismatchNotice)
        #expect(VoiceKeyMode.functionSoftware.matchesRecordedBinding(.function))
        #expect(VoiceKeyMode.function.matchesRecordedBinding(.function))
        #expect(!VoiceKeyMode.function.matchesRecordedBinding(.functionSoftware))
        #expect(!VoiceKeyMode.leftOption.matchesRecordedBinding(.function))
        #expect(VoiceKeyMode.allCases.map(\.rawValue) == [
            "fn", "fn_software", "left_command", "right_command", "left_option", "right_option",
        ])
        #expect(VoiceKeyMode(standaloneModifier: .leftOption) == .leftOption)
        #expect(VoiceKeyMode(standaloneModifier: .function) == .function)
    }

    @Test func softwareFunctionVoiceKeyPostsFnPairAndDiagnostics() {
        var posted: [(CGKeyCode, Bool, CGEventFlags)] = []
        var logs: [String] = []
        let poster: KeyboardInjector.KeyStatePoster = { code, isDown, flags in
            posted.append((code, isDown, flags))
            return true
        }
        let logger: (String) -> Void = { logs.append($0) }

        #expect(KeyboardInjector.setVoiceKeyPressed(
            .functionSoftware,
            isPressed: true,
            accessibilityTrusted: { true },
            keyStatePoster: poster,
            logger: logger
        ))
        #expect(KeyboardInjector.setVoiceKeyPressed(
            .functionSoftware,
            isPressed: false,
            accessibilityTrusted: { true },
            keyStatePoster: poster,
            logger: logger
        ))

        #expect(posted.count == 2)
        #expect(posted[0].0 == 63)
        #expect(posted[0].1)
        #expect(posted[0].2 == .maskSecondaryFn)
        #expect(posted[1].0 == 63)
        #expect(!posted[1].1)
        #expect(posted[1].2.isEmpty)
        #expect(logs.count == 2)
        #expect(logs[0].contains("VOICE KEY fn_submit mode=fn_software edge=down"))
        #expect(logs[0].contains("result=submitted"))
        #expect(logs[0].contains("source=software synthetic=true"))
        #expect(logs[0].contains("event_flags=8388608"))
        #expect(logs[1].contains("VOICE KEY fn_submit mode=fn_software edge=up"))
        #expect(logs[1].contains("event_flags=0"))
    }

    @Test func softwareFunctionVoiceKeyRejectionNamesThePermissionBoundary() {
        var logs: [String] = []
        let logger: (String) -> Void = { logs.append($0) }

        #expect(!KeyboardInjector.setVoiceKeyPressed(
            .functionSoftware,
            isPressed: true,
            accessibilityTrusted: { false },
            keyStatePoster: { _, _, _ in true },
            logger: logger
        ))

        #expect(logs.count == 1)
        #expect(logs[0].contains("mode=fn_software edge=down result=rejected"))
        #expect(logs[0].contains("reason=accessibility_denied"))
    }

    @Test func leftOptionVoiceKeyInjectionPreservesModifierSideAndReleasesCleanly() {
        var posted: [(CGKeyCode, Bool, CGEventFlags)] = []
        let poster: KeyboardInjector.KeyStatePoster = { code, isDown, flags in
            posted.append((code, isDown, flags))
            return true
        }

        #expect(KeyboardInjector.setVoiceKeyPressed(
            .leftOption,
            isPressed: true,
            accessibilityTrusted: { true },
            keyStatePoster: poster
        ))
        #expect(KeyboardInjector.setVoiceKeyPressed(
            .leftOption,
            isPressed: false,
            accessibilityTrusted: { true },
            keyStatePoster: poster
        ))

        let leftDeviceMask = CGEventFlags(rawValue: UInt64(NX_DEVICELALTKEYMASK))
        #expect(posted.count == 2)
        #expect(posted[0].0 == VoiceKeyMode.leftOption.keyCode)
        #expect(posted[0].1)
        #expect(posted[0].2.contains(.maskAlternate))
        #expect(posted[0].2.contains(leftDeviceMask))
        #expect(posted[1].0 == VoiceKeyMode.leftOption.keyCode)
        #expect(!posted[1].1)
        #expect(posted[1].2.isEmpty)
    }

    @Test func functionVoiceKeySubmissionLogsBothEdgesAndFlags() {
        var logs: [String] = []
        let poster: KeyboardInjector.KeyStatePoster = { _, _, _ in true }
        let logger: (String) -> Void = { logs.append($0) }

        #expect(KeyboardInjector.setVoiceKeyPressed(
            .function,
            isPressed: true,
            accessibilityTrusted: { true },
            keyStatePoster: poster,
            logger: logger
        ))
        #expect(KeyboardInjector.setVoiceKeyPressed(
            .function,
            isPressed: false,
            accessibilityTrusted: { true },
            keyStatePoster: poster,
            logger: logger
        ))

        #expect(logs.count == 2)
        #expect(logs[0].contains("VOICE KEY fn_submit mode=fn edge=down"))
        #expect(logs[0].contains("result=submitted"))
        #expect(logs[0].contains("source=software synthetic=true"))
        #expect(logs[0].contains("event_flags=8388608"))
        #expect(logs[1].contains("VOICE KEY fn_submit mode=fn edge=up"))
        #expect(logs[1].contains("event_flags=0"))
    }

    @Test func functionVoiceKeyRejectionNamesThePermissionBoundary() {
        var logs: [String] = []
        let logger: (String) -> Void = { logs.append($0) }

        #expect(!KeyboardInjector.setVoiceKeyPressed(
            .function,
            isPressed: true,
            accessibilityTrusted: { false },
            keyStatePoster: { _, _, _ in true },
            logger: logger
        ))

        #expect(logs.count == 1)
        #expect(logs[0].contains("edge=down result=rejected"))
        #expect(logs[0].contains("reason=accessibility_denied"))
    }

    @Test func nonFunctionVoiceKeyDoesNotWriteFunctionDiagnostics() {
        var logs: [String] = []
        let logger: (String) -> Void = { logs.append($0) }

        #expect(KeyboardInjector.setVoiceKeyPressed(
            .leftOption,
            isPressed: true,
            accessibilityTrusted: { true },
            keyStatePoster: { _, _, _ in true },
            logger: logger
        ))

        #expect(logs.isEmpty)
    }

    @Test func rightOptionVoiceKeyInjectionPreservesModifierSideAndReleasesCleanly() {
        var posted: [(CGKeyCode, Bool, CGEventFlags)] = []
        let poster: KeyboardInjector.KeyStatePoster = { code, isDown, flags in
            posted.append((code, isDown, flags))
            return true
        }

        #expect(KeyboardInjector.setVoiceKeyPressed(
            .rightOption,
            isPressed: true,
            accessibilityTrusted: { true },
            keyStatePoster: poster
        ))
        #expect(KeyboardInjector.setVoiceKeyPressed(
            .rightOption,
            isPressed: false,
            accessibilityTrusted: { true },
            keyStatePoster: poster
        ))

        let rightDeviceMask = CGEventFlags(rawValue: UInt64(NX_DEVICERALTKEYMASK))
        #expect(posted.count == 2)
        #expect(posted[0].0 == VoiceKeyMode.rightOption.keyCode)
        #expect(posted[0].1)
        #expect(posted[0].2.contains(.maskAlternate))
        #expect(posted[0].2.contains(rightDeviceMask))
        #expect(posted[1].0 == VoiceKeyMode.rightOption.keyCode)
        #expect(!posted[1].1)
        #expect(posted[1].2.isEmpty)
    }

    @Test func voiceKeyInjectionPreservesSideAndReleasesWithEmptyFlags() {
        for mode in [VoiceKeyMode.leftCommand, .rightCommand] {
            var posted: [(CGKeyCode, Bool, CGEventFlags)] = []
            let poster: KeyboardInjector.KeyStatePoster = { code, isDown, flags in
                posted.append((code, isDown, flags))
                return true
            }

            #expect(KeyboardInjector.setVoiceKeyPressed(
                mode,
                isPressed: true,
                accessibilityTrusted: { true },
                keyStatePoster: poster
            ))
            #expect(KeyboardInjector.setVoiceKeyPressed(
                mode,
                isPressed: false,
                accessibilityTrusted: { true },
                keyStatePoster: poster
            ))

            #expect(posted.count == 2)
            #expect(posted[0].0 == mode.keyCode)
            #expect(posted[0].1)
            let expectedDeviceMask = CGEventFlags(rawValue: UInt64(
                mode == .leftCommand ? NX_DEVICELCMDKEYMASK : NX_DEVICERCMDKEYMASK
            ))
            let oppositeDeviceMask = CGEventFlags(rawValue: UInt64(
                mode == .leftCommand ? NX_DEVICERCMDKEYMASK : NX_DEVICELCMDKEYMASK
            ))
            #expect(posted[0].2.contains(.maskCommand))
            #expect(posted[0].2.contains(expectedDeviceMask))
            #expect(!posted[0].2.contains(oppositeDeviceMask))
            #expect(posted[1].0 == mode.keyCode)
            #expect(!posted[1].1)
            #expect(posted[1].2.isEmpty)
        }
    }

    @Test func appleRemoteCommandVoiceJourneyPostsOneSideSpecificDownAndMatchingUp() {
        var latch = VoiceFunctionKeyLatch()
        var posted: [(CGKeyCode, Bool, CGEventFlags)] = []
        let poster: KeyboardInjector.KeyStatePoster = { code, isDown, flags in
            posted.append((code, isDown, flags))
            return true
        }

        for streaming in [true, false] {
            guard let transition = latch.transition(streaming: streaming, owner: .appleRemote) else {
                Issue.record("Apple Remote voice journey must emit both press and release")
                continue
            }
            let isPressed = transition == .press
            #expect(KeyboardInjector.setVoiceKeyPressed(
                .rightCommand,
                isPressed: isPressed,
                accessibilityTrusted: { true },
                keyStatePoster: poster
            ))
        }

        let rightDeviceMask = CGEventFlags(rawValue: UInt64(NX_DEVICERCMDKEYMASK))
        #expect(posted.count == 2)
        #expect(posted[0].0 == VoiceKeyMode.rightCommand.keyCode)
        #expect(posted[0].1)
        #expect(posted[0].2.contains(.maskCommand))
        #expect(posted[0].2.contains(rightDeviceMask))
        #expect(posted[1].0 == VoiceKeyMode.rightCommand.keyCode)
        #expect(!posted[1].1)
        #expect(posted[1].2.isEmpty)
        #expect(!latch.isHeld)
    }

    @Test func commandModeRequiresAccessibilityButFnDoesNot() {
        #expect(HIDPermissionGate.nextPermissionRequest(
            mappingEnabled: false,
            voiceKeyMode: .function,
            inputMonitoringGranted: false,
            accessibilityGranted: false
        ) == .none)
        #expect(HIDPermissionGate.nextPermissionRequest(
            mappingEnabled: false,
            voiceKeyMode: .leftCommand,
            inputMonitoringGranted: false,
            accessibilityGranted: false
        ) == .accessibility)
    }

    @Test func commandPermissionChangesTriggerRuntimeRecoveryEvenWithoutButtonMapping() {
        let before = HIDPermissionSnapshot(inputMonitoringGranted: true, accessibilityGranted: false)
        let after = HIDPermissionSnapshot(inputMonitoringGranted: true, accessibilityGranted: true)
        #expect(HIDPermissionRecoveryPolicy.shouldReapplySettings(
            started: true,
            customMappingEnabled: false,
            voiceKeyMode: .leftCommand,
            previous: before,
            current: after
        ))
        #expect(!HIDPermissionRecoveryPolicy.shouldReapplySettings(
            started: true,
            customMappingEnabled: false,
            previous: before,
            current: after
        ))
    }

    @Test func softwareFnVoiceHoldParticipatesInPermissionRecovery() throws {
        let granted = HIDPermissionSnapshot(
            inputMonitoringGranted: true,
            accessibilityGranted: true
        )
        let denied = HIDPermissionSnapshot(
            inputMonitoringGranted: true,
            accessibilityGranted: false
        )
        #expect(HIDPermissionRecoveryPolicy.shouldReapplySettings(
            started: true,
            customMappingEnabled: false,
            voiceKeyMode: .function,
            voiceFnTapModeEnabled: false,
            softwareVoiceKeyHeld: true,
            previous: granted,
            current: denied
        ))
        #expect(!HIDPermissionRecoveryPolicy.shouldReapplySettings(
            started: true,
            customMappingEnabled: false,
            voiceKeyMode: .function,
            voiceFnTapModeEnabled: false,
            softwareVoiceKeyHeld: false,
            previous: granted,
            current: denied
        ))
        #expect(!HIDPermissionRecoveryPolicy.shouldReapplySettings(
            started: true,
            customMappingEnabled: false,
            voiceKeyMode: .function,
            voiceFnTapModeEnabled: false,
            softwareVoiceKeyHeld: true,
            previous: granted,
            current: granted
        ))
        #expect(!HIDPermissionRecoveryPolicy.shouldReapplySettings(
            started: false,
            customMappingEnabled: false,
            voiceKeyMode: .function,
            voiceFnTapModeEnabled: false,
            softwareVoiceKeyHeld: true,
            previous: granted,
            current: denied
        ))
        #expect(!HIDPermissionRecoveryPolicy.shouldReapplySettings(
            started: true,
            customMappingEnabled: false,
            voiceKeyMode: .function,
            voiceFnTapModeEnabled: false,
            softwareVoiceKeyHeld: true,
            previous: nil,
            current: denied
        ))

        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let source = try String(
            contentsOf: root.appendingPathComponent("Sources/RemoteMic/BridgeAppModel.swift"),
            encoding: .utf8
        )
        let refreshStart = try #require(source.range(of: "func refreshHIDAfterPermissionChange()"))
        let refreshEnd = try #require(source.range(
            of: "func reconnect()",
            range: refreshStart.upperBound..<source.endIndex
        ))
        let refreshSource = source[refreshStart.lowerBound..<refreshEnd.lowerBound]

        #expect(refreshSource.contains("softwareVoiceKeyHeld: voiceKeyLatch.isHeld"))
    }

    @Test func inputMonitoringLossPreservesAnActiveExplicitCommandSession() throws {
        #expect(VoiceKeySessionPreservationPolicy.shouldPreserveInputSourceSession(
            latchHeld: false,
            heldMode: nil,
            pendingMode: .rightCommand
        ))
        #expect(!VoiceKeySessionPreservationPolicy.shouldPreserveInputSourceSession(
            latchHeld: false,
            heldMode: nil,
            pendingMode: .function
        ))
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let source = try String(
            contentsOf: root.appendingPathComponent("Sources/RemoteMic/BridgeAppModel.swift"),
            encoding: .utf8
        )
        let applyStart = try #require(source.range(of: "func applyHIDSettings("))
        let applyEnd = try #require(source.range(
            of: "private func startHIDMonitors",
            range: applyStart.upperBound..<source.endIndex
        ))
        let applySource = source[applyStart.lowerBound..<applyEnd.lowerBound]

        #expect(applySource.contains("preservingExplicitVoiceSession:"))
        #expect(applySource.contains(
            "VoiceKeySessionPreservationPolicy"
        ))
    }

    @Test func everyBridgeReadyTransitionRefreshesHIDSettings() throws {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let source = try String(
            contentsOf: root.appendingPathComponent("Sources/RemoteMic/BridgeAppModel.swift"),
            encoding: .utf8
        )
        let callbackStart = try #require(source.range(of: "func bluetoothBridge(\n        _ bridge:"))
        let callbackEnd = try #require(source.range(
            of: "func bluetoothBridgeDidStartVoice",
            range: callbackStart.upperBound..<source.endIndex
        ))
        let callbackSource = source[callbackStart.lowerBound..<callbackEnd.lowerBound]

        #expect(callbackSource.contains("let previousState"))
        #expect(callbackSource.contains("Self.shouldReapplyHIDSettings("))
        #expect(callbackSource.contains("scheduleHIDMappingRecoveryIfNeeded()"))
        #expect(callbackSource.contains(
            "cancelHIDMappingRecovery(reason: \"bluetooth_not_ready\")"
        ))
        #expect(!callbackSource.contains("let hadReadyBridge"))
    }

    @Test func hidRecoveryReappliesTheCurrentVoiceKeyModeWithoutForcingFn() throws {
        #expect(HIDMappingRecoveryPolicy.shouldPreserveFnTapPreferenceAfterMappingFailure(
            hasMatchingServices: false
        ))
        #expect(!HIDMappingRecoveryPolicy.shouldPreserveFnTapPreferenceAfterMappingFailure(
            hasMatchingServices: true
        ))

        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let source = try String(
            contentsOf: root.appendingPathComponent("Sources/RemoteMic/BridgeAppModel.swift"),
            encoding: .utf8
        )
        let recoveryStart = try #require(
            source.range(of: "private func scheduleHIDMappingRecoveryIfNeeded(")
        )
        let recoveryEnd = try #require(source.range(
            of: "private func completeHIDMappingRecoveryIfNeeded()",
            range: recoveryStart.upperBound..<source.endIndex
        ))
        let recoverySource = source[recoveryStart.lowerBound..<recoveryEnd.lowerBound]

        #expect(recoverySource.contains(
            "self.applyHIDSettings(restartSiriRemote: restartSiriRemote)"
        ))
        #expect(!recoverySource.contains("settings.voiceKeyMode = .function"))

        let applyStart = try #require(source.range(of: "func applyHIDSettings("))
        let applyEnd = try #require(source.range(
            of: "private func scheduleHIDMappingRecoveryIfNeeded(",
            range: applyStart.upperBound..<source.endIndex
        ))
        let applySource = source[applyStart.lowerBound..<applyEnd.lowerBound]

        #expect(applySource.contains("let requestedVoiceKeyMode = settings.voiceKeyMode"))
        #expect(applySource.contains("requestedVoiceKeyMode != .function"))
        #expect(applySource.contains("applyVoiceFunctionMapping(neutralizeVoiceKey: true)"))
        #expect(applySource.contains("applyVoiceFunctionMapping(neutralizeVoiceKey: false)"))
        #expect(applySource.contains(
            "HIDMappingRecoveryPolicy.shouldPreserveFnTapPreferenceAfterMappingFailure"
        ))
        #expect(applySource.contains(
            "VOICE FN TAP mode_pending_mapping reason=no_matching_service"
        ))

        let enableStart = try #require(source.range(of: "private func enableVoiceFnTapMode()"))
        let enableEnd = try #require(source.range(
            of: "private func handleVoiceFnTapFailure",
            range: enableStart.upperBound..<source.endIndex
        ))
        let enableSource = source[enableStart.lowerBound..<enableEnd.lowerBound]
        #expect(enableSource.contains(
            "HIDMappingRecoveryPolicy.shouldPreserveFnTapPreferenceAfterMappingFailure"
        ))
        #expect(enableSource.contains("settings.voiceFnTapModeEnabled = true"))
        #expect(enableSource.contains(
            "scheduleHIDMappingRecoveryIfNeeded(restartSiriRemote: false)"
        ))
    }

    @Test func bluetoothCommandVoiceRequiresNeutralizedHardwareKeyBeforeAcceptance() throws {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let source = try String(
            contentsOf: root.appendingPathComponent("Sources/RemoteMic/BridgeAppModel.swift"),
            encoding: .utf8
        )
        let start = try #require(source.range(of: "func bluetoothBridgeDidStartVoice"))
        let end = try #require(source.range(
            of: "func bluetoothBridgeDidStopVoice",
            range: start.upperBound..<source.endIndex
        ))
        let startSource = source[start.lowerBound..<end.lowerBound]
        let neutralizationCheck = try #require(
            startSource.range(of: "voiceFunctionMapper.isVoiceKeyNeutralized")
        )
        let acceptedState = try #require(startSource.range(of: "bluetoothVoiceActive = true"))

        #expect(startSource.contains("applyHIDSettings(allowVoiceKeyModeFallback: false)"))
        #expect(neutralizationCheck.lowerBound < acceptedState.lowerBound)
        // 按压状态必须在 STREAM_START 入口保存，并随队列/立即启动一起传递。
        let pressSnapshot = try #require(
            startSource.range(of: "let mappingAtPress = voiceKeyMappingSnapshot")
        )
        let queueBegin = try #require(
            startSource.range(of: "bluetoothVoiceStartupQueue.begin(")
        )
        let startCall = try #require(
            startSource.range(of: "mappingAtPress: mappingAtPress")
        )
        #expect(pressSnapshot.lowerBound < queueBegin.lowerBound)
        #expect(pressSnapshot.lowerBound < startCall.lowerBound)
        // 软件 Fn 同时要求按压前确认和当前复核通过。
        #expect(startSource.contains("Self.softwareFnStartIsConfirmed("))
        #expect(startSource.contains("pressConfirmed: mappingAtPress.confirmed"))
        #expect(startSource.contains(
            "currentConfirmed: voiceFunctionMapper.isVoiceKeyNeutralizationConfirmed"
        ))
        #expect(startSource.contains(
            "pressServiceRegistryIDs: mappingAtPress.confirmedServiceRegistryIDs"
        ))
        #expect(startSource.contains(
            "currentServiceRegistryIDs: voiceFunctionMapper.currentServiceRegistryIDs"
        ))
    }

    @Test func voiceMappingFallbackIsDisabledDuringAStreamStartAttempt() {
        #expect(BridgeAppModel.canFallbackVoiceKeyMode(
            mode: .leftOption,
            isStreaming: false,
            allowVoiceKeyModeFallback: true
        ))
        #expect(!BridgeAppModel.canFallbackVoiceKeyMode(
            mode: .leftOption,
            isStreaming: true,
            allowVoiceKeyModeFallback: true
        ))
        #expect(!BridgeAppModel.canFallbackVoiceKeyMode(
            mode: .leftOption,
            isStreaming: false,
            allowVoiceKeyModeFallback: false
        ))
        // 软件 Fn 不能因一次映射失败被改回硬件 Fn。
        #expect(!BridgeAppModel.canFallbackVoiceKeyMode(
            mode: .functionSoftware,
            isStreaming: false,
            allowVoiceKeyModeFallback: true
        ))
    }

    @Test func voiceMappingFailureDoesNotChangeModeDuringAnActiveVoiceSession() throws {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let source = try String(
            contentsOf: root.appendingPathComponent("Sources/RemoteMic/BridgeAppModel.swift"),
            encoding: .utf8
        )
        let applyStart = try #require(source.range(of: "func applyHIDSettings("))
        let applyEnd = try #require(source.range(
            of: "private func startHIDMonitors",
            range: applyStart.upperBound..<source.endIndex
        ))
        let applySource = source[applyStart.lowerBound..<applyEnd.lowerBound]
        let activeGate = try #require(applySource.range(of: "if isStreaming"))
        let fallback = try #require(applySource.range(of: "settings.voiceKeyMode = .function"))

        #expect(activeGate.lowerBound < fallback.lowerBound)
        #expect(applySource.contains("mode_preserved reason=voice_active_mapping_failed"))
        #expect(applySource.contains("VOICE FN TAP mode_preserved reason=voice_active_mapping_failed"))
    }

    @Test func changingVoiceKeySettingsDoesNotRestartSiriRemote() throws {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let source = try String(
            contentsOf: root.appendingPathComponent("Sources/RemoteMic/BridgeAppModel.swift"),
            encoding: .utf8
        )
        let fnTapStart = try #require(source.range(of: "func setVoiceFnTapModeEnabled"))
        let fnTapEnd = try #require(source.range(
            of: "func importConfiguration",
            range: fnTapStart.upperBound..<source.endIndex
        ))
        let fnTapSource = source[fnTapStart.lowerBound..<fnTapEnd.lowerBound]
        let modeStart = try #require(source.range(of: "func setVoiceKeyMode"))
        let modeEnd = try #require(source.range(
            of: "private func enableVoiceFnTapMode",
            range: modeStart.upperBound..<source.endIndex
        ))
        let modeSource = source[modeStart.lowerBound..<modeEnd.lowerBound]
        let applyStart = try #require(source.range(of: "func applyHIDSettings("))
        let applyEnd = try #require(source.range(
            of: "private func scheduleHIDMappingRecoveryIfNeeded",
            range: applyStart.upperBound..<source.endIndex
        ))
        let applySource = source[applyStart.lowerBound..<applyEnd.lowerBound]

        #expect(fnTapSource.contains("applyHIDSettings(restartSiriRemote: false)"))
        #expect(modeSource.contains("applyHIDSettings(restartSiriRemote: false)"))
        #expect(applySource.contains("restartSiriRemote: Bool = true"))
        #expect(applySource.contains("if started, restartSiriRemote"))
        #expect(applySource.contains(
            "SIRI REMOTE SETTINGS phase=completed result=preserved"
        ))
    }

    @Test func configurationImportUsesModelSafetyGate() throws {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let settingsSource = try String(
            contentsOf: root.appendingPathComponent("Sources/RemoteMic/SettingsView.swift"),
            encoding: .utf8
        )
        let importStart = try #require(settingsSource.range(of: "private func importConfiguration()"))
        let importEnd = try #require(settingsSource.range(
            of: "private func permissionRow",
            range: importStart.upperBound..<settingsSource.endIndex
        ))
        let importSource = settingsSource[importStart.lowerBound..<importEnd.lowerBound]

        #expect(importSource.contains("try model.importConfiguration(from:"))
        #expect(!importSource.contains("try settings.importConfiguration(from:"))

        let modelSource = try String(
            contentsOf: root.appendingPathComponent("Sources/RemoteMic/BridgeAppModel.swift"),
            encoding: .utf8
        )
        let modelImportStart = try #require(
            modelSource.range(of: "func importConfiguration(from data: Data) throws")
        )
        let modelImportEnd = try #require(modelSource.range(
            of: "func setVoiceKeyMode",
            range: modelImportStart.upperBound..<modelSource.endIndex
        ))
        let modelImportSource = modelSource[modelImportStart.lowerBound..<modelImportEnd.lowerBound]
        #expect(modelImportSource.contains("Self.importConfiguration("))
        #expect(modelImportSource.contains("releaseVoiceKey: { releaseVoiceKeyIfNeeded() }"))
    }

    @Test func explicitCommandVoiceSessionDoesNotReactToOrdinaryFunctionEdges() {
        var prepared = 0
        var restored = 0
        var currentInputSource = "com.apple.keylayout.US"
        let monitor = PreferredInputSourceMonitor(
            voiceTool: { .doubao },
            prepareInputSource: { _ in
                prepared += 1
                currentInputSource = OnboardingVoiceTool.doubao.preferredInputSourceID ?? ""
                return .selected
            },
            currentInputSourceID: { currentInputSource },
            restoreInputSource: { _ in
                restored += 1
                currentInputSource = "com.apple.keylayout.US"
                return .selected
            },
            installMonitor: { _ in "monitor" },
            removeMonitor: { _ in },
            logger: { _ in }
        )

        monitor.beginVoiceSession()
        monitor.beginVoiceSession()
        monitor.handleFunctionKeyPressed(true)
        monitor.endVoiceSession()
        monitor.handleFunctionKeyPressed(false)
        monitor.endVoiceSession()

        #expect(prepared == 1)
        #expect(restored == 1)
        #expect(!monitor.functionKeyIsPressedForDiagnostics)
    }

    @Test func commandVoiceConfirmsInputSourceBeforeInjectingTrigger() throws {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let source = try String(
            contentsOf: root.appendingPathComponent("Sources/RemoteMic/BridgeAppModel.swift"),
            encoding: .utf8
        )
        let prepare = try #require(source.range(of: "preferredInputSourceMonitor.beginVoiceSession()"))
        let inject = try #require(source.range(of: "KeyboardInjector.setVoiceKeyPressed", range: prepare.upperBound..<source.endIndex))
        #expect(prepare.lowerBound < inject.lowerBound)
        let monitor = try String(
            contentsOf: root.appendingPathComponent("Sources/RemoteMic/PreferredInputSourceMonitor.swift"),
            encoding: .utf8
        )
        #expect(monitor.contains("waitForInputSourceActivation("))
    }

    @Test func commandVoicePreparationIsReleasedWhenKeyDownInjectionFails() throws {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let source = try String(
            contentsOf: root.appendingPathComponent("Sources/RemoteMic/BridgeAppModel.swift"),
            encoding: .utf8
        )
        let updateStart = try #require(source.range(of: "private func updateVoiceKeyState("))
        let updateEnd = try #require(source.range(
            of: "private func releaseVoiceKeyIfNeeded(",
            range: updateStart.upperBound..<source.endIndex
        ))
        let updateSource = source[updateStart.lowerBound..<updateEnd.lowerBound]
        let injectionStart = try #require(updateSource.range(
            of: "guard KeyboardInjector.setVoiceKeyPressed"
        ))
        let injectionEnd = try #require(updateSource.range(
            of: "if mode != .function, !shouldHold",
            range: injectionStart.upperBound..<updateSource.endIndex
        ))
        let injectionFailureSource = updateSource[
            injectionStart.lowerBound..<injectionEnd.lowerBound
        ]

        #expect(injectionFailureSource.contains(
            "preferredInputSourceMonitor.endVoiceSession()"
        ))
        let pendingCancellation = try #require(updateSource.range(
            of: "heldVoiceKeyMode == nil, pendingVoiceKeyMode != nil"
        ))
        #expect(pendingCancellation.lowerBound < injectionStart.lowerBound)
    }

    @Test func configurationDefaultsLegacyAndRoundTripsCommandMode() throws {
        let sourceSuite = "RemoteMicTests.voice-key-source.\(UUID().uuidString)"
        let sourceDefaults = try #require(TestUserDefaults(suiteName: sourceSuite))
        defer { sourceDefaults.removePersistentDomain(forName: sourceSuite) }
        let source = AppSettings(defaults: sourceDefaults)
        #expect(source.voiceKeyMode == .function)
        source.voiceKeyMode = .rightCommand
        source.voiceFnTapModeEnabled = true
        let exported = try source.exportedConfigurationData()

        let object = try #require(JSONSerialization.jsonObject(with: exported) as? [String: Any])
        #expect(object["voiceKeyMode"] as? String == VoiceKeyMode.rightCommand.rawValue)

        let targetSuite = "RemoteMicTests.voice-key-target.\(UUID().uuidString)"
        let targetDefaults = try #require(TestUserDefaults(suiteName: targetSuite))
        defer { targetDefaults.removePersistentDomain(forName: targetSuite) }
        let target = AppSettings(defaults: targetDefaults)
        try target.importConfiguration(from: exported)
        #expect(target.voiceKeyMode == .rightCommand)
        #expect(!target.voiceFnTapModeEnabled)

        var legacy = object
        legacy.removeValue(forKey: "voiceKeyMode")
        try target.importConfiguration(from: try JSONSerialization.data(withJSONObject: legacy))
        #expect(target.voiceKeyMode == .function)
    }

    @Test func configurationImportRejectsUnsafeVoiceKeyChangesBeforeMutation() throws {
        let sourceSuite = "RemoteMicTests.voice-key-preflight-source.\(UUID().uuidString)"
        let sourceDefaults = try #require(TestUserDefaults(suiteName: sourceSuite))
        defer { sourceDefaults.removePersistentDomain(forName: sourceSuite) }
        let source = AppSettings(defaults: sourceDefaults)
        source.gainDB = 12
        source.voiceKeyMode = .leftCommand
        let data = try source.exportedConfigurationData()

        let targetSuite = "RemoteMicTests.voice-key-preflight-target.\(UUID().uuidString)"
        let targetDefaults = try #require(TestUserDefaults(suiteName: targetSuite))
        defer { targetDefaults.removePersistentDomain(forName: targetSuite) }
        let target = AppSettings(defaults: targetDefaults)
        target.gainDB = 3
        target.voiceKeyMode = .function

        var releaseCount = 0
        #expect(throws: AppConfigurationError.self) {
            try BridgeAppModel.importConfiguration(
                from: data,
                into: target,
                isStreaming: true,
                releaseVoiceKey: {
                    releaseCount += 1
                    return true
                }
            )
        }
        #expect(releaseCount == 0)
        #expect(target.voiceKeyMode == .function)
        #expect(target.gainDB == 3)

        #expect(throws: AppConfigurationError.self) {
            try BridgeAppModel.importConfiguration(
                from: data,
                into: target,
                isStreaming: false,
                releaseVoiceKey: {
                    releaseCount += 1
                    return false
                }
            )
        }
        #expect(releaseCount == 1)
        #expect(target.voiceKeyMode == .function)
        #expect(target.gainDB == 3)

        #expect(try BridgeAppModel.importConfiguration(
            from: data,
            into: target,
            isStreaming: false,
            releaseVoiceKey: {
                releaseCount += 1
                return true
            }
        ))
        #expect(releaseCount == 2)
        #expect(target.voiceKeyMode == .leftCommand)
        #expect(target.gainDB == 12)
    }
}
