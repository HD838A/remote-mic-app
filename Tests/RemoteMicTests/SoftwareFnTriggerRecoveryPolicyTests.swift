import CoreGraphics
import Foundation
import Testing
@testable import RemoteMic

@Suite("Software Fn trigger recovery")
struct SoftwareFnTriggerRecoveryPolicyTests {
    @Test func noEchoNeverSchedulesRetryEvenWhenReaderStaysClosed() {
        var recovery = SoftwareFnTriggerRecoveryPolicy.begin(operationID: 7, at: 10)
        #expect(SoftwareFnTriggerRecoveryPolicy.action(
            for: &recovery,
            now: 10.5,
            readerOpen: false,
            sessionActive: true
        ) == .none)
        #expect(!recovery.retryUsed)
        #expect(!recovery.retryDownSent)
    }

    @Test func echoAndClosedReaderRetryOnceAfterGrace() {
        var recovery = SoftwareFnTriggerRecoveryPolicy.begin(operationID: 7, at: 10)
        let acceptedFirstEcho = recovery.observeEcho(at: 10.027)
        let acceptedSecondEcho = recovery.observeEcho(at: 10.040)
        #expect(acceptedFirstEcho)
        #expect(!acceptedSecondEcho)

        // Before the echo grace expires, do not retry.
        #expect(SoftwareFnTriggerRecoveryPolicy.action(
            for: &recovery,
            now: 10.09,
            readerOpen: false,
            sessionActive: true
        ) == .none)
        #expect(SoftwareFnTriggerRecoveryPolicy.action(
            for: &recovery,
            now: 10.11,
            readerOpen: false,
            sessionActive: true
        ) == .beginRetry)
        #expect(recovery.retryUsed)
        #expect(recovery.isRetryGap)

        // A retry release must settle before the retry press is submitted.
        #expect(SoftwareFnTriggerRecoveryPolicy.action(
            for: &recovery,
            now: 10.15,
            readerOpen: false,
            sessionActive: true
        ) == .none)
        #expect(SoftwareFnTriggerRecoveryPolicy.action(
            for: &recovery,
            now: 10.18,
            readerOpen: false,
            sessionActive: true
        ) == .sendRetryDown)
        #expect(recovery.retryDownSent)

        // One retry is the hard limit.
        #expect(SoftwareFnTriggerRecoveryPolicy.action(
            for: &recovery,
            now: 11.0,
            readerOpen: false,
            sessionActive: true
        ) == .none)
    }

    @Test func readerOpenOrUnknownNeverSchedulesRetry() {
        for readerOpen in [true, nil] {
            var recovery = SoftwareFnTriggerRecoveryPolicy.begin(operationID: 1, at: 0)
            recovery.observeEcho(at: 0.02)
            #expect(SoftwareFnTriggerRecoveryPolicy.action(
                for: &recovery,
                now: 1,
                readerOpen: readerOpen,
                sessionActive: true
            ) == .none)
            #expect(!recovery.retryUsed)
        }
    }

    @Test func readerOpenDuringRetryGapProducesNoAction() {
        var recovery = SoftwareFnTriggerRecoveryPolicy.begin(operationID: 1, at: 0)
        recovery.observeEcho(at: 0.02)
        #expect(SoftwareFnTriggerRecoveryPolicy.action(
            for: &recovery,
            now: 0.2,
            readerOpen: false,
            sessionActive: true
        ) == .beginRetry)
        #expect(SoftwareFnTriggerRecoveryPolicy.action(
            for: &recovery,
            now: 0.3,
            readerOpen: true,
            sessionActive: true
        ) == .none)
        #expect(recovery.isRetryGap)
        #expect(!recovery.retryDownSent)
    }

    @Test func inactiveSessionCancelsRecoveryActions() {
        var recovery = SoftwareFnTriggerRecoveryPolicy.begin(operationID: 1, at: 0)
        recovery.observeEcho(at: 0.02)
        #expect(SoftwareFnTriggerRecoveryPolicy.action(
            for: &recovery,
            now: 1,
            readerOpen: false,
            sessionActive: false
        ) == .none)
        #expect(!recovery.retryUsed)
    }

    @Test func shouldDeferNormalReleaseOnlyWhileGateWaiting() {
        let recovery = SoftwareFnTriggerRecoveryPolicy.begin(operationID: 1, at: 0)
        #expect(SoftwareFnTriggerRecoveryPolicy.shouldDeferNormalRelease(
            gateWaiting: true,
            recovery: recovery
        ))
        #expect(!SoftwareFnTriggerRecoveryPolicy.shouldDeferNormalRelease(
            gateWaiting: false,
            recovery: recovery
        ))
        #expect(!SoftwareFnTriggerRecoveryPolicy.shouldDeferNormalRelease(
            gateWaiting: true,
            recovery: nil
        ))
    }

    @Test func recoveryFunctionKeyEdgesRespectAccessibilityAndFlags() {
        var calls: [(code: CGKeyCode, isDown: Bool, flags: CGEventFlags)] = []
        let poster: KeyboardInjector.KeyStatePoster = { code, isDown, flags in
            calls.append((code, isDown, flags))
            return true
        }

        let downSubmitted = KeyboardInjector.postSoftwareFunctionKeyState(
            isPressed: true,
            accessibilityTrusted: { true },
            keyStatePoster: poster
        )
        let upSubmitted = KeyboardInjector.postSoftwareFunctionKeyState(
            isPressed: false,
            accessibilityTrusted: { true },
            keyStatePoster: poster
        )
        #expect(downSubmitted)
        #expect(upSubmitted)
        #expect(calls.count == 2)
        #expect(calls[0].code == VoiceKeyMode.function.keyCode)
        #expect(calls[0].isDown)
        #expect(calls[0].flags == VoiceKeyMode.function.eventFlags)
        #expect(calls[1].code == VoiceKeyMode.function.keyCode)
        #expect(!calls[1].isDown)
        #expect(calls[1].flags.isEmpty)

        var deniedPosts = 0
        let denied = KeyboardInjector.postSoftwareFunctionKeyState(
            isPressed: true,
            accessibilityTrusted: { false },
            keyStatePoster: { _, _, _ in
                deniedPosts += 1
                return true
            }
        )
        #expect(!denied)
        #expect(deniedPosts == 0)
    }

    @Test func firstPrefixIsDeliveredExactlyOnceAcrossRetryAndReaderOpen() {
        var gate = VoiceStartAudioGate()
        gate.begin(source: .xiaomiBluetooth, deviceUID: "test", now: 0)
        let first = Array(0..<240).map { Int16($0) }
        let second = Array(240..<480).map { Int16($0) }
        let firstAppend = gate.append(first, now: 0.01)
        let secondAppend = gate.append(second, now: 0.02)
        #expect(firstAppend == .buffered)
        #expect(secondAppend == .buffered)
        gate.extendWait(to: SoftwareFnTriggerRecoveryPolicy.extendedMaximumWait)

        var recovery = SoftwareFnTriggerRecoveryPolicy.begin(operationID: 1, at: 0)
        recovery.observeEcho(at: 0.03)
        #expect(SoftwareFnTriggerRecoveryPolicy.action(
            for: &recovery,
            now: 0.12,
            readerOpen: false,
            sessionActive: true
        ) == .beginRetry)
        #expect(SoftwareFnTriggerRecoveryPolicy.action(
            for: &recovery,
            now: 0.19,
            readerOpen: false,
            sessionActive: true
        ) == .sendRetryDown)
        #expect(gate.poll(now: 0.8, readerOpen: false) == nil)
        let release = gate.poll(now: 1.0, readerOpen: true)
        #expect(release?.reason == .readerOpened)
        #expect(release?.samples == first + second)
        #expect(release?.bufferedBatchCount == 2)
        let postReleaseAppend = gate.append([999], now: 1.01)
        #expect(postReleaseAppend == .passThrough)
    }

    @Test func gateExtendedWaitResetsForNextSession() {
        var gate = VoiceStartAudioGate(maximumWait: 0.5)
        gate.begin(source: .xiaomiBluetooth, deviceUID: "test", now: 0)
        #expect(gate.maximumWaitMilliseconds == 500)
        gate.extendWait(to: 1.2)
        #expect(gate.maximumWaitMilliseconds == 1200)
        let buffered = gate.append([1], now: 0.01)
        #expect(buffered == .buffered)
        #expect(gate.poll(now: 1.0, readerOpen: false) == nil)
        #expect(gate.poll(now: 1.21, readerOpen: false)?.reason == .timeout)

        gate.begin(source: .xiaomiBluetooth, deviceUID: "test", now: 2)
        #expect(gate.maximumWaitMilliseconds == 500)
        let nextBuffered = gate.append([2], now: 2.01)
        #expect(nextBuffered == .buffered)
        #expect(gate.poll(now: 2.5, readerOpen: false) == nil)
        #expect(gate.poll(now: 2.51, readerOpen: false)?.reason == .timeout)
    }

    @Test func sessionTapRecordsOnlySyntheticFnKeyDown() throws {
        var clock: TimeInterval = 10
        let suppressor = KeyboardEventSuppressor(
            hardwareModifierState: ShortcutHardwareModifierState(uptime: { clock }),
            uptime: { clock },
            logger: { _ in }
        )
        let source = try #require(CGEventSource(stateID: .privateState))
        let down = try #require(CGEvent(
            keyboardEventSource: source,
            virtualKey: FnKeyDiagnostics.functionKeyCode,
            keyDown: true
        ))
        down.type = .flagsChanged
        down.flags = [.maskSecondaryFn]
        down.setIntegerValueField(
            .eventSourceUserData,
            value: KeyboardInjector.syntheticEventMarker
        )
        #expect(!suppressor.handle(type: .flagsChanged, event: down))
        #expect(suppressor.latestSyntheticFunctionKeyDown(since: 9) == 10)
        #expect(suppressor.latestSyntheticFunctionKeyDown(since: 11) == nil)

        clock = 12
        let physical = try #require(CGEvent(
            keyboardEventSource: source,
            virtualKey: FnKeyDiagnostics.functionKeyCode,
            keyDown: false
        ))
        physical.type = .flagsChanged
        physical.flags = []
        #expect(!suppressor.handle(type: .flagsChanged, event: physical))
        #expect(suppressor.latestSyntheticFunctionKeyDown(since: 11) == nil)

        clock = 13
        let up = try #require(CGEvent(
            keyboardEventSource: source,
            virtualKey: FnKeyDiagnostics.functionKeyCode,
            keyDown: false
        ))
        up.type = .flagsChanged
        up.flags = []
        up.setIntegerValueField(
            .eventSourceUserData,
            value: KeyboardInjector.syntheticEventMarker
        )
        #expect(!suppressor.handle(type: .flagsChanged, event: up))
        #expect(suppressor.latestSyntheticFunctionKeyDown(since: 12) == nil)
    }
}
