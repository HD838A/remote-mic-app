import AppKit
import SwiftUI

/// 快速切换目标的轻量 HUD。使用与动作反馈一致的 NoticeBubble，短暂显示后自动隐藏。
final class HostRelayQuickSwitchHUD {
    private var panel: NSPanel?
    private var hideWorkItem: DispatchWorkItem?

    func show(_ text: String) {
        let present: () -> Void = { [weak self] in
            self?.present(text)
        }
        if Thread.isMainThread {
            present()
        } else {
            DispatchQueue.main.async(execute: present)
        }
    }

    private func present(_ text: String) {
        hideWorkItem?.cancel()
        panel?.orderOut(nil)

        let host = NSHostingView(rootView: NoticeBubble(tier: .tip, title: text))
        host.layoutSubtreeIfNeeded()
        var size = host.fittingSize
        if size.width < 1 || size.height < 1 {
            size = NSSize(width: 260, height: 56)
        }
        size.width = min(max(size.width, 180), 460)
        size.height = max(size.height, 44)

        let panel = NSPanel(
            contentRect: NSRect(origin: .zero, size: size),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.ignoresMouseEvents = true
        panel.level = .floating
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]
        panel.hidesOnDeactivate = false
        host.frame = NSRect(origin: .zero, size: size)
        panel.contentView = host

        if let screen = NSScreen.main ?? NSScreen.screens.first {
            let origin = ActionFeedbackLayout.origin(
                screenFrame: screen.frame,
                panelSize: size
            )
            panel.setFrameOrigin(origin)
        } else {
            panel.center()
        }
        panel.orderFrontRegardless()
        self.panel = panel

        let work = DispatchWorkItem { [weak self] in
            self?.panel?.orderOut(nil)
            self?.panel = nil
        }
        hideWorkItem = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.2, execute: work)
    }

    func hide() {
        hideWorkItem?.cancel()
        hideWorkItem = nil
        panel?.orderOut(nil)
        panel = nil
    }

    deinit {
        hideWorkItem?.cancel()
        panel?.orderOut(nil)
    }
}
