import Foundation
import Testing
@testable import RemoteMic

/// Regression tests for voice-start latency and first-character integrity.
///
/// Xiaomi software-Fn voice start used to run the full HID settings
/// application (including HID monitor rebuild and Siri Remote restart),
/// Apple Remote started capture only after input-source preparation, and
/// virtual-audio delivery had no reader gate to preserve audio captured
/// before the voice tool opened its input.
@Suite("Voice start responsiveness")
struct VoiceStartResponsivenessTests {
    private static var source: String {
        get throws {
            let root = URL(fileURLWithPath: #filePath)
                .deletingLastPathComponent()
                .deletingLastPathComponent()
                .deletingLastPathComponent()
            return try String(
                contentsOf: root.appendingPathComponent("Sources/RemoteMic/BridgeAppModel.swift"),
                encoding: .utf8
            )
        }
    }

    @Test func xiaomiVoiceStartUsesLightweightHIDReadiness() throws {
        let source = try Self.source
        let start = try #require(source.range(of: "private func startBluetoothVoice("))
        let stop = try #require(source.range(
            of: "func bluetoothBridgeDidStopVoice",
            range: start.upperBound..<source.endIndex
        ))
        let startSource = source[start.lowerBound..<stop.lowerBound]

        // The software Fn hold path must not run the full applyHIDSettings path.
        #expect(!startSource.contains("settings.voiceFnTapModeEnabled || softwareFnHoldRequested"))
        #expect(startSource.contains("} else if softwareFnHoldRequested {"))
        #expect(startSource.contains("prepareSoftwareFnHoldVoiceStartReadiness()"))

        // No HID monitor rebuild or Siri Remote restart during Xiaomi voice start.
        #expect(!startSource.contains("startHIDMonitors("))
        #expect(!startSource.contains("siriRemoteFeature.restart("))
        #expect(!startSource.contains("siriRemoteFeature.setTouchEnabled("))
    }

    @Test func voiceStartReadinessRechecksMappingWithoutRewritingHealthyServices() throws {
        let source = try Self.source
        let readinessStart = try #require(
            source.range(of: "private func prepareSoftwareFnHoldVoiceStartReadiness(")
        )
        let readinessEnd = try #require(source.range(
            of: "private func startBluetoothVoice(",
            range: readinessStart.upperBound..<source.endIndex
        ))
        let readinessSource = source[readinessStart.lowerBound..<readinessEnd.lowerBound]

        #expect(readinessSource.contains("voiceFunctionMapper.ensureNeutralizedMapping()"))
        #expect(readinessSource.contains("remoteNativeKeyMapper.prepare()"))
        #expect(readinessSource.contains("hidEventSuppressor.start()"))
        #expect(readinessSource.contains("voiceFnTapSession.setEnabled(false)"))
        #expect(!readinessSource.contains("startHIDMonitors("))
        #expect(!readinessSource.contains("stopHIDMonitors("))
        #expect(!readinessSource.contains("siriRemoteFeature"))

        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let mapperSource = try String(
            contentsOf: root.appendingPathComponent("Sources/RemoteMic/RemoteVoiceFunctionMapper.swift"),
            encoding: .utf8
        )
        #expect(mapperSource.contains("func ensureNeutralizedMapping()"))
    }

    @Test func appleRemoteStartsCaptureBeforeInputSourcePreparation() throws {
        let source = try Self.source
        let start = try #require(source.range(of: "private func beginAppleRemoteVoice"))
        let stop = try #require(source.range(
            of: "private func endAppleRemoteVoice",
            range: start.upperBound..<source.endIndex
        ))
        let function = source[start.lowerBound..<stop.lowerBound]
        let singleDevice = try #require(function.range(of: "loggedAppleRemoteAudioDevice = false"))
        let tail = function[singleDevice.upperBound...]

        let capture = try #require(tail.range(of: "siriRemoteFeature.beginCapture()"))
        let prepare = try #require(tail.range(of: "updateVoiceKeyState("))
        #expect(capture.lowerBound < prepare.lowerBound)
    }

    @Test func appleStartupAudioIsBufferedUntilSessionStarts() throws {
        let source = try Self.source
        let receiveStart = try #require(source.range(of: "private func receiveAppleRemoteAudio("))
        let receiveEnd = try #require(source.range(
            of: "private func resetAppleRemoteState(",
            range: receiveStart.upperBound..<source.endIndex
        ))
        let receiveSource = source[receiveStart.lowerBound..<receiveEnd.lowerBound]

        #expect(!receiveSource.contains("if !pendingAppleRemoteVoiceStarts.isEmpty"))
        #expect(receiveSource.contains("pendingAppleRemoteVoiceAudio.appendIfWaiting(samples)"))
        #expect(receiveSource.contains("voiceStartAudioGate"))
    }

    @Test func virtualAudioUsesAdaptiveVoiceStartGateAndFlushesBeforeDrain() throws {
        let source = try Self.source
        #expect(source.contains("VoiceStartAudioGate"))
        #expect(source.contains("beginVoiceStartAudioGate("))
        #expect(source.contains(#"flushVoiceStartAudioGateForStop(reason: "apple_remote_voice_stop")"#))
        #expect(source.contains(#"flushVoiceStartAudioGateForStop(reason: "bluetooth_voice_stop")"#))

        let routeStart = try #require(source.range(of: "private func routeBluetoothVoiceSamples("))
        let routeEnd = try #require(source.range(
            of: "func bluetoothBridge(_ bridge: XiaomiBluetoothBridge, didUpdateBatteryLevel",
            range: routeStart.upperBound..<source.endIndex
        ))
        let routeSource = source[routeStart.lowerBound..<routeEnd.lowerBound]
        #expect(routeSource.contains("voiceStartAudioGate"))

        let appleStop = try #require(source.range(of: "siriRemoteFeature.stopCapture"))
        let appleStopTail = source[appleStop.upperBound...]
        let appleFlush = try #require(appleStopTail.range(
            of: #"flushVoiceStartAudioGateForStop(reason: "apple_remote_voice_stop")"#
        ))
        let appleDrain = try #require(appleStopTail.range(of: "audioOutput.endSessionAfterDraining("))
        #expect(appleFlush.lowerBound < appleDrain.lowerBound)

        let finishStart = try #require(source.range(of: "private func finishBluetoothVoice("))
        let finishEnd = try #require(source.range(
            of: "func bluetoothBridge(_ bridge: XiaomiBluetoothBridge, didDecode",
            range: finishStart.upperBound..<source.endIndex
        ))
        let finishSource = source[finishStart.lowerBound..<finishEnd.lowerBound]
        let finishFlush = try #require(finishSource.range(
            of: #"flushVoiceStartAudioGateForStop(reason: "bluetooth_voice_stop")"#
        ))
        let finishDrain = try #require(finishSource.range(of: "audioOutput.endSessionAfterDraining("))
        #expect(finishFlush.lowerBound < finishDrain.lowerBound)
    }

    @Test func gateBuffersInOrderAndFlushesImmediatelyWhenReaderOpens() {
        var gate = VoiceStartAudioGate()
        gate.begin(source: .appleRemote, deviceUID: "MiRemoteV2ch_UID", now: 100)
        #expect(gate.append([1, 2], now: 100) == .buffered)
        #expect(gate.append([3, 4], now: 100.12) == .buffered)
        #expect(gate.bufferedSampleCount == 4)
        #expect(gate.bufferedBatchCount == 2)
        #expect(gate.poll(now: 100.2, readerOpen: false) == nil)
        let release = gate.poll(now: 100.24, readerOpen: true)
        #expect(release?.samples == [1, 2, 3, 4])
        #expect(release?.bufferedBatchCount == 2)
        #expect(release?.reason == .readerOpened)
        #expect(gate.isReleased)
        #expect(gate.append([5], now: 100.3) == .passThrough)
        #expect(gate.poll(now: 100.4, readerOpen: false) == nil)
    }

    @Test func gateReleasesBeforeFirstSampleWhenReaderAlreadyOpen() {
        var gate = VoiceStartAudioGate()
        gate.begin(source: .xiaomiBluetooth, deviceUID: "MiRemoteV2ch_UID", now: 10)
        #expect(gate.poll(now: 10.04, readerOpen: false) == nil)
        let preopen = gate.poll(now: 10.08, readerOpen: true)
        #expect(preopen?.samples.isEmpty == true)
        #expect(preopen?.reason == .readerOpened)
        #expect(preopen?.source == .xiaomiBluetooth)
        #expect(gate.append([7, 8], now: 10.1) == .passThrough)
    }

    @Test func gateTimeoutStartsAtFirstSampleAndPreservesOrder() {
        var gate = VoiceStartAudioGate(maximumWait: 0.5)
        gate.begin(source: .appleRemote, deviceUID: "MiRemoteV2ch_UID", now: 0)
        #expect(gate.poll(now: 0.49, readerOpen: false) == nil)
        #expect(gate.append([1], now: 0.4) == .buffered)
        #expect(gate.poll(now: 0.89, readerOpen: false) == nil)
        let timeout = gate.poll(now: 0.9, readerOpen: false)
        #expect(timeout?.samples == [1])
        #expect(timeout?.reason == .timeout)
        #expect(gate.append([2], now: 0.91) == .passThrough)
    }

    @Test func gateTimeoutReleasesBufferedAndCurrentTogetherOnAppend() {
        var gate = VoiceStartAudioGate(maximumWait: 0.5)
        gate.begin(source: .xiaomiBluetooth, deviceUID: "MiRemoteV2ch_UID", now: 0)
        #expect(gate.append([1, 2], now: 1.0) == .buffered)
        let outcome = gate.append([3, 4], now: 1.5)
        guard case .release(let release) = outcome else {
            Issue.record("expected timeout release")
            return
        }
        #expect(release.samples == [1, 2, 3, 4])
        #expect(release.reason == .timeout)
        #expect(release.bufferedBatchCount == 2)
        #expect(gate.isReleased)
    }

    @Test func gateStopFlushPreservesBufferedAudioAndLetsTailThrough() {
        var gate = VoiceStartAudioGate()
        gate.begin(source: .appleRemote, deviceUID: "MiRemoteV2ch_UID", now: 0)
        #expect(gate.append([9, 8], now: 0.01) == .buffered)
        let release = gate.flushForStop(reason: .stopped, now: 0.05)
        #expect(release?.samples == [9, 8])
        #expect(release?.reason == .stopped)
        #expect(gate.flushForStop(reason: .stopped, now: 0.06) == nil)
        #expect(gate.append([7], now: 0.07) == .passThrough)
    }

    @Test func gateOverflowFlushesInsteadOfDroppingMiddleSamples() {
        var gate = VoiceStartAudioGate(maximumWait: 0.5, maximumSampleCount: 4)
        gate.begin(source: .xiaomiBluetooth, deviceUID: "MiRemoteV2ch_UID", now: 0)
        #expect(gate.append([1, 2, 3], now: 0.01) == .buffered)
        let outcome = gate.append([4, 5], now: 0.02)
        guard case .release(let release) = outcome else {
            Issue.record("expected overflow release")
            return
        }
        #expect(release.samples == [1, 2, 3, 4, 5])
        #expect(release.reason == .bufferOverflow)
        #expect(gate.isReleased)
    }

    @Test func gateCancelDropsBufferAndIgnoresStalePoll() {
        var gate = VoiceStartAudioGate()
        gate.begin(source: .appleRemote, deviceUID: "MiRemoteV2ch_UID", now: 0)
        #expect(gate.append([1, 2], now: 0.01) == .buffered)
        gate.cancel()
        #expect(!gate.isWaiting)
        #expect(gate.bufferedSampleCount == 0)
        #expect(gate.poll(now: 0.02, readerOpen: true) == nil)
        #expect(gate.append([3], now: 0.03) == .passThrough)

        gate.begin(source: .xiaomiBluetooth, deviceUID: "MiRemoteV2ch_UID", now: 0.04)
        #expect(gate.isWaiting)
        #expect(gate.bufferedSampleCount == 0)
    }

    @Test func gateDefaultsCoverMeasuredInputOpenWindowWithoutBlockingLong() {
        #expect(VoiceStartAudioGatePolicy.maximumWait >= 0.7)
        #expect(VoiceStartAudioGatePolicy.maximumWait <= 1.5)
        #expect(VoiceStartAudioGatePolicy.pollInterval > 0)
        #expect(VoiceStartAudioGatePolicy.pollInterval <= 0.05)
    }

    @Test func readerPolicyMatchesOnlyRunningInputProcessesOnTargetDevice() {
        let target = "MiRemoteV2ch_UID"
        let processes = [
            VoiceStartAudioProcess(processID: 1, isRunningInput: false, inputDeviceUIDs: [target]),
            VoiceStartAudioProcess(processID: 2, isRunningInput: true, inputDeviceUIDs: ["OtherDevice"]),
            VoiceStartAudioProcess(processID: 3, isRunningInput: true, inputDeviceUIDs: [target]),
        ]
        #expect(VoiceStartAudioReaderPolicy.hasReader(deviceUID: target, processes: processes))
        #expect(!VoiceStartAudioReaderPolicy.hasReader(
            deviceUID: "BlackHole2ch_UID",
            processes: processes
        ))
        #expect(!VoiceStartAudioReaderPolicy.hasReader(deviceUID: "", processes: processes))
    }
}
