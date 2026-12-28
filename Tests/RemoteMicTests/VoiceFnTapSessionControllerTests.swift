import Foundation
import Testing
@testable import RemoteMic

@Suite("Typeless Fn tap session lifecycle")
struct VoiceFnTapSessionControllerTests {
    @Test func fnTapPausesOnPermissionLossAndResumesOnlyAfterMappingRecovers() throws {
        let suite = "RemoteMicTests.FnTapPermission.\(UUID().uuidString)"
        let defaults = try #require(TestUserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        defaults.set(true, forKey: "voiceFnTapModeEnabled")
        let settings = AppSettings(defaults: defaults)
        let granted = HIDPermissionSnapshot(inputMonitoringGranted: true, accessibilityGranted: true)
        let denied = HIDPermissionSnapshot(inputMonitoringGranted: true, accessibilityGranted: false)
        let harness = Harness()
        let session = harness.controller
        for (previous, current) in [(granted, denied), (denied, granted)] {
            #expect(HIDPermissionRecoveryPolicy.shouldReapplySettings(
                started: true, customMappingEnabled: false, voiceKeyMode: settings.voiceKeyMode,
                voiceFnTapModeEnabled: settings.voiceFnTapModeEnabled, previous: previous, current: current
            ))
        }
        #expect(BridgeAppModel.applyFnTapReadiness(
            to: session, settings: settings, accessibilityGranted: true, isVoiceKeyNeutralized: true,
            hasMatchingServices: true, canFallback: true
        ) == nil)
        #expect(session.isEnabled)
        // The last mapping may still be marked successful when access is revoked.
        #expect(BridgeAppModel.applyFnTapReadiness(
            to: session, settings: settings, accessibilityGranted: false, isVoiceKeyNeutralized: true,
            hasMatchingServices: true, canFallback: false
        ) == .injectDenied)
        #expect(!session.startVoice())
        #expect(harness.functionKeyEvents.isEmpty)
        #expect(AppSettings(defaults: defaults).usesRestoredFnTap)
        #expect(BridgeAppModel.applyFnTapReadiness(
            to: session, settings: settings, accessibilityGranted: true, isVoiceKeyNeutralized: false,
            hasMatchingServices: true, canFallback: true
        ) == .notNeutralized)
        #expect(!session.isEnabled)
        #expect(settings.voiceFnTapModeEnabled)
        #expect(AppSettings(defaults: defaults).usesRestoredFnTap)
        #expect(BridgeAppModel.applyFnTapReadiness(
            to: session, settings: settings, accessibilityGranted: true, isVoiceKeyNeutralized: true,
            hasMatchingServices: true, canFallback: true
        ) == nil)
        harness.startActiveSession()
        #expect(harness.functionKeyEvents == [true, false])
        #expect(BridgeAppModel.bluetoothVoiceStartFailure(
            mode: .function, voiceFnTapModeEnabled: false,
            accessibilityGranted: false, isVoiceKeyNeutralized: false
        ) == nil)
    }

    @Test func permissionLossWhileCustomShortcutSettlesReportsOnlyOneFailedClose() {
        var pending: [() -> Void] = []
        var failures: [VoiceFnTapFailure] = []
        weak var callbackSession: VoiceFnTapSessionController?
        let session = VoiceFnTapSessionController(
            schedule: { _, work in
                pending.append(work)
                return VoiceFnTapScheduledTask {}
            },
            setFunctionKeyPressed: { _ in false },
            performCustomTrigger: { true },
            customTriggerStopsWithFunctionKey: { true },
            enqueueAudio: { _ in },
            drainAudio: { _, done in done() },
            onFailure: { failure in
                failures.append(failure)
                if failures.count == 1 { callbackSession?.setEnabled(false) }
            }
        )
        callbackSession = session
        session.setEnabled(true)
        #expect(session.startVoice())
        pending.first?()
        session.setEnabled(false)
        #expect(failures == [.stopTapFailed])
        #expect(session.phase == .idle)
    }

    @Test func defaultDisabledPreservesExistingVoicePath() {
        let harness = Harness()
        harness.controller.setEnabled(false)

        #expect(!harness.controller.startVoice())
        #expect(!harness.controller.receive([1, 2, 3]))
        #expect(!harness.controller.stopVoice())
        #expect(harness.functionKeyEvents.isEmpty)
        #expect(harness.enqueuedAudio.isEmpty)
    }

    @Test func failedStartTapNeverPostsStopTap() {
        let harness = Harness(functionKeyResults: [false])
        harness.controller.setEnabled(true)

        #expect(harness.controller.startVoice())
        harness.scheduler.advance(by: 0.15)
        #expect(harness.failures == [.startTapFailed])
        #expect(harness.functionKeyEvents == [true])

        #expect(!harness.controller.stopVoice())
        harness.scheduler.runAll()
        #expect(harness.functionKeyEvents == [true])
    }

    @Test func disablingDuringOpeningTapCompletesAndClosesThePair() {
        let harness = Harness()
        harness.controller.setEnabled(true)
        #expect(harness.controller.startVoice())
        harness.scheduler.advance(by: 0.15)
        #expect(harness.functionKeyEvents == [true])
        var disabled = false

        harness.controller.setEnabled(false) { disabled = true }
        #expect(harness.functionKeyEvents == [true, false, true, false])
        #expect(!disabled)
        #expect(!harness.controller.stopVoice())
        #expect(disabled)
        harness.scheduler.runAll()
        #expect(harness.functionKeyEvents == [true, false, true, false])
    }

    @Test func aDrainAnswerThatNeverArrivesStillClosesTheSessionAndAcceptsTheNextPress() {
        let harness = Harness()
        harness.controller.setEnabled(true)
        harness.startActiveSession()
        #expect(harness.controller.stopVoice())
        #expect(harness.controller.phase == .draining(1))

        // The audio output was released mid-drain, so no drain answer ever arrives.
        harness.drainCompletions.removeAll()
        harness.scheduler.advance(by: 2)
        #expect(harness.controller.phase == .stopping(1))
        harness.scheduler.advance(by: 0.12)

        #expect(harness.controller.phase == .idle)
        #expect(harness.functionKeyEvents == [true, false, true, false])
        #expect(harness.controller.startVoice())
        harness.scheduler.advance(by: 0.27)
        #expect(harness.controller.phase == .active(2))
    }

    @Test func aTimelyDrainCancelsTheDeadlineBeforeItCanCutTheNextSession() {
        let harness = Harness()
        harness.controller.setEnabled(true)
        harness.startActiveSession()
        #expect(harness.controller.stopVoice())
        harness.completeNextDrain()
        harness.scheduler.advance(by: 0.12)
        #expect(harness.controller.phase == .idle)

        #expect(harness.controller.startVoice())
        harness.scheduler.advance(by: 0.27)
        #expect(harness.controller.phase == .active(2))
        harness.scheduler.advance(by: 5)

        #expect(harness.controller.phase == .active(2))
        #expect(harness.drainCompletions.isEmpty)
        #expect(harness.functionKeyEvents == [true, false, true, false, true, false])
    }

    @Test func drainDeadlineAndLateAnswerAreBothObservableWithoutDoubleClosing() {
        let harness = Harness()
        harness.controller.setEnabled(true)
        harness.startActiveSession()
        #expect(harness.controller.stopVoice())
        let lateAnswer = harness.drainCompletions.removeFirst()

        harness.scheduler.advance(by: 2)
        harness.scheduler.advance(by: 0.12)
        lateAnswer()

        #expect(harness.logs.contains { $0.contains(
            "VOICE FN TAP drain operation_id=1 phase=requested result=pending timeout_ms=2000"
        ) })
        #expect(harness.logs.contains { $0.contains(
            "VOICE FN TAP drain operation_id=1 phase=resolved result=timed_out"
        ) })
        #expect(harness.logs.filter { $0.contains(
            "VOICE FN TAP drain operation_id=1 phase=completed result=session_closed"
        ) }.count == 1)
        #expect(harness.logs.contains { $0.contains(
            "VOICE FN TAP drain operation_id=1 phase=ignored result=stale trigger=answered"
        ) })
    }

    @Test func buffersPreRollAndStopsOnlyAfterDrain() {
        let harness = Harness()
        harness.controller.setEnabled(true)
        #expect(harness.controller.startVoice())
        #expect(harness.controller.receive([1, 2, 3]))
        #expect(harness.enqueuedAudio.isEmpty)

        harness.scheduler.advance(by: 0.15)
        #expect(harness.functionKeyEvents == [true])
        harness.scheduler.advance(by: 0.12)
        #expect(harness.functionKeyEvents == [true, false])
        #expect(harness.enqueuedAudio == [[1, 2, 3]])

        #expect(harness.controller.receive([4, 5]))
        #expect(harness.enqueuedAudio == [[1, 2, 3], [4, 5]])
        #expect(harness.controller.stopVoice())
        #expect(harness.drainCompletions.count == 1)
        #expect(harness.functionKeyEvents == [true, false])

        harness.completeNextDrain()
        #expect(harness.functionKeyEvents == [true, false, true])
        harness.scheduler.advance(by: 0.12)
        #expect(harness.functionKeyEvents == [true, false, true, false])
        #expect(harness.controller.phase == .idle)
    }

    @Test func disablingActiveSessionFinishesMatchingStopTap() {
        let harness = Harness()
        harness.controller.setEnabled(true)
        harness.startActiveSession()
        var disabled = false

        harness.controller.setEnabled(false) { disabled = true }
        #expect(!disabled)
        #expect(harness.drainCompletions.count == 1)
        harness.completeNextDrain()
        harness.scheduler.advance(by: 0.12)

        #expect(!disabled)
        #expect(harness.controller.phase == .idle)
        #expect(!harness.controller.stopVoice())
        #expect(disabled)
        #expect(harness.functionKeyEvents == [true, false, true, false])
    }

    @Test func disconnectReconnectAndShutdownCloseActiveSession() {
        let harness = Harness()
        harness.controller.setEnabled(true)
        harness.startActiveSession()

        harness.controller.suspend()
        harness.completeNextDrain()
        harness.scheduler.advance(by: 0.12)
        #expect(harness.controller.phase == .idle)
        #expect(harness.controller.isSuspended)
        #expect(!harness.controller.startVoice())

        harness.controller.resume()
        #expect(harness.controller.startVoice())
        harness.scheduler.advance(by: 0.27)
        #expect(harness.controller.phase == .active(2))
        harness.controller.shutdown()
        #expect(harness.controller.phase == .idle)
        #expect(harness.functionKeyEvents.suffix(2) == [true, false])
    }

    @Test func shutdownDuringStopTapDoesNotToggleTheTargetBackOn() {
        let harness = Harness()
        harness.controller.setEnabled(true)
        harness.startActiveSession()

        #expect(harness.controller.stopVoice())
        harness.completeNextDrain()
        #expect(harness.controller.phase == .stopping(1))
        #expect(harness.functionKeyEvents == [true, false, true])

        harness.controller.shutdown()

        #expect(harness.controller.phase == .idle)
        #expect(harness.functionKeyEvents == [true, false, true, false])
        harness.scheduler.runAll()
        #expect(harness.functionKeyEvents == [true, false, true, false])
    }

    @Test func rapidConsecutiveSessionsDoNotInterleaveAndKeepSecondPreRoll() {
        let harness = Harness()
        harness.controller.setEnabled(true)
        harness.startActiveSession()
        #expect(harness.controller.stopVoice())

        #expect(harness.controller.startVoice())
        #expect(harness.controller.receive([9, 8, 7]))
        #expect(harness.controller.stopVoice())
        harness.completeNextDrain()
        harness.scheduler.advance(by: 0.12)
        #expect(harness.controller.phase == .starting(2))

        harness.scheduler.advance(by: 0.15)
        harness.scheduler.advance(by: 0.12)
        #expect(harness.enqueuedAudio.last == [9, 8, 7])
        #expect(harness.drainCompletions.count == 1)
        harness.completeNextDrain()
        harness.scheduler.advance(by: 0.12)

        #expect(harness.controller.phase == .idle)
        #expect(harness.functionKeyEvents == [
            true, false,
            true, false,
            true, false,
            true, false,
        ])
    }

    @Test func anFnContainingCustomTriggerStartsWithTheChordAndFinishesWithFn() {
        let harness = Harness(customTriggerResults: [true], customStopsWithFunctionKey: true)
        harness.controller.setEnabled(true)
        harness.startActiveSession()

        #expect(harness.customTriggerCalls == 1)
        #expect(harness.functionKeyEvents.isEmpty)

        #expect(harness.controller.stopVoice())
        harness.completeNextDrain()
        harness.scheduler.advance(by: 0.12)

        #expect(harness.customTriggerCalls == 1)
        #expect(harness.functionKeyEvents == [true, false])
        #expect(harness.controller.phase == .idle)
    }

    @Test func customHoldTriggerIsPressedOnceAndReleasedOnce() {
        let harness = Harness(customUsesHold: true, customHoldResults: [true, true])
        harness.controller.setEnabled(true)
        #expect(harness.controller.startVoice())
        harness.scheduler.advance(by: 0.15)
        #expect(harness.customHoldEvents == [true])
        harness.scheduler.advance(by: 0.12)
        #expect(harness.controller.phase == .active(1))

        harness.controller.receive([1, 2, 3])
        #expect(harness.controller.stopVoice())
        harness.completeNextDrain()
        #expect(harness.customHoldEvents == [true, false])
        #expect(harness.functionKeyEvents.isEmpty)
        #expect(harness.controller.phase == .idle)
    }

    @Test func customTriggerReplacesBothFnTapsAndStillDrainsTheTail() {
        let harness = Harness(customTriggerResults: [true, true])
        harness.controller.setEnabled(true)
        #expect(harness.controller.startVoice())
        #expect(harness.controller.receive([7, 8]))

        harness.scheduler.advance(by: 0.15)
        #expect(harness.customTriggerCalls == 1)
        #expect(harness.functionKeyEvents.isEmpty)
        harness.scheduler.advance(by: 0.12)
        #expect(harness.controller.phase == .active(1))
        #expect(harness.enqueuedAudio == [[7, 8]])

        #expect(harness.controller.stopVoice())
        #expect(harness.drainCompletions.count == 1)
        #expect(harness.customTriggerCalls == 1)
        harness.completeNextDrain()
        #expect(harness.customTriggerCalls == 2)
        harness.scheduler.advance(by: 0.12)

        #expect(harness.controller.phase == .idle)
        #expect(harness.functionKeyEvents.isEmpty)
        #expect(harness.logs.filter { $0.contains("trigger=custom") }.count == 2)
    }

    @Test func missingCustomTriggerFallsBackToTheFnPair() {
        let harness = Harness(customTriggerResults: [nil, nil])
        harness.controller.setEnabled(true)
        #expect(harness.controller.startVoice())
        harness.scheduler.advance(by: 0.15)
        #expect(harness.customTriggerCalls == 1)
        #expect(harness.functionKeyEvents == [true])
        harness.scheduler.advance(by: 0.12)
        #expect(harness.controller.phase == .active(1))
        #expect(harness.functionKeyEvents == [true, false])
    }

    @Test func failedCustomTriggerReportsStartFailureWithoutPostingFn() {
        let harness = Harness(customTriggerResults: [false])
        harness.controller.setEnabled(true)
        #expect(harness.controller.startVoice())
        harness.scheduler.advance(by: 0.15)

        #expect(harness.customTriggerCalls == 1)
        #expect(harness.failures == [.startTapFailed])
        #expect(harness.functionKeyEvents.isEmpty)
        #expect(harness.controller.phase == .idle)
    }

    @Test func disablingDuringCustomTriggerSettleClosesWithOneMatchingCustomTap() {
        let harness = Harness(customTriggerResults: [true, true])
        harness.controller.setEnabled(true)
        #expect(harness.controller.startVoice())
        harness.scheduler.advance(by: 0.15)
        #expect(harness.customTriggerCalls == 1)
        var disabled = false

        harness.controller.setEnabled(false) { disabled = true }

        #expect(harness.customTriggerCalls == 2)
        #expect(harness.functionKeyEvents.isEmpty)
        #expect(harness.controller.phase == .idle)
        // The remote is still pressed, so the disable completion waits for its
        // release just like the Fn path does.
        #expect(!disabled)
        #expect(!harness.controller.stopVoice())
        #expect(disabled)
    }

    @Test func customTriggerIsPinnedSoAStopNeverFallsBackToFn() {
        let harness = Harness(customTriggerResults: [true, nil])
        harness.controller.setEnabled(true)
        harness.startActiveSession()
        #expect(harness.customTriggerCalls == 1)

        #expect(harness.controller.stopVoice())
        harness.completeNextDrain()

        #expect(harness.customTriggerCalls == 2)
        #expect(harness.failures == [.stopTapFailed])
        #expect(harness.functionKeyEvents.isEmpty)
        #expect(harness.controller.phase == .idle)
    }

    @Test func aCustomTriggerAddedMidSessionDoesNotReplaceTheFnStop() {
        let harness = Harness()
        harness.controller.setEnabled(true)
        harness.startActiveSession()
        #expect(harness.customTriggerCalls == 1)
        #expect(harness.functionKeyEvents == [true, false])

        harness.customTriggerResults = [true]
        #expect(harness.controller.stopVoice())
        harness.completeNextDrain()
        harness.scheduler.advance(by: 0.12)

        #expect(harness.customTriggerCalls == 1)
        #expect(harness.functionKeyEvents == [true, false, true, false])
        #expect(harness.controller.phase == .idle)
    }

    @Test func returningToIdleNotifiesCleanupObserverAfterDrain() {
        let harness = Harness()
        harness.controller.setEnabled(true)
        harness.startActiveSession()
        #expect(harness.idleNotifications == 0)
        #expect(harness.controller.stopVoice())
        #expect(harness.controller.phase == .draining(1))
        harness.completeNextDrain()
        #expect(harness.controller.phase == .stopping(1))
        harness.scheduler.advance(by: 0.12)
        #expect(harness.controller.phase == .idle)
        #expect(harness.idleNotifications == 1)
    }

    @Test func shutdownDuringActiveCustomSessionClosesWithTheCustomTrigger() {
        let harness = Harness(customTriggerResults: [true, true])
        harness.controller.setEnabled(true)
        harness.startActiveSession()
        #expect(harness.customTriggerCalls == 1)

        harness.controller.shutdown()

        #expect(harness.customTriggerCalls == 2)
        #expect(harness.functionKeyEvents.isEmpty)
        #expect(harness.controller.phase == .idle)
    }
}

private final class Harness {
    let scheduler = ManualScheduler()
    var functionKeyEvents: [Bool] = []
    var functionKeyResults: [Bool]
    var customTriggerResults: [Bool?]
    var customStopsWithFunctionKey: Bool
    var customTriggerCalls = 0
    var customHoldResults: [Bool]
    var customHoldEvents: [Bool] = []
    var customUsesHold: Bool
    var enqueuedAudio: [[Int16]] = []
    var drainCompletions: [() -> Void] = []
    var failures: [VoiceFnTapFailure] = []
    var idleNotifications = 0
    var logs: [String] = []
    lazy var controller = VoiceFnTapSessionController(
        schedule: scheduler.schedule,
        setFunctionKeyPressed: { [unowned self] pressed in
            functionKeyEvents.append(pressed)
            return functionKeyResults.isEmpty ? true : functionKeyResults.removeFirst()
        },
        performCustomTrigger: { [unowned self] in
            customTriggerCalls += 1
            return customTriggerResults.isEmpty ? nil : customTriggerResults.removeFirst()
        },
        performCustomTriggerHold: { [unowned self] pressed in
            customHoldEvents.append(pressed)
            return customHoldResults.isEmpty ? true : customHoldResults.removeFirst()
        },
        customTriggerUsesHold: { [unowned self] in customUsesHold },
        customTriggerStopsWithFunctionKey: { [unowned self] in
            customStopsWithFunctionKey
        },
        enqueueAudio: { [unowned self] samples in
            enqueuedAudio.append(samples)
        },
        drainAudio: { [unowned self] _, completion in
            drainCompletions.append(completion)
        },
        onFailure: { [unowned self] failure in
            failures.append(failure)
        },
        onSessionIdle: { [unowned self] in
            idleNotifications += 1
        },
        logger: { [unowned self] message in logs.append(message) },
        uptime: { [unowned self] in scheduler.currentTime }
    )

    init(
        functionKeyResults: [Bool] = [],
        customTriggerResults: [Bool?] = [],
        customUsesHold: Bool = false,
        customHoldResults: [Bool] = [],
        customStopsWithFunctionKey: Bool = false
    ) {
        self.functionKeyResults = functionKeyResults
        self.customTriggerResults = customTriggerResults
        self.customUsesHold = customUsesHold
        self.customHoldResults = customHoldResults
        self.customStopsWithFunctionKey = customStopsWithFunctionKey
    }

    func startActiveSession() {
        #expect(controller.startVoice())
        scheduler.advance(by: 0.15)
        scheduler.advance(by: 0.12)
    }

    func completeNextDrain() {
        #expect(!drainCompletions.isEmpty)
        drainCompletions.removeFirst()()
    }
}

private final class ManualScheduler {
    private struct Entry {
        let id: Int
        let deadline: TimeInterval
        let operation: () -> Void
    }

    private(set) var currentTime: TimeInterval = 0
    private var nextID = 0
    private var entries: [Entry] = []
    private var cancelledIDs = Set<Int>()

    lazy var schedule: VoiceFnTapSessionController.Scheduler = { [unowned self] delay, operation in
        nextID += 1
        let id = nextID
        entries.append(Entry(id: id, deadline: currentTime + delay, operation: operation))
        return VoiceFnTapScheduledTask { [weak self] in
            self?.cancelledIDs.insert(id)
        }
    }

    func advance(by interval: TimeInterval) {
        let target = currentTime + interval
        while let next = entries
            .filter({ !cancelledIDs.contains($0.id) && $0.deadline <= target })
            .min(by: { $0.deadline < $1.deadline })
        {
            entries.removeAll { $0.id == next.id }
            currentTime = next.deadline
            next.operation()
        }
        currentTime = target
    }

    func runAll() {
        while let deadline = entries
            .filter({ !cancelledIDs.contains($0.id) })
            .map(\.deadline)
            .min()
        {
            advance(by: max(0, deadline - currentTime))
        }
    }
}
