import Foundation

/// This controller accepts ordinary remote buttons only. Voice session edges never enter it.
final class RemoteButtonInteractionController {
    private final class Interaction {
        let id = UUID()
        let snapshot: RemoteButtonInteractionSnapshot
        let valid: () -> Bool
        let perform: (ButtonTrigger, ConfiguredButtonAction) -> Bool
        let beginHold: ((ConfiguredButtonAction) -> Bool)?
        let endHold: ((String) -> Void)?
        let beginMotion: ((RemoteButton, ConfiguredButtonAction) -> MouseMotionToken?)?
        let endMotion: ((MouseMotionToken, String) -> Void)?
        var pressed = true
        var second = false
        var waiting = false
        var consumed = false
        var holding = false
        var motionToken: MouseMotionToken?
        var count = 0
        var timer: HIDRemoteScheduledTask?
        var longTimer: HIDRemoteScheduledTask?
        var guardTimer: HIDRemoteScheduledTask?
        init(snapshot: RemoteButtonInteractionSnapshot, valid: @escaping () -> Bool,
             perform: @escaping (ButtonTrigger, ConfiguredButtonAction) -> Bool,
             beginHold: ((ConfiguredButtonAction) -> Bool)? = nil,
             endHold: ((String) -> Void)? = nil,
             beginMotion: ((RemoteButton, ConfiguredButtonAction) -> MouseMotionToken?)? = nil,
             endMotion: ((MouseMotionToken, String) -> Void)? = nil) {
            self.snapshot = snapshot
            self.valid = valid
            self.perform = perform
            self.beginHold = beginHold
            self.endHold = endHold
            self.beginMotion = beginMotion
            self.endMotion = endMotion
        }
    }

    private let scheduler: HIDRemoteScheduling
    private var interactions: [RemoteButton: Interaction] = [:]

    init(scheduler: HIDRemoteScheduling = DispatchHIDRemoteScheduler()) {
        self.scheduler = scheduler
    }

    func isTracking(_ button: RemoteButton) -> Bool { interactions[button] != nil }

    func handle(_ phase: RemoteButtonPhase, button: RemoteButton,
                snapshot: @autoclosure () -> RemoteButtonInteractionSnapshot,
                valid: @escaping () -> Bool,
                perform: @escaping (ButtonTrigger, ConfiguredButtonAction) -> Bool,
                beginHold: ((ConfiguredButtonAction) -> Bool)? = nil,
                endHold: ((String) -> Void)? = nil,
                beginMotion: ((RemoteButton, ConfiguredButtonAction) -> MouseMotionToken?)? = nil,
                endMotion: ((MouseMotionToken, String) -> Void)? = nil) {
        if phase == .release { release(button); return }
        if let current = interactions[button] {
            guard current.waiting else { return }
            current.timer?.cancel()
            current.pressed = true
            current.second = true
            current.waiting = false
            scheduleLong(button, current)
            return
        }
        let current = Interaction(snapshot: snapshot(), valid: valid, perform: perform,
                                  beginHold: beginHold, endHold: endHold,
                                  beginMotion: beginMotion, endMotion: endMotion)
        interactions[button] = current
        guard current.snapshot.unavailableReason == nil, valid() else {
            current.consumed = true
            AppLogger.shared.write("BUTTON HOLD operation_id=\(current.id.uuidString) phase=blocked result=unsupported button=\(button.rawValue)")
            return
        }
        current.guardTimer = scheduler.schedule(afterMilliseconds: 100, repeatingEveryMilliseconds: 100) { [weak self, weak current] in
            guard let self, let current, !current.valid() else { return }
            self.cancel(button, reason: "context_changed")
        }
        let mode = current.snapshot.mode!
        // 「单击按住 / 长按按住」与重复方式并列：按住即把对应动作里的方向键按下去，松手才抬起。
        // 单击按住配了双击时先等双击窗口；长按按住走长按阈值。
        if mode.isHoldDown {
            if mode == .singleHold, current.snapshot.recognizesDouble {
                let delay = max(UInt64(current.snapshot.settings.doubleClickMilliseconds),
                                UInt64(current.snapshot.repeatSingleStartMilliseconds ?? 0))
                AppLogger.shared.write(
                    "BUTTON HOLD operation_id=\(current.id.uuidString) phase=hold_waiting " +
                        "start_ms=\(delay) double_ms=\(current.snapshot.settings.doubleClickMilliseconds)"
                )
                current.timer = schedule(button, current, after: delay) { owner, value in
                    guard value.pressed, !value.second else { return }
                    owner.startHold(button, value)
                }
            } else if mode == .singleHold {
                startHold(button, current)
            } else {
                scheduleLong(button, current)
            }
            return
        }
        if mode == .repeatSingle {
            let learnedStart = UInt64(current.snapshot.repeatSingleStartMilliseconds ?? 0)
            if !current.snapshot.recognizesDouble {
                if current.snapshot.single.isMouseMove {
                    startMotion(button, current, trigger: .singleClick)
                } else {
                    fire(button, current, .singleClick)
                    scheduleRepeat(button, current, .singleClick,
                                   delay: max(HIDRemoteTiming.repeatStartMilliseconds, learnedStart))
                }
            } else {
                let delay = max(UInt64(current.snapshot.settings.doubleClickMilliseconds), learnedStart)
                AppLogger.shared.write(
                    "BUTTON HOLD operation_id=\(current.id.uuidString) phase=waiting " +
                        "repeat_start_ms=\(delay) double_ms=\(current.snapshot.settings.doubleClickMilliseconds)"
                )
                current.timer = schedule(button, current, after: delay) { owner, value in
                    guard value.pressed, !value.second else { return }
                    if value.snapshot.single.isMouseMove {
                        owner.startMotion(button, value, trigger: .singleClick)
                    } else {
                        owner.fire(button, value, .singleClick)
                        owner.scheduleRepeat(button, value, .singleClick, delay: value.snapshot.repeatInterval)
                    }
                }
            }
        } else if !current.snapshot.recognizesDouble && !current.snapshot.recognizesLong {
            fire(button, current, .singleClick)
        } else {
            scheduleLong(button, current)
        }
    }

    private func release(_ button: RemoteButton) {
        guard let current = interactions[button], current.pressed else { return }
        current.pressed = false
        current.timer?.cancel()
        current.longTimer?.cancel()
        if current.consumed { cancel(button, reason: "released"); return }
        if current.second {
            fire(button, current, .doubleClick)
            cancel(button, reason: "double_completed")
        } else if current.snapshot.recognizesDouble {
            current.waiting = true
            current.timer = schedule(button, current, after: UInt64(current.snapshot.settings.doubleClickMilliseconds)) { owner, value in
                owner.fire(button, value, .singleClick)
                owner.cancel(button, reason: "single_completed")
            }
        } else {
            fire(button, current, .singleClick)
            cancel(button, reason: "single_completed")
        }
    }

    private func scheduleLong(_ button: RemoteButton, _ current: Interaction) {
        guard current.snapshot.recognizesLong,
              !(current.second && current.snapshot.mode == .repeatSingle) else { return }
        current.longTimer = schedule(button, current, after: UInt64(current.snapshot.settings.longPressMilliseconds)) { owner, value in
            guard value.pressed else { return }
            // 长按按住：阈值处不是执行一次长按动作，而是把它一直按住。
            if value.snapshot.mode == .longHold {
                owner.startHold(button, value)
                return
            }
            if value.snapshot.mode == .repeatLong, value.snapshot.long.isMouseMove {
                owner.startMotion(button, value, trigger: .longPress)
                return
            }
            owner.fire(button, value, .longPress)
            if value.snapshot.mode == .repeatLong {
                owner.scheduleRepeat(button, value, .longPress, delay: value.snapshot.repeatInterval)
            }
        }
    }

    private func scheduleRepeat(_ button: RemoteButton, _ current: Interaction,
                                _ trigger: ButtonTrigger, delay: UInt64) {
        // 按住执行把目标键真正按住，由系统负责自动重复；这里不再补发离散动作。
        guard interactions[button] === current, current.snapshot.repeatAllowed,
              !(current.snapshot.mode?.isHoldDown ?? false) else { return }
        current.timer = schedule(button, current, after: delay) { owner, value in
            guard value.pressed else { return }
            MainThreadStallMonitor.enterPhase(.repeatTick)
            defer { MainThreadStallMonitor.leavePhase(.repeatTick) }
            owner.fire(button, value, trigger)
            owner.scheduleRepeat(button, value, trigger, delay: value.snapshot.repeatInterval)
        }
    }

    private func fire(_ button: RemoteButton, _ current: Interaction, _ trigger: ButtonTrigger) {
        guard interactions[button] === current, current.valid() else {
            cancel(button, reason: "context_changed"); return
        }
        let action = trigger == .singleClick ? current.snapshot.single :
            (trigger == .doubleClick ? current.snapshot.double : current.snapshot.long)
        current.consumed = true
        current.count += 1
        MainThreadStallMonitor.enterPhase(.actionPerform)
        defer { MainThreadStallMonitor.leavePhase(.actionPerform) }
        if !current.perform(trigger, action) { cancel(button, reason: "action_failed") }
    }

    /// 进入按住：只发一次按下，由 `KeyboardHoldExecution` 负责系统级自动重复，松键时抬起。
    private func startHold(_ button: RemoteButton, _ current: Interaction) {
        guard interactions[button] === current, current.pressed, current.valid() else {
            cancel(button, reason: "context_changed")
            return
        }
        guard let action = current.snapshot.holdDownAction,
              let beginHold = current.beginHold else {
            cancel(button, reason: "hold_unavailable")
            return
        }
        current.consumed = true
        current.count += 1
        current.holding = true
        if !beginHold(action) {
            current.holding = false
            cancel(button, reason: "hold_failed")
        }
    }

    /// 进入鼠标连续移动：由共享引擎按 8ms 节拍推进，松键时结束。
    private func startMotion(
        _ button: RemoteButton,
        _ current: Interaction,
        trigger: ButtonTrigger
    ) {
        guard interactions[button] === current, current.pressed, current.valid() else {
            cancel(button, reason: "context_changed")
            return
        }
        let action = trigger == .longPress ? current.snapshot.long : current.snapshot.single
        guard action.isMouseMove, let beginMotion = current.beginMotion else {
            cancel(button, reason: "motion_unavailable")
            return
        }
        current.consumed = true
        current.count += 1
        guard let token = beginMotion(button, action) else {
            cancel(button, reason: "motion_failed")
            return
        }
        current.motionToken = token
    }

    private func schedule(_ button: RemoteButton, _ current: Interaction, after delay: UInt64,
                          action: @escaping (RemoteButtonInteractionController, Interaction) -> Void) -> HIDRemoteScheduledTask {
        scheduler.schedule(afterMilliseconds: delay, repeatingEveryMilliseconds: nil) { [weak self, weak current] in
            guard let self, let current, self.interactions[button] === current else { return }
            action(self, current)
        }
    }

    func cancel(_ button: RemoteButton, reason: String) {
        guard let current = interactions.removeValue(forKey: button) else { return }
        current.timer?.cancel()
        current.longTimer?.cancel()
        current.guardTimer?.cancel()
        if current.holding {
            current.holding = false
            // 无论因为松键、断连还是上下文变化结束，都必须把系统里的键抬起来。
            current.endHold?(reason)
        }
        if let token = current.motionToken {
            current.motionToken = nil
            current.endMotion?(token, reason)
        }
        AppLogger.shared.write("BUTTON HOLD operation_id=\(current.id.uuidString) phase=completed reason=\(reason) count=\(current.count) external_result=unknown")
    }

    func cancelAll(reason: String) {
        for button in Array(interactions.keys) { cancel(button, reason: reason) }
    }

    deinit { cancelAll(reason: "disposed") }
}
