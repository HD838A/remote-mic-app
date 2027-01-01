import AppKit
import SwiftUI

/// 生产 HUD 视图的离屏证据渲染。
///
/// 与设置/Onboarding 截图工具一致：只用于生成 PR 证据，不参与普通启动。
/// 画面是生产 `ActionFeedbackView`，背后使用中性底色；真实浮层编号、非激活
/// 行为和屏幕位置由单测与真机流程验证，不能用这张图替代。
@MainActor
enum ActionFeedbackScreenshotRenderer {
    private enum RenderingError: Error, LocalizedError {
        case bitmapCreationFailed
        case pngCreationFailed

        var errorDescription: String? {
            switch self {
            case .bitmapCreationFailed:
                return "The action feedback screenshot bitmap could not be created."
            case .pngCreationFailed:
                return "The action feedback screenshot could not be encoded as PNG."
            }
        }
    }

    private static let canvasSize = CGSize(width: 560, height: 260)

    static func renderAll(to outputDirectory: URL) throws {
        try FileManager.default.createDirectory(
            at: outputDirectory,
            withIntermediateDirectories: true
        )
        _ = NSApplication.shared
        let languages: [(AppLanguage, String)] = [
            (.simplifiedChinese, "zh-Hans"),
            (.english, "en"),
        ]
        for (language, languageSuffix) in languages {
            let suiteName = "RemoteMic.ActionFeedbackScreenshot.\(UUID().uuidString)"
            guard let defaults = InMemoryUserDefaults(suiteName: suiteName) else {
                throw RenderingError.bitmapCreationFailed
            }
            defer {
                defaults.removePersistentDomain(forName: suiteName)
            }
            let settings = AppSettings(defaults: defaults)
            settings.applicationLanguage = language
            let localization = LocalizationStore(
                settings: settings,
                resourceBundle: RemoteMicResourceBundle.mainOrDevelopment
            )
            let strings = ActionFeedbackStrings(localization: localization)
            for (appearanceName, appearanceSuffix) in [
                (NSAppearance.Name.aqua, "light"),
                (NSAppearance.Name.darkAqua, "dark"),
            ] {
                let permission = try presentation(
                    event: .voiceAccessibilityRequired(localization: localization),
                    strings: strings,
                    handlers: ActionFeedbackActionHandlers()
                )
                for (kind, presentation) in try presentations(
                    language: language,
                    strings: strings
                ) + [("voice-permission", permission)] {
                    let view = ZStack {
                        appearanceSuffix == "light"
                            ? Color(hex: 0xF2F2F4)
                            : Color(hex: 0x1C1C1E)
                        ActionFeedbackView(
                            presentation: presentation,
                            isCopied: false,
                            onAction: { _ in },
                            onCopy: {},
                            onClose: {},
                            onHover: { _ in }
                        )
                    }
                    .frame(width: canvasSize.width, height: canvasSize.height)
                    let host = NSHostingView(rootView: view)
                    host.appearance = NSAppearance(named: appearanceName)
                    host.frame = NSRect(origin: .zero, size: canvasSize)
                    let window = NSWindow(
                        contentRect: NSRect(origin: .zero, size: canvasSize),
                        styleMask: [.borderless],
                        backing: .buffered,
                        defer: false
                    )
                    window.contentView = host
                    window.setContentSize(canvasSize)
                    window.orderFront(nil)
                    RunLoop.current.run(until: Date().addingTimeInterval(0.2))
                    window.contentView?.layoutSubtreeIfNeeded()
                    window.contentView?.displayIfNeeded()

                    guard let contentView = window.contentView,
                          let representation = contentView.bitmapImageRepForCachingDisplay(
                              in: contentView.bounds
                          )
                    else {
                        throw RenderingError.bitmapCreationFailed
                    }
                    contentView.cacheDisplay(in: contentView.bounds, to: representation)
                    guard let png = representation.representation(
                        using: .png,
                        properties: [:]
                    ) else {
                        throw RenderingError.pngCreationFailed
                    }
                    let filename = "action-feedback-\(languageSuffix)-\(appearanceSuffix)-\(kind).png"
                    try png.write(to: outputDirectory.appendingPathComponent(filename))
                    window.orderOut(nil)
                    window.contentView = nil
                }
            }
        }
    }


    /// 真实 `NSPanel` 位置/层级证据入口。普通 App 正在运行时，单实例锁会阻止
    /// 第二个 App 启动；这里在 AppDelegate 之前运行独立进程，只显示生产面板和
    /// 一个中性背景窗，不读写用户设置或用户窗口。
    static func presentPanelPreview(_ kind: String) throws {
        _ = NSApplication.shared
        NSApp.setActivationPolicy(.regular)
        NSApp.finishLaunching()

        let suiteName = "RemoteMic.ActionFeedbackPanelPreview.\(UUID().uuidString)"
        guard let defaults = InMemoryUserDefaults(suiteName: suiteName) else {
            throw RenderingError.bitmapCreationFailed
        }
        defer {
            defaults.removePersistentDomain(forName: suiteName)
        }
        let settings = AppSettings(defaults: defaults)
        settings.applicationLanguage = .simplifiedChinese
        let localization = LocalizationStore(
            settings: settings,
            resourceBundle: RemoteMicResourceBundle.mainOrDevelopment
        )
        let strings = ActionFeedbackStrings(localization: localization)

        let background = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 1067, height: 760),
            styleMask: [.titled, .closable],
            backing: .buffered,
            defer: false
        )
        background.title = "SayAll — Action Feedback Preview"
        background.isReleasedWhenClosed = false
        background.contentView = NSHostingView(rootView: ZStack {
            Color(hex: 0xF2F2F4)
            VStack(spacing: 10) {
                Text(verbatim: "Action Feedback Preview")
                    .font(.system(size: 24, weight: .semibold))
                    .foregroundStyle(Color(hex: 0x1D1D1F))
                Text(verbatim: "SayAll")
                    .font(.system(size: 14))
                    .foregroundStyle(Color(hex: 0x6E6E73))
            }
        })
        let screenFrame = NSScreen.main?.frame ?? NSRect(x: 0, y: 0, width: 1920, height: 1080)
        background.setFrameOrigin(NSPoint(
            x: screenFrame.midX - background.frame.width / 2,
            y: screenFrame.midY - background.frame.height / 2
        ))
        background.orderFront(nil)

        let center = ActionFeedbackCenter()
        center.configureStandardActions(
            openSystemSettings: {},
            openAutomationSettings: {},
            reselectAction: {}
        )
        let coordinator = ActionFeedbackWindowCoordinator(center: center)
        coordinator.start()

        let successName = "打开微信"
        let failureName = "发送到微信"
        let event: ActionFeedbackEvent
        if kind == "success" {
            event = ActionFeedbackEvent(
                operationID: "panel-preview-success",
                actionID: "openWeChat",
                actionName: successName,
                result: .success,
                elapsedMilliseconds: 96
            )
        } else {
            event = ActionFeedbackEvent(
                operationID: "panel-preview-failure",
                actionID: "combinationAction",
                actionName: failureName,
                result: .failure(.shortcutNotDelivered),
                elapsedMilliseconds: 128,
                stepCount: 3
            )
        }
        center.record(
            event,
            strings: strings,
            handlers: ActionFeedbackActionHandlers(retry: {})
        )
        NSApp.activate(ignoringOtherApps: true)
        NSApp.run()
    }

    private static func presentations(
        language: AppLanguage,
        strings: ActionFeedbackStrings
    ) throws -> [(kind: String, presentation: ActionFeedbackPresentation)] {
        let successName = language == .simplifiedChinese ? "打开微信" : "Open WeChat"
        let failureName = language == .simplifiedChinese ? "发送到微信" : "Send to WeChat"
        let success = try presentation(
            event: ActionFeedbackEvent(
                operationID: "demo-success",
                actionID: "openWeChat",
                actionName: successName,
                result: .success,
                elapsedMilliseconds: 96
            ),
            strings: strings,
            handlers: ActionFeedbackActionHandlers()
        )
        let failure = try presentation(
            event: ActionFeedbackEvent(
                operationID: "demo-failure",
                actionID: "combinationAction",
                actionName: failureName,
                result: .failure(.shortcutNotDelivered),
                elapsedMilliseconds: 128,
                stepCount: 3
            ),
            strings: strings,
            handlers: ActionFeedbackActionHandlers(retry: {})
        )
        return [("success", success), ("failure", failure)]
    }

    private static func presentation(
        event: ActionFeedbackEvent,
        strings: ActionFeedbackStrings,
        handlers: ActionFeedbackActionHandlers
    ) throws -> ActionFeedbackPresentation {
        let center = ActionFeedbackCenter(
            successDuration: 3_600,
            failureDuration: 3_600,
            log: { _ in },
            pasteboardWriter: { _ in }
        )
        center.configureStandardActions(
            openSystemSettings: {},
            openAutomationSettings: {},
            reselectAction: {}
        )
        center.record(event, strings: strings, handlers: handlers)
        guard let presentation = center.presentation else {
            throw RenderingError.bitmapCreationFailed
        }
        return presentation
    }
}
