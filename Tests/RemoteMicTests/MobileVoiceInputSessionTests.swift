import Foundation
import Testing
@testable import RemoteMic

@Suite("Mobile Typeless Fn tap voice input session")
struct MobileVoiceInputSessionTests {
    @Test(arguments: [
        MobileVoiceSource.nearbyPhone,
        MobileVoiceSource.nearbyWatch,
        MobileVoiceSource.web,
    ])
    func fnTapModeBuffersAudioAndPostsOneTapAtEachBoundary(
        _ source: MobileVoiceSource
    ) {
        let harness = MobileVoiceInputSessionHarness()

        #expect(harness.session.start(source: source, useFnTap: true))
        #expect(harness.session.usesFnTapForActiveSession)
        #expect(harness.session.receive([1, 2, 3]))
        #expect(harness.functionKeyEvents.isEmpty)
        #expect(harness.enqueuedAudio.isEmpty)

        harness.scheduler.advance(by: 0.15)
        #expect(harness.functionKeyEvents == [true])
        harness.scheduler.advance(by: 0.12)
        #expect(harness.functionKeyEvents == [true, false])
        #expect(harness.enqueuedAudio == [[1, 2, 3]])

        var stopped: [(VirtualAudioDrainOutcome, Bool)] = []
        #expect(harness.session.stop(operationID: 7) { stopped.append(($0, $1)) })
        #expect(stopped.isEmpty)
        #expect(harness.drainRequests.count == 1)
        harness.completeNextDrain()
        #expect(harness.functionKeyEvents == [true, false, true])
        harness.scheduler.advance(by: 0.12)

        #expect(stopped.map(\.0) == [.normal])
        #expect(stopped.map(\.1) == [true])
        #expect(harness.functionKeyEvents == [true, false, true, false])
        #expect(!harness.session.usesFnTapForActiveSession)
        #expect(harness.logs.contains { $0.contains(
            "MOBILE VOICE FN TAP drain operation_id=1 phase=requested"
        ) })
    }

    @Test(arguments: [MobileVoiceSource.nearbyPhone, .nearbyWatch, .web])
    func typelessPresetsStartWithChordThenStopWithFnAfterDrain(_ source: MobileVoiceSource) {
        let harness = MobileVoiceInputSessionHarness()
        for mode in [VoiceInputMode.translate, .ask, .dictation] {
            harness.enqueuedAudio = []
            harness.presets = []
            harness.functionKeyEvents = []
            #expect(harness.session.start(source: source, useFnTap: true, typelessMode: mode))
            #expect(harness.session.receive([1, 2]))
            #expect(harness.presets.isEmpty)
            harness.scheduler.advance(by: 0.15)
            let opening: [Bool] = mode == .dictation ? [true, false] : []
            let expected: [CustomKeyboardShortcut] = mode == .dictation ? [] :
                [mode == .translate ? .typelessTranslateStart : .typelessAskStart]
            #expect(harness.presets == expected)
            harness.scheduler.advance(by: 0.12)
            #expect(harness.enqueuedAudio == [[1, 2]])
            #expect(harness.session.stop(operationID: 1) { _, _ in })
            #expect(harness.functionKeyEvents == opening)
            harness.completeNextDrain()
            harness.scheduler.advance(by: 0.12)
            #expect(harness.functionKeyEvents == opening + [true, false])
            #expect(harness.presets == expected)
        }
    }

    @Test func presetFailureNeverFallsBackToDictationAndNextSessionCanStart() {
        let harness = MobileVoiceInputSessionHarness()
        harness.presetAccepted = false
        #expect(harness.session.start(source: .web, useFnTap: true, typelessMode: .ask))
        harness.scheduler.advance(by: 0.3)
        #expect(harness.failures == [.startTapFailed])
        #expect(harness.functionKeyEvents.isEmpty)
        #expect(harness.session.start(source: .web, useFnTap: true, typelessMode: .dictation))
        harness.scheduler.advance(by: 0.15)
        #expect(harness.functionKeyEvents == [true])
        harness.session.shutdown()
    }

    @Test(arguments: [VoiceInputMode.dictation, .translate, .ask])
    func mobileTypelessJourneyWaitsForTargetThenPostsOneFnPairAroundCompleteAudio(_ mode: VoiceInputMode) {
        let harness = MobileVoiceInputSessionHarness()
        var snapshot = voiceInputTestSnapshot(
            bundleIdentifier: "com.example.previous",
            role: "AXWindow",
            editable: false
        )
        let coordinator = VoiceInputDestinationCoordinator(
            schedule: harness.scheduler.schedule,
            snapshot: { snapshot }
        )
        harness.destinationReadiness = coordinator.waitUntilReady
        coordinator.beginTargetSwitch(
            intent: .application(bundleIdentifier: "com.example.target")
        )

        #expect(harness.session.start(source: .nearbyPhone, useFnTap: true, typelessMode: mode))
        #expect(harness.session.receive([1, 2, 3]))
        harness.scheduler.advance(by: 1)
        #expect(harness.presets.isEmpty)
        #expect(harness.functionKeyEvents.isEmpty)
        #expect(harness.enqueuedAudio.isEmpty)

        snapshot = voiceInputTestSnapshot(bundleIdentifier: "com.example.target")
        harness.scheduler.advance(by: 0.05)
        let usesFn = mode == .dictation
        #expect(harness.functionKeyEvents == (usesFn ? [true] : []))
        harness.scheduler.advance(by: 0.12)
        #expect(harness.functionKeyEvents == (usesFn ? [true, false] : []))
        if !usesFn {
            #expect(harness.presets == [mode == .translate ? .typelessTranslateStart : .typelessAskStart])
            #expect(harness.logs.contains { $0.contains("preset=\(mode.rawValue) result=submitted") })
        }
        #expect(harness.enqueuedAudio == [[1, 2, 3]])
        #expect(harness.failures.isEmpty)

        #expect(harness.session.receive([4, 5]))
        #expect(harness.enqueuedAudio == [[1, 2, 3], [4, 5]])
        var stopped: [(VirtualAudioDrainOutcome, Bool)] = []
        #expect(harness.session.stop(operationID: 12) { stopped.append(($0, $1)) })
        harness.completeNextDrain()
        harness.scheduler.advance(by: 0.12)

        #expect(stopped.map(\.0) == [.normal])
        #expect(stopped.map(\.1) == [true])
        #expect(harness.functionKeyEvents == (usesFn ? [true, false, true, false] : [true, false]))
        #expect(harness.enqueuedAudio == [[1, 2, 3], [4, 5]])
        #expect(harness.failures.isEmpty)
    }

    @Test func holdModePreservesExistingMobileVoiceBehavior() {
        let harness = MobileVoiceInputSessionHarness()

        #expect(harness.session.start(source: .nearbyPhone, useFnTap: false))
        #expect(!harness.session.usesFnTapForActiveSession)
        #expect(harness.heldVoiceEvents == [true])
        #expect(harness.session.receive([4, 5, 6]))
        #expect(harness.enqueuedAudio == [[4, 5, 6]])

        var stopped: [(VirtualAudioDrainOutcome, Bool)] = []
        #expect(harness.session.stop(operationID: 9) { stopped.append(($0, $1)) })
        #expect(stopped.isEmpty)
        #expect(harness.drainRequests.map(\.operationID) == [9])
        harness.completeNextDrain()

        #expect(stopped.map(\.0) == [.normal])
        #expect(stopped.map(\.1) == [true])
        #expect(harness.heldVoiceEvents == [true, false])
        #expect(harness.functionKeyEvents.isEmpty)
    }

    @Test(arguments: [MobileVoiceSource.nearbyPhone, .nearbyWatch, .web])
    func openingTapRequiresReadyInputSourceAndRetriesOnNextSession(_ source: MobileVoiceSource) {
        let harness = MobileVoiceInputSessionHarness()
        var attempts = 0
        harness.prepareInput = {
            attempts += 1
            return attempts > 1
        }
        #expect(harness.session.start(source: source, useFnTap: true))
        harness.scheduler.advance(by: 0.3)
        #expect(harness.failures == [.startTapFailed])
        #expect(harness.functionKeyEvents.isEmpty)
        #expect(harness.session.start(source: source, useFnTap: true))
        #expect(harness.session.receive([1, 2]))
        #expect(attempts == 1)
        harness.scheduler.advance(by: 0.3)
        #expect(harness.enqueuedAudio == [[1, 2]])
        #expect(harness.session.stop(operationID: 2) { _, _ in })
        harness.completeNextDrain()
        harness.scheduler.advance(by: 0.12)
        #expect(harness.functionKeyEvents == [true, false, true, false])
        #expect(attempts == 2)
    }

    @Test func macMicrophoneNeverSendsVoiceKeyOrFnTapEvents() {
        let harness = MobileVoiceInputSessionHarness()

        #expect(harness.session.start(source: .macMicrophone, useFnTap: true))
        #expect(!harness.session.usesFnTapForActiveSession)
        #expect(harness.heldVoiceEvents.isEmpty)
        #expect(harness.functionKeyEvents.isEmpty)
        #expect(harness.session.receive([7, 8]))
        #expect(harness.enqueuedAudio == [[7, 8]])

        var stopped: [(VirtualAudioDrainOutcome, Bool)] = []
        #expect(harness.session.stop(operationID: 10) { stopped.append(($0, $1)) })
        #expect(harness.drainRequests.map(\.operationID) == [10])
        harness.completeNextDrain(outcome: .forced)

        #expect(stopped.map(\.0) == [.forced])
        #expect(stopped.map(\.1) == [true])
        #expect(harness.heldVoiceEvents.isEmpty)
        #expect(harness.functionKeyEvents.isEmpty)
    }

    @Test func stoppingBeforeTheOpeningTapStillCompletesBothBoundaryTaps() {
        let harness = MobileVoiceInputSessionHarness()

        #expect(harness.session.start(source: .web, useFnTap: true))
        #expect(harness.session.receive([7, 8]))
        var stopped: [(VirtualAudioDrainOutcome, Bool)] = []
        #expect(harness.session.stop(operationID: 3) { stopped.append(($0, $1)) })

        harness.scheduler.advance(by: 0.15)
        harness.scheduler.advance(by: 0.12)
        #expect(harness.enqueuedAudio == [[7, 8]])
        #expect(harness.drainRequests.count == 1)
        harness.completeNextDrain()
        harness.scheduler.advance(by: 0.12)

        #expect(stopped.map(\.0) == [.normal])
        #expect(harness.functionKeyEvents == [true, false, true, false])
    }

    @Test func failedOpeningTapRejectsAudioUntilTheMobileSourceStops() {
        let harness = MobileVoiceInputSessionHarness()
        harness.failedFunctionKeyEventIndices = [1]

        #expect(harness.session.start(source: .nearbyWatch, useFnTap: true))
        #expect(harness.session.receive([9]))
        harness.scheduler.advance(by: 0.15)

        #expect(harness.failures == [.startTapFailed])
        #expect(harness.enqueuedAudio.isEmpty)
        #expect(harness.logs.contains(
            "MOBILE VOICE FN TAP phase=failed result=failed " +
                "reason=start_tap_failed source=watch"
        ))
        var stopped: [(VirtualAudioDrainOutcome, Bool)] = []
        #expect(!harness.session.stop(operationID: 4) { stopped.append(($0, $1)) })
        #expect(stopped.map(\.0) == [.normal])
        #expect(stopped.map(\.1) == [true])
        #expect(!harness.session.receive([10]))
    }

    @Test func failedClosingTapStillCleansUpAndCompletesTheStop() {
        let harness = MobileVoiceInputSessionHarness()
        harness.failedFunctionKeyEventIndices = [4]

        #expect(harness.session.start(source: .nearbyPhone, useFnTap: true))
        harness.scheduler.advance(by: 0.15)
        harness.scheduler.advance(by: 0.12)
        var stopped: [(VirtualAudioDrainOutcome, Bool)] = []
        #expect(harness.session.stop(operationID: 5) { stopped.append(($0, $1)) })
        harness.completeNextDrain()
        harness.scheduler.advance(by: 0.12)

        #expect(stopped.map(\.0) == [.normal])
        #expect(stopped.map(\.1) == [true])
        #expect(harness.failures == [.stopTapFailed])
        #expect(harness.functionKeyEvents == [true, false, true, false, false])
    }

    @Test func failedClosingTapReportsFailureBeforeCompletingADeferredRestart() {
        let harness = MobileVoiceInputSessionHarness()
        harness.failedFunctionKeyEventIndices = [4]
        var events: [String] = []
        harness.onFailure = { _ in events.append("fallback") }

        #expect(harness.session.start(source: .nearbyPhone, useFnTap: true))
        harness.scheduler.advance(by: 0.15)
        harness.scheduler.advance(by: 0.12)
        #expect(harness.session.stop(operationID: 6) { _, _ in events.append("restart") })
        harness.completeNextDrain()
        harness.scheduler.advance(by: 0.12)

        #expect(events == ["fallback", "restart"])
    }

    @Test func aFailedSessionReleasesTheInputAndAllowsTheNextSession() {
        let harness = MobileVoiceInputSessionHarness()
        harness.failedFunctionKeyEventIndices = [1]

        #expect(harness.session.start(source: .web, useFnTap: true))
        harness.scheduler.advance(by: 0.15)
        #expect(harness.failures == [.startTapFailed])

        #expect(harness.session.start(source: .web, useFnTap: true))
        harness.scheduler.advance(by: 0.15)
        harness.scheduler.advance(by: 0.12)
        #expect(harness.functionKeyEvents == [true, true, false])
        #expect(harness.session.receive([11]))
        #expect(harness.enqueuedAudio == [[11]])
    }

    @Test func rapidConsecutiveSessionsKeepTheirOwnPreRollAndTapPairs() {
        let harness = MobileVoiceInputSessionHarness()

        #expect(harness.session.start(source: .nearbyPhone, useFnTap: true))
        #expect(harness.session.receive([1]))
        harness.scheduler.advance(by: 0.15)
        harness.scheduler.advance(by: 0.12)
        var firstStopped: [VirtualAudioDrainOutcome] = []
        #expect(harness.session.stop(operationID: 1) { outcome, _ in
            firstStopped.append(outcome)
        })
        harness.completeNextDrain()
        harness.scheduler.advance(by: 0.12)
        #expect(firstStopped == [.normal])

        #expect(harness.session.start(source: .nearbyPhone, useFnTap: true))
        #expect(harness.session.receive([2]))
        harness.scheduler.advance(by: 0.15)
        harness.scheduler.advance(by: 0.12)
        var secondStopped: [VirtualAudioDrainOutcome] = []
        #expect(harness.session.stop(operationID: 2) { outcome, _ in
            secondStopped.append(outcome)
        })
        harness.completeNextDrain()
        harness.scheduler.advance(by: 0.12)

        #expect(secondStopped == [.normal])
        #expect(harness.enqueuedAudio == [[1], [2]])
        #expect(harness.functionKeyEvents == [
            true, false,
            true, false,
            true, false,
            true, false,
        ])
    }

    @Test func shutdownReleasesAHeldMobileVoiceKeyWithoutRunningStopCompletion() {
        let harness = MobileVoiceInputSessionHarness()

        #expect(harness.session.start(source: .nearbyPhone, useFnTap: false))
        harness.session.shutdown()

        #expect(harness.heldVoiceEvents == [true, false])
        #expect(!harness.session.receive([10]))
    }

    @Test func shutdownDuringAnActiveTapSessionClosesTheFnPairWithoutCompletingStop() {
        let harness = MobileVoiceInputSessionHarness()

        #expect(harness.session.start(source: .nearbyPhone, useFnTap: true))
        harness.scheduler.advance(by: 0.15)
        harness.scheduler.advance(by: 0.12)
        var stopCompleted = false
        #expect(harness.session.stop(operationID: 8) { _, _ in stopCompleted = true })

        harness.session.shutdown()

        #expect(!stopCompleted)
        #expect(harness.functionKeyEvents == [true, false, true, false])
        #expect(!harness.session.usesFnTapForActiveSession)
        #expect(!harness.session.receive([12]))
    }

    @Test func bridgeUsesFnTapOnlyForRemoteMobileSourcesWithFnTapEnabled() throws {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let source = try String(
            contentsOf: root.appendingPathComponent("Sources/RemoteMic/BridgeAppModel.swift"),
            encoding: .utf8
        )
        let start = try #require(source.range(of: "private func startPhoneVoice"))
        let end = try #require(source.range(
            of: "private func requestPhoneVoiceStart",
            range: start.upperBound..<source.endIndex
        ))
        let startSource = source[start.lowerBound..<end.lowerBound]

        #expect(startSource.contains("let useFnTap = source != .macMicrophone &&"))
        #expect(startSource.contains("settings.voiceFnTapModeEnabled &&"))
        #expect(startSource.contains("settings.voiceKeyMode == .function"))
        #expect(startSource.contains("voiceFnTapSession.phase != .idle"))
        #expect(startSource.contains("mobileVoiceInputSession.start("))
        #expect(startSource.contains("useFnTap: useFnTap"))
        #expect(startSource.contains("typelessMode: settings.voiceInputTool == .typeless ? settings.voiceInputMode : nil"))
        #expect(startSource.contains(
            "MOBILE VOICE started source=\\(source.logName) trigger=\\(triggerMode) "
        ))
        #expect(source.contains("mobileVoiceInputSession.stop(operationID: stopGeneration)"))
        #expect(source.contains("let sessionAccepted = mobileVoiceInputSession.receive(samples)"))
        #expect(source.contains(
            "route: mobileVoiceInputSession.usesFnTapForActiveSession\n" +
                "                ? .virtualAudioViaFnTap\n" +
                "                : .virtualAudioDirect"
        ))
        #expect(source.contains("mobileVoiceInputSession.shutdown()"))
        #expect(source.contains(
            "if mobileVoiceInputSession.usesFnTapForActiveSession {\n" +
                "            rejectBluetoothVoice(bridge, diagnostic: diagnostic, reason: \"another_session_active\")\n" +
                "            return\n" +
                "        }"
        ))
        #expect(source.contains("handleMobileVoiceFnTapFailure(failure)"))
        #expect(source.contains("handleMobileVoiceDestinationWaitCancelled()"))
        #expect(!source.contains("onTapFailure: { [weak self] failure in\n            self?.handleVoiceFnTapFailure"))
        #expect(source.contains("maximumDelay: nil"))
        #expect(source.contains("MOBILE VOICE FN TAP edge="))
        #expect(source.contains("MOBILE VOICE restart_cancelled source=\\(restartSource.logName) reason=app_stop"))
    }

    @Test func drainTimeoutCompletesWithForcedOutcomeAndIgnoresAStaleLateDrainAnswer() {
        let harness = MobileVoiceInputSessionHarness()
        harness.drainTimeout = 0.25

        #expect(harness.session.start(source: .nearbyPhone, useFnTap: true))
        harness.scheduler.advance(by: 0.15)
        harness.scheduler.advance(by: 0.12)
        var firstStopped: [VirtualAudioDrainOutcome] = []
        #expect(harness.session.stop(operationID: 1) { outcome, _ in
            firstStopped.append(outcome)
        })
        harness.scheduler.advance(by: 0.25)
        harness.scheduler.advance(by: 0.12)
        #expect(firstStopped == [.forced])
        #expect(harness.functionKeyEvents == [true, false, true, false])
        #expect(harness.drainRequests.count == 1)

        #expect(harness.session.start(source: .nearbyPhone, useFnTap: true))
        harness.scheduler.advance(by: 0.15)
        harness.scheduler.advance(by: 0.12)
        var secondStopped: [VirtualAudioDrainOutcome] = []
        #expect(harness.session.stop(operationID: 2) { outcome, _ in
            secondStopped.append(outcome)
        })
        #expect(harness.drainRequests.count == 2)
        let currentDrain = harness.drainRequests.remove(at: 1)
        currentDrain.completion(.normal)
        let staleDrain = harness.drainRequests.removeFirst()
        staleDrain.completion(.forced)
        harness.scheduler.advance(by: 0.12)

        #expect(secondStopped == [.normal])
        #expect(harness.functionKeyEvents == [
            true, false, true, false,
            true, false, true, false,
        ])
    }

    @Test func destinationWaitCancellationNotifiesTheListener() {
        let harness = MobileVoiceInputSessionHarness()
        var cancellations = 0
        harness.onDestinationWaitCancelled = { cancellations += 1 }
        let snapshot = voiceInputTestSnapshot(
            bundleIdentifier: "com.example.previous",
            role: "AXWindow",
            editable: false
        )
        let coordinator = VoiceInputDestinationCoordinator(
            schedule: harness.scheduler.schedule,
            snapshot: { snapshot }
        )
        harness.destinationReadiness = coordinator.waitUntilReady
        coordinator.beginTargetSwitch(
            intent: .application(bundleIdentifier: "com.example.target")
        )

        #expect(harness.session.start(source: .web, useFnTap: true))
        #expect(harness.session.receive([1, 2, 3]))
        harness.scheduler.advance(by: 5.05)

        #expect(cancellations == 1)
        #expect(harness.functionKeyEvents.isEmpty)
        #expect(harness.enqueuedAudio.isEmpty)
    }

    @Test func staleHoldDrainCompletionDoesNotReleaseANewSession() {
        let harness = MobileVoiceInputSessionHarness()

        #expect(harness.session.start(source: .nearbyPhone, useFnTap: false))
        var firstStopped: [VirtualAudioDrainOutcome] = []
        #expect(harness.session.stop(operationID: 1) { outcome, _ in
            firstStopped.append(outcome)
        })
        #expect(harness.drainRequests.count == 1)

        harness.session.shutdown()
        #expect(harness.heldVoiceEvents == [true, false])
        #expect(harness.session.start(source: .nearbyPhone, useFnTap: false))
        #expect(harness.heldVoiceEvents == [true, false, true])

        let staleDrain = harness.drainRequests.removeFirst()
        staleDrain.completion(.normal)
        #expect(firstStopped.isEmpty)
        #expect(harness.heldVoiceEvents == [true, false, true])
        #expect(harness.session.receive([5]))
        #expect(harness.enqueuedAudio == [[5]])

        var secondStopped: [VirtualAudioDrainOutcome] = []
        #expect(harness.session.stop(operationID: 2) { outcome, _ in
            secondStopped.append(outcome)
        })
        harness.completeNextDrain()
        #expect(secondStopped == [.normal])
        #expect(harness.heldVoiceEvents == [true, false, true, false])
    }
}

private final class MobileVoiceInputSessionHarness {
    let scheduler = VoiceInputManualScheduler()
    var functionKeyEvents: [Bool] = []
    var heldVoiceEvents: [Bool] = []
    var presets: [CustomKeyboardShortcut] = []
    var presetAccepted = true
    var enqueuedAudio: [[Int16]] = []
    var drainRequests: [(
        operationID: UInt64,
        completion: (VirtualAudioDrainOutcome) -> Void
    )] = []
    var failures: [VoiceFnTapFailure] = []
    var logs: [String] = []
    var failedFunctionKeyEventIndices = Set<Int>()
    var drainTimeout: TimeInterval = 8
    var onFailure: ((VoiceFnTapFailure) -> Void)?
    var onDestinationWaitCancelled: (() -> Void)?
    var destinationReadiness: VoiceFnTapSessionController.DestinationReadiness?

    var prepareInput: () -> Bool = { true }
    lazy var session = MobileVoiceInputSession(
        prepareTapInputSource: { [unowned self] in prepareInput() },
        schedule: scheduler.schedule,
        destinationReadiness: { [unowned self] completion in
            if let destinationReadiness {
                return destinationReadiness(completion)
            }
            return .immediate
        },
        drainTimeout: drainTimeout,
        onDestinationWaitCancelled: { [unowned self] in
            onDestinationWaitCancelled?()
        },
        setFunctionKeyPressed: { [unowned self] pressed in
            functionKeyEvents.append(pressed)
            return !failedFunctionKeyEventIndices.contains(functionKeyEvents.count)
        },
        sendPreset: { [unowned self] shortcut in
            presets.append(shortcut)
            return presetAccepted
        },
        setHeldVoiceKeyPressed: { [unowned self] pressed in
            heldVoiceEvents.append(pressed)
            return true
        },
        enqueueAudio: { [unowned self] samples in
            enqueuedAudio.append(samples)
            return true
        },
        drainAudio: { [unowned self] operationID, completion in
            drainRequests.append((operationID, completion))
        },
        onTapFailure: { [unowned self] failure in
            failures.append(failure)
            onFailure?(failure)
        },
        logger: { [unowned self] message in
            logs.append(message)
        }
    )

    func completeNextDrain(outcome: VirtualAudioDrainOutcome = .normal) {
        #expect(!drainRequests.isEmpty)
        let request = drainRequests.removeFirst()
        request.completion(outcome)
    }
}
