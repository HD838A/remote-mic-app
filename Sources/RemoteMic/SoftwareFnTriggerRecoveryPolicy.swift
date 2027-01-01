import Foundation

/// State for one software Fn hold after its first synthetic key-down was
/// submitted. The first attempt may leak back to SayAll's session tap when a
/// cold-activated target input method is not ready to consume it yet.
struct SoftwareFnTriggerRecovery: Equatable {
    let operationID: UInt64
    let attemptStartedAt: TimeInterval
    private(set) var echoObservedAt: TimeInterval?
    private(set) var retryStartedAt: TimeInterval?
    private(set) var retryDownAt: TimeInterval?

    var retryUsed: Bool { retryStartedAt != nil }
    var retryDownSent: Bool { retryDownAt != nil }
    var isRetryGap: Bool { retryStartedAt != nil && retryDownAt == nil }

    /// Returns true only for the first observed synthetic Fn echo of this attempt.
    @discardableResult
    mutating func observeEcho(at time: TimeInterval) -> Bool {
        guard echoObservedAt == nil else { return false }
        echoObservedAt = time
        return true
    }

    mutating func markRetryStarted(at time: TimeInterval) {
        guard retryStartedAt == nil else { return }
        retryStartedAt = time
    }

    mutating func markRetryDown(at time: TimeInterval) {
        guard retryStartedAt != nil, retryDownAt == nil else { return }
        retryDownAt = time
    }
}

enum SoftwareFnTriggerRecoveryAction: Equatable {
    case none
    case beginRetry
    case sendRetryDown
}

/// Bounded recovery policy for the software Fn hold trigger.
///
/// A retry is allowed only when both public failure signals agree:
/// 1. the synthetic Fn down was observed back on SayAll's session tap, and
/// 2. CoreAudio's virtual-input reader observation is definitively closed.
///
/// The policy never touches audio buffers. The caller must keep the
/// `VoiceStartAudioGate` prefix buffered until the reader opens or the hard
/// gate deadline produces an explicit forced failure.
enum SoftwareFnTriggerRecoveryPolicy {
    static let echoGrace: TimeInterval = 0.08
    static let retryGap: TimeInterval = 0.06
    static let extendedMaximumWait: TimeInterval = 1.2

    static func begin(
        operationID: UInt64,
        at time: TimeInterval
    ) -> SoftwareFnTriggerRecovery {
        SoftwareFnTriggerRecovery(
            operationID: operationID,
            attemptStartedAt: time
        )
    }

    static func shouldDeferNormalRelease(
        gateWaiting: Bool,
        recovery: SoftwareFnTriggerRecovery?
    ) -> Bool {
        gateWaiting && recovery != nil
    }

    /// Advances the retry state once per gate poll. The caller performs the
    /// returned synthetic Fn edge and leaves the logical voice-key latch held.
    static func action(
        for recovery: inout SoftwareFnTriggerRecovery,
        now: TimeInterval,
        readerOpen: Bool?,
        sessionActive: Bool
    ) -> SoftwareFnTriggerRecoveryAction {
        guard sessionActive, readerOpen == false else { return .none }
        guard let echoObservedAt = recovery.echoObservedAt else { return .none }
        if recovery.retryStartedAt == nil {
            guard now - echoObservedAt >= echoGrace else { return .none }
            recovery.markRetryStarted(at: now)
            return .beginRetry
        }
        guard let retryStartedAt = recovery.retryStartedAt,
              recovery.retryDownAt == nil,
              now - retryStartedAt >= retryGap
        else { return .none }
        recovery.markRetryDown(at: now)
        return .sendRetryDown
    }
}
