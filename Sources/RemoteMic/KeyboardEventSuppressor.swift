import AppKit
import CoreGraphics
import Foundation

private func keyboardEventSuppressorCallback(
    proxy: CGEventTapProxy,
    type: CGEventType,
    event: CGEvent,
    userInfo: UnsafeMutableRawPointer?
) -> Unmanaged<CGEvent>? {
    guard let userInfo else { return Unmanaged.passUnretained(event) }
    let suppressor = Unmanaged<KeyboardEventSuppressor>
        .fromOpaque(userInfo)
        .takeUnretainedValue()
    return suppressor.handle(type: type, event: event)
        ? nil
        : Unmanaged.passUnretained(event)
}

/// 系统禁用 tap 后的恢复状态。
///
/// 系统在回调变慢或用户输入介入时会禁用 session tap。原地重新启用同一个 tap
/// 可能反复触发慢回调，让整个登录会话的每个输入事件都付出代价；因此本次运行
/// 保持 fail-open，只在明确的安全边界（新的语音会话开始）重试一次。
/// 每次系统禁用各允许一次重试；再次禁用后在下一次语音会话再试。
struct SystemDisableRecovery {
    private(set) var disabledBySystem = false

    mutating func noteDisabledBySystem() {
        disabledBySystem = true
    }

    mutating func consumeVoiceSessionRetry() -> Bool {
        guard disabledBySystem else { return false }
        disabledBySystem = false
        return true
    }

    mutating func reset() {
        disabledBySystem = false
    }
}

final class KeyboardEventSuppressor {
    private static let systemDefinedEventTypeRawValue: UInt32 = 14
    // Native HID delivery can trail the raw report by over 300 ms, including
    // arriving after release. Keep a bounded allowance for each expected edge.
    private static let nativeDeliveryWindow: TimeInterval = 0.5

    private struct PendingEvent {
        let event: RemoteNativeEvent
        let edge: RemoteEventEdge
        let armedAt: TimeInterval
        let expiresAt: TimeInterval
        /// 由 HID 报告线程提前登记，而不是主线程按报告登记。
        var prearmed: Bool = false
    }

    private let hardwareModifierState: ShortcutHardwareModifierState
    private let lock = NSLock()
    private let uptime: () -> TimeInterval
    private let logger: (String) -> Void
    private var pendingEvents: [PendingEvent] = []
    private var heldEventCounts: [RemoteNativeEvent: Int] = [:]
    // Only a native down actually consumed by this tap owns an early native up.
    private var nativeDownsAwaitingUp: [RemoteNativeEvent: Int] = [:]
    // 报告线程提前登记、并已被原生按下认领的按下，按按下顺序逐个配对。
    //
    // 每条认领只对应一次按下：原生按下消费一条提前登记记录时入队一条，主线程
    // 随后为同一次按下执行 `arm` 时出队一条。这里必须是队列而不是计数，也不能
    // 在松键时按事件整体清空：快速连按时 `up 1` 与 `down 2` 会交错到达，
    // 「松键就清空」会删掉第二次按下仍需的认领，主线程随后为它多追加一条待匹配
    // 记录，在窗口期内吞掉实体键盘的音量键。
    // 认领带过期时刻：主线程若因权限撤销、设备移除等路径没有为该按下执行
    // `arm`，认领也不能永久生效，否则下一次真实按下会被误判成重复登记。
    private var prearmedDownsClaimed: [RemoteNativeEvent: [TimeInterval]] = [:]
    private var earlyNativeUps: [RemoteNativeEvent: Int] = [:]
    // Diagnostic-only: bounded to the remote's known native descriptors.
    private var recentUnclaimedDowns: [RemoteNativeEvent: TimeInterval] = [:]
    // 已放行的原生命中属于系统，直到它的松开也走完为止。只吞掉 up 会让系统
    // 认为按键仍按住并继续连发：音量键会一直加音量，方向键会一直移动光标。
    // 键盘描述符（方向键、回车、Esc 等）与系统键共用同一本账。
    private var passedNativeDowns = Set<RemoteNativeEvent>()
    private var passedNativeReleases: [RemoteNativeEvent: Int] = [:]
    private static let knownNativeEvents = Set(RemoteButton.allCases.flatMap { $0.nativeEvents })
    private var eventTap: CFMachPort?
    private var runLoopSource: CFRunLoopSource?
    /// Keeps the callback's `userInfo` object alive for the tap lifetime.
    private var tapOwner: Unmanaged<KeyboardEventSuppressor>?
    /// 最近 arm 过的事件（带过期时刻），仅用于诊断日志：只有与这些事件相关的
    /// 未命中才值得记录，避免被无关键盘输入淹没。
    private var recentArmed: [(event: RemoteNativeEvent, until: TimeInterval)] = []
    private var prearmEnabled = false
    /// 由锁保护；系统禁用 tap 后记住需要在下一个语音会话重试恢复。
    private var systemDisableRecovery = SystemDisableRecovery()
    private let syntheticReleaseLock = NSLock()
    private var syntheticFunctionKeyReleaseWaiters: [() -> Void] = []

    private(set) var isRunning = false

    /// 是否接受来自 HID 回调线程的提前登记。与 `isRunning` 分开加锁维护，
    /// 避免跨线程读写同一个非原子布尔值。
    var acceptsPrearm: Bool {
        lock.lock()
        defer { lock.unlock() }
        return prearmEnabled
    }

    /// Waits for the next synthetic Fn release observed on the session tap.
    /// The caller is responsible for a bounded timeout when the tap is unavailable.
    func observeNextSyntheticFunctionKeyRelease(_ handler: @escaping () -> Void) {
        syntheticReleaseLock.lock()
        syntheticFunctionKeyReleaseWaiters.append(handler)
        syntheticReleaseLock.unlock()
    }

    private func notifySyntheticFunctionKeyRelease() {
        syntheticReleaseLock.lock()
        let waiters = syntheticFunctionKeyReleaseWaiters
        syntheticFunctionKeyReleaseWaiters.removeAll()
        syntheticReleaseLock.unlock()
        guard !waiters.isEmpty else { return }
        DispatchQueue.main.async {
            waiters.forEach { $0() }
        }
    }

    /// 仅用于单元测试：测试进程无法建立真实 `CGEvent` tap，`start()` 必然失败，
    /// 因此单独开放一个小口来验证提前登记的会话边界。生产路径只经 `start()`
    /// 与 `stop()` 改变该状态。
    func setPrearmActiveForTesting(_ active: Bool) {
        lock.lock()
        prearmEnabled = active
        lock.unlock()
    }

    /// Only for proving that the event-tap path fails open while the HID ledger is busy.
    func withLockedStateForTesting(_ body: () -> Void) {
        lock.lock()
        defer { lock.unlock() }
        body()
    }

    init(
        hardwareModifierState: ShortcutHardwareModifierState = ShortcutEventSequence.hardwareModifierState,
        uptime: @escaping () -> TimeInterval = { ProcessInfo.processInfo.systemUptime },
        logger: @escaping (String) -> Void = AppLogger.shared.write
    ) {
        self.hardwareModifierState = hardwareModifierState
        self.uptime = uptime
        self.logger = logger
    }

    @discardableResult
    func start() -> Bool {
        if isRunning { return true }

        let eventMask = CGEventMask(1 << CGEventType.keyDown.rawValue) |
            CGEventMask(1 << CGEventType.keyUp.rawValue) |
            CGEventMask(1 << CGEventType.flagsChanged.rawValue) |
            CGEventMask(1 << Self.systemDefinedEventTypeRawValue)
        let owner = Unmanaged.passRetained(self)
        let context = owner.toOpaque()
        guard let eventTap = CGEvent.tapCreate(
            tap: .cgSessionEventTap,
            place: .headInsertEventTap,
            options: .defaultTap,
            eventsOfInterest: eventMask,
            callback: keyboardEventSuppressorCallback,
            userInfo: context
        ) else {
            owner.release()
            logger("HID FILTER phase=start_failed reason=tap_create_failed tap=session")
            return false
        }
        guard let runLoopSource = CFMachPortCreateRunLoopSource(
            kCFAllocatorDefault,
            eventTap,
            0
        ) else {
            // tapCreate 成功即已在 WindowServer 侧登记端口；此处失败若不释放端口，
            // 该 tap 会残留到进程退出，必须与 stop() 走同一条清理路径。
            let drained = EventTapPort.release(port: eventTap, source: nil)
            if drained {
                owner.release()
            } else {
                logger("HID FILTER phase=owner_retained action=start_cleanup result=fallback reason=tap_thread_unresponsive tap=session")
            }
            logger("HID FILTER phase=start_failed reason=run_loop_source_failed tap=session")
            return false
        }

        hardwareModifierState.reset()
        guard EventTapPort.activate(port: eventTap, source: runLoopSource) else {
            // 端口已在 WindowServer 侧登记，但没能接入 tap 线程：按启动失败处理并
            // 走同一条清理路径。绝不能留下一个已 enable 却无人承接的 tap。
            let drained = EventTapPort.release(port: eventTap, source: runLoopSource)
            if drained {
                owner.release()
            } else {
                logger("HID FILTER phase=owner_retained action=start_cleanup result=fallback reason=tap_thread_unresponsive tap=session")
            }
            logger("HID FILTER phase=start_failed reason=tap_activation_failed tap=session")
            return false
        }
        lock.lock()
        self.eventTap = eventTap
        self.runLoopSource = runLoopSource
        self.tapOwner = owner
        prearmEnabled = true
        systemDisableRecovery.reset()
        lock.unlock()
        isRunning = true
        logger("HID FILTER phase=started result=active tap=session")
        return true
    }

    func stop() {
        let wasRunning = isRunning
        hardwareModifierState.reset()
        // 回调跑在 tap 专用线程上，端口引用由主线程写入，必须加锁交接。
        lock.lock()
        let port = eventTap
        let source = runLoopSource
        let owner = tapOwner
        eventTap = nil
        runLoopSource = nil
        tapOwner = nil
        prearmEnabled = false
        systemDisableRecovery.reset()
        pendingEvents.removeAll()
        heldEventCounts.removeAll()
        nativeDownsAwaitingUp.removeAll()
        prearmedDownsClaimed.removeAll()
        earlyNativeUps.removeAll()
        recentUnclaimedDowns.removeAll()
        passedNativeDowns.removeAll()
        passedNativeReleases.removeAll()
        recentArmed.removeAll()
        lock.unlock()
        let drained = EventTapPort.release(port: port, source: source)
        if drained {
            owner?.release()
        } else if owner != nil {
            // The tap thread may still be in a callback. Keep the owner alive;
            // the port is invalid, so this is a bounded leak instead of a crash.
            logger("HID FILTER phase=stop_deferred result=owner_retained reason=tap_thread_unresponsive tap=session")
        }
        isRunning = false
        if wasRunning { logger("HID FILTER phase=stopped result=inactive tap=session") }
    }

    /// 系统禁用 tap 后，在下一个安全边界恢复：新的语音会话开始。
    ///
    /// 返回是否提交了重新启用请求。重试只在系统禁用后执行一次；若系统再次
    /// 禁用，下一次语音会话再重试一次。语音会话开始不在输入投递的关键路径上，
    /// 这里重试不会重现「超时 → 立即启用 → 再超时」的循环。
    @discardableResult
    func reenableAfterSystemDisable() -> Bool {
        guard isRunning else { return false }
        lock.lock()
        let shouldRetry = systemDisableRecovery.consumeVoiceSessionRetry()
        let tap = eventTap
        lock.unlock()
        guard shouldRetry else { return false }
        guard let tap else {
            logger("HID FILTER phase=reenable_requested result=unavailable cause=voice_session tap=session")
            return false
        }
        CGEvent.tapEnable(tap: tap, enable: true)
        logger("HID FILTER phase=reenable_requested result=submitted cause=voice_session tap=session")
        return true
    }

    func arm(button: RemoteButton, edge: RemoteEventEdge) {
        arm(nativeEvents: button.nativeEvents, edge: edge)
    }

    func arm(nativeEvents: Set<RemoteNativeEvent>, edge: RemoteEventEdge) {
        guard !nativeEvents.isEmpty else { return }
        let now = uptime()
        lock.lock()
        recentArmed.removeAll { $0.until <= now }
        recentUnclaimedDowns = recentUnclaimedDowns.filter { now - $0.value < Self.nativeDeliveryWindow }
        var precedingDownAges: [(RemoteNativeEvent, Int)] = []
        var passedRawEvents: [RemoteNativeEvent] = []
        // 账本里已有同码按下（通常是实体键盘仍按住）而放弃登记的按下：只用于诊断，
        // 与「原生配对已逃逸」区分开，见 `reason=held_same_key`。
        var heldSameKeyEvents: [RemoteNativeEvent] = []
        for nativeEvent in nativeEvents {
            recentArmed.append((event: nativeEvent, until: now + 1.0))
        }
        pendingEvents.removeAll { $0.expiresAt <= now }
        prearmedDownsClaimed = prearmedDownsClaimed.compactMapValues { claimed in
            let live = claimed.filter { $0 > now }
            return live.isEmpty ? nil : live
        }
        for nativeEvent in nativeEvents {
            switch edge {
            case .down:
                let unclaimed = recentUnclaimedDowns.removeValue(forKey: nativeEvent)
                if let unclaimed {
                    precedingDownAges.append((nativeEvent, Int((now - unclaimed) * 1_000)))
                }
                if passedNativeDowns.contains(nativeEvent) {
                    // Consume the raw pair without creating stale native credits.
                    passedNativeReleases[nativeEvent, default: 0] += 1
                    // 同码键仍在按住时这次按下无法登记，判据保持不变；只把原因与
                    // `escaped_native_pair` 分开，现场才能把一次双跳对应到「键盘
                    // 同码键仍未松开」。
                    heldSameKeyEvents.append(nativeEvent)
                    continue
                }
                heldEventCounts[nativeEvent, default: 0] += 1
                if heldEventCounts[nativeEvent] != 1 { nativeDownsAwaitingUp.removeValue(forKey: nativeEvent) }
                if var claims = prearmedDownsClaimed[nativeEvent], !claims.isEmpty {
                    // 报告线程已经为这一次按下登记过，并且原生事件已消费它。
                    // 只出队一条：队列里剩下的认领属于后续尚未被主线程处理的按下。
                    claims.removeFirst()
                    prearmedDownsClaimed[nativeEvent] = claims.isEmpty ? nil : claims
                    continue
                }
                // 报告线程登记过同一次按下、但原生事件还没到：只保留那一条记录。
                // 再追加一条会让这一次按下占住两个待匹配窗口，随后的实体键盘
                // 音量键会被其中一条吞掉。这里只认报告线程留下的记录，并把它
                // 降级为主线程登记的记录——重叠点击的第二次按下仍需各占一条。
                if let index = pendingEvents.firstIndex(where: {
                    $0.event == nativeEvent && $0.edge == .down && $0.prearmed
                }) {
                    pendingEvents[index].prearmed = false
                    continue
                }
                pendingEvents.append(PendingEvent(
                    event: nativeEvent,
                    edge: edge,
                    armedAt: now,
                    expiresAt: now + Self.nativeDeliveryWindow
                ))
            case .up:
                if let passed = passedNativeReleases[nativeEvent], passed > 0 {
                    passedNativeReleases[nativeEvent] = passed > 1 ? passed - 1 : nil
                    passedRawEvents.append(nativeEvent)
                    continue
                }
                nativeDownsAwaitingUp.removeValue(forKey: nativeEvent)
                // 松键不能清空认领：`up 1` 到达时 `down 2` 的认领往往仍在等主线程
                // 处理，整体清空会让主线程为第二次按下多追加一条待匹配记录。
                // 认领只由主线程的 `arm(.down)` 逐条出队，或按过期时间清理。
                // The native down may still be in flight. Release held-repeat
                // ownership without discarding that unconsumed expected edge.
                let remaining = (heldEventCounts[nativeEvent] ?? 0) - 1
                if remaining > 0 {
                    heldEventCounts[nativeEvent] = remaining
                } else {
                    heldEventCounts.removeValue(forKey: nativeEvent)
                }
                if (earlyNativeUps[nativeEvent] ?? 0) > 0 {
                    let remainingEarly = earlyNativeUps[nativeEvent, default: 0] - 1
                    earlyNativeUps[nativeEvent] = remainingEarly > 0 ? remainingEarly : nil
                    // Its native up already closed the pair. Do not arm a spare up
                    // that could consume a later physical keyboard release.
                    continue
                }
                pendingEvents.append(PendingEvent(
                    event: nativeEvent,
                    edge: edge,
                    armedAt: now,
                    expiresAt: now + Self.nativeDeliveryWindow
                ))
            }
        }
        if pendingEvents.count > 32 {
            pendingEvents.removeFirst(pendingEvents.count - 32)
        }
        lock.unlock()
        // Log after registration so logging cannot delay ownership of native input.
        logger(
            "HID FILTER arm events=\(nativeEvents.map(Self.logToken).sorted().joined(separator: "+")) "
                + "edge=\(edge == .down ? "down" : "up")"
        )
        for native in passedRawEvents {
            logger("HID FILTER phase=arm result=passthrough event=\(Self.logToken(native)) " +
                "edge=\(edge == .down ? "down" : "up") reason=escaped_native_pair source_correlation=timing_only")
        }
        for native in heldSameKeyEvents {
            // 判据不变（这次按下确实没有登记），只换原因码：日志里出现这一行，说明
            // 实体键盘上同一键码仍按住，这一次遥控器按下不可能被事件级拦截。
            logger("HID FILTER phase=arm result=passthrough event=\(Self.logToken(native)) " +
                "edge=down reason=held_same_key")
        }
        for (native, age) in precedingDownAges {
            logger("HID FILTER phase=arm_order event=\(Self.logToken(native)) edge=down preceding_unclaimed_ms=\(age) " +
                "source_correlation=timing_only result=already_passed_through")
        }
    }

    /// 在 HID 报告线程上提前登记原生按下，只追加待匹配记录。
    ///
    /// 系统原生音量事件可能早于主线程处理遥控器报告到达（Intel 现场实测
    /// 200–250 ms），此时主线程的 `arm` 还没执行，事件会被直接放行。这里只
    /// 补充一条按下待匹配记录，不修改按住计数、已放行配对和提前松开状态，
    /// 因此不会与主线程随后执行的 `arm` 语义冲突。
    ///
    /// 调用方的 `acceptsPrearm` 检查与本次登记之间可能插入 `stop()`，所以
    /// 启用状态要在同一把锁内再确认一次，避免停止后仍写入陈旧记录。
    func prearm(nativeEvents: Set<RemoteNativeEvent>) {
        guard !nativeEvents.isEmpty else { return }
        let now = uptime()
        lock.lock()
        defer { lock.unlock() }
        guard prearmEnabled else { return }
        pendingEvents.removeAll { $0.expiresAt <= now }
        for nativeEvent in nativeEvents {
            // 已放行的原生按下仍由 release 保护逻辑接管，不再新增拦截记录。
            guard !passedNativeDowns.contains(nativeEvent) else { continue }
            guard !pendingEvents.contains(where: {
                $0.event == nativeEvent && $0.edge == .down
            }) else { continue }
            pendingEvents.append(PendingEvent(
                event: nativeEvent,
                edge: .down,
                armedAt: now,
                expiresAt: now + Self.nativeDeliveryWindow,
                prearmed: true
            ))
        }
        if pendingEvents.count > 32 {
            pendingEvents.removeFirst(pendingEvents.count - 32)
        }
        recentArmed.removeAll { $0.until <= now }
        for nativeEvent in nativeEvents {
            recentArmed.append((event: nativeEvent, until: now + 1.0))
        }
    }

    func handle(type: CGEventType, event: CGEvent) -> Bool {
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            logger(
                "HID FILTER phase=disabled reason=\(type == .tapDisabledByTimeout ? "timeout" : "user_input") " +
                    "result=fail_open recovery=next_voice_session tap=session"
            )
            // 禁用窗口里的事件不会送到这里，松开的 Fn 边沿可能就此丢失。若保留旧的
            // pressed，之后每个快捷键都会被强行加上 Fn，直到下一次真实按下 Fn。
            // 复位成 unobserved 后，只有新的真实边沿才能让快照的 Fn 重新被信任。
            hardwareModifierState.reset()
            // 这里刻意不清空 passedNativeDowns / passedNativeReleases：tap 禁用窗口
            // 吃掉某次松开时，清空会让主线程随后的 arm(edge: .up) 重新开出待匹配
            // 窗口、把那一次松开吞掉——正是「系统认为键仍按住并连发」要避免的事。
            // 保留账本时，下一次同码松开到达即自愈（放行并出账），最坏情况只是
            // 该键在下一次按下前少一次拦截，不会出现卡键。
            // Fail open. Re-enabling the same tap immediately can repeat a slow callback
            // forever and make every input event in the login session pay the cost.
            // The next voice session retries once via `reenableAfterSystemDisable()`.
            lock.lock()
            systemDisableRecovery.noteDisabledBySystem()
            lock.unlock()
            return false
        }
        if let observation = FnKeyDiagnostics.eventObservation(
            source: "session_tap",
            tap: "session",
            type: type,
            event: event
        ) {
            logger(observation)
            if type == .flagsChanged,
               event.getIntegerValueField(.keyboardEventKeycode) == Int64(FnKeyDiagnostics.functionKeyCode),
               event.getIntegerValueField(.eventSourceUserData) == KeyboardInjector.syntheticEventMarker,
               !event.flags.contains(.maskSecondaryFn) {
                notifySyntheticFunctionKeyRelease()
            }
        }
        if let observation = FnKeyDiagnostics.combinationObservation(
            source: "session_tap",
            tap: "session",
            type: type,
            event: event
        ) {
            logger(observation)
        }
        if event.getIntegerValueField(.eventSourceUserData) == KeyboardInjector.syntheticEventMarker {
            ShortcutSessionObservation.shared.observe(event, logger: logger)
            return false
        }
        hardwareModifierState.observe(type: type, event: event)
        guard let descriptor = descriptor(type: type, event: event) else { return false }

        let now = uptime()
        // A session tap is on WindowServer's input delivery path. If the HID report
        // thread owns the ledger, pass this event through instead of waiting for it.
        guard lock.try() else { return false }
        pendingEvents.removeAll { $0.expiresAt <= now }
        if passedNativeDowns.contains(descriptor.event) {
            if descriptor.edge == .up {
                passedNativeDowns.remove(descriptor.event)
            }
            // 纯实体键盘的同码按键不属于「泄漏配对」，不写日志：否则用户每次按
            // 回车/方向键都会在 runtime.log 里多一行。远端泄漏场景主线程随后必然
            // arm（recentArmed 命中）；音量/TV 是系统键，保留既有日志。
            let armedRecently = recentArmed.contains {
                $0.event == descriptor.event && $0.until > now
            }
            var isSystemKey = false
            if case .systemKey = descriptor.event { isSystemKey = true }
            lock.unlock()
            if armedRecently || isSystemKey {
                logger("HID FILTER passed_through event=\(Self.logToken(descriptor.event)) " +
                    "edge=\(descriptor.edge == .down ? "down" : "up") reason=escaped_native_pair")
            }
            return false
        }
        if let matchIndex = pendingEvents.firstIndex(where: {
            $0.event == descriptor.event && $0.edge == descriptor.edge
        }) {
            let matched = pendingEvents.remove(at: matchIndex)
            if matched.prearmed, descriptor.edge == .down {
                // 记住这一次按下由报告线程提前登记并已被认领，主线程随后
                // 为同一次按下执行 `arm` 时不再追加记录。按按下顺序入队：
                // 连点时可能有多条按下已被认领而主线程还没登记完，
                // 队列让每条认领只抵掉它自己那一次按下。
                var claims = prearmedDownsClaimed[descriptor.event] ?? []
                claims.append(now + Self.nativeDeliveryWindow)
                if claims.count > 8 { claims.removeFirst(claims.count - 8) }
                prearmedDownsClaimed[descriptor.event] = claims
            }
            if descriptor.edge == .down, heldEventCounts[descriptor.event] == 1,
               !pendingEvents.contains(where: { $0.event == descriptor.event && $0.edge == .up }),
               (earlyNativeUps[descriptor.event] ?? 0) == 0 {
                nativeDownsAwaitingUp[descriptor.event] = 1
            }
            lock.unlock()
            let latencyMs = Int((now - matched.armedAt) * 1_000)
            // 诊断：命中并吞掉——与 miss 日志对照即可判定「系统是否产生了该事件」。
            // `via` 区分这条记录由谁登记：prearm 表示报告线程的提前登记命中，
            // 这是本次修复真正生效的直接证据；arm 表示仍走主线程原路径。
            logger(
                "HID FILTER suppressed event=\(Self.logToken(descriptor.event)) "
                    + "edge=\(descriptor.edge == .down ? "down" : "up") type=\(type.rawValue) "
                    + "latency_ms=\(latencyMs) armed_by=\(matched.prearmed ? "prearm" : "arm")"
            )
            return true
        }
        if descriptor.edge == .up,
           heldEventCounts[descriptor.event] == 1,
           (nativeDownsAwaitingUp[descriptor.event] ?? 0) > 0 {
            let remaining = nativeDownsAwaitingUp[descriptor.event, default: 0] - 1
            nativeDownsAwaitingUp[descriptor.event] = remaining > 0 ? remaining : nil
            earlyNativeUps[descriptor.event, default: 0] += 1
            lock.unlock()
            logger("HID FILTER suppressed event=\(Self.logToken(descriptor.event)) edge=up " +
                "type=\(type.rawValue) via=owned_native_pair raw_release=pending")
            return true
        }
        if descriptor.edge == .down, (heldEventCounts[descriptor.event] ?? 0) > 0 {
            if type == .keyDown,
               event.getIntegerValueField(.keyboardEventAutorepeat) == 0 {
                heldEventCounts.removeValue(forKey: descriptor.event)
                nativeDownsAwaitingUp.removeValue(forKey: descriptor.event)
                lock.unlock()
                logger(
                    "HID FILTER passed_through event=\(Self.logToken(descriptor.event)) "
                        + "edge=down type=\(type.rawValue) reason=new_keyboard_press"
                )
                return false
            }
            lock.unlock()
            return true
        }
        if descriptor.edge == .down, Self.knownNativeEvents.contains(descriptor.event) {
            recentUnclaimedDowns[descriptor.event] = now
            // 这次按下没被吞掉，就必须连它的松开一起放行。只记音量键时，键盘描述符
            // （Intel 上泄漏的方向键正是如此）会在主线程 `arm(edge: .up)` 之后被吞掉
            // up，系统据此认为键仍按住并继续连发。
            passedNativeDowns.insert(descriptor.event)
        }
        let pendingCount = pendingEvents.count
        // 诊断范围（187 的教训：条件太窄会漏掉「系统事件与预定键码不同」的情况）：
        //   1) 与预定键码一致但没被吞（窗口过期）；
        //   2) 任意 systemDefined（媒体/音量类，我们关心的正是这些）；
        //   3) 最近 1 秒内曾 arm 过（覆盖「系统产生的键码与我们预定的不同」）。
        let armedExactly = recentArmed.contains { $0.event == descriptor.event && $0.until > now }
        let isSystemDefined = type.rawValue == Self.systemDefinedEventTypeRawValue
        let withinArmedWindow = Self.hasActiveArmedWindow(recentArmed, now: now)
        lock.unlock()
        if armedExactly || isSystemDefined || withinArmedWindow {
            logger(
                "HID FILTER miss type=\(type.rawValue) event=\(Self.logToken(descriptor.event)) "
                    + "edge=\(descriptor.edge == .down ? "down" : "up") "
                    + "armed=\(armedExactly) pending=\(pendingCount)"
            )
        }
        return false
    }

    static func hasActiveArmedWindow(
        _ recentArmed: [(event: RemoteNativeEvent, until: TimeInterval)],
        now: TimeInterval
    ) -> Bool {
        recentArmed.contains { $0.until > now }
    }

    private static func logToken(_ event: RemoteNativeEvent) -> String {
        switch event {
        case .keyboard(let keyCode): return "key\(keyCode)"
        case .systemKey(let type): return "sys\(type)"
        }
    }

    private func descriptor(
        type: CGEventType,
        event: CGEvent
    ) -> (event: RemoteNativeEvent, edge: RemoteEventEdge)? {
        if type.rawValue == Self.systemDefinedEventTypeRawValue {
            guard let data1 = SystemKeyEventDecoder.data1(from: event) else { return nil }
            let systemKeyType = Int32((data1 & 0xFFFF_0000) >> 16)
            let keyState = (data1 & 0x0000_FF00) >> 8
            let edge: RemoteEventEdge
            switch keyState {
            case 0xA: edge = .down
            case 0xB: edge = .up
            default: return nil
            }
            return (.systemKey(type: systemKeyType), edge)
        }

        switch type {
        case .keyDown, .keyUp:
            let keyCode = UInt16(event.getIntegerValueField(.keyboardEventKeycode))
            return (.keyboard(keyCode: keyCode), type == .keyDown ? .down : .up)
        default:
            return nil
        }
    }
}
