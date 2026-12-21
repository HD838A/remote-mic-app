import AppKit
import Carbon

private func hostRelayQuickSwitchHotKeyHandler(
    _ next: EventHandlerCallRef?,
    _ event: EventRef?,
    _ context: UnsafeMutableRawPointer?
) -> OSStatus {
    guard let context, let event else { return OSStatus(eventNotHandledErr) }
    let monitor = Unmanaged<HostRelayQuickSwitchShortcutMonitor>
        .fromOpaque(context)
        .takeUnretainedValue()
    return monitor.handle(event)
}

/// 多电脑共享「快速切换目标」的全局快捷键。
///
/// 只在主控电脑有 Plus 且有已配对目标时注册；冲突时注册失败并返回 false，
/// 不自动替换为其他组合。
final class HostRelayQuickSwitchShortcutMonitor {
    var onPress: () -> Void = {}
    private var handler: EventHandlerRef?
    private var hotKey: EventHotKeyRef?
    private var isPressed = false
    private var registeredShortcut: CustomKeyboardShortcut?
    private static let signature: OSType = 0x53414851 // "SAHQ"

    var currentShortcut: CustomKeyboardShortcut? {
        registeredShortcut
    }

    func handle(_ event: EventRef) -> OSStatus {
        var identifier = EventHotKeyID()
        guard GetEventParameter(
            event,
            EventParamName(kEventParamDirectObject),
            EventParamType(typeEventHotKeyID),
            nil,
            MemoryLayout<EventHotKeyID>.size,
            nil,
            &identifier
        ) == noErr,
              identifier.signature == Self.signature,
              identifier.id == 1 else {
            return OSStatus(eventNotHandledErr)
        }
        if GetEventKind(event) == UInt32(kEventHotKeyReleased) {
            isPressed = false
        } else if !isPressed {
            isPressed = true
            onPress()
        }
        return noErr
    }

    @discardableResult
    func register(_ shortcut: CustomKeyboardShortcut?) -> Bool {
        unregister()
        guard let shortcut else { return true }
        guard shortcut.isHostRelayQuickSwitchCombination else { return false }
        var specs = [kEventHotKeyPressed, kEventHotKeyReleased].map {
            EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32($0))
        }
        guard InstallEventHandler(
            GetApplicationEventTarget(),
            hostRelayQuickSwitchHotKeyHandler,
            2,
            &specs,
            Unmanaged.passUnretained(self).toOpaque(),
            &handler
        ) == noErr else {
            AppLogger.shared.write("HOST RELAY quick_switch_shortcut result=failed stage=handler")
            return false
        }
        var modifiers: UInt32 = 0
        if shortcut.modifierFlags.contains(.command) { modifiers |= UInt32(cmdKey) }
        if shortcut.modifierFlags.contains(.option) { modifiers |= UInt32(optionKey) }
        if shortcut.modifierFlags.contains(.control) { modifiers |= UInt32(controlKey) }
        if shortcut.modifierFlags.contains(.shift) { modifiers |= UInt32(shiftKey) }
        let id = EventHotKeyID(signature: Self.signature, id: 1)
        let result = RegisterEventHotKey(
            UInt32(shortcut.keyCode),
            modifiers,
            id,
            GetApplicationEventTarget(),
            0,
            &hotKey
        )
        guard result == noErr else {
            unregister()
            AppLogger.shared.write(
                "HOST RELAY quick_switch_shortcut result=failed code=\(result)"
            )
            return false
        }
        registeredShortcut = shortcut
        isPressed = CGEventSource.keyState(
            .hidSystemState,
            key: CGKeyCode(shortcut.keyCode)
        )
        AppLogger.shared.write(
            "HOST RELAY quick_switch_shortcut result=registered label=\(shortcut.hostRelayQuickSwitchLabel)"
        )
        return true
    }

    func unregister() {
        if let hotKey {
            UnregisterEventHotKey(hotKey)
        }
        if let handler {
            RemoveEventHandler(handler)
        }
        hotKey = nil
        handler = nil
        registeredShortcut = nil
        isPressed = false
    }

    deinit {
        unregister()
    }
}

/// 录制快速切换快捷键时临时监听本机键盘事件。
final class HostRelayQuickSwitchShortcutRecorder {
    var onKeyDown: ((NSEvent) -> Void)?
    private var monitor: Any?

    func start() {
        stop()
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            self?.onKeyDown?(event)
            return nil
        }
    }

    func stop() {
        if let monitor {
            NSEvent.removeMonitor(monitor)
        }
        monitor = nil
    }

    deinit {
        stop()
    }
}
