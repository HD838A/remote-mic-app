import Foundation
import Testing

@testable import RemoteMic

@Suite("Voice session state reconciliation")
struct VoiceSessionStateReconcilerTests {
    @Test func startSendsStartAndConfirmsWhenCoreAudioBecomesActive() {
        let scheduler = VoiceSessionTestScheduler()
        let harness = Harness(scheduler: scheduler, activity: .idle)

        let decision = harness.reconciler.startSession(
            operationID: "op1",
            source: "chromecast",
            canAdoptActive: true
        )

        #expect(decision == .sendStart)
        #expect(harness.reconciler.state == .starting(identity("op1")))
        #expect(scheduler.activeCount == 1)

        harness.applyActivity(activeSnapshot())

        #expect(harness.reconciler.state == .recording(identity("op1")))
        #expect(harness.effects == [.startConfirmed(identity("op1"))])
        #expect(scheduler.activeCount == 0)
        #expect(harness.logs.contains { $0.contains("phase=start_confirmed") })
    }

    @Test func startAdoptsExistingActiveRecordingWithoutSendingStart() {
        let scheduler = VoiceSessionTestScheduler()
        let harness = Harness(scheduler: scheduler, activity: activeSnapshot())

        let decision = harness.reconciler.startSession(
            operationID: "op1",
            source: "chromecast",
            canAdoptActive: true
        )

        #expect(decision == .adoptActive)
        #expect(harness.reconciler.state == .recording(identity("op1")))
        #expect(scheduler.activeCount == 0)
        #expect(harness.effects.isEmpty)
        #expect(harness.logs.contains { $0.contains("phase=adopted") })
    }

    @Test func holdModeWithExistingActiveRecordingStillSendsStartAndConfirms() {
        let scheduler = VoiceSessionTestScheduler()
        let harness = Harness(scheduler: scheduler, activity: activeSnapshot())

        let decision = harness.reconciler.startSession(
            operationID: "op1",
            source: "chromecast",
            canAdoptActive: false
        )

        #expect(decision == .sendStart)
        #expect(harness.reconciler.state == .recording(identity("op1")))
        #expect(harness.effects == [.startConfirmed(identity("op1"))])
        #expect(scheduler.activeCount == 0)
    }

    @Test func startTimeoutMovesToUncertainAndDoesNotResendStart() {
        let scheduler = VoiceSessionTestScheduler()
        let harness = Harness(scheduler: scheduler, activity: .idle)

        #expect(harness.reconciler.startSession(
            operationID: "op1",
            source: "chromecast",
            canAdoptActive: true
        ) == .sendStart)
        scheduler.fire(scheduler.firstActiveIndex(delay: 1.5)!)

        #expect(harness.reconciler.state == .uncertain(identity("op1"), .start))
        #expect(harness.effects == [.startTimedOut(identity("op1"))])
        #expect(scheduler.activeCount == 0)

        harness.applyActivity(activeSnapshot())
        #expect(harness.reconciler.state == .recording(identity("op1")))
        #expect(harness.effects.last == .recoveredActive(identity("op1")))
    }

    @Test func defaultStartTimeoutCoversActivityConfirmationWindow() {
        let scheduler = VoiceSessionTestScheduler()
        let reconciler = VoiceSessionReconciler(
            activityProvider: { .idle },
            schedule: scheduler.scheduler
        )

        _ = reconciler.startSession(
            operationID: "op1",
            source: "chromecast",
            canAdoptActive: true
        )

        #expect(scheduler.firstActiveIndex(delay: 3.0) != nil)
    }

    @Test func stopWhileAlreadyInactiveSkipsStopKey() {
        let scheduler = VoiceSessionTestScheduler()
        let harness = Harness(scheduler: scheduler, activity: activeSnapshot())
        harness.reconciler.startSession(
            operationID: "op1",
            source: "chromecast",
            canAdoptActive: true
        )
        harness.activity = .idle

        let decision = harness.reconciler.stopSession(operationID: "op1", source: "chromecast")

        #expect(decision == .skipInactive)
        #expect(harness.reconciler.state == .idle)
        #expect(scheduler.activeCount == 0)
        #expect(harness.logs.contains { $0.contains("phase=stop_skipped") })
    }

    @Test func stopTimeoutMovesToUncertainAndNeverResendsToggle() {
        let scheduler = VoiceSessionTestScheduler()
        let harness = Harness(scheduler: scheduler, activity: activeSnapshot())
        harness.reconciler.startSession(
            operationID: "op1",
            source: "chromecast",
            canAdoptActive: true
        )

        #expect(harness.reconciler.stopSession(operationID: "op1", source: "chromecast") == .sendStop)
        #expect(harness.reconciler.state == .stopping(identity("op1")))
        scheduler.fire(scheduler.firstActiveIndex(delay: 1.5)!)

        #expect(harness.reconciler.state == .uncertain(identity("op1"), .stop))
        #expect(harness.effects == [.stopTimedOut(identity("op1"))])
        #expect(scheduler.activeCount == 0)

        // 停止超时后复核仍活跃：保持 Uncertain(stop)，不自动再发停止键；下一次用户按键重试停止。
        harness.applyActivity(activeSnapshot(), source: "coreaudio_recheck")
        #expect(harness.reconciler.state == .uncertain(identity("op1"), .stop))
        #expect(harness.effects.last == .stillActiveAfterStopTimeout(identity("op1")))
        #expect(scheduler.activeCount == 0)

        #expect(harness.reconciler.startSession(
            operationID: "op2",
            source: "chromecast",
            canAdoptActive: true
        ) == .retryStop)
        #expect(harness.reconciler.stopSession(operationID: "op1", source: "chromecast") == .sendStop)
    }

    @Test func uncertainRecheckInactiveReturnsToIdleWithoutSendingStop() {
        let scheduler = VoiceSessionTestScheduler()
        let harness = Harness(scheduler: scheduler, activity: activeSnapshot())
        harness.reconciler.startSession(
            operationID: "op1",
            source: "chromecast",
            canAdoptActive: true
        )
        #expect(harness.reconciler.stopSession(operationID: "op1", source: "chromecast") == .sendStop)
        scheduler.fire(scheduler.firstActiveIndex(delay: 1.5)!)

        harness.applyActivity(.idle, source: "coreaudio_recheck")

        #expect(harness.reconciler.state == .idle)
        #expect(harness.effects.last == .recoveredIdle(identity("op1")))
        #expect(harness.reconciler.stopSession(operationID: "op1", source: "chromecast") == .skipInactive)
    }

    @Test func cancelDuringStartingSendsNoStopAndLeavesObservationOpen() {
        let scheduler = VoiceSessionTestScheduler()
        let harness = Harness(scheduler: scheduler, activity: .idle)
        harness.reconciler.startSession(
            operationID: "op1",
            source: "chromecast",
            canAdoptActive: true
        )

        harness.reconciler.cancelSession(operationID: "op1", source: "chromecast")

        #expect(harness.reconciler.state == .idle)
        #expect(harness.effects == [.cancelled(identity("op1"))])
        #expect(scheduler.activeCount == 0)

        harness.applyActivity(activeSnapshot())
        #expect(harness.reconciler.state == .externalActive)
        #expect(harness.effects.last == .externalStartObserved)
    }

    @Test func startWhileExternalStateIsStaleDoesNotAdoptInactiveSnapshot() {
        let scheduler = VoiceSessionTestScheduler()
        let harness = Harness(scheduler: scheduler, activity: activeSnapshot())
        harness.applyActivity(activeSnapshot())
        #expect(harness.reconciler.state == .externalActive)

        let decision = harness.reconciler.startSession(
            operationID: "op1",
            source: "chromecast",
            canAdoptActive: true,
            activity: .idle
        )

        #expect(decision == .sendStart)
        #expect(harness.reconciler.state == .starting(identity("op1")))
        #expect(scheduler.activeCount == 1)
    }

    @Test func externalStartIsAdoptedAndNextStopEndsIt() {
        let scheduler = VoiceSessionTestScheduler()
        let harness = Harness(scheduler: scheduler, activity: .idle)

        harness.applyActivity(activeSnapshot())
        #expect(harness.reconciler.state == .externalActive)
        #expect(harness.effects == [.externalStartObserved])

        let start = harness.reconciler.startSession(
            operationID: "op1",
            source: "chromecast",
            canAdoptActive: true
        )
        #expect(start == .adoptActive)
        #expect(harness.reconciler.state == .recording(identity("op1")))

        #expect(harness.reconciler.stopSession(operationID: "op1", source: "chromecast") == .sendStop)
    }

    @Test func externalStartAndEndReturnToIdleWithoutHostSession() {
        let scheduler = VoiceSessionTestScheduler()
        let harness = Harness(scheduler: scheduler, activity: .idle)

        harness.applyActivity(activeSnapshot())
        #expect(harness.reconciler.state == .externalActive)
        harness.applyActivity(.idle)

        #expect(harness.reconciler.state == .idle)
        #expect(harness.effects == [.externalStartObserved, .externalEndObserved])
        #expect(scheduler.activeCount == 0)
    }

    @Test func externalStopDuringRecordingEndsSession() {
        let scheduler = VoiceSessionTestScheduler()
        let harness = Harness(scheduler: scheduler, activity: activeSnapshot())
        harness.reconciler.startSession(
            operationID: "op1",
            source: "chromecast",
            canAdoptActive: true
        )

        harness.applyActivity(.idle)

        #expect(harness.reconciler.state == .idle)
        #expect(harness.effects == [.externalStopObserved(identity("op1"))])
    }

    @Test func externalStopThenNewExternalStartDoesNotSendStop() {
        let scheduler = VoiceSessionTestScheduler()
        let harness = Harness(scheduler: scheduler, activity: activeSnapshot())
        harness.reconciler.startSession(
            operationID: "op1",
            source: "chromecast",
            canAdoptActive: true
        )
        harness.applyActivity(.idle)
        harness.applyActivity(activeSnapshot())

        #expect(harness.reconciler.state == .externalActive)
        #expect(harness.reconciler.stopSession(
            operationID: "op1",
            source: "chromecast",
            activity: activeSnapshot()
        ) == .skipInactive)
        #expect(harness.reconciler.state == .externalActive)
    }

    @Test func staleOperationIdentifiersAreRejected() {
        let scheduler = VoiceSessionTestScheduler()
        let harness = Harness(scheduler: scheduler, activity: .idle)
        harness.reconciler.startSession(
            operationID: "op1",
            source: "chromecast",
            canAdoptActive: true
        )

        #expect(harness.reconciler.startSession(
            operationID: "op2",
            source: "mobile",
            canAdoptActive: true
        ) == .busy)
        #expect(harness.reconciler.stopSession(operationID: "op2", source: "mobile") == .ignored)
        #expect(harness.reconciler.state == .starting(identity("op1")))
        #expect(scheduler.activeCount == 1)
    }

    @Test func staleCallbacksDoNotCancelActiveStartTimeout() {
        let scheduler = VoiceSessionTestScheduler()
        let harness = Harness(scheduler: scheduler, activity: .idle)
        harness.reconciler.startSession(
            operationID: "op1",
            source: "chromecast",
            canAdoptActive: true
        )

        harness.reconciler.cancelSession(operationID: "op0", source: "chromecast")
        harness.reconciler.abandonSession(
            operationID: "op0",
            source: "chromecast",
            reason: "stale"
        )
        #expect(harness.reconciler.state == .starting(identity("op1")))
        #expect(scheduler.activeCount == 1)

        scheduler.fire(scheduler.firstActiveIndex(delay: 1.5)!)
        #expect(harness.reconciler.state == .uncertain(identity("op1"), .start))
        #expect(harness.effects == [.startTimedOut(identity("op1"))])
    }

    @Test func stopTimeoutRetriesStopInsteadOfAdoptingNewSession() {
        let scheduler = VoiceSessionTestScheduler()
        let harness = Harness(scheduler: scheduler, activity: .idle)
        harness.reconciler.startSession(
            operationID: "op1",
            source: "chromecast",
            canAdoptActive: true
        )
        harness.applyActivity(activeSnapshot())
        #expect(harness.reconciler.stopSession(operationID: "op1", source: "chromecast") == .sendStop)
        scheduler.fire(scheduler.firstActiveIndex(delay: 1.5)!)
        harness.applyActivity(activeSnapshot())

        let decision = harness.reconciler.startSession(
            operationID: "op2",
            source: "chromecast",
            canAdoptActive: true
        )

        #expect(decision == .retryStop)
        #expect(harness.reconciler.state == .uncertain(identity("op1"), .stop))
        #expect(harness.reconciler.stopSession(operationID: "op1", source: "chromecast") == .sendStop)
        #expect(harness.reconciler.state == .stopping(identity("op1")))
    }

    @Test func deviceMismatchIsReportedWithoutEnteringRecording() {
        let scheduler = VoiceSessionTestScheduler()
        let harness = Harness(scheduler: scheduler, activity: .idle)

        harness.reconciler.startSession(
            operationID: "op1",
            source: "chromecast",
            canAdoptActive: true
        )
        harness.applyActivity(otherDeviceSnapshot())

        #expect(harness.reconciler.state == .starting(identity("op1")))
        #expect(harness.effects == [.deviceMismatchObserved])
        #expect(harness.logs.contains {
            $0.contains("phase=device_mismatch") && $0.contains("operation_id=op1")
        })
    }

    @Test func stopDuringStartingWhileInactiveSkipsStopKey() {
        let scheduler = VoiceSessionTestScheduler()
        let harness = Harness(scheduler: scheduler, activity: .idle)
        harness.reconciler.startSession(
            operationID: "op1",
            source: "chromecast",
            canAdoptActive: true
        )

        let decision = harness.reconciler.stopSession(
            operationID: "op1",
            source: "chromecast",
            activity: .idle
        )

        #expect(decision == .skipInactive)
        #expect(harness.reconciler.state == .idle)
        #expect(scheduler.activeCount == 0)
    }

    @Test func stopTimeoutRetryClosesThenNewHoldStartWorks() {
        let scheduler = VoiceSessionTestScheduler()
        let harness = Harness(scheduler: scheduler, activity: activeSnapshot())
        harness.reconciler.startSession(
            operationID: "op1",
            source: "chromecast",
            canAdoptActive: true
        )
        #expect(harness.reconciler.stopSession(operationID: "op1", source: "chromecast") == .sendStop)
        scheduler.fire(scheduler.firstActiveIndex(delay: 1.5)!)
        harness.applyActivity(activeSnapshot())
        #expect(harness.reconciler.state == .uncertain(identity("op1"), .stop))

        #expect(harness.reconciler.startSession(
            operationID: "op2",
            source: "chromecast",
            canAdoptActive: false
        ) == .retryStop)
        #expect(harness.reconciler.stopSession(operationID: "op1", source: "chromecast") == .sendStop)
        harness.applyActivity(.idle)
        #expect(harness.reconciler.state == .idle)

        #expect(harness.reconciler.startSession(
            operationID: "op3",
            source: "chromecast",
            canAdoptActive: false
        ) == .sendStart)
        #expect(harness.reconciler.state == .starting(identity("op3")))
        harness.applyActivity(activeSnapshot())
        #expect(harness.reconciler.state == .recording(identity("op3")))
        #expect(harness.effects.suffix(1) == [.startConfirmed(identity("op3"))])
    }

    @Test func newStartDuringStoppingSendsStartAndIgnoresOldActiveState() {
        let scheduler = VoiceSessionTestScheduler()
        let harness = Harness(scheduler: scheduler, activity: activeSnapshot())
        harness.reconciler.startSession(
            operationID: "op1",
            source: "chromecast",
            canAdoptActive: true
        )
        #expect(harness.reconciler.stopSession(operationID: "op1", source: "chromecast") == .sendStop)
        #expect(scheduler.activeCount == 1)

        let decision = harness.reconciler.startSession(
            operationID: "op2",
            source: "chromecast",
            canAdoptActive: true
        )

        #expect(decision == .sendStart)
        #expect(harness.reconciler.state == .starting(identity("op2")))
        #expect(scheduler.activeCount == 1)

        // 旧会话的活跃状态结束后，新会话观察到活跃才算确认。
        harness.applyActivity(.idle)
        #expect(harness.reconciler.state == .starting(identity("op2")))
        harness.applyActivity(activeSnapshot())
        #expect(harness.reconciler.state == .recording(identity("op2")))
        #expect(harness.effects.suffix(1) == [.startConfirmed(identity("op2"))])
    }

    @Test func startTimeoutAfterNewStartDuringStoppingRecoversActive() {
        let scheduler = VoiceSessionTestScheduler()
        let harness = Harness(scheduler: scheduler, activity: activeSnapshot())
        harness.reconciler.startSession(
            operationID: "op1",
            source: "chromecast",
            canAdoptActive: true
        )
        #expect(harness.reconciler.stopSession(operationID: "op1", source: "chromecast") == .sendStop)
        #expect(harness.reconciler.startSession(
            operationID: "op2",
            source: "chromecast",
            canAdoptActive: true
        ) == .sendStart)
        #expect(harness.reconciler.state == .starting(identity("op2")))

        scheduler.fire(scheduler.firstActiveIndex(delay: 1.5)!)
        #expect(harness.reconciler.state == .uncertain(identity("op2"), .start))
        harness.applyActivity(activeSnapshot(), source: "timeout_recheck")

        #expect(harness.reconciler.state == .recording(identity("op2")))
        #expect(harness.effects.suffix(1) == [.recoveredActive(identity("op2"))])
        #expect(harness.reconciler.stopSession(
            operationID: "op2",
            source: "chromecast",
            activity: activeSnapshot()
        ) == .sendStop)
    }

    @Test func abandonReturnsActiveExternalRecordingToObservation() {
        let scheduler = VoiceSessionTestScheduler()
        let harness = Harness(scheduler: scheduler, activity: activeSnapshot())
        harness.reconciler.startSession(
            operationID: "op1",
            source: "chromecast",
            canAdoptActive: true
        )

        harness.reconciler.abandonSession(operationID: "op1", source: "chromecast", reason: "key_failed")

        #expect(harness.reconciler.state == .externalActive)
        #expect(harness.effects.last == .externalStartObserved)
        #expect(scheduler.activeCount == 0)
    }

    private func identity(_ operationID: String) -> VoiceSessionIdentity {
        VoiceSessionIdentity(operationID: operationID, source: "chromecast")
    }

    private func activeSnapshot() -> VoiceInputActivitySnapshot {
        VoiceInputActivitySnapshot(
            targetDeviceActive: true,
            otherDeviceActive: false,
            activeProcessCount: 1,
            targetDeviceProcessCount: 1
        )
    }

    private func otherDeviceSnapshot() -> VoiceInputActivitySnapshot {
        VoiceInputActivitySnapshot(
            targetDeviceActive: false,
            otherDeviceActive: true,
            activeProcessCount: 1,
            targetDeviceProcessCount: 0
        )
    }
}

private final class Harness {
    let reconciler: VoiceSessionReconciler
    private let activityBox: ActivityBox
    private let logBox: LogBox
    var effects: [VoiceSessionReconciliationEffect] = []
    var logs: [String] { logBox.messages }

    var activity: VoiceInputActivitySnapshot {
        get { activityBox.snapshot }
        set { activityBox.snapshot = newValue }
    }

    func applyActivity(_ snapshot: VoiceInputActivitySnapshot, source: String = "monitor") {
        activityBox.snapshot = snapshot
        reconciler.activityDidChange(snapshot, source: source)
    }

    init(scheduler: VoiceSessionTestScheduler, activity: VoiceInputActivitySnapshot) {
        let activityBox = ActivityBox(activity)
        let logBox = LogBox()
        self.activityBox = activityBox
        self.logBox = logBox
        self.reconciler = VoiceSessionReconciler(
            activityProvider: { activityBox.snapshot },
            startTimeout: 1.5,
            stopTimeout: 1.5,
            schedule: scheduler.scheduler,
            logger: { logBox.messages.append($0) }
        )
        self.reconciler.onEffect = { [weak self] effect in
            self?.effects.append(effect)
        }
    }
}

private final class ActivityBox {
    var snapshot: VoiceInputActivitySnapshot

    init(_ snapshot: VoiceInputActivitySnapshot) {
        self.snapshot = snapshot
    }
}

private final class LogBox {
    var messages: [String] = []
}
