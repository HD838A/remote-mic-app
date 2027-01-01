import AppKit
import SayAllMacRemoteCore
import SwiftUI

@MainActor
enum OnboardingScreenshotRenderer {
    private enum RenderingError: Error, LocalizedError {
        case invalidAppearance(String)
        case invalidLanguage(String)
        case missingFrameView
        case bitmapCreationFailed
        case pngCreationFailed

        var errorDescription: String? {
            switch self {
            case let .invalidAppearance(value):
                return "Unsupported screenshot appearance: \(value). Use light, dark, or system."
            case let .invalidLanguage(value):
                return "Unsupported screenshot language: \(value). Use zh-Hans, en, or system."
            case .missingFrameView:
                return "The offscreen window frame view is unavailable."
            case .bitmapCreationFailed:
                return "The offscreen window bitmap could not be created."
            case .pngCreationFailed:
                return "The offscreen window bitmap could not be encoded as PNG."
            }
        }
    }

    private enum ScreenshotLanguage {
        case simplifiedChinese
        case english
        case system

        init(environmentValue: String?) throws {
            switch environmentValue?.lowercased() ?? "zh-hans" {
            case "zh-hans", "zh_cn", "zh-cn":
                self = .simplifiedChinese
            case "en", "en-us", "en_us":
                self = .english
            case "system":
                self = .system
            case let value:
                throw RenderingError.invalidLanguage(value)
            }
        }

        var appLanguage: AppLanguage {
            switch self {
            case .simplifiedChinese:
                return .simplifiedChinese
            case .english:
                return .english
            case .system:
                return .system
            }
        }
    }

    private enum ScreenshotAppearance: String {
        case light
        case dark
        case system

        init(environmentValue: String?) throws {
            let value = environmentValue?.lowercased() ?? Self.light.rawValue
            guard let appearance = Self(rawValue: value) else {
                throw RenderingError.invalidAppearance(value)
            }
            self = appearance
        }

        var appKitAppearance: NSAppearance? {
            switch self {
            case .light:
                return NSAppearance(named: .aqua)
            case .dark:
                return NSAppearance(named: .darkAqua)
            case .system:
                return nil
            }
        }
    }

    static func renderAll(to outputDirectory: URL, appearanceName: String?) throws {
        let screenshotAppearance = try ScreenshotAppearance(environmentValue: appearanceName)
        let screenshotLanguage = try ScreenshotLanguage(
            environmentValue: ProcessInfo.processInfo.environment[
                "REMOTE_MIC_ONBOARDING_SCREENSHOT_LANGUAGE"
            ]
        )
        try FileManager.default.createDirectory(
            at: outputDirectory,
            withIntermediateDirectories: true
        )

        let suiteName = "RemoteMic.OnboardingScreenshot.\(UUID().uuidString)"
        guard let defaults = InMemoryUserDefaults(suiteName: suiteName) else {
            throw RenderingError.bitmapCreationFailed
        }
        defer {
            defaults.removePersistentDomain(forName: suiteName)
        }

        if ProcessInfo.processInfo.environment["REMOTE_MIC_ONBOARDING_SCREENSHOT_LEGACY_FN_TAP"] == "1" {
            defaults.set("other", forKey: "onboarding.voiceTool")
            defaults.set(true, forKey: "voiceFnTapModeEnabled")
        }
        let settings = AppSettings(defaults: defaults)
        settings.applicationLanguage = screenshotLanguage.appLanguage
        // 模拟「已进入过主页面」的用户从设置页重新打开向导，才能核对整体关闭按钮。
        if ProcessInfo.processInfo.environment[
            "REMOTE_MIC_ONBOARDING_SCREENSHOT_RERUN_FROM_MAIN"
        ] == "1" {
            settings.completeOnboarding()
            settings.restartOnboarding(returnDestination: .settings)
        }
        let requestedVoiceTool = ProcessInfo.processInfo.environment[
            "REMOTE_MIC_ONBOARDING_SCREENSHOT_VOICE_TOOL"
        ].flatMap(OnboardingVoiceTool.init(rawValue:))
        let requestedVoiceKeyMode = ProcessInfo.processInfo.environment[
            "REMOTE_MIC_ONBOARDING_SCREENSHOT_VOICE_KEY_MODE"
        ].flatMap(VoiceKeyMode.init(rawValue:))
        let requestedGuideStep = ProcessInfo.processInfo.environment[
            "REMOTE_MIC_ONBOARDING_SCREENSHOT_GUIDE_STEP"
        ].flatMap(Int.init)
        let showsWaitingPhoneRemoteInvitation = ProcessInfo.processInfo.environment[
            "REMOTE_MIC_ONBOARDING_SCREENSHOT_PHONE_REMOTE_INVITATION"
        ] == "waiting"
        let phoneRemoteInvitationOverride: PhoneRemoteInvitation? =
            showsWaitingPhoneRemoteInvitation
            ? PhoneRemoteInvitation(
                listenerID: "screenshot-listener",
                invitationID: "screenshot-invitation",
                token: "screenshot-token",
                hosts: ["192.0.2.10"],
                port: 5050,
                expiresAt: Date(timeIntervalSince1970: 4_102_444_800)
            )
            : nil
        let phoneRemoteStateOverride: PhoneRemoteSessionState? =
            showsWaitingPhoneRemoteInvitation ? .idle : nil
        // 放大层是点击后才出现的状态，离屏渲染没有鼠标交互；用资源名直接注入，
        // 才能对「点击查看大图」的版式出图。资源名与 `Resources/Onboarding` 一致。
        let requestedGuideZoom = ProcessInfo.processInfo.environment[
            "REMOTE_MIC_ONBOARDING_SCREENSHOT_GUIDE_ZOOM"
        ].flatMap { $0.isEmpty ? nil : $0 }
        let requestedControlMethod = ProcessInfo.processInfo.environment[
            "REMOTE_MIC_ONBOARDING_SCREENSHOT_CONTROL_METHOD"
        ].flatMap(OnboardingControlMethod.init(rawValue:))
        let requestedControlSource = ProcessInfo.processInfo.environment[
            "REMOTE_MIC_ONBOARDING_SCREENSHOT_CONTROL_SOURCE"
        ].flatMap(OnboardingControlSource.init(rawValue:))
        let requestedAppleRemoteGeneration = ProcessInfo.processInfo.environment[
            "REMOTE_MIC_ONBOARDING_SCREENSHOT_APPLE_REMOTE_GENERATION"
        ].flatMap(OnboardingAppleRemoteGeneration.init(rawValue:))
        let systemFunctionKeyAvailable = ProcessInfo.processInfo.environment[
            "REMOTE_MIC_ONBOARDING_SCREENSHOT_SYSTEM_FN_AVAILABLE"
        ].map { $0 != "0" } ?? true
        let allVoiceToolsUnavailable = ProcessInfo.processInfo.environment[
            "REMOTE_MIC_ONBOARDING_SCREENSHOT_ALL_VOICE_TOOLS_UNAVAILABLE"
        ] == "1"
        let screenshotInputSourceNames: [(id: String, zh: String, en: String)] = [
            ("com.example.input.baidu", "百度拼音", "Baidu Pinyin"),
            ("com.example.input.doubao", "豆包输入法", "Doubao Input"),
            ("com.example.input.qianwen", "千问输入法", "Qianwen Input"),
            ("com.example.input.weixin", "微信输入法", "WeChat Input"),
            ("com.apple.keylayout.ABC", "ABC", "ABC"),
            ("com.example.input.chatterfly", "Chatterfly", "Chatterfly"),
        ]
        let inputSourceUsesEnglish: Bool = {
            if case .english = screenshotLanguage { return true }
            return false
        }()
        let screenshotInputSources = screenshotInputSourceNames.map {
            SystemInputSource(
                id: $0.id,
                name: inputSourceUsesEnglish ? $0.en : $0.zh
            )
        }
        let defaultCurrentInputSourceID = "com.example.input.doubao"
        let requestedCurrentInputSourceID = ProcessInfo.processInfo.environment[
            "REMOTE_MIC_ONBOARDING_SCREENSHOT_CURRENT_INPUT_SOURCE_ID"
        ] ?? defaultCurrentInputSourceID
        let requestedAutoInputSourceMode = ProcessInfo.processInfo.environment[
            "REMOTE_MIC_ONBOARDING_SCREENSHOT_AUTO_INPUT_SOURCE"
        ]
        let requestedAutoInputSourceID = ProcessInfo.processInfo.environment[
            "REMOTE_MIC_ONBOARDING_SCREENSHOT_AUTO_INPUT_SOURCE_ID"
        ]
        let expandedAutoInputSourceList = ProcessInfo.processInfo.environment[
            "REMOTE_MIC_ONBOARDING_SCREENSHOT_AUTO_INPUT_LIST"
        ] == "expanded"
        let remoteInputDiagnostic = switch ProcessInfo.processInfo.environment[
            "REMOTE_MIC_ONBOARDING_SCREENSHOT_REMOTE_INPUT"
        ] {
        case "voice":
            FirstUseRemoteInputDiagnostic(
                voiceButtonPressCount: 1,
                controlButtonObservationCount: 0,
                lastInputKind: .voice
            )
        default:
            FirstUseRemoteInputDiagnostic()
        }
        let hidStatusOverride: LocalizedMessage? = switch ProcessInfo.processInfo.environment[
            "REMOTE_MIC_ONBOARDING_SCREENSHOT_HID_BUSY"
        ] {
        case "karabiner":
            LocalizedMessage("button_mapping.error.exclusive_access.karabiner")
        case "other":
            LocalizedMessage("button_mapping.error.exclusive_access")
        default:
            nil
        }
        let controlMethod = requestedControlMethod ?? .physicalRemote
        let controlSource = requestedControlSource ?? .migrated(from: controlMethod)
        if let requestedVoiceKeyMode {
            settings.voiceKeyMode = requestedVoiceKeyMode
        }
        settings.setOnboardingVoiceTool(requestedVoiceTool ?? .other)
        settings.setOnboardingControlSource(controlSource)
        switch requestedAutoInputSourceMode {
        case "on":
            settings.automaticInputSourceSwitchEnabled = true
            settings.automaticInputSourceTargetID = requestedAutoInputSourceID
                ?? requestedCurrentInputSourceID
        case "missing":
            settings.automaticInputSourceSwitchEnabled = true
            settings.automaticInputSourceTargetID = nil
        case "unavailable":
            settings.automaticInputSourceSwitchEnabled = true
            settings.automaticInputSourceTargetID = requestedAutoInputSourceID
                ?? "com.example.input.unavailable"
        case "off":
            settings.automaticInputSourceSwitchEnabled = false
            settings.automaticInputSourceTargetID = requestedAutoInputSourceID
        default:
            break
        }
        if let restoreSetting = ProcessInfo.processInfo.environment[
            "REMOTE_MIC_ONBOARDING_SCREENSHOT_AUTO_INPUT_RESTORE"
        ] {
            settings.restorePreviousInputSourceEnabled = restoreSetting != "off"
        }
        if let rawGesture = ProcessInfo.processInfo.environment[
            "REMOTE_MIC_ONBOARDING_SCREENSHOT_PREFERRED_GESTURE"
        ], let gesture = VoiceGestureMode(rawValue: rawGesture) {
            settings.setOnboardingPreferredGesture(gesture)
        }
        if let modelName = ProcessInfo.processInfo.environment[
            "REMOTE_MIC_ONBOARDING_SCREENSHOT_REMOTE_MODEL"
        ], let remoteModel = XiaomiRemoteModel(rawValue: modelName) {
            let profileID = settings.registerHIDRemote(
                fingerprint: "onboarding-screenshot-\(remoteModel.rawValue)"
            )
            settings.updateRemoteProfileModel(profileID, model: remoteModel)
            settings.selectRemoteProfile(profileID)
            if let onboardingModel = OnboardingXiaomiRemoteModel(rawValue: remoteModel.rawValue) {
                settings.setOnboardingXiaomiRemoteModel(onboardingModel, source: "screenshot")
            }
        }
        if controlSource == .siriRemote {
            settings.setOnboardingAppleRemoteGeneration(
                requestedAppleRemoteGeneration ?? .generation7
            )
        }
        if controlSource == .xiaomiRemote {
            if ProcessInfo.processInfo.environment[
                "REMOTE_MIC_ONBOARDING_SCREENSHOT_XIAOMI_MODEL"
            ] == "none" {
                settings.setOnboardingXiaomiRemoteModel(nil)
            } else if settings.onboardingXiaomiRemoteModel == nil {
                settings.setOnboardingXiaomiRemoteModel(.rc003, source: "screenshot_default")
            }
        }
        let screenshotAudioName = ProcessInfo.processInfo.environment[
            "REMOTE_MIC_ONBOARDING_SCREENSHOT_AUDIO_NAME"
        ] == "legacy" ? VirtualMicrophonePolicy.legacyDeviceName : VirtualMicrophonePolicy.deviceName
        let screenshotAudioDevices = [
            AudioDeviceInfo(id: 1, uid: VirtualMicrophonePolicy.deviceUID, name: screenshotAudioName),
            AudioDeviceInfo(id: 2, uid: "BlackHole2ch_UID", name: "BlackHole 2ch"),
        ]
        if ProcessInfo.processInfo.environment[
            "REMOTE_MIC_ONBOARDING_SCREENSHOT_SIRI_REMOTE_TRIAL"
        ] == "1" {
            settings.beginOnboardingSiriRemoteTrial()
            settings.siriRemoteEnabled = true
        }
        if controlSource == .siriRemote,
           ProcessInfo.processInfo.environment[
               "REMOTE_MIC_ONBOARDING_SCREENSHOT_VOICE_AUTHORIZATION_REQUIRED"
           ] == "1" {
            settings.siriRemoteEnabled = true
            settings.siriRemoteNeedsUserAction = true
        }
        let model = BridgeAppModel(
            settings: settings,
            initialAudioDevices: screenshotAudioDevices
        )
        let localization = LocalizationStore(
            settings: settings,
            resourceBundle: RemoteMicResourceBundle.mainOrDevelopment
        )
        model.membershipFeature.updateLocaleIdentifier(localization.locale.identifier)

        _ = NSApplication.shared
        let previousAppearance = NSApp.appearance
        NSApp.appearance = screenshotAppearance.appKitAppearance
        NSApp.setActivationPolicy(.regular)
        defer { NSApp.appearance = previousAppearance }

        // 音频页的“已选中设备”是修好 Siri Remote 门禁后的可见结果，默认夹具故意不选设备，
        // 需要出这一态时显式打开，避免改变其余页面的既有基线。
        let selectsDeviceOnAudioStep = ProcessInfo.processInfo.environment[
            "REMOTE_MIC_ONBOARDING_SCREENSHOT_AUDIO_SELECTED"
        ] == "1"
        for (step, filename) in pages(for: controlMethod) {
            settings.selectedAudioDeviceUID = switch step {
            case .voiceTest, .controls, .twoKeyClick, .complete:
                VirtualMicrophonePolicy.deviceUID
            case .audio where selectsDeviceOnAudioStep:
                VirtualMicrophonePolicy.deviceUID
            default:
                ""
            }
            settings.setOnboardingStep(step)
            let rootView = OnboardingView(
                model: model,
                completeRuntimeReadyOverride: true,
                systemFunctionKeyAvailableOverride: systemFunctionKeyAvailable,
                voiceToolAvailabilityOverride: [
                    .typeless: allVoiceToolsUnavailable ? .notInstalled : .available,
                    .vokie: allVoiceToolsUnavailable ? .notInstalled : .available,
                    .other: .unknown,
                ],
                initialInputMethodGuideStep: requestedGuideStep,
                initialGuideImageZoomResource: requestedGuideZoom,
                remoteInputDiagnosticOverride: remoteInputDiagnostic,
                hidStatusOverride: hidStatusOverride,
                remoteConnectedOverride: hidStatusOverride == nil ? nil : true,
                siriRemoteComponentInstalledOverride: ProcessInfo.processInfo.environment[
                    "REMOTE_MIC_ONBOARDING_SCREENSHOT_SIRI_COMPONENT_INSTALLED"
                ].map { $0 == "1" },
                // 离屏渲染没有前台会话，周期权限刷新照常执行，保持与生产一致的状态。
                permissionRefreshInForegroundOverride: true,
                phoneRemoteInvitationOverride: phoneRemoteInvitationOverride,
                phoneRemoteStateOverride: phoneRemoteStateOverride,
                initialPhoneAppInstalled: ProcessInfo.processInfo.environment[
                    "REMOTE_MIC_ONBOARDING_SCREENSHOT_PHONE_APP_INSTALLED"
                ].map { $0 == "1" } ?? false,
                inputSourceSnapshotOverride: OnboardingInputSourceSnapshot(
                    currentSourceID: requestedCurrentInputSourceID,
                    selectableSources: screenshotInputSources
                ),
                initialInputSourceListExpanded: expandedAutoInputSourceList
                    && settings.automaticInputSourceSwitchEnabled
            )
                .environmentObject(localization)
                .frame(width: 1020, height: 772)
            let hostingController = NSHostingController(rootView: rootView)
            let window = makeWindow(hostingController: hostingController)

            window.makeKeyAndOrderFront(nil)
            RunLoop.current.run(until: Date().addingTimeInterval(0.25))
            window.contentView?.layoutSubtreeIfNeeded()
            window.contentView?.displayIfNeeded()

            guard let frameView = window.contentView?.superview else {
                throw RenderingError.missingFrameView
            }
            frameView.layoutSubtreeIfNeeded()
            frameView.displayIfNeeded()

            let bounds = frameView.bounds
            guard let representation = frameView.bitmapImageRepForCachingDisplay(in: bounds) else {
                throw RenderingError.bitmapCreationFailed
            }
            frameView.cacheDisplay(in: bounds, to: representation)
            guard let png = representation.representation(using: .png, properties: [:]) else {
                throw RenderingError.pngCreationFailed
            }
            try png.write(to: outputDirectory.appendingPathComponent(filename))
            window.orderOut(nil)
            window.contentViewController = nil
        }
    }

    private static func pages(
        for controlMethod: OnboardingControlMethod
    ) -> [(OnboardingStep, String)] {
        var steps: [OnboardingStep] = [
            .welcome,
            .remoteAvailability,
        ]
        steps.append(contentsOf: [
            .permissions,
            .remote,
            .audio,
            .voiceTool,
            .voiceTest,
            .controls,
            .twoKeyClick,
            .complete,
        ])
        return steps.enumerated().map { index, step in
            let number = String(format: "%02d", index + 1)
            return (step, "\(number)-\(filenameComponent(for: step)).png")
        }
    }

    private static func filenameComponent(for step: OnboardingStep) -> String {
        switch step {
        case .welcome: return "welcome"
        case .voiceTool: return "voice-tool"
        case .remoteAvailability: return "control-source"
        case .controlMethod: return "control-method"
        case .permissions: return "permissions"
        case .remote: return "remote"
        case .audio: return "audio"
        case .voiceTest: return "voice-test"
        case .controls: return "controls"
        case .twoKeyClick: return "two-key-click"
        case .complete: return "complete"
        }
    }

    private static func makeWindow<Content: View>(
        hostingController: NSHostingController<Content>
    ) -> NSWindow {
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 1020, height: 772),
            styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        window.title = "无线麦"
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.titlebarSeparatorStyle = .none
        window.isMovableByWindowBackground = false
        window.contentViewController = hostingController
        window.minSize = NSSize(width: 1020, height: 772)
        window.setContentSize(NSSize(width: 1020, height: 772))
        window.center()
        return window
    }
}
