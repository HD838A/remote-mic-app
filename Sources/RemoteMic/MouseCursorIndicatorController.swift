import AppKit
import Foundation

/// 光标定位圈的窗口布局。窗口始终以光标本体为中心；靠近屏幕边缘时整体平移，
/// 保证圆圈可见，但不会改变光标本身的位置。
struct MouseCursorIndicatorLayout: Equatable {
    static let windowSize: CGFloat = 104
    static let ringDiameter: CGFloat = 40
    static let cursorBodySize = CGSize(width: 18, height: 24)

    let frame: NSRect

    static func frame(for cursor: CGPoint, screenFrame: NSRect) -> NSRect {
        let center = CGPoint(
            x: cursor.x + cursorBodySize.width / 2,
            y: cursor.y - cursorBodySize.height / 2
        )
        let proposed = NSRect(
            x: center.x - windowSize / 2,
            y: center.y - windowSize / 2,
            width: windowSize,
            height: windowSize
        )
        guard !screenFrame.isNull, !screenFrame.isEmpty else { return proposed }
        // 使用完整屏幕范围，让圆圈也能覆盖 Dock 和菜单栏区域；不能使用
        // visibleFrame，否则光标进入 Dock 时圆圈会被卡在 Dock 上方。
        let maxX = max(screenFrame.minX, screenFrame.maxX - windowSize)
        let maxY = max(screenFrame.minY, screenFrame.maxY - windowSize)
        return NSRect(
            x: min(max(proposed.minX, screenFrame.minX), maxX),
            y: min(max(proposed.minY, screenFrame.minY), maxY),
            width: windowSize,
            height: windowSize
        )
    }
}

/// 只画一个不填充的定位圈，不抢焦点，也不拦截鼠标事件。
final class MouseCursorIndicatorView: NSView {
    override var isFlipped: Bool { false }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        let radius = MouseCursorIndicatorLayout.ringDiameter / 2
        let center = NSPoint(x: bounds.midX, y: bounds.midY)
        let ring = NSBezierPath(ovalIn: NSRect(
            x: center.x - radius,
            y: center.y - radius,
            width: radius * 2,
            height: radius * 2
        ))

        NSColor.controlAccentColor.withAlphaComponent(0.22).setStroke()
        ring.lineWidth = 8
        ring.stroke()

        NSColor.controlAccentColor.withAlphaComponent(0.95).setStroke()
        ring.lineWidth = 2.5
        ring.stroke()
    }
}

/// 遥控器鼠标动作的屏幕定位圈。只在真实移动成功后显示；停止移动后短暂停留，
/// 然后隐藏。开关关闭时不会创建窗口。
final class MouseCursorIndicatorController {
    static let hideDelay: TimeInterval = 0.55
    static let minimumRenderInterval: TimeInterval = 1.0 / 120.0

    private let isEnabled: () -> Bool
    private let logger: (String) -> Void
    private let view = MouseCursorIndicatorView(
        frame: NSRect(
            origin: .zero,
            size: NSSize(
                width: MouseCursorIndicatorLayout.windowSize,
                height: MouseCursorIndicatorLayout.windowSize
            )
        )
    )
    private var window: NSPanel?
    private var hideWorkItem: DispatchWorkItem?
    private var lastRenderUptime: TimeInterval = 0
    private var isVisible = false
    private var hasStopped = false

    init(
        isEnabled: @escaping () -> Bool,
        logger: @escaping (String) -> Void = { _ in }
    ) {
        self.isEnabled = isEnabled
        self.logger = logger
    }

    var isVisibleForTesting: Bool { isVisible }

    /// 关闭开关时立即收起；开启时下一次移动会重新显示。
    func setEnabled(_ enabled: Bool) {
        guard Thread.isMainThread else {
            DispatchQueue.main.async { [weak self] in
                self?.setEnabled(enabled)
            }
            return
        }
        guard !enabled else { return }
        hide(reason: "disabled")
    }

    /// 每次真实移动后调用。回调来自鼠标引擎的串行队列，这里负责切回主线程。
    func show() {
        guard Thread.isMainThread else {
            DispatchQueue.main.async { [weak self] in
                self?.show()
            }
            return
        }
        guard !hasStopped else { return }
        guard isEnabled() else {
            hide(reason: "disabled")
            return
        }

        let now = ProcessInfo.processInfo.systemUptime
        guard now - lastRenderUptime >= Self.minimumRenderInterval else {
            scheduleHide()
            return
        }
        lastRenderUptime = now

        let cursor = NSEvent.mouseLocation
        let screen = NSScreen.screens.first(where: { $0.frame.contains(cursor) })
            ?? NSScreen.main
        let screenFrame = screen?.frame
            ?? NSRect(
                x: cursor.x - 100,
                y: cursor.y - 100,
                width: 200,
                height: 200
            )

        ensureWindow()
        window?.setFrame(
            MouseCursorIndicatorLayout.frame(for: cursor, screenFrame: screenFrame),
            display: true
        )
        window?.orderFrontRegardless()
        view.needsDisplay = true
        if !isVisible {
            isVisible = true
            logger("MOUSE CURSOR INDICATOR phase=shown result=visible")
        }
        scheduleHide()
    }

    func stop() {
        hasStopped = true
        hide(reason: "app_stop")
    }

    func hide(reason: String) {
        guard Thread.isMainThread else {
            DispatchQueue.main.async { [weak self] in
                self?.hide(reason: reason)
            }
            return
        }
        hideWorkItem?.cancel()
        hideWorkItem = nil
        window?.orderOut(nil)
        guard isVisible else { return }
        isVisible = false
        logger("MOUSE CURSOR INDICATOR phase=hidden result=completed reason=\(reason)")
    }

    private func ensureWindow() {
        guard window == nil else { return }
        let panel = NSPanel(
            contentRect: NSRect(
                origin: .zero,
                size: NSSize(
                    width: MouseCursorIndicatorLayout.windowSize,
                    height: MouseCursorIndicatorLayout.windowSize
                )
            ),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: true
        )
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.ignoresMouseEvents = true
        panel.hidesOnDeactivate = false
        // 高于 Dock，才能让定位圈在 Dock 区域内仍然可见。
        panel.level = .statusBar
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.contentView = view
        window = panel
    }

    private func scheduleHide() {
        hideWorkItem?.cancel()
        let workItem = DispatchWorkItem { [weak self] in
            self?.hide(reason: "idle_timeout")
        }
        hideWorkItem = workItem
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.hideDelay, execute: workItem)
    }
}
