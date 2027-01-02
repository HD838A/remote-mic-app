import CoreGraphics
import Foundation
import IOKit.hidsystem

private func keyboardVoiceShortcutCallback(
    proxy: CGEventTapProxy, type: CGEventType, event: CGEvent,
    context: UnsafeMutableRawPointer?
) -> Unmanaged<CGEvent>? {
    if let context {
        Unmanaged<KeyboardVoiceShortcutMonitor>.fromOpaque(context)
            .takeUnretainedValue().observe(type: type, event: event)
    }
    // A listen-only tap never consumes or replaces the user's key.
    return Unmanaged.passUnretained(event)
}

/// 纯逻辑的「干净语音快捷键单击」判定。
///
/// 只观察，不拦截。目标键按下后若出现其他键或其他修饰键变化，就取消本次候选；
/// 目标键松开且没有取消时，才产生一次干净单击。左右 Command / Option 通过
/// `VoiceKeyMode.keyCode` 与设备修饰位区分。
struct KeyboardVoiceShortcutTapTracker {
    let mode: VoiceKeyMode
    private var candidateActive = false
    private var candidateCancelled = false

    init(mode: VoiceKeyMode) {
        self.mode = mode
    }

    mutating func reset() {
        candidateActive = false
        candidateCancelled = false
    }

    mutating func consume(
        type: CGEventType,
        keyCode: Int64,
        flags: CGEventFlags,
        isSynthetic: Bool
    ) -> Bool {
        guard !isSynthetic else { return false }
        switch type {
        case .flagsChanged:
            if keyCode == Int64(mode.keyCode) {
                let pressed = flags.contains(mode.eventFlags)
                if pressed {
                    if candidateActive {
                        if !flags.intersection(mode.otherModifierFlags).isEmpty {
                            candidateCancelled = true
                        }
                    } else {
                        candidateActive = true
                        candidateCancelled = !flags.intersection(mode.otherModifierFlags).isEmpty
                    }
                    return false
                }
                guard candidateActive else { return false }
                let isCleanTap = !candidateCancelled
                candidateActive = false
                candidateCancelled = false
                return isCleanTap
            }
            if candidateActive {
                candidateCancelled = true
            }
            return false
        case .keyDown:
            if candidateActive, keyCode != Int64(mode.keyCode) {
                candidateCancelled = true
            }
            return false
        default:
            return false
        }
    }
}

extension VoiceKeyMode {
    /// 按下本语音快捷键时，其他修饰键是否仍被按住的检测掩码。
    ///
    /// 排除本键所属的通用修饰位和本键设备位，保留另一侧同类键的设备位，
    /// 因此「左 Command 模式按右 Command」也会被识别为组合键。
    var otherModifierFlags: CGEventFlags {
        let leftCommand = CGEventFlags(rawValue: UInt64(NX_DEVICELCMDKEYMASK))
        let rightCommand = CGEventFlags(rawValue: UInt64(NX_DEVICERCMDKEYMASK))
        let leftOption = CGEventFlags(rawValue: UInt64(NX_DEVICELALTKEYMASK))
        let rightOption = CGEventFlags(rawValue: UInt64(NX_DEVICERALTKEYMASK))
        let leftControl = CGEventFlags(rawValue: UInt64(NX_DEVICELCTLKEYMASK))
        let rightControl = CGEventFlags(rawValue: UInt64(NX_DEVICERCTLKEYMASK))
        let leftShift = CGEventFlags(rawValue: UInt64(NX_DEVICELSHIFTKEYMASK))
        let rightShift = CGEventFlags(rawValue: UInt64(NX_DEVICERSHIFTKEYMASK))
        let allTracked: CGEventFlags = [
            .maskShift, .maskControl, .maskAlternate, .maskCommand, .maskSecondaryFn,
            leftCommand, rightCommand, leftOption, rightOption,
            leftControl, rightControl, leftShift, rightShift,
        ]
        switch self {
        case .function:
            return allTracked.subtracting([.maskSecondaryFn])
        case .leftCommand:
            return allTracked.subtracting([.maskCommand, leftCommand])
        case .rightCommand:
            return allTracked.subtracting([.maskCommand, rightCommand])
        case .leftOption:
            return allTracked.subtracting([.maskAlternate, leftOption])
        case .rightOption:
            return allTracked.subtracting([.maskAlternate, rightOption])
        }
    }
}

/// 观察当前语音快捷键的物理单击，供 Chromecast 键盘快捷键启动使用。
///
/// 只使用 listen-only tap：目标工具仍收到物理快捷键。优先 HID 层以避开目标工具提前消费；
/// 不可用时回退 session 层。合成事件由 `KeyboardInjector.syntheticEventMarker` 过滤。
final class KeyboardVoiceShortcutMonitor {
    private enum TapLevel: String {
        case hid = "hid_head"
        case session = "session_head"

        var location: CGEventTapLocation {
            self == .hid ? .cghidEventTap : .cgSessionEventTap
        }
    }

    var onCleanTap: ((VoiceKeyMode) -> Void)?

    private let lock = NSLock()
    private var port: CFMachPort?
    private var source: CFRunLoopSource?
    private var tapLevel: TapLevel?
    private var generation: UInt64 = 0
    private var tracker: KeyboardVoiceShortcutTapTracker?

    @discardableResult
    func start(mode: VoiceKeyMode) -> Bool {
        lock.lock()
        let alreadyListening = port != nil && tracker?.mode == mode
        lock.unlock()
        if alreadyListening { return true }
        stop()
        guard CGPreflightListenEventAccess() else {
            AppLogger.shared.write(
                "KEYBOARD VOICE SHORTCUT MONITOR phase=failed reason=input_monitoring_permission " +
                    "voice_key=\(mode.rawValue)"
            )
            return false
        }
        lock.lock()
        tracker = KeyboardVoiceShortcutTapTracker(mode: mode)
        lock.unlock()

        if let installed = installTap(level: .hid, mode: mode) {
            store(installed, level: .hid, mode: mode)
            return true
        }
        AppLogger.shared.write(
            "KEYBOARD VOICE SHORTCUT MONITOR phase=fallback result=session_head " +
                "voice_key=\(mode.rawValue) reason=hid_unavailable"
        )
        if let installed = installTap(level: .session, mode: mode) {
            store(installed, level: .session, mode: mode)
            return true
        }
        lock.lock()
        tracker = nil
        lock.unlock()
        AppLogger.shared.write(
            "KEYBOARD VOICE SHORTCUT MONITOR phase=failed reason=tap_unavailable " +
                "voice_key=\(mode.rawValue)"
        )
        return false
    }

    private func installTap(
        level: TapLevel,
        mode: VoiceKeyMode
    ) -> (port: CFMachPort, source: CFRunLoopSource)? {
        let eventsOfInterest =
            CGEventMask(1 << CGEventType.flagsChanged.rawValue)
            | CGEventMask(1 << CGEventType.keyDown.rawValue)
            | CGEventMask(1 << CGEventType.keyUp.rawValue)
        guard let port = CGEvent.tapCreate(
            tap: level.location,
            place: .headInsertEventTap,
            options: .listenOnly,
            eventsOfInterest: eventsOfInterest,
            callback: keyboardVoiceShortcutCallback,
            userInfo: Unmanaged.passUnretained(self).toOpaque()
        ) else {
            AppLogger.shared.write(
                "KEYBOARD VOICE SHORTCUT MONITOR phase=failed reason=tap_create_failed " +
                    "tap=\(level.rawValue) voice_key=\(mode.rawValue)"
            )
            return nil
        }
        guard let source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, port, 0) else {
            EventTapPort.release(port: port, source: nil)
            AppLogger.shared.write(
                "KEYBOARD VOICE SHORTCUT MONITOR phase=failed reason=run_loop_source_failed " +
                    "tap=\(level.rawValue) voice_key=\(mode.rawValue)"
            )
            return nil
        }
        guard EventTapPort.activate(port: port, source: source) else {
            EventTapPort.release(port: port, source: source)
            AppLogger.shared.write(
                "KEYBOARD VOICE SHORTCUT MONITOR phase=failed reason=tap_activation_failed " +
                    "tap=\(level.rawValue) voice_key=\(mode.rawValue)"
            )
            return nil
        }
        return (port, source)
    }

    private func store(
        _ installed: (port: CFMachPort, source: CFRunLoopSource),
        level: TapLevel,
        mode: VoiceKeyMode
    ) {
        lock.lock()
        port = installed.port
        source = installed.source
        tapLevel = level
        lock.unlock()
        AppLogger.shared.write(
            "KEYBOARD VOICE SHORTCUT MONITOR phase=started result=listening " +
                "voice_key=\(mode.rawValue) event_passthrough=true tap=\(level.rawValue)"
        )
    }

    func stop() {
        lock.lock()
        let port = self.port
        let source = self.source
        let tapLevel = self.tapLevel?.rawValue ?? "unknown"
        self.port = nil
        self.source = nil
        self.tapLevel = nil
        tracker = nil
        generation &+= 1
        lock.unlock()
        if port != nil || source != nil { EventTapPort.release(port: port, source: source) }
        if port != nil {
            AppLogger.shared.write(
                "KEYBOARD VOICE SHORTCUT MONITOR phase=completed result=stopped tap=\(tapLevel)"
            )
        }
    }

    func observe(type: CGEventType, event: CGEvent) {
        lock.lock()
        let port = self.port
        let generation = self.generation
        let tapLevel = self.tapLevel?.rawValue ?? "unknown"
        let isSynthetic = Self.isSynthetic(event)
        let keyCode = event.getIntegerValueField(.keyboardEventKeycode)
        let cleanTapMode: VoiceKeyMode? = {
            guard type != .tapDisabledByTimeout, type != .tapDisabledByUserInput else { return nil }
            guard tracker?.consume(
                type: type,
                keyCode: keyCode,
                flags: event.flags,
                isSynthetic: isSynthetic
            ) == true else { return nil }
            return tracker?.mode
        }()
        lock.unlock()

        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            if let port { CGEvent.tapEnable(tap: port, enable: true) }
            return
        }
        guard port != nil, let mode = cleanTapMode else { return }
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.lock.lock()
            let stillCurrent = self.generation == generation
            self.lock.unlock()
            guard stillCurrent else { return }
            AppLogger.shared.write(
                "KEYBOARD VOICE SHORTCUT phase=observed result=clean_tap " +
                    "voice_key=\(mode.rawValue) tap=\(tapLevel)"
            )
            self.onCleanTap?(mode)
        }
    }

    static func isSynthetic(_ event: CGEvent) -> Bool {
        event.getIntegerValueField(.eventSourceUserData) == KeyboardInjector.syntheticEventMarker
    }

    deinit { stop() }
}
