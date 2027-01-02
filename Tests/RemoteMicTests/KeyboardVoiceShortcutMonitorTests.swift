import CoreGraphics
import Foundation
import IOKit.hidsystem
import Testing
@testable import RemoteMic

@Suite("Keyboard voice shortcut monitor")
struct KeyboardVoiceShortcutMonitorTests {
    private let fn = CGEventFlags.maskSecondaryFn
    private let leftCommandDevice = CGEventFlags(rawValue: UInt64(NX_DEVICELCMDKEYMASK))
    private let rightCommandDevice = CGEventFlags(rawValue: UInt64(NX_DEVICERCMDKEYMASK))
    private let leftOptionDevice = CGEventFlags(rawValue: UInt64(NX_DEVICELALTKEYMASK))
    private let rightOptionDevice = CGEventFlags(rawValue: UInt64(NX_DEVICERALTKEYMASK))

    @Test func cleanFunctionTapEmitsOnRelease() {
        var tracker = KeyboardVoiceShortcutTapTracker(mode: .function)
        let press = tracker.consume(
            type: .flagsChanged,
            keyCode: Int64(VoiceKeyMode.function.keyCode),
            flags: [fn],
            isSynthetic: false
        )
        let release = tracker.consume(
            type: .flagsChanged,
            keyCode: Int64(VoiceKeyMode.function.keyCode),
            flags: [],
            isSynthetic: false
        )
        #expect(!press)
        #expect(release)
    }

    @Test func functionCombinationWithAnotherKeyCancelsTap() {
        var tracker = KeyboardVoiceShortcutTapTracker(mode: .function)
        _ = tracker.consume(
            type: .flagsChanged,
            keyCode: Int64(VoiceKeyMode.function.keyCode),
            flags: [fn],
            isSynthetic: false
        )
        _ = tracker.consume(
            type: .keyDown,
            keyCode: 124,
            flags: [fn],
            isSynthetic: false
        )
        let cancelled = tracker.consume(
            type: .flagsChanged,
            keyCode: Int64(VoiceKeyMode.function.keyCode),
            flags: [],
            isSynthetic: false
        )
        #expect(!cancelled)

        // 取消后下一次干净单击仍能正常触发。
        _ = tracker.consume(
            type: .flagsChanged,
            keyCode: Int64(VoiceKeyMode.function.keyCode),
            flags: [fn],
            isSynthetic: false
        )
        let nextTap = tracker.consume(
            type: .flagsChanged,
            keyCode: Int64(VoiceKeyMode.function.keyCode),
            flags: [],
            isSynthetic: false
        )
        #expect(nextTap)
    }

    @Test func leftAndRightCommandAndOptionAreDistinguished() {
        var leftCommand = KeyboardVoiceShortcutTapTracker(mode: .leftCommand)
        // 右 Command 不得触发左 Command 模式。
        _ = leftCommand.consume(
            type: .flagsChanged,
            keyCode: Int64(VoiceKeyMode.rightCommand.keyCode),
            flags: [.maskCommand, rightCommandDevice],
            isSynthetic: false
        )
        let wrongSideRelease = leftCommand.consume(
            type: .flagsChanged,
            keyCode: Int64(VoiceKeyMode.rightCommand.keyCode),
            flags: [],
            isSynthetic: false
        )
        #expect(!wrongSideRelease)

        // 左 Command 单独按下并松开才是干净单击。
        _ = leftCommand.consume(
            type: .flagsChanged,
            keyCode: Int64(VoiceKeyMode.leftCommand.keyCode),
            flags: [.maskCommand, leftCommandDevice],
            isSynthetic: false
        )
        let leftCommandTap = leftCommand.consume(
            type: .flagsChanged,
            keyCode: Int64(VoiceKeyMode.leftCommand.keyCode),
            flags: [],
            isSynthetic: false
        )
        #expect(leftCommandTap)

        var rightOption = KeyboardVoiceShortcutTapTracker(mode: .rightOption)
        _ = rightOption.consume(
            type: .flagsChanged,
            keyCode: Int64(VoiceKeyMode.leftOption.keyCode),
            flags: [.maskAlternate, leftOptionDevice],
            isSynthetic: false
        )
        let wrongOptionRelease = rightOption.consume(
            type: .flagsChanged,
            keyCode: Int64(VoiceKeyMode.leftOption.keyCode),
            flags: [],
            isSynthetic: false
        )
        #expect(!wrongOptionRelease)
        _ = rightOption.consume(
            type: .flagsChanged,
            keyCode: Int64(VoiceKeyMode.rightOption.keyCode),
            flags: [.maskAlternate, rightOptionDevice],
            isSynthetic: false
        )
        let rightOptionTap = rightOption.consume(
            type: .flagsChanged,
            keyCode: Int64(VoiceKeyMode.rightOption.keyCode),
            flags: [],
            isSynthetic: false
        )
        #expect(rightOptionTap)
    }

    @Test func oppositeSideModifierDuringPressCancelsTap() {
        var tracker = KeyboardVoiceShortcutTapTracker(mode: .leftCommand)
        _ = tracker.consume(
            type: .flagsChanged,
            keyCode: Int64(VoiceKeyMode.leftCommand.keyCode),
            flags: [.maskCommand, leftCommandDevice],
            isSynthetic: false
        )
        // 左 Command 仍按住时再按右 Command：属于组合键。
        _ = tracker.consume(
            type: .flagsChanged,
            keyCode: Int64(VoiceKeyMode.rightCommand.keyCode),
            flags: [.maskCommand, leftCommandDevice, rightCommandDevice],
            isSynthetic: false
        )
        let release = tracker.consume(
            type: .flagsChanged,
            keyCode: Int64(VoiceKeyMode.leftCommand.keyCode),
            flags: [],
            isSynthetic: false
        )
        #expect(!release)
    }

    @Test func optionCombinationWithLetterCancelsTap() {
        var tracker = KeyboardVoiceShortcutTapTracker(mode: .leftOption)
        _ = tracker.consume(
            type: .flagsChanged,
            keyCode: Int64(VoiceKeyMode.leftOption.keyCode),
            flags: [.maskAlternate, leftOptionDevice],
            isSynthetic: false
        )
        _ = tracker.consume(
            type: .keyDown,
            keyCode: 123,
            flags: [.maskAlternate, leftOptionDevice],
            isSynthetic: false
        )
        let release = tracker.consume(
            type: .flagsChanged,
            keyCode: Int64(VoiceKeyMode.leftOption.keyCode),
            flags: [],
            isSynthetic: false
        )
        #expect(!release)
    }

    @Test func syntheticVoiceKeyEdgesAreIgnored() {
        var tracker = KeyboardVoiceShortcutTapTracker(mode: .function)
        let syntheticPress = tracker.consume(
            type: .flagsChanged,
            keyCode: Int64(VoiceKeyMode.function.keyCode),
            flags: [fn],
            isSynthetic: true
        )
        let physicalReleaseWithoutCandidate = tracker.consume(
            type: .flagsChanged,
            keyCode: Int64(VoiceKeyMode.function.keyCode),
            flags: [],
            isSynthetic: false
        )
        #expect(!syntheticPress)
        #expect(!physicalReleaseWithoutCandidate)

        _ = tracker.consume(
            type: .flagsChanged,
            keyCode: Int64(VoiceKeyMode.function.keyCode),
            flags: [fn],
            isSynthetic: false
        )
        let physicalTap = tracker.consume(
            type: .flagsChanged,
            keyCode: Int64(VoiceKeyMode.function.keyCode),
            flags: [],
            isSynthetic: false
        )
        #expect(physicalTap)
    }

    @Test func otherModifierMaskExcludesOwnKeyButKeepsOppositeSide() {
        #expect(!VoiceKeyMode.leftCommand.otherModifierFlags.contains(.maskCommand))
        #expect(!VoiceKeyMode.leftCommand.otherModifierFlags.contains(leftCommandDevice))
        #expect(VoiceKeyMode.leftCommand.otherModifierFlags.contains(rightCommandDevice))
        #expect(!VoiceKeyMode.rightOption.otherModifierFlags.contains(.maskAlternate))
        #expect(!VoiceKeyMode.rightOption.otherModifierFlags.contains(rightOptionDevice))
        #expect(VoiceKeyMode.rightOption.otherModifierFlags.contains(leftOptionDevice))
        #expect(!VoiceKeyMode.function.otherModifierFlags.contains(.maskSecondaryFn))
        #expect(VoiceKeyMode.function.otherModifierFlags.contains(.maskCommand))
    }

    @Test func monitorIsListenOnlyAndTracksKeyEdges() throws {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let source = try String(
            contentsOf: root.appendingPathComponent("Sources/RemoteMic/KeyboardVoiceShortcutMonitor.swift"),
            encoding: .utf8
        )
        #expect(source.contains("options: .listenOnly"))
        #expect(source.contains("CGEventType.flagsChanged.rawValue"))
        #expect(source.contains("CGEventType.keyDown.rawValue"))
        #expect(source.contains("CGEventType.keyUp.rawValue"))
        #expect(source.contains("KeyboardInjector.syntheticEventMarker"))
        #expect(source.contains("cghidEventTap"))
        #expect(source.contains("cgSessionEventTap"))
    }

    @Test func bridgeWiresKeyboardShortcutStartWithoutSyntheticStartTap() throws {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let source = try String(
            contentsOf: root.appendingPathComponent("Sources/RemoteMic/BridgeAppModel.swift"),
            encoding: .utf8
        )
        #expect(source.contains("keyboardVoiceShortcutMonitor.onCleanTap"))
        #expect(source.contains("handleKeyboardVoiceShortcutTap"))
        #expect(source.contains("syncKeyboardVoiceShortcutMonitor()"))
        #expect(source.contains("chromecastFeature.startHostRequestedVoiceSession()"))
        #expect(source.contains("fn_drive=physical phase=start_injected_skip"))
        #expect(source.contains("trigger=\\(triggerDescription)"))
        let integration = try String(
            contentsOf: root.appendingPathComponent("Sources/RemoteMic/ChromecastFeatureIntegration.swift"),
            encoding: .utf8
        )
        #expect(integration.contains("func startHostRequestedVoiceSession() -> Bool"))
        #expect(integration.contains("feature.startHostRequestedVoiceSession()"))
    }
}
