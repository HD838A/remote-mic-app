import Foundation
import SayAllMacRemoteCore

struct WebRemoteAutoRecoveryPolicy: Equatable {
    static let automaticRetryLimit = 3
    static let renewLeadTime: TimeInterval = 15
    static let retryDelay: TimeInterval = 1.5

    private(set) var automaticRetryCount = 0
    private(set) var isPaused = false

    var remainingAutomaticRetries: Int {
        max(0, Self.automaticRetryLimit - automaticRetryCount)
    }

    var canAutomaticallyRecover: Bool {
        !isPaused && remainingAutomaticRetries > 0
    }

    mutating func reset() {
        automaticRetryCount = 0
        isPaused = false
    }

    mutating func closeDialog() {
        automaticRetryCount = 0
        isPaused = true
    }

    mutating func openDialog() {
        isPaused = false
    }

    mutating func consumeAutomaticRetry() -> Bool {
        guard canAutomaticallyRecover else { return false }
        automaticRetryCount += 1
        return true
    }

    static func isTransient(_ failure: HostRemoteSessionFailure) -> Bool {
        switch failure {
        case .networkUnavailable, .invalidResponse:
            return true
        case .signInRequired, .deviceBindingRequired, .plusRequired, .upgradeRequired, .unavailable:
            return false
        }
    }

    static func shouldRetryFailure(
        previousState: WebRemoteSessionState,
        failureIsTransient: Bool
    ) -> Bool {
        if case .waitingForPhone = previousState { return true }
        return failureIsTransient
    }

    /// 中继客户端只暴露字符串失败原因；未扫码或等待扫码阶段的失败按二维码失效处理，
    /// 已扫码/已连接后的未知失败直接展示，避免意外重新生成会话。
    static func shouldRetryRelayFailure(previousState: WebRemoteSessionState) -> Bool {
        switch previousState {
        case .connecting, .waitingForPhone:
            return true
        default:
            return false
        }
    }

    /// 自动续期/重试开始后，用户可能刚好扫码进入等待确认或已连接；
    /// 此时不能再用新会话覆盖正在进行的连接。
    static func canCompleteAutomaticStart(
        auto: Bool,
        state: WebRemoteSessionState
    ) -> Bool {
        !auto || state == .connecting
    }

    static func renewalDelay(
        for state: WebRemoteSessionState,
        now: Date = Date()
    ) -> TimeInterval? {
        guard case let .waitingForPhone(_, _, expiresAt) = state,
              let expiresAt
        else { return nil }
        return max(0, expiresAt.timeIntervalSince(now) - renewLeadTime)
    }
}
