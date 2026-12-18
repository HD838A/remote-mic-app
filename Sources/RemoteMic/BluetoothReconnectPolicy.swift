import Foundation

struct BluetoothReconnectPolicy {
    static let baseDelay: TimeInterval = 3
    static let maximumDelay: TimeInterval = 60
    static let jitterRatio = 0.1
    static let cachedTargetProbeInterval: TimeInterval = 60

    /// 一次连接至少要存活这么久，断开时才被视为「成功过」并清零退避计数。
    ///
    /// 现场日志（2026-12-16 夜间）：ATVV 通道与 HID monitor 对同一台遥控器互相挤下线，
    /// 每 5-12 秒一轮「连接建立→断开」。旧实现把 `reset()` 挂在 CAPS 成功的那一刻，
    /// 每轮都被记成成功，指数退避永远停在 3s（实测 300-670 轮/小时，整夜唤醒 wifibt
    /// 上千次）。清零必须等到连接被证明稳定，而不是被建立。
    static let stabilityWindow: TimeInterval = 30

    private(set) var consecutiveFailureCount = 0
    private(set) var allowsCachedTargetRetrieval = true
    private var nextCachedTargetProbeAt: TimeInterval?
    private var connectedAtUptime: TimeInterval?

    var connectionStabilityWindow: TimeInterval { Self.stabilityWindow }

    /// 在协议握手完成（`ATVV CAPS` 确认）时调用：只记录建立时刻，不再清零计数。
    mutating func markConnected(at uptime: TimeInterval) {
        connectedAtUptime = uptime
    }

    /// 在连接断开时调用。返回本次连接是否活过了稳定窗口：
    /// 稳定连接清零退避计数（下一次断开从头退避）；短命连接保留计数，
    /// 让指数退避继续滚向 `maximumDelay`。
    @discardableResult
    mutating func markDisconnected(at uptime: TimeInterval) -> Bool {
        let connectedAt = connectedAtUptime
        connectedAtUptime = nil
        guard let connectedAt, uptime - connectedAt >= Self.stabilityWindow else {
            return false
        }
        reset()
        return true
    }

    /// A failed cached target stays bypassed between bounded probes. Keep that state
    /// when retrieval returns no peripheral so the scan window can still expire.
    mutating func shouldRetrieveCachedTarget(at uptime: TimeInterval) -> Bool {
        if allowsCachedTargetRetrieval { return true }
        guard let nextCachedTargetProbeAt, uptime >= nextCachedTargetProbeAt else {
            return false
        }
        self.nextCachedTargetProbeAt = uptime + Self.cachedTargetProbeInterval
        return true
    }

    mutating func nextAutomaticDelay(
        bypassCachedTarget: Bool,
        jitterUnit: Double,
        uptime: TimeInterval = ProcessInfo.processInfo.systemUptime
    ) -> TimeInterval {
        consecutiveFailureCount += 1
        if bypassCachedTarget {
            allowsCachedTargetRetrieval = false
            nextCachedTargetProbeAt = uptime + Self.cachedTargetProbeInterval
        }

        let exponent = min(consecutiveFailureCount - 1, 5)
        let nominalDelay = min(
            Self.maximumDelay,
            Self.baseDelay * pow(2, Double(exponent))
        )
        let normalizedJitter = min(1, max(0, jitterUnit))
        let jitterFactor = (1 - Self.jitterRatio) +
            (normalizedJitter * Self.jitterRatio * 2)
        return min(Self.maximumDelay, nominalDelay * jitterFactor)
    }

    mutating func reset() {
        consecutiveFailureCount = 0
        allowsCachedTargetRetrieval = true
        nextCachedTargetProbeAt = nil
        connectedAtUptime = nil
    }
}
