import Foundation

protocol HIDRemoteScheduledTask: AnyObject {
    func cancel()
}

protocol HIDRemoteScheduling {
    @discardableResult
    func schedule(
        afterMilliseconds: UInt64,
        repeatingEveryMilliseconds: UInt64?,
        _ action: @escaping () -> Void
    ) -> HIDRemoteScheduledTask
}

enum HIDRemoteTiming {
    static let doubleClickMilliseconds: UInt64 = 300
    static let longPressMilliseconds: UInt64 = 550
    static let repeatStartMilliseconds: UInt64 = 350
    /// 翻页每次都要定位滚动容器，按住重复时不能跟着 100ms 的节奏走。
    /// 像素整页通常 1～2 块（最多 60ms 间隔），留出余量沿用 320ms。
    static let pageRepeatMinimumMilliseconds: UInt64 = 320
    /// 行回退最多 120 行 = 12 块 × 60ms = 660ms；留出余量，避免下一页取消上一页的最后一块。
    static let pageRepeatLineWheelMinimumMilliseconds: UInt64 = 700

    static func pageRepeatMinimumMilliseconds(for unit: ScrollPageWheelUnit) -> UInt64 {
        unit == .line ? pageRepeatLineWheelMinimumMilliseconds : pageRepeatMinimumMilliseconds
    }
    static let stableReleaseMilliseconds: UInt64 = 600
    static let permissionPollMilliseconds: UInt64 = 1_000
    static let appSwitcherTimeoutMilliseconds: UInt64 = 15_000
    static let appSwitcherFrontmostPollMilliseconds: UInt64 = 500
    static let appSwitcherConfirmationProbeMilliseconds: UInt64 = 300
    static let appSwitcherMinimizedRestoreProbeMilliseconds: UInt64 = 500
    static let appSwitcherMinimizedRestoreRetryMilliseconds: UInt64 = 400
    static let appSwitcherModifierWatchdogMilliseconds: UInt64 = 1_000
    static let appSwitcherExposeCloseMilliseconds: UInt64 = 200
    static let appSwitcherForegroundEnsureMilliseconds: UInt64 = 300
    static let appSwitcherSingleWindowDirectRestoreMilliseconds: UInt64 = 150
    static let appSwitcherWindowPickerEntryMilliseconds: UInt64 = 80
    static let appSwitcherArrowNavigationCheckMilliseconds: UInt64 = 250
    static let appSwitcherOpenVerificationMilliseconds: UInt64 = 320
    static let appSwitcherSingleWindowReassertMilliseconds: UInt64 = 400
    static let appSwitcherVisibilityProbeMilliseconds: [UInt64] = [0, 150, 500, 1_000]

    static func repeatIntervalMilliseconds(for button: RemoteButton) -> UInt64? {
        switch button {
        case .back: 50
        case .up, .down, .left, .right, .volumeUp, .volumeDown: 100
        default: nil
        }
    }
}

final class DispatchHIDRemoteScheduledTask: HIDRemoteScheduledTask {
    private let source: DispatchSourceTimer

    init(source: DispatchSourceTimer) {
        self.source = source
    }

    func cancel() {
        source.cancel()
    }
}

struct DispatchHIDRemoteScheduler: HIDRemoteScheduling {
    let queue: DispatchQueue

    init(queue: DispatchQueue = .main) {
        self.queue = queue
    }

    func schedule(
        afterMilliseconds: UInt64,
        repeatingEveryMilliseconds: UInt64?,
        _ action: @escaping () -> Void
    ) -> HIDRemoteScheduledTask {
        let source = DispatchSource.makeTimerSource(queue: queue)
        let deadline = DispatchTime.now() + .milliseconds(Int(clamping: afterMilliseconds))
        if let repeatingEveryMilliseconds {
            source.schedule(
                deadline: deadline,
                repeating: .milliseconds(Int(clamping: repeatingEveryMilliseconds))
            )
        } else {
            source.schedule(deadline: deadline)
        }
        source.setEventHandler(handler: action)
        source.resume()
        return DispatchHIDRemoteScheduledTask(source: source)
    }
}
