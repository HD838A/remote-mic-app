#if SAYALL_PHONE_POINTER_EVENTS
import CoreGraphics
import Foundation
import SayAllMacRemoteCore

/// 手机触控板的指针注入。移动立即提交，不做 easing；按下期间改用拖拽事件。
final class PhonePointerInjector: @unchecked Sendable {
    struct Dependencies {
        var accessibilityTrusted: () -> Bool = { KeyboardInjector.isAccessibilityTrusted }
        var cursorLocation: () -> CGPoint? = { CGEvent(source: nil)?.location }
        var displayBounds: () -> [CGRect] = {
            MousePointerMotionEngine.activeDisplayBoundsList()
        }
        var postEvent: (CGEventType, CGPoint) -> Bool = {
            PhonePointerInjector.postMouseEvent($0, at: $1)
        }
        var requestAccessibility: () -> Void = {
            _ = KeyboardInjector.requestAccessibilityAccess()
        }
        var logger: (String) -> Void = { AppLogger.shared.write($0) }
    }

    private let lock = NSLock()
    private let dependencies: Dependencies
    private var isLeftButtonDown = false
    private var needsRelease = false
    private var didRequestAccessibility = false
    private var lastPointerLocation: CGPoint?

    init(dependencies: Dependencies = Dependencies()) {
        self.dependencies = dependencies
    }

    var isPressed: Bool {
        lock.lock()
        defer { lock.unlock() }
        return isLeftButtonDown
    }

    @discardableResult
    func handle(_ event: PhonePointerEvent) -> PhonePointerEventResult {
        lock.lock()
        defer { lock.unlock() }

        let trusted = dependencies.accessibilityTrusted()
        guard trusted else {
            if isLeftButtonDown {
                needsRelease = true
            }
            if case .button(.left, .release) = event {
                _ = releaseLocked(
                    reason: "permission_denied",
                    trusted: false,
                    displays: dependencies.displayBounds()
                )
            }
            promptForAccessibilityIfNeededLocked()
            return .permissionDenied
        }
        didRequestAccessibility = false

        let displays = dependencies.displayBounds()
        if needsRelease,
           !releaseLocked(reason: "recovered", trusted: true, displays: displays) {
            return .unavailable
        }

        switch event {
        case let .move(dx, dy):
            guard dx.isFinite,
                  dy.isFinite,
                  let current = pointLocked(displays: displays)
            else { return .unavailable }
            let target = Self.clamped(
                CGPoint(x: current.x + dx, y: current.y + dy),
                to: displays
            )
            lastPointerLocation = target
            let type: CGEventType = isLeftButtonDown ? .leftMouseDragged : .mouseMoved
            return dependencies.postEvent(type, target) ? .applied : .unavailable

        case .button(.left, .press):
            guard !isLeftButtonDown else { return .applied }
            guard let point = pointLocked(displays: displays),
                  dependencies.postEvent(.leftMouseDown, point)
            else { return .unavailable }
            isLeftButtonDown = true
            needsRelease = false
            lastPointerLocation = point
            dependencies.logger("PHONE POINTER phase=press result=submitted")
            return .applied

        case .button(.left, .release):
            return releaseLocked(
                reason: "pointer_release",
                trusted: true,
                displays: displays
            ) ? .applied : .unavailable
        }
    }

    func releaseAll(reason: String) {
        lock.lock()
        defer { lock.unlock() }
        _ = releaseLocked(
            reason: reason,
            trusted: dependencies.accessibilityTrusted(),
            displays: dependencies.displayBounds()
        )
    }

    /// 权限恢复或 App 回到前台时只补发此前失败的抬起，不打断正常拖动。
    func retryPendingRelease(reason: String) {
        lock.lock()
        defer { lock.unlock() }
        guard needsRelease else { return }
        _ = releaseLocked(
            reason: reason,
            trusted: dependencies.accessibilityTrusted(),
            displays: dependencies.displayBounds()
        )
    }

    @discardableResult
    private func releaseLocked(
        reason: String,
        trusted: Bool,
        displays: [CGRect]
    ) -> Bool {
        guard isLeftButtonDown else {
            needsRelease = false
            return true
        }
        let point = pointLocked(displays: displays)
            ?? lastPointerLocation
            ?? .zero
        let submitted = dependencies.postEvent(.leftMouseUp, point)
        lastPointerLocation = point
        guard submitted, trusted else {
            needsRelease = true
            dependencies.logger(
                "PHONE POINTER phase=release reason=\(reason) result=pending"
            )
            return false
        }
        isLeftButtonDown = false
        needsRelease = false
        dependencies.logger(
            "PHONE POINTER phase=release reason=\(reason) result=submitted"
        )
        return true
    }

    private func promptForAccessibilityIfNeededLocked() {
        guard !didRequestAccessibility else { return }
        didRequestAccessibility = true
        dependencies.logger(
            "PHONE POINTER phase=event result=rejected reason=accessibility_denied"
        )
        let request = dependencies.requestAccessibility
        DispatchQueue.main.async(execute: request)
    }

    private func pointLocked(displays: [CGRect]) -> CGPoint? {
        guard let current = dependencies.cursorLocation(),
              current.x.isFinite,
              current.y.isFinite
        else {
            return lastPointerLocation.map { Self.clamped($0, to: displays) }
        }
        return Self.clamped(current, to: displays)
    }

    /// 显示器的包围盒会包含排列空隙；这里按真实显示器矩形取最近边界。
    static func clamped(_ point: CGPoint, to displays: [CGRect]) -> CGPoint {
        let displays = displays.filter { !$0.isNull && !$0.isEmpty }
        guard !displays.isEmpty else { return point }
        if displays.contains(where: { $0.contains(point) }) {
            return point
        }
        var nearest = point
        var nearestDistance = CGFloat.greatestFiniteMagnitude
        for display in displays {
            let candidate = CGPoint(
                x: min(max(point.x, display.minX), display.maxX - 1),
                y: min(max(point.y, display.minY), display.maxY - 1)
            )
            let dx = point.x - candidate.x
            let dy = point.y - candidate.y
            let distance = dx * dx + dy * dy
            if distance < nearestDistance {
                nearestDistance = distance
                nearest = candidate
            }
        }
        return nearest
    }

    static func postMouseEvent(_ type: CGEventType, at point: CGPoint) -> Bool {
        guard let source = CGEventSource(stateID: .hidSystemState),
              let event = CGEvent(
                  mouseEventSource: source,
                  mouseType: type,
                  mouseCursorPosition: point,
                  mouseButton: .left
              )
        else { return false }
        event.setIntegerValueField(
            .eventSourceUserData,
            value: KeyboardInjector.syntheticEventMarker
        )
        event.post(tap: .cghidEventTap)
        return true
    }
}
#endif
