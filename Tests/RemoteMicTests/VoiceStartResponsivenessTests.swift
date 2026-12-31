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
        #expect(startSource.contains("} else if fnRoute == .software {"))
        let readiness = try #require(startSource.range(of: "prepareSoftwareFnHoldVoiceStartReadiness()"))
        let accepted = try #require(startSource.range(of: "bluetoothVoiceActive = true"))
        #expect(readiness.lowerBound < accepted.lowerBound)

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

        #expect(readinessSource.contains("voiceFunctionMapper.ensureNeutralizedMapping(allowRepair: false)"))
        #expect(!readinessSource.contains("remoteNativeKeyMapper.prepare("))
        #expect(!readinessSource.contains("applyVoiceFunctionMapping("))
        #expect(readinessSource.contains("xiaomiRuntimeRepairPending = true"))
        #expect(readinessSource.contains("hidEventSuppressor.start()"))
        #expect(readinessSource.contains("voiceFnTapSession.setEnabled(false)"))
        #expect(readinessSource.contains("SoftwareFnHoldVoiceStartReadinessPolicy.canReuseHealthyRuntime("))
        #expect(readinessSource.contains("completeHIDMappingRecoveryIfNeeded()"))
        #expect(readinessSource.contains("refreshVoiceKeyCompatibilityWarning()"))
        #expect(readinessSource.contains("reason=event_tap_unavailable"))
        #expect(readinessSource.contains("verify_ms=\\(verifyMilliseconds)"))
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
        #expect(mapperSource.contains("func ensureNeutralizedMapping(allowRepair: Bool"))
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
        #expect(function.contains("appleVoiceStartAudioGate.gate.startRecording()"))
        #expect(function.contains(
            "beginVoiceStartAudioGate(source: .appleRemote, operationID: operationID)"
        ))
        #expect(function.contains("if captureStarted { siriRemoteFeature.stopCapture(completion: {}) }"))
        #expect(function.contains("cancelVoiceStartAudioGate(source: .appleRemote, reason: \"audio_output_unavailable\")"))
        #expect(function.contains("cancelVoiceStartAudioGate(source: .appleRemote, reason: \"voice_key_press_failed\")"))
        let pending = try #require(function.range(of: "pendingAppleRemoteVoiceStarts.insert(device)"))
        #expect(pending.lowerBound < capture.lowerBound)
        #expect(function.contains("appleRemoteVoiceCapturePending = true"))
        let completion = try #require(function.range(of: "guard activeAppleRemoteVoiceOperationID == operationID"))
        let poll = try #require(function.range(of: "startVoiceStartAudioGatePolling(source: .appleRemote)"))
        let record = try #require(function.range(of: "recordAppleRemoteVoiceSamples(prefix,"))
        let stopPending = try #require(function.range(of: "if stopRequested"))
        #expect(prepare.lowerBound < completion.lowerBound && completion.lowerBound < poll.lowerBound)
        #expect(record.lowerBound < poll.lowerBound && poll.lowerBound < stopPending.lowerBound)
    }

    @Test func appleStartupAudioIsBufferedUntilSessionStarts() throws {
        let source = try Self.source
        let receiveStart = try #require(source.range(of: "private func receiveAppleRemoteAudio("))
        let receiveEnd = try #require(source.range(
            of: "private func deliverAppleRemoteVoiceSamples(",
            range: receiveStart.upperBound..<source.endIndex
        ))
        let receiveSource = source[receiveStart.lowerBound..<receiveEnd.lowerBound]

        #expect(!receiveSource.contains("if !pendingAppleRemoteVoiceStarts.isEmpty"))
        #expect(receiveSource.contains("gateRuntime.gate.configurationOverflow"))
        #expect(receiveSource.contains("appleVoiceStartAudioGate"))
        let record = try #require(receiveSource.range(of: "recordAppleRemoteVoiceSamples(samples,"))
        let gate = try #require(receiveSource.range(of: "gateRuntime.gate.append("))
        #expect(record.lowerBound < gate.lowerBound)

        let deliverEnd = try #require(source.range(
            of: "private func resetAppleRemoteState(",
            range: receiveEnd.upperBound..<source.endIndex
        ))
        let deliverSource = source[receiveEnd.lowerBound..<deliverEnd.lowerBound]
        #expect(!deliverSource.contains("recordingAssetCoordinator.append"))
        #expect(deliverSource.contains("voice_start_gate phase=flushed"))
    }

    @Test func xiaomiStartArmsGateBeforeKeyPreparationAndPollsAfterSessionStart() throws {
        let source = try Self.source
        let start = try #require(source.range(of: "private func startBluetoothVoice("))
        let end = try #require(source.range(
            of: "func bluetoothBridgeDidStopVoice",
            range: start.upperBound..<source.endIndex
        ))
        let startSource = source[start.lowerBound..<end.lowerBound]

        let gateBegin = try #require(startSource.range(
            of: "beginVoiceStartAudioGate(source: .xiaomiBluetooth"
        ))
        let update = try #require(startSource.range(
            of: "guard updateVoiceKeyState(",
            range: gateBegin.upperBound..<startSource.endIndex
        ))
        #expect(gateBegin.lowerBound < update.lowerBound)

        let failureCancel = try #require(startSource.range(
            of: "cancelVoiceStartAudioGate(source: .xiaomiBluetooth, reason: publicReason)",
            range: update.upperBound..<startSource.endIndex
        ))
        let inactive = try #require(startSource.range(
            of: "bluetoothVoiceActive = false",
            range: update.upperBound..<startSource.endIndex
        ))
        #expect(failureCancel.lowerBound < inactive.lowerBound)

        let sessionStart = try #require(startSource.range(
            of: "beginVoiceSessionIfNeeded(audioDiagnosticOperationID: diagnostic.operationID)"
        ))
        let pollStart = try #require(startSource.range(
            of: "startVoiceStartAudioGatePolling(source: .xiaomiBluetooth)",
            range: sessionStart.upperBound..<startSource.endIndex
        ))
        #expect(sessionStart.lowerBound < pollStart.lowerBound)

        let configurationPoll = try #require(startSource.range(
            of: "self.startVoiceStartAudioGatePolling(source: .xiaomiBluetooth)",
            range: pollStart.upperBound..<startSource.endIndex
        ))
        let configurationRoute = try #require(startSource.range(
            of: "self.routeBluetoothVoiceSamples(",
            range: configurationPoll.upperBound..<startSource.endIndex
        ))
        #expect(configurationPoll.lowerBound < configurationRoute.lowerBound)
        #expect(startSource.contains("if outputReadyAtStart {\n            startVoiceStartAudioGatePolling"))
        #expect(source.contains("startsObserving: false"))
        #expect(source.contains("recordBluetoothVoiceSamples(prefix, handledByFnTapMode: false)"))
        #expect(source.contains("runtime.gate.startObserving(now: ProcessInfo.processInfo.systemUptime)"))
    }

    @Test func xiaomiStopFlushesGateBeforeTailSnapshotAndDrain() throws {
        let source = try Self.source
        let finishStart = try #require(source.range(of: "private func finishBluetoothVoice("))
        let finishEnd = try #require(source.range(
            of: "func bluetoothBridge(_ bridge: XiaomiBluetoothBridge, didDecode",
            range: finishStart.upperBound..<source.endIndex
        ))
        let finishSource = source[finishStart.lowerBound..<finishEnd.lowerBound]
        let flush = try #require(finishSource.range(
            of: #"flushVoiceStartAudioGateForStop(source: .xiaomiBluetooth, reason: "bluetooth_voice_stop")"#
        ))
        let tail = try #require(finishSource.range(of: "bluetoothVoiceTailDiagnostics.snapshot("))
        let drain = try #require(finishSource.range(of: "audioOutput.endSessionAfterDraining("))
        #expect(flush.lowerBound < tail.lowerBound)
        #expect(tail.lowerBound < drain.lowerBound)
    }

    @Test func xiaomiSoftwareFnRecoveryDefersReleaseUntilPrefixIsDelivered() throws {
        let source = try Self.source
        let finishStart = try #require(source.range(of: "private func finishBluetoothVoice("))
        let finishEnd = try #require(source.range(
            of: "func bluetoothBridge(_ bridge: XiaomiBluetoothBridge, didDecode",
            range: finishStart.upperBound..<source.endIndex
        ))
        let finishSource = source[finishStart.lowerBound..<finishEnd.lowerBound]
        let deferral = try #require(finishSource.range(
            of: "SoftwareFnTriggerRecoveryPolicy.shouldDeferNormalRelease("
        ))
        let flush = try #require(finishSource.range(
            of: #"flushVoiceStartAudioGateForStop(source: .xiaomiBluetooth, reason: "bluetooth_voice_stop")"#
        ))
        let drain = try #require(finishSource.range(of: "audioOutput.endSessionAfterDraining("))
        #expect(deferral.lowerBound < flush.lowerBound)
        #expect(flush.lowerBound < drain.lowerBound)
        #expect(finishSource.contains("deferredBluetoothVoiceStopBridge"))
        #expect(finishSource.contains("VOICE KEY fn_trigger_retry phase=scheduled"))
        #expect(finishSource.contains("isCompletingDeferredBluetoothVoiceStop"))

        let pollStart = try #require(source.range(of: "private func pollVoiceStartAudioGate("))
        let pollEnd = try #require(source.range(
            of: "private func advanceSoftwareFnTriggerRecovery(",
            range: pollStart.upperBound..<source.endIndex
        ))
        let pollSource = source[pollStart.lowerBound..<pollEnd.lowerBound]
        #expect(pollSource.contains("advanceSoftwareFnTriggerRecovery("))

        let deliverStart = try #require(source.range(
            of: "private func deliverVoiceStartAudioGateRelease("
        ))
        let deliverEnd = try #require(source.range(
            of: "private func flushVoiceStartAudioGateForStop(",
            range: deliverStart.upperBound..<source.endIndex
        ))
        let deliverSource = source[deliverStart.lowerBound..<deliverEnd.lowerBound]
        #expect(deliverSource.contains("finishSoftwareFnTriggerRecoveryAfterGateRelease("))
        #expect(deliverSource.contains("completeDeferredBluetoothVoiceStopIfNeeded("))
        #expect(deliverSource.contains("buffered_prefix_samples="))
        #expect(deliverSource.contains("undelivered_prefix_samples="))
        let xiaomiDelivery = try #require(deliverSource.range(
            of: "identifier: activeBluetoothVoiceDeviceIdentifier"
        ))
        let releaseLog = try #require(deliverSource.range(
            of: "AppLogger.shared.write(releaseLog)",
            range: xiaomiDelivery.upperBound..<deliverSource.endIndex
        ))
        let recoveryCompletion = try #require(deliverSource.range(
            of: "finishSoftwareFnTriggerRecoveryAfterGateRelease(",
            range: releaseLog.upperBound..<deliverSource.endIndex
        ))
        let deferredCompletion = try #require(deliverSource.range(
            of: "completeDeferredBluetoothVoiceStopIfNeeded()",
            range: recoveryCompletion.upperBound..<deliverSource.endIndex
        ))
        #expect(xiaomiDelivery.lowerBound < releaseLog.lowerBound)
        #expect(releaseLog.lowerBound < recoveryCompletion.lowerBound)
        #expect(recoveryCompletion.lowerBound < deferredCompletion.lowerBound)
        #expect(deliverSource.contains(
            #"prefix_preserved=\(prefixPreserved ? "true" : "false")"#
        ))
        #expect(deliverSource.contains(
            #"prefix_enqueued=\(deliveryAccepted ? "true" : "false")"#
        ))
        #expect(deliverSource.contains("target_delivery=unknown"))
        #expect(deliverSource.contains("target_response=unknown"))

        let flushStart = try #require(source.range(
            of: "private func flushVoiceStartAudioGateForStop("
        ))
        let cancelStart = try #require(source.range(
            of: "private func cancelVoiceStartAudioGate(",
            range: flushStart.upperBound..<source.endIndex
        ))
        let flushSource = source[flushStart.lowerBound..<cancelStart.lowerBound]
        let emptyFlushGuard = try #require(flushSource.range(of: "guard let release else"))
        let emptyFlushRecovery = try #require(flushSource.range(
            of: "if source == .xiaomiBluetooth, let recovery = softwareFnTriggerRecovery",
            range: emptyFlushGuard.upperBound..<flushSource.endIndex
        ))
        #expect(emptyFlushGuard.lowerBound < emptyFlushRecovery.lowerBound)
        #expect(flushSource.contains("softwareFnTriggerRecovery = nil"))
        #expect(flushSource.contains("VOICE KEY fn_trigger_retry phase=cancelled"))
        #expect(flushSource.contains("target_delivery=unknown target_response=unknown"))

        let stopGuardStart = try #require(source.range(of: "func bluetoothBridgeDidStopVoice"))
        let stopGuardEnd = try #require(source.range(
            of: "private func finishBluetoothVoice(",
            range: stopGuardStart.upperBound..<source.endIndex
        ))
        let stopGuardSource = source[stopGuardStart.lowerBound..<stopGuardEnd.lowerBound]
        let queuedStop = try #require(stopGuardSource.range(
            of: "bluetoothVoiceStartupQueue.stop("
        ))
        let deferredStop = try #require(stopGuardSource.range(
            of: "if deferredBluetoothVoiceStopBridge != nil"
        ))
        #expect(queuedStop.lowerBound < deferredStop.lowerBound)

        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let injector = try String(
            contentsOf: root.appendingPathComponent("Sources/RemoteMic/KeyboardInjector.swift"),
            encoding: .utf8
        )
        let suppressor = try String(
            contentsOf: root.appendingPathComponent("Sources/RemoteMic/KeyboardEventSuppressor.swift"),
            encoding: .utf8
        )
        #expect(injector.contains("postSoftwareFunctionKeyState("))
        #expect(suppressor.contains("latestSyntheticFunctionKeyDown("))
        #expect(suppressor.contains("isSyntheticFunctionKeyDown("))
        #expect(source.contains("fn_trigger_ack phase=echo_observed"))
        #expect(source.contains("fn_trigger_retry phase=started"))
        #expect(source.contains("fn_trigger_retry phase=exhausted"))
    }

    @Test func bluetoothRecordingPrecedesReaderWaitAndPollingStopsOnCancel() throws {
        let source = try Self.source
        let routeStart = try #require(source.range(of: "private func routeBluetoothVoiceSamples("))
        let deliverStart = try #require(source.range(
            of: "private func deliverBluetoothVoiceSamples(",
            range: routeStart.upperBound..<source.endIndex
        ))
        let routeSource = source[routeStart.lowerBound..<deliverStart.lowerBound]
        let record = try #require(routeSource.range(of: "recordBluetoothVoiceSamples(samples,"))
        let gate = try #require(routeSource.range(of: "gateRuntime.gate.append("))
        #expect(record.lowerBound < gate.lowerBound)
        #expect(routeSource.contains("recordingAssetCoordinator.append(samples: samples)"))
        #expect(routeSource.contains("bluetoothVoiceTailDiagnostics.append"))
        let poll = try #require(source.range(of: "private func pollVoiceStartAudioGate("))
        let timer = source[poll.upperBound...]
        let deadline = try #require(timer.range(of: "runtime.gate.poll("))
        let probe = try #require(timer.range(of: "guard !runtime.readerQueryInFlight"))
        #expect(deadline.lowerBound < probe.lowerBound)
        #expect(timer.contains("deviceUID == self.currentVirtualAudioInputDeviceUID"))

        let deliverEnd = try #require(source.range(
            of: "func bluetoothBridge(_ bridge: XiaomiBluetoothBridge, didUpdateBatteryLevel",
            range: deliverStart.upperBound..<source.endIndex
        ))
        let deliverSource = source[deliverStart.lowerBound..<deliverEnd.lowerBound]
        #expect(!deliverSource.contains("recordingAssetCoordinator.append"))
        #expect(deliverSource.contains("voice_start_gate phase=flushed"))

        #expect(source.contains(#"cancelAllVoiceStartAudioGates(reason: "app_stop")"#))
        #expect(source.contains("runtime.pollGeneration &+= 1"))
        #expect(source.contains("runtime.pollTimer?.cancel()"))
        #expect(source.contains("VoiceStartVirtualAudioReader.probeReader(deviceUID: deviceUID)"))
        #expect(source.contains("operation_id=\\(runtime.operationID)"))
    }

    @Test func xiaomiUnconfirmedSoftwarePressCannotRewriteLiveFn() throws {
        let source = try Self.source
        let start = try #require(source.range(of: "private func startBluetoothVoice("))
        let stop = try #require(source.range(
            of: "func bluetoothBridgeDidStopVoice",
            range: start.upperBound..<source.endIndex
        ))
        let startSource = source[start.lowerBound..<stop.lowerBound]
        let holdBranch = try #require(startSource.range(of: "} else if fnRoute == .software {"))
        let failureCheck = try #require(startSource.range(
            of: "if let failure = Self.bluetoothVoiceStartFailure(",
            range: holdBranch.upperBound..<startSource.endIndex
        ))
        let holdSource = startSource[holdBranch.lowerBound..<failureCheck.lowerBound]
        #expect(holdSource.contains("if !prepareSoftwareFnHoldVoiceStartReadiness()"))
        #expect(!holdSource.contains("applyHIDSettings("))
        #expect(holdSource.contains("rejectUnconfirmedXiaomiVoice("))

        let helperStart = try #require(source.range(of: "private func rejectUnconfirmedXiaomiVoice("))
        let helperEnd = try #require(source.range(
            of: "private func prepareSoftwareFnHoldVoiceStartReadiness(",
            range: helperStart.upperBound..<source.endIndex
        ))
        let helperSource = source[helperStart.lowerBound..<helperEnd.lowerBound]
        #expect(helperSource.contains("fn_mapping_unconfirmed"))
        #expect(helperSource.contains("rejectBluetoothVoice("))
        #expect(helperSource.contains("resumeXiaomiFnRouteIfNeeded()"))
    }

    @Test func xiaomiRouteLogsExposeCauseBusyRepairAndReplay() throws {
        let source = try Self.source
        let pressStart = try #require(source.range(of: "func bluetoothBridgeDidStartVoice("))
        let pressEnd = try #require(source.range(of: "private func rejectBluetoothVoice(", range: pressStart.upperBound..<source.endIndex))
        let pressSource = source[pressStart.lowerBound..<pressEnd.lowerBound]
        #expect(pressSource.contains("route=\\(fnRoute.rawValue) cause=\\(routeCause)"))
        #expect(pressSource.contains("target_match=\\(routeTargetMatch)"))
        #expect(pressSource.contains("pending_target=\\(routePendingTarget)"))
        #expect(pressSource.contains("neutralized=\\(routeNeutralized)"))
        #expect(pressSource.contains("native_readback=\\(routeNativeReadback)"))
        #expect(pressSource.contains("services_verified=\\(routeServicesVerified)"))
        #expect(pressSource.contains("verify_ms=\\(routeVerifyMilliseconds)"))
        #expect(pressSource.contains("mapping_applied=\\(voiceFunctionMapper.isApplied)"))
        #expect(pressSource.contains("fn_route=\\(fnRoute?.rawValue ?? \"none\")"))

        let helperStart = try #require(source.range(of: "private func rejectUnconfirmedXiaomiVoice("))
        let helperEnd = try #require(source.range(of: "/// Lightweight readiness", range: helperStart.upperBound..<source.endIndex))
        let helperSource = source[helperStart.lowerBound..<helperEnd.lowerBound]
        #expect(helperSource.contains("xiaomiRepairOriginOperationID = diagnostic.operationID"))
        #expect(helperSource.contains("cause=\\(resolvedCause)"))
        #expect(helperSource.contains("mapping_operation_id=\\(voiceFunctionMapper.mappingOperationID)"))

        let refreshStart = try #require(source.range(of: "private func refreshXiaomiFnRoute("))
        let refreshEnd = try #require(source.range(of: "private func resumeXiaomiFnRouteIfNeeded(", range: refreshStart.upperBound..<source.endIndex))
        let refreshSource = source[refreshStart.lowerBound..<refreshEnd.lowerBound]
        #expect(source.contains("private var xiaomiMappingBusyReason: String?"))
        #expect(refreshSource.contains("busy_reason=\\(busyReason)"))
        #expect(refreshSource.contains("phase=repair result=started"))
        #expect(refreshSource.contains("allow_mode_fallback=\\(allowVoiceKeyModeFallback)"))
        #expect(refreshSource.contains("restart_siri=\\(restartSiriRemote)"))
        #expect(refreshSource.contains("phase=repair result=\\(mappingReady ? \"completed\" : \"incomplete\")"))
        #expect(refreshSource.contains("mapping_ready=\\(mappingReady)"))
        #expect(refreshSource.contains("result=exhausted reason=mapping_unconfirmed"))
        #expect(refreshSource.contains("xiaomiRuntimeRepairPending = true"))
        let repairStart = try #require(refreshSource.range(of: "if xiaomiRuntimeRepairPending {"))
        let repairEnd = try #require(refreshSource.range(
            of: "guard appliedHIDPermissionSnapshot",
            range: repairStart.upperBound..<refreshSource.endIndex
        ))
        let repairSource = refreshSource[repairStart.lowerBound..<repairEnd.lowerBound]
        #expect(repairSource.contains("phase=repair result=deferred"))
        #expect(repairSource.contains("xiaomiRouteRefreshPending = true"))

        let start = try #require(source.range(of: "private func startBluetoothVoice("))
        let stop = try #require(source.range(of: "func bluetoothBridgeDidStopVoice", range: start.upperBound..<source.endIndex))
        let startSource = source[start.lowerBound..<stop.lowerBound]
        let acceptedGuard = try #require(startSource.range(
            of: "guard activeBluetoothVoiceDiagnostic === diagnostic"
        ))
        let startedLog = try #require(startSource.range(of: "phase=started"))
        #expect(acceptedGuard.lowerBound < startedLog.lowerBound)
        #expect(startSource.contains("replay=\\(replay)"))
        #expect(startSource.contains("released=\\(replayReleasedVoiceKey)"))

        let replayStart = try #require(source.range(of: "private func replayQueuedBluetoothVoice("))
        let replayEnd = try #require(source.range(of: "private func cancelQueuedBluetoothVoice(", range: replayStart.upperBound..<source.endIndex))
        let replaySource = source[replayStart.lowerBound..<replayEnd.lowerBound]
        #expect(replaySource.contains("replay: true"))
    }

    @Test func xiaomiNativePressRequiresVerifiedMappingAndStableTarget() throws {
        let source = try Self.source
        let pressStart = try #require(source.range(of: "func bluetoothBridgeDidStartVoice("))
        let pressEnd = try #require(source.range(
            of: "private func rejectBluetoothVoice(",
            range: pressStart.upperBound..<source.endIndex
        ))
        let pressSource = source[pressStart.lowerBound..<pressEnd.lowerBound]
        #expect(pressSource.contains("voiceFunctionMapper.verify(expectedNeutralized: false)"))
        #expect(pressSource.contains("verification.isHealthy"))
        #expect(pressSource.contains("XiaomiFnRoute.preferred(current: current, target: target) == .native"))
        #expect(pressSource.contains("if fnRoute == .unconfirmed"))
        let rejection = try #require(pressSource.range(of: "if fnRoute == .unconfirmed"))
        let queue = try #require(pressSource.range(of: "pendingBluetoothVoiceStopReason != nil"))
        #expect(rejection.lowerBound < queue.lowerBound)
    }

    @Test func appleRapidRepressKeepsGateAndBridgeDisconnectCancelsXiaomiGate() throws {
        let source = try Self.source

        let appleStart = try #require(source.range(of: "private func beginAppleRemoteVoice"))
        let appleStop = try #require(source.range(
            of: "private func endAppleRemoteVoice",
            range: appleStart.upperBound..<source.endIndex
        ))
        let appleSource = source[appleStart.lowerBound..<appleStop.lowerBound]
        let stoppingStart = try #require(appleSource.range(of: "if appleRemoteVoiceStopping {"))
        let stoppingEnd = try #require(appleSource.range(
            of: "guard appleRemoteVoiceDevices.count == 1",
            range: stoppingStart.upperBound..<appleSource.endIndex
        ))
        let stoppingSource = appleSource[stoppingStart.lowerBound..<stoppingEnd.lowerBound]
        #expect(stoppingSource.components(separatedBy: "result=continued_session").count - 1 == 2)
        #expect(!stoppingSource.contains("beginVoiceStartAudioGate("))
        #expect(!stoppingSource.contains("startVoiceStartAudioGatePolling("))
        #expect(stoppingSource.contains("appleVoiceStartAudioGate.gate.isReleased"))
        #expect(!stoppingSource.contains("pendingAppleRemoteVoiceAudio.begin()"))
        #expect(appleSource.contains("if pendingAppleRemoteVoiceStarts.contains(device) {\n            pendingAppleRemoteVoiceStopRequested = false"))

        let disconnectStart = try #require(source.range(of: "let voiceWasActive = identifier.map"))
        let disconnectEnd = try #require(source.range(
            of: "if longRecordingRequested, voiceWasActive",
            range: disconnectStart.upperBound..<source.endIndex
        ))
        let disconnectSource = source[disconnectStart.lowerBound..<disconnectEnd.lowerBound]
        #expect(disconnectSource.contains(
            "cancelVoiceStartAudioGate(source: .xiaomiBluetooth, reason: \"device_disconnected\")"
        ))
        #expect(disconnectSource.contains("cancelPendingBluetoothVoiceAudio(reason: \"device_disconnected\")"))
    }

    @Test func xiaomiFnTapModeSkipsAdaptiveGateAndRunsKeepIndependentRuntimes() throws {
        let source = try Self.source
        let start = try #require(source.range(of: "private func startBluetoothVoice("))
        let stop = try #require(source.range(
            of: "func bluetoothBridgeDidStopVoice",
            range: start.upperBound..<source.endIndex
        ))
        let startSource = source[start.lowerBound..<stop.lowerBound]
        #expect(startSource.contains("if settings.voiceFnTapModeEnabled {"))
        #expect(startSource.contains(
            "cancelVoiceStartAudioGate(source: .xiaomiBluetooth, reason: \"fn_tap_mode\")"
        ))

        let routeStart = try #require(source.range(of: "private func routeBluetoothVoiceSamples("))
        let routeEnd = try #require(source.range(
            of: "private func deliverBluetoothVoiceSamples(",
            range: routeStart.upperBound..<source.endIndex
        ))
        let routeSource = source[routeStart.lowerBound..<routeEnd.lowerBound]
        #expect(!routeSource.contains("settings.voiceFnTapModeEnabled"))
        let tap = try #require(routeSource.range(of: "if handledByFnTapMode {"))
        let gate = try #require(routeSource.range(of: "if gateRuntime.gate.isWaiting {"))
        #expect(tap.lowerBound < gate.lowerBound)

        #expect(source.contains(
            "private let appleVoiceStartAudioGate = VoiceStartAudioGateRuntime()"
        ))
        #expect(source.contains(
            "private let bluetoothVoiceStartAudioGate = VoiceStartAudioGateRuntime()"
        ))
        #expect(source.contains("case .appleRemote: return appleVoiceStartAudioGate"))
        #expect(source.contains("case .xiaomiBluetooth: return bluetoothVoiceStartAudioGate"))
    }

    @Test func softwareFnHoldReadinessPolicyFallsBackUnlessRuntimeIsFullyHealthy() {
        let granted = HIDPermissionSnapshot(
            inputMonitoringGranted: true,
            accessibilityGranted: true
        )
        #expect(SoftwareFnHoldVoiceStartReadinessPolicy.canReuseHealthyRuntime(
            customMappingEnabled: true,
            permission: granted,
            requiresCleanupBeforeMapping: false,
            hasDiscoveryMonitor: true,
            allProfileMonitorsPresent: true
        ))
        #expect(!SoftwareFnHoldVoiceStartReadinessPolicy.canReuseHealthyRuntime(
            customMappingEnabled: false,
            permission: granted,
            requiresCleanupBeforeMapping: false,
            hasDiscoveryMonitor: true,
            allProfileMonitorsPresent: true
        ))
        #expect(!SoftwareFnHoldVoiceStartReadinessPolicy.canReuseHealthyRuntime(
            customMappingEnabled: true,
            permission: HIDPermissionSnapshot(
                inputMonitoringGranted: true,
                accessibilityGranted: false
            ),
            requiresCleanupBeforeMapping: false,
            hasDiscoveryMonitor: true,
            allProfileMonitorsPresent: true
        ))
        #expect(!SoftwareFnHoldVoiceStartReadinessPolicy.canReuseHealthyRuntime(
            customMappingEnabled: true,
            permission: HIDPermissionSnapshot(
                inputMonitoringGranted: false,
                accessibilityGranted: true
            ),
            requiresCleanupBeforeMapping: false,
            hasDiscoveryMonitor: true,
            allProfileMonitorsPresent: true
        ))
        #expect(!SoftwareFnHoldVoiceStartReadinessPolicy.canReuseHealthyRuntime(
            customMappingEnabled: true,
            permission: granted,
            requiresCleanupBeforeMapping: true,
            hasDiscoveryMonitor: true,
            allProfileMonitorsPresent: true
        ))
        #expect(!SoftwareFnHoldVoiceStartReadinessPolicy.canReuseHealthyRuntime(
            customMappingEnabled: true,
            permission: granted,
            requiresCleanupBeforeMapping: false,
            hasDiscoveryMonitor: false,
            allProfileMonitorsPresent: true
        ))
        #expect(!SoftwareFnHoldVoiceStartReadinessPolicy.canReuseHealthyRuntime(
            customMappingEnabled: true,
            permission: granted,
            requiresCleanupBeforeMapping: false,
            hasDiscoveryMonitor: true,
            allProfileMonitorsPresent: false
        ))
    }

    @Test func virtualAudioUsesAdaptiveVoiceStartGateAndFlushesBeforeDrain() throws {
        let source = try Self.source
        #expect(source.contains("VoiceStartAudioGate"))
        #expect(source.contains("beginVoiceStartAudioGate("))
        #expect(source.contains(
            #"flushVoiceStartAudioGateForStop(source: .appleRemote, reason: "apple_remote_voice_stop")"#
        ))
        #expect(source.contains(
            #"flushVoiceStartAudioGateForStop(source: .xiaomiBluetooth, reason: "bluetooth_voice_stop")"#
        ))

        let routeStart = try #require(source.range(of: "private func routeBluetoothVoiceSamples("))
        let routeEnd = try #require(source.range(
            of: "func bluetoothBridge(_ bridge: XiaomiBluetoothBridge, didUpdateBatteryLevel",
            range: routeStart.upperBound..<source.endIndex
        ))
        let routeSource = source[routeStart.lowerBound..<routeEnd.lowerBound]
        #expect(routeSource.contains("bluetoothVoiceStartAudioGate"))

        let appleStop = try #require(source.range(of: "siriRemoteFeature.stopCapture"))
        let appleStopTail = source[appleStop.upperBound...]
        let appleFlush = try #require(appleStopTail.range(
            of: #"flushVoiceStartAudioGateForStop(source: .appleRemote, reason: "apple_remote_voice_stop")"#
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
            of: #"flushVoiceStartAudioGateForStop(source: .xiaomiBluetooth, reason: "bluetooth_voice_stop")"#
        ))
        let finishDrain = try #require(finishSource.range(of: "audioOutput.endSessionAfterDraining("))
        #expect(finishFlush.lowerBound < finishDrain.lowerBound)

        let gateDeliveryStart = try #require(
            source.range(of: "private func deliverVoiceStartAudioGateRelease(")
        )
        let gateDeliveryEnd = try #require(source.range(
            of: "private func flushVoiceStartAudioGateForStop(",
            range: gateDeliveryStart.upperBound..<source.endIndex
        ))
        let gateDeliverySource = source[gateDeliveryStart.lowerBound..<gateDeliveryEnd.lowerBound]
        #expect(gateDeliverySource.contains("deliverAppleRemoteVoiceSamples("))
        #expect(gateDeliverySource.contains("deliverBluetoothVoiceSamples("))
        #expect(gateDeliverySource.contains("reason=\\(release.reason.rawValue)"))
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

    @Test func gateStopFlushWithNoSamplesStillOpensForLateTail() {
        var gate = VoiceStartAudioGate()
        gate.begin(source: .appleRemote, deviceUID: "MiRemoteV2ch_UID", now: 0)
        #expect(gate.flushForStop(reason: .stopped, now: 0.02) == nil)
        #expect(gate.isReleased)
        #expect(gate.append([42], now: 0.03) == .passThrough)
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

    @Test func gateObservationExpiresWithoutAudioAndReleasesLateFirstSampleImmediately() {
        var gate = VoiceStartAudioGate(maximumObservationWait: 1.2)
        gate.begin(source: .appleRemote, deviceUID: "MiRemoteV2ch_UID", now: 0)
        #expect(gate.poll(now: 1.19, readerOpen: false) == nil)
        let expired = gate.poll(now: 1.2, readerOpen: false)
        #expect(expired?.samples.isEmpty == true)
        #expect(expired?.reason == .observationExpired)
        #expect(gate.isReleased)
        #expect(gate.append([1], now: 1.3) == .passThrough)

        var lateGate = VoiceStartAudioGate(maximumObservationWait: 1.2)
        lateGate.begin(source: .xiaomiBluetooth, deviceUID: "MiRemoteV2ch_UID", now: 0)
        let outcome = lateGate.append([1, 2], now: 1.3)
        guard case .release(let release) = outcome else {
            Issue.record("expected observation expiry release")
            return
        }
        #expect(release.samples == [1, 2])
        #expect(release.reason == .observationExpired)
        #expect(release.bufferedBatchCount == 1)
        #expect(lateGate.isReleased)
    }

    @Test func gateReaderOpenWinsAtTimeoutBoundary() {
        var gate = VoiceStartAudioGate(maximumWait: 0.5)
        gate.begin(source: .appleRemote, deviceUID: "MiRemoteV2ch_UID", now: 0)
        #expect(gate.append([1, 2], now: 0.1) == .buffered)
        let release = gate.poll(now: 0.6, readerOpen: true)
        #expect(release?.reason == .readerOpened)
        #expect(release?.samples == [1, 2])
    }

    @Test func gateStopFlushPreservesMultipleBatchesBeforeLateTail() {
        var gate = VoiceStartAudioGate()
        gate.begin(source: .xiaomiBluetooth, deviceUID: "MiRemoteV2ch_UID", now: 0)
        #expect(gate.append([1, 2], now: 0.01) == .buffered)
        #expect(gate.append([3], now: 0.02) == .buffered)
        #expect(gate.append([4, 5], now: 0.03) == .buffered)
        let release = gate.flushForStop(reason: .stopped, now: 0.04)
        #expect(release?.samples == [1, 2, 3, 4, 5])
        #expect(release?.bufferedBatchCount == 3)
        #expect(gate.append([6], now: 0.05) == .passThrough)
    }

    @Test func gateBeginResetsPriorSessionAndClearsUnsupportedRoute() {
        var gate = VoiceStartAudioGate()
        gate.begin(source: .appleRemote, deviceUID: "MiRemoteV2ch_UID", now: 0)
        #expect(gate.append([1, 2], now: 0.01) == .buffered)
        gate.updateDeviceUID("")
        #expect(gate.deviceUID.isEmpty)
        gate.updateDeviceUID("BlackHole2ch_UID")
        #expect(gate.deviceUID == "BlackHole2ch_UID")

        gate.begin(source: .xiaomiBluetooth, deviceUID: "MiRemoteV2ch_UID", now: 1)
        #expect(gate.isWaiting)
        #expect(gate.source == .xiaomiBluetooth)
        #expect(gate.bufferedSampleCount == 0)
        #expect(gate.bufferedBatchCount == 0)
        #expect(gate.append([], now: 1.01) == .passThrough)
        #expect(gate.bufferedSampleCount == 0)
        #expect(gate.poll(now: 1.02, readerOpen: true)?.samples.isEmpty == true)
    }

    @Test func gateDefaultsCoverMeasuredInputOpenWindowWithoutBlockingLong() {
        #expect(VoiceStartAudioGatePolicy.maximumWait >= 0.7)
        #expect(VoiceStartAudioGatePolicy.maximumWait <= 1.5)
        #expect(VoiceStartAudioGatePolicy.maximumObservationWait > VoiceStartAudioGatePolicy.maximumWait)
        #expect(VoiceStartAudioGatePolicy.maximumObservationWait <= 2.0)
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

    @Test func gatePreObservationBuffersUntilObservationStarts() {
        var gate = VoiceStartAudioGate(maximumWait: 0.5, maximumObservationWait: 1.2)
        gate.begin(
            source: .xiaomiBluetooth,
            deviceUID: "MiRemoteV2ch_UID",
            now: 0,
            startsObserving: false
        )
        #expect(!gate.isObserving)
        #expect(gate.append([1, 2], now: 0.1) == .buffered)
        #expect(gate.append([3, 4], now: 1.0) == .buffered)
        #expect(gate.bufferedSampleCount == 4)
        #expect(gate.poll(now: 1.1, readerOpen: false) == nil)

        gate.startObserving(now: 2.0)
        #expect(gate.isObserving)
        #expect(gate.poll(now: 2.4, readerOpen: false) == nil)
        let timeout = gate.poll(now: 2.5, readerOpen: false)
        #expect(timeout?.samples == [1, 2, 3, 4])
        #expect(timeout?.reason == .timeout)
        #expect(timeout?.bufferedBatchCount == 2)

        var emptyGate = VoiceStartAudioGate(maximumObservationWait: 1.2)
        emptyGate.begin(
            source: .xiaomiBluetooth,
            deviceUID: "MiRemoteV2ch_UID",
            now: 0,
            startsObserving: false
        )
        emptyGate.startObserving(now: 2.0)
        #expect(emptyGate.poll(now: 3.19, readerOpen: false) == nil)
        #expect(emptyGate.poll(now: 3.2, readerOpen: false)?.reason == .observationExpired)
    }

    @Test func preparationCannotBeBypassedByAnEarlyReaderOrUnavailableProbe() {
        for state: Bool? in [true, nil] {
            var gate = VoiceStartAudioGate()
            gate.begin(source: .appleRemote, deviceUID: "test", now: 0, startsObserving: false)
            #expect(gate.append([1, 2], now: 0.1) == .buffered)
            #expect(gate.poll(now: 0.2, readerOpen: state) == nil)
            gate.startObserving(now: 0.3)
            #expect(gate.poll(now: 0.4, readerOpen: state)?.samples == [1, 2])
            #expect(gate.append([3], now: 0.5) == .passThrough)
        }
    }

    @Test func startupOverflowReleasesAtReadinessWithoutDroppingThePrefix() {
        var gate = VoiceStartAudioGate(maximumSampleCount: 3)
        gate.begin(source: .xiaomiBluetooth, deviceUID: "test", now: 0, startsObserving: false)
        #expect(gate.append([1, 2], now: 0.1) == .buffered)
        #expect(gate.append([3, 4], now: 0.2) == .buffered)
        gate.startObserving(now: 0.3)
        let result = gate.poll(now: 0.3, readerOpen: false)
        #expect(result?.samples == [1, 2, 3, 4])
        #expect(result?.reason == .bufferOverflow)
        #expect(gate.flushForStop(reason: .stopped, now: 0.4) == nil)
    }

    @Test func effectiveDeviceTakesPrecedenceOverStalePreference() {
        #expect(VoiceStartAudioReaderDevicePolicy.readerDeviceUID(
            selectedUID: VirtualMicrophonePolicy.deviceUID,
            activeUID: VoiceStartAudioReaderDevicePolicy.blackHoleDeviceUID
        ) == VoiceStartAudioReaderDevicePolicy.blackHoleDeviceUID)
    }

    @Test func recordingReceivesPrefixOnceEvenWhenReaderWaitIsCancelled() {
        var gate = VoiceStartAudioGate()
        gate.begin(source: .xiaomiBluetooth, deviceUID: "test", now: 0, startsObserving: false)
        #expect(gate.append([1, 2], now: 0.1) == .buffered)
        #expect(gate.append([3], now: 0.2) == .buffered)
        let prefix = gate.startRecording()
        #expect(prefix == [1, 2, 3])
        #expect(gate.startRecording().isEmpty)
        gate.startObserving(now: 0.4)
        #expect(gate.append([4], now: 0.5) == .buffered)
        #expect(gate.bufferedSampleCount == 4)
        gate.cancel()
        #expect(prefix == [1, 2, 3])
        #expect(!gate.isObserving)
    }

    @Test func appleConfigurationOverflowKeepsTheFirstSampleAndReportsTheWholePrefix() {
        var gate = VoiceStartAudioGate()
        gate.begin(source: .appleRemote, deviceUID: "test", now: 0, startsObserving: false)
        #expect(gate.append([42], now: 0) == .buffered)
        #expect(gate.append(Array(repeating: 1, count: 31_999), now: 2) == .buffered)
        #expect(!gate.configurationOverflow)
        #expect(gate.append([2], now: 2.01) == .buffered)
        #expect(gate.configurationOverflow)
        let recording = gate.startRecording()
        #expect(recording.count == 32_001 && recording.first == 42 && recording.last == 2)
        gate.cancel()
        #expect(!gate.configurationOverflow)
    }

    @Test func partialHALObservationIsUnknownUnlessAReaderIsConfirmed() {
        let reader = VoiceStartAudioProcess(processID: 1, isRunningInput: true, inputDeviceUIDs: ["target"])
        #expect(VoiceStartAudioReaderPolicy.observation(deviceUID: "other", processes: [reader]) == false)
        #expect(VoiceStartAudioReaderPolicy.observation(deviceUID: "other", processes: [nil, reader]) == nil)
        #expect(VoiceStartAudioReaderPolicy.observation(deviceUID: "target", processes: [nil, reader]) == true)
    }

    @Test func gateUnavailableReaderReleasesImmediatelyWithoutWaiting() {
        var emptyGate = VoiceStartAudioGate()
        emptyGate.begin(source: .appleRemote, deviceUID: "MiRemoteV2ch_UID", now: 0)
        let emptyRelease = emptyGate.poll(now: 0.01, readerOpen: nil)
        #expect(emptyRelease?.reason == .readerUnavailable)
        #expect(emptyRelease?.samples.isEmpty == true)
        #expect(emptyGate.isReleased)
        #expect(emptyGate.append([1], now: 0.02) == .passThrough)

        var bufferedGate = VoiceStartAudioGate()
        bufferedGate.begin(source: .xiaomiBluetooth, deviceUID: "MiRemoteV2ch_UID", now: 0)
        #expect(bufferedGate.append([1, 2], now: 0.01) == .buffered)
        let bufferedRelease = bufferedGate.poll(now: 0.02, readerOpen: nil)
        #expect(bufferedRelease?.reason == .readerUnavailable)
        #expect(bufferedRelease?.samples == [1, 2])
        #expect(bufferedGate.isReleased)
    }

    @Test func twoGatesDoNotInterleaveSessions() {
        var apple = VoiceStartAudioGate()
        var bluetooth = VoiceStartAudioGate()
        apple.begin(source: .appleRemote, deviceUID: "MiRemoteV2ch_UID", now: 0)
        bluetooth.begin(source: .xiaomiBluetooth, deviceUID: "MiRemoteV2ch_UID", now: 0)
        #expect(apple.append([1, 2], now: 0.01) == .buffered)
        #expect(bluetooth.append([9, 8], now: 0.01) == .buffered)

        let appleRelease = apple.poll(now: 0.02, readerOpen: true)
        #expect(appleRelease?.source == .appleRemote)
        #expect(appleRelease?.samples == [1, 2])
        #expect(bluetooth.isWaiting)
        #expect(bluetooth.bufferedSampleCount == 2)

        bluetooth.cancel()
        #expect(!bluetooth.isWaiting)
        #expect(bluetooth.bufferedSampleCount == 0)
        #expect(apple.append([3], now: 0.03) == .passThrough)
    }

    @Test func readerDevicePolicySelectsLoopbackUIDsOnly() {
        #expect(VoiceStartAudioReaderDevicePolicy.readerDeviceUID(
            selectedUID: VirtualMicrophonePolicy.deviceUID,
            activeUID: nil
        ) == VirtualMicrophonePolicy.deviceUID)
        #expect(VoiceStartAudioReaderDevicePolicy.readerDeviceUID(
            selectedUID: VoiceStartAudioReaderDevicePolicy.blackHoleDeviceUID,
            activeUID: nil
        ) == VoiceStartAudioReaderDevicePolicy.blackHoleDeviceUID)
        #expect(VoiceStartAudioReaderDevicePolicy.readerDeviceUID(
            selectedUID: "ExternalOutput",
            activeUID: VoiceStartAudioReaderDevicePolicy.blackHoleDeviceUID
        ) == VoiceStartAudioReaderDevicePolicy.blackHoleDeviceUID)
        #expect(VoiceStartAudioReaderDevicePolicy.readerDeviceUID(
            selectedUID: "ExternalOutput",
            activeUID: "AnotherExternal"
        ).isEmpty)
        #expect(VoiceStartAudioReaderDevicePolicy.readerDeviceUID(
            selectedUID: "",
            activeUID: nil
        ).isEmpty)
    }

    @Test func readerProbeReturnsFalseForUnknownDeviceWithoutRequiringAudioHardware() {
        #expect(!VoiceStartVirtualAudioReader.isReaderOpen(deviceUID: ""))
        #expect(!VoiceStartVirtualAudioReader.isReaderOpen(
            deviceUID: "SayAllTest-unknown-device-\(UUID().uuidString)"
        ))
    }
}
