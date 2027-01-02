import AppKit
import Combine
import CoreBluetooth
import SayAllMacRemoteUI
import SayAllMacRemoteCore
import SwiftUI

#if SAYALL_SIRI_REMOTE_ENABLED && canImport(SayAllSiriRemote)
import SayAllSiriRemote
#endif

#if SAYALL_CHROMECAST_ENABLED && canImport(SayAllChromecast)
import SayAllChromecast
#endif

private struct OnboardingInputMethodGuideStep: Identifiable {
    struct ScreenshotItem: Identifiable {
        let id: String
        let resourceName: String
        let labelKey: String
    }

    enum Content {
        case screenshot(String)
        case screenshotGroup([ScreenshotItem])
        case instruction(systemImage: String, detailKey: String)
        case systemFunctionKey
    }

    let id: Int
    let titleKey: String
    let content: Content
}

/// Onboarding 页面共用的间距与控件尺寸。
///
/// 所有页面使用同一套纵向节奏：标题与说明 6pt、主要区域 14pt、同组卡片 10pt；
/// 卡片统一 12pt 内边距与 12pt 圆角，左侧识别图标统一 32pt 圆角方底。
private enum OnboardingStyle {
    static let pageSpacing: CGFloat = 14
    static let headerSpacing: CGFloat = 6
    static let cardSpacing: CGFloat = 10
    static let cardPadding: CGFloat = 12
    static let cardCornerRadius: CGFloat = 12
    static let selectedBorderWidth: CGFloat = 1.5
    static let iconBadgeSize: CGFloat = 32
    static let iconBadgeCornerRadius: CGFloat = 9
    static let iconBadgeBackgroundOpacity: CGFloat = 0.10
    static let voiceToolColumnWidth: CGFloat = 380
    static let inputSourceListMaxVisibleRows = 6
}

/// 卡片左侧识别图标的统一容器。
///
/// 普通信息与等待状态统一使用系统强调色；只有警告/错误卡才改用橙色或红色。
/// 完成状态由卡片右侧的绿色勾选或文字表达，不改变左侧图标颜色。
private struct OnboardingIconBadge: View {
    let systemName: String
    var color: Color = .accentColor
    var size: CGFloat = OnboardingStyle.iconBadgeSize
    var cornerRadius: CGFloat = OnboardingStyle.iconBadgeCornerRadius

    var body: some View {
        Image(systemName: systemName)
            .font(.system(size: size * 0.5, weight: .medium))
            .foregroundStyle(color)
            .frame(width: size, height: size)
            .background(
                color.opacity(OnboardingStyle.iconBadgeBackgroundOpacity),
                in: RoundedRectangle(cornerRadius: cornerRadius)
            )
    }
}

/// 报告 SwiftUI 视图在窗口坐标系中的矩形，供输入法浮层的外部点击判断使用。
private struct OnboardingWindowRectReader: NSViewRepresentable {
    let onChange: (CGRect) -> Void

    func makeNSView(context: Context) -> RectReportingView {
        let view = RectReportingView()
        view.onChange = onChange
        return view
    }

    func updateNSView(_ nsView: RectReportingView, context: Context) {
        nsView.onChange = onChange
        nsView.report()
    }

    final class RectReportingView: NSView {
        var onChange: ((CGRect) -> Void)?
        private var lastReportedRect: CGRect = .null

        override func hitTest(_ point: NSPoint) -> NSView? { nil }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            report()
        }

        override func layout() {
            super.layout()
            report()
        }

        override func setFrameSize(_ newSize: NSSize) {
            super.setFrameSize(newSize)
            report()
        }

        override func setFrameOrigin(_ newOrigin: NSPoint) {
            super.setFrameOrigin(newOrigin)
            report()
        }

        func report() {
            guard window != nil else { return }
            DispatchQueue.main.async { [weak self] in
                guard let self, self.window != nil else { return }
                let rect = self.convert(self.bounds, to: nil)
                guard !rect.isEmpty, rect != self.lastReportedRect else { return }
                self.lastReportedRect = rect
                self.onChange?(rect)
            }
        }
    }
}

/// 进程内 Onboarding 回归使用的控件 action 注册表。
///
/// 它不参与正式用户流程，也不依赖屏幕坐标或辅助功能权限；测试可以在生产视图
/// 已经构建后直接触发同一组 Button/Toggle action。
@MainActor
final class OnboardingInteractionProbe {
    private(set) var actions: [String: () -> Void] = [:]
    private(set) var toggleValues: [String: Bool] = [:]
    private(set) var openedURLs: [URL] = []
    private(set) var launchedVoiceTools: [OnboardingVoiceTool] = []
    private(set) var invokedActions: [String] = []
    private(set) var stateEvents: [String] = []

    var openURL: (URL) -> Void

    init(openURL: ((URL) -> Void)? = nil) {
        self.openURL = openURL ?? { url in
            NSWorkspace.shared.open(url)
        }
    }

    func registerAction(_ id: String, action: @escaping () -> Void) {
        actions[id] = action
    }

    func registerToggle(
        _ id: String,
        value: Bool,
        set: @escaping (Bool) -> Void
    ) {
        toggleValues[id] = value
        actions[id] = { [weak self] in
            let current = self?.toggleValues[id] ?? value
            self?.toggleValues[id] = !current
            set(!current)
        }
    }

    func invoke(_ id: String) {
        invokedActions.append(id)
        actions[id]?()
    }

    /// 记录一次状态迁移，用于验证「点开后出现、关闭后消失」这类只能靠状态判断的行为。
    /// 控件注册表只增不减，无法用它证明某个控件已经卸载。
    func recordState(_ id: String, _ value: String?) {
        stateEvents.append("\(id)=\(value ?? "-")")
    }

    func recordOpenedURL(_ url: URL) {
        openedURLs.append(url)
        openURL(url)
    }

    func recordVoiceToolLaunch(_ tool: OnboardingVoiceTool) {
        launchedVoiceTools.append(tool)
    }
}

struct OnboardingView: View {
    @ObservedObject var model: BridgeAppModel
    @ObservedObject private var membershipFeature: MembershipFeatureIntegration
    @State private var isMembershipPresented = false
    @State private var isCommunityHelpPresented = false
    @ObservedObject private var settings: AppSettings
    @EnvironmentObject private var localization: LocalizationStore
    @Environment(\.colorScheme) private var colorScheme
    private let completeRuntimeReadyOverride: Bool?
    private let systemFunctionKeyAvailableOverride: Bool?
    private let voiceToolAvailabilityOverride: [OnboardingVoiceTool: OnboardingVoiceToolAvailability]?
    private let remoteInputDiagnosticOverride: FirstUseRemoteInputDiagnostic?
    /// 离屏渲染等没有真实 HID 的宿主用它注入独占状态；生产路径保持 `nil`。
    private let hidStatusOverride: LocalizedMessage?
    /// 截图夹具用它呈现「设备已连接但 HID 被独占」的真实状态；生产路径保持 `nil`。
    private let remoteConnectedOverride: Bool?
    private let interactionProbe: OnboardingInteractionProbe?
    private let siriRemoteComponentInstalledOverride: Bool?
    /// 离屏渲染等没有前台会话的宿主显式指定周期权限刷新行为；
    /// `nil` 表示跟随运行期的前后台状态。
    private let permissionRefreshInForegroundOverride: Bool?
    /// 离屏渲染用它呈现等待连接时的动态二维码；生产路径保持 `nil`。
    private let phoneRemoteInvitationOverride: PhoneRemoteInvitation?
    private let phoneRemoteStateOverride: PhoneRemoteSessionState?
    private let inputSourceSnapshotOverride: OnboardingInputSourceSnapshot?

    // 构造视图时不查询 TCC；后台快照返回前保持权限门禁关闭。
    @State private var bluetoothAuthorization = CBManagerAuthorization.notDetermined
    @State private var inputMonitoringGranted = false
    @State private var accessibilityGranted = false
    @State private var observedRemoteButtons = Set<RemoteButton>()
    @State private var pendingRemoteButtons = Set<RemoteButton>()
    @State private var pendingRemoteButtonProfileID: UUID?
    @State private var remoteInputDiagnostic = FirstUseRemoteInputDiagnostic()
    @State private var requestedRemoteConnectionRecovery = false
    @State private var testedControlButtons = Set<RemoteButton>()
    @State private var twoKeyClickTrialState: TwoKeyClickTrialState = .idle
    @State private var voiceSessionStarted = false
    @State private var voiceSamplesReceived = false
    @State private var voiceSessionEnded = false
    @State private var transcript = ""
    @State private var transcriptCommitRequest = 0
    @State private var lastVoiceTranscriptCandidate = ""
    @State private var manualTranscriptInputObserved = false
    @State private var lastRecordedFailure: FirstUseFailureReason?
    @State private var voiceToolAvailability: [OnboardingVoiceTool: OnboardingVoiceToolAvailability] = [:]
    @State private var voiceToolRuntimeState: [OnboardingVoiceTool: OnboardingVoiceToolRuntimeState] = [:]
    @State private var systemFunctionKeyUsage = OnboardingSystemFunctionKeyUsage.current
    @State private var voiceKeyMigrationSource: VoiceKeyMode?
    @State private var selectedInputMethodGuideStep: Int?
    @State private var completedInputMethodGuideSteps = Set<Int>()
    @State private var availableInputSources: [SystemInputSource] = []
    @State private var currentInputSourceID: String?
    @State private var isInputSourceListExpanded = false
    @State private var inputSourceDropdownWindowFrame: CGRect = .null
    @State private var inputSourceTargetWindowFrame: CGRect = .null
    @State private var inputSourceOutsideClickMonitor: Any?
    /// 右栏引导图的放大查看状态，存资源名而不是 `NSImage`：外观切换后按当前
    /// `colorScheme` 重新取图，避免大图停留在旧外观的位图上。
    @State private var zoomedGuideImageResourceName: String?
    @State private var transcriptFocusRequest = 0
    @State private var transcriptEditorMounted = false
    @State private var transcriptWindowKey = false
    @State private var transcriptFirstResponder = false
    @State private var voiceAttempt = FirstUseVoiceAttemptDiagnostic()
    @State private var voiceAttemptStartedAtUptime: TimeInterval?
    @State private var voiceTranscriptWaitStartedAtUptime: TimeInterval?
    @State private var activeFocusLossStartedAtUptime: TimeInterval?
    @State private var externalToolVoiceKeyConfirmed = false
    @State private var externalToolGlobalVoiceConfirmed = false
    @State private var externalToolMicrophoneConfirmed = false
    @State private var inputMethodSwitchAcknowledged = false
    @State private var voiceTranscriptDeadlineToken = UUID()
    @State private var suppressConnectedPhysicalRemoteAutoRouteOnce = false
    @State private var isCapturingVoiceShortcut = false
    @State private var shortcutCaptureErrorKey: String?
    @State private var showAlternativeControlSources = false
    @State private var secureInputActive: Bool?
    @State private var secureInputWaitStartedAtUptime: TimeInterval?
    @State private var lastLoggedSecureInputState: Bool?
    @State private var aiPromptCopyResult: Bool?
    @State private var isPermissionQueryPending = false
    /// 「我已安装 iPhone App」勾选项。和 `selectedInputMethodGuideStep` 一样只在本次向导内有效，
    /// 不写进 `AppSettings`：它确认的是「这台 iPhone 上装过 App」，重进向导时重新确认更安全。
    @State private var didConfirmPhoneAppInstalled = false

    // 权限轮询降频不改变运行状态检查的响应周期。
    private let runtimeRefreshTimer = Timer.publish(every: 1, on: .main, in: .common).autoconnect()

    private let permissionRefreshTimer = Timer.publish(
        every: OnboardingPermissionRefreshPolicy.permissionRefreshIntervalSeconds,
        on: .main,
        in: .common
    ).autoconnect()

    init(
        model: BridgeAppModel,
        completeRuntimeReadyOverride: Bool? = nil,
        systemFunctionKeyAvailableOverride: Bool? = nil,
        voiceToolAvailabilityOverride: [OnboardingVoiceTool: OnboardingVoiceToolAvailability]? = nil,
        initialInputMethodGuideStep: Int? = nil,
        initialGuideImageZoomResource: String? = nil,
        remoteInputDiagnosticOverride: FirstUseRemoteInputDiagnostic? = nil,
        hidStatusOverride: LocalizedMessage? = nil,
        remoteConnectedOverride: Bool? = nil,
        interactionProbe: OnboardingInteractionProbe? = nil,
        siriRemoteComponentInstalledOverride: Bool? = nil,
        permissionRefreshInForegroundOverride: Bool? = nil,
        phoneRemoteInvitationOverride: PhoneRemoteInvitation? = nil,
        phoneRemoteStateOverride: PhoneRemoteSessionState? = nil,
        initialPhoneAppInstalled: Bool = false,
        inputSourceSnapshotOverride: OnboardingInputSourceSnapshot? = nil,
        initialInputSourceListExpanded: Bool = false
    ) {
        self.model = model
        membershipFeature = model.membershipFeature
        settings = model.settings
        self.completeRuntimeReadyOverride = completeRuntimeReadyOverride
        self.systemFunctionKeyAvailableOverride = systemFunctionKeyAvailableOverride
        self.voiceToolAvailabilityOverride = voiceToolAvailabilityOverride
        self.remoteInputDiagnosticOverride = remoteInputDiagnosticOverride
        self.hidStatusOverride = hidStatusOverride
        self.remoteConnectedOverride = remoteConnectedOverride
        self.interactionProbe = interactionProbe
        self.permissionRefreshInForegroundOverride = permissionRefreshInForegroundOverride
        self.siriRemoteComponentInstalledOverride = siriRemoteComponentInstalledOverride
        self.phoneRemoteInvitationOverride = phoneRemoteInvitationOverride
        self.phoneRemoteStateOverride = phoneRemoteStateOverride
        self.inputSourceSnapshotOverride = inputSourceSnapshotOverride
        _voiceToolAvailability = State(
            initialValue: voiceToolAvailabilityOverride ?? Self.detectVoiceToolAvailability()
        )
        _selectedInputMethodGuideStep = State(initialValue: initialInputMethodGuideStep)
        _zoomedGuideImageResourceName = State(initialValue: initialGuideImageZoomResource)
        _didConfirmPhoneAppInstalled = State(initialValue: initialPhoneAppInstalled)
        _isInputSourceListExpanded = State(initialValue: initialInputSourceListExpanded)
        _voiceKeyMigrationSource = State(
            initialValue: model.settings.pendingOnboardingVoiceKeyMigration
        )
        _showAlternativeControlSources = State(
            initialValue: [.appleCompanion, .webRemote].contains(
                model.settings.onboardingControlSource
            )
        )
    }

    var body: some View {
        onboardingBody
    }

    private var onboardingBody: some View {
        onboardingModelEvents
    }

    private var onboardingFrame: some View {
        VStack(spacing: 0) {
            phaseHeader
            GeometryReader { proxy in
                HStack(spacing: 0) {
                    leftPane
                        .frame(width: max(520, proxy.size.width * 0.53))
                    rightPane
                }
            }
        }
    }

    private var onboardingStyledLayout: some View {
        ZStack {
            onboardingFrame
                .accessibilityHidden(isCommunityHelpPresented)

            if isCommunityHelpPresented {
                CommunityHelpOverlay(
                    localization: localization,
                    source: .onboarding,
                    onClose: { isCommunityHelpPresented = false }
                )
            }
        }
            .background(Color(nsColor: .windowBackgroundColor).ignoresSafeArea())
            .environment(\.locale, localization.locale)
            .frame(minWidth: 980, minHeight: 732)
            // 引导图缩略图固定 220pt 高，竖版截图只剩几十 pt 宽。
            // 放大层盖住整窗，点击遮罩或右上角关闭按钮退出。
            .overlay {
                if let zoomedGuideImageResourceName {
                    onboardingGuideImageZoomOverlay(resourceName: zoomedGuideImageResourceName)
                }
            }
            .onChange(of: zoomedGuideImageResourceName) { resourceName in
                interactionProbe?.recordState("guide.screenshot.zoom", resourceName)
            }
            .onExitCommand {
                if isInputSourceListExpanded {
                    isInputSourceListExpanded = false
                }
            }
            .onReceive(
                NotificationCenter.default.publisher(for: NSApplication.didResignActiveNotification)
            ) { _ in
                if isInputSourceListExpanded {
                    isInputSourceListExpanded = false
                }
            }
            .onAppear {
                syncInputSourceOutsideClickMonitor()
            }
            .onDisappear {
                removeInputSourceOutsideClickMonitor()
            }
            .onChange(of: isInputSourceListExpanded) { _ in
                syncInputSourceOutsideClickMonitor()
            }
            .sheet(isPresented: $isMembershipPresented) {
                VStack(alignment: .trailing, spacing: 12) {
                    Button(localization.text("common.action.close")) { isMembershipPresented = false }
                    // 会员中心是按整页设计的（内部 GeometryReader 以可用宽度推算内容宽度，
                    // 可用宽度不足 48pt 时内容宽度会被算成 0）。sheet 不给尺寸时它会塌缩成
                    // 一个只有「关闭」按钮的空弹窗，用户因此无法开通会员。这里给足尺寸。
                    // 上界取 900 + 两侧 padding，保持小于窗口最小宽度 980，避免窗口缩小时
                    // sheet 溢出窗口、把位于最右侧的「关闭」按钮推到窗口之外。
                    membershipFeature.settingsView()
                        .frame(minWidth: 900, minHeight: 620)
                }.padding(20)
            }
    }

    private var onboardingLifecycleEvents: some View {
        onboardingStyledLayout
            .onAppear {
                settings.beginOnboardingSiriRemoteTrial()
                AppLogger.shared.write(
                    "ONBOARDING SIRI_REMOTE phase=availability " +
                        "receipt_present=\(OnboardingBuildCapabilities.isSiriRemotePackageInstalled()) " +
                        "component_installed=\(siriRemoteComponentInstalled) " +
                        "source_visible=\(availableControlSources.contains(.siriRemote))"
                )
                refreshPermissionStates()
                refreshVoiceToolAvailability()
                prepareForStep(settings.onboardingStep)
                interactionProbe?.registerAction("onboarding-ok") {
                    handleOnboardingConfirmedButton(.ok, source: "probe")
                }
                refreshSecureInputState()
            }
            .onDisappear {
                model.endOnboardingAudioPreparation(reason: "onboarding_view_disappeared")
            }
            .onChange(of: model.audioDevices.map(\.uid)) { _ in
                guard settings.onboardingStep == .audio, audioOutputSelected else { return }
                model.prepareOnboardingAudioOutput(reason: "onboarding_audio_devices_refreshed")
            }
            .onReceive(permissionRefreshTimer) { _ in
                // 权限查询要同步访问 tccd；App 在后台时没有任何用户可见收益，
                // 用户从系统设置改完权限回到前台时 didBecomeActive 会立即刷新一次。
                if shouldRefreshPermissionStates {
                    refreshPermissionStates()
                }
            }
            .onReceive(runtimeRefreshTimer) { _ in
                refreshSecureInputState()
                if settings.onboardingStep == .voiceTool {
                    refreshSystemFunctionKeyUsage()
                    refreshInputSourceState()
                }
                if settings.onboardingStep == .voiceTest {
                    refreshSelectedVoiceToolRuntimeState()
                    refreshInputSourceState()
                }
            }
    }

    private var onboardingNotificationEvents: some View {
        onboardingLifecycleEvents
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            refreshPermissionStates()
            switch settings.onboardingStep {
            case .voiceTool:
                refreshVoiceToolAvailability()
                refreshSystemFunctionKeyUsage()
                refreshInputSourceState()
            case .voiceTest:
                refreshInputSourceState()
                requestTranscriptFocus()
            case .remoteAvailability:
                routeConnectedPhysicalRemoteIfNeeded()
            case .remote:
                prepareSelectedControlConnection()
            case .audio:
                model.refreshAudioDevices()
                if audioOutputSelected {
                    model.prepareOnboardingAudioOutput(reason: "onboarding_audio_became_active")
                }
            case .complete:
                prepareSelectedControlConnection()
                model.refreshAudioDevices()
            default:
                break
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: .sayAllDeepLinkReceived)) { notification in
            guard let request = notification.object as? SayAllDeepLinkRequest,
                  request.source == "vokie" else { return }
            refreshVoiceToolAvailability()
        }
    }

    private var onboardingModelEvents: some View {
        onboardingNotificationEvents
        .onReceive(model.$isConnected.removeDuplicates()) { isConnected in
            guard isConnected else { return }
            routeConnectedPhysicalRemoteIfNeeded()
        }
        .onReceive(model.$connectedRemoteProfileIDs.removeDuplicates()) { _ in
            selectSelectedXiaomiProfileIfNeeded()
        }
        .onChange(of: settings.remoteDeviceProfiles) { _ in
            reconcilePendingRemoteButtons()
            selectSelectedXiaomiProfileIfNeeded()
        }
        .onReceive(model.inputActivity.$activeRemoteButtons) { buttons in
            guard settings.onboardingControlMethod == .physicalRemote,
                  selectedPhysicalRemoteProfileMatchesSource,
                  !buttons.isEmpty else { return }
            if settings.onboardingStep == .remote {
                // OK is routed through handleOnboardingConfirmedButton so the
                // first OK records the task and a later OK can continue.
                let observedButtons = buttons.subtracting([.ok])
                if !observedButtons.isEmpty {
                    recordRemoteControlButtons(observedButtons, source: "physical_remote")
                    recoverRemoteConnectionIfNeeded()
                }
            } else if settings.onboardingStep == .controls {
                // OK is routed through handleOnboardingConfirmedButton so it can
                // distinguish the first OK (test task) from a later OK (Continue).
                testedControlButtons.formUnion(buttons.subtracting([.ok]))
            }
        }
        .onReceive(model.inputActivity.$lastRemoteButtonPress.compactMap { $0 }) { button in
            guard settings.onboardingControlMethod == .physicalRemote else { return }
            if settings.onboardingControlSource == .xiaomiRemote {
                handleXiaomiRemoteButton(button)
                return
            }
            guard selectedPhysicalRemoteProfileMatchesSource else { return }
            handleOnboardingConfirmedButton(button, source: "physical_remote")
        }
        .onReceive(model.$lastMobileRemoteButtonObservation.compactMap { $0 }) { observation in
            guard selectedControlAccepts(observation.source) else { return }
            handleOnboardingConfirmedButton(
                observation.button,
                source: observation.source.rawValue
            )
        }
        .onReceive(model.$isStreaming) { isStreaming in
            let action = OnboardingVoiceStreamPolicy.action(
                isStreaming: isStreaming,
                step: settings.onboardingStep,
                voiceSessionStarted: voiceSessionStarted,
                sourceAccepted: selectedControlAcceptsVoice(model.activeVoiceSource)
            )
            switch action {
            case .recordRemoteVoiceButtonPress:
                recordRemoteVoiceButtonPress()
            case .beginVoiceAttempt:
                beginVoiceAttempt(triggerPath: model.activeVoiceSource?.rawValue ?? "unknown")
            case .endVoiceAttempt:
                endVoiceAttempt()
            case .ignore:
                break
            }
        }
        .onReceive(model.$hasReceivedCurrentVoiceSamples.removeDuplicates()) { hasReceivedSamples in
            guard settings.onboardingStep == .voiceTest,
                  hasReceivedSamples,
                  selectedControlAcceptsVoice(model.activeVoiceSource) else { return }
            voiceSamplesReceived = true
            voiceAttempt.audioDelivery = model.voiceAudioDeliveryDiagnosticSnapshot()
            if voiceAttempt.firstSampleLatencyMilliseconds == nil,
               let voiceAttemptStartedAtUptime {
                voiceAttempt.firstSampleLatencyMilliseconds = elapsedMilliseconds(
                    sinceUptime: voiceAttemptStartedAtUptime
                )
            }
        }
        .onChange(of: settings.onboardingStep) { step in
            prepareForStep(step)
        }
        .onChange(of: settings.onboardingVoiceTool) { _ in
            inputMethodSwitchAcknowledged = false
            resetExternalToolVoiceKeyConfirmation(reason: "voice_tool_changed")
            resetExternalToolGlobalVoiceConfirmation(reason: "voice_tool_changed")
            resetExternalToolMicrophoneConfirmation(reason: "voice_tool_changed")
            refreshSelectedVoiceToolRuntimeState()
            if settings.onboardingVoiceTool == .other {
                refreshInputSourceState()
            } else {
                isInputSourceListExpanded = false
            }
        }
        .onChange(of: settings.automaticInputSourceSwitchEnabled) { enabled in
            refreshInputSourceState()
            if !enabled {
                isInputSourceListExpanded = false
            }
        }
        .onChange(of: resolvedVoiceGestureMode) { _ in
            resetExternalToolVoiceKeyConfirmation(reason: "voice_gesture_changed")
        }
        .onChange(of: settings.selectedAudioDeviceUID) { _ in
            resetExternalToolMicrophoneConfirmation(reason: "audio_device_changed")
        }
        .onChange(of: externalToolMicrophoneConfirmed) { confirmed in
            AppLogger.shared.write(
                "ONBOARDING EXTERNAL_MICROPHONE_CONFIRMATION source=user " +
                    "confirmed=\(confirmed) tool=\(settings.onboardingVoiceTool.rawValue) " +
                    "expected_device=\(selectedAudioDeviceDiagnosticKind.rawValue)"
            )
        }
        .onChange(of: externalToolVoiceKeyConfirmed) { confirmed in
            AppLogger.shared.write(
                "ONBOARDING EXTERNAL_VOICE_KEY_CONFIRMATION source=user " +
                    "confirmed=\(confirmed) tool=\(settings.onboardingVoiceTool.rawValue) " +
                    "expected=\(externalToolExpectedVoiceKeyDiagnosticValue)"
            )
        }
        .onChange(of: externalToolGlobalVoiceConfirmed) { confirmed in
            AppLogger.shared.write(
                "ONBOARDING EXTERNAL_GLOBAL_VOICE_CONFIRMATION source=user " +
                    "confirmed=\(confirmed) tool=\(settings.onboardingVoiceTool.rawValue) " +
                    "applicable=\(externalToolGlobalVoiceConfirmationRequired)"
            )
        }
        .onChange(of: transcript) { updatedText in
            captureVoiceTranscriptCandidate(updatedText)
            guard settings.onboardingStep == .voiceTest,
                  !updatedText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                return
            }
            let currentEvent = NSApp.currentEvent
            let currentCGEvent = currentEvent?.cgEvent
            guard OnboardingTranscriptInputPolicy.isConfirmedPhysicalKeyboardInput(
                eventTypeRawValue: currentEvent?.type.rawValue,
                sourceStateID: currentCGEvent?.getIntegerValueField(.eventSourceStateID),
                sourceUnixProcessID: currentCGEvent?.getIntegerValueField(
                    .eventSourceUnixProcessID
                )
            ) else { return }
            manualTranscriptInputObserved = true
            AppLogger.shared.write("ONBOARDING TRANSCRIPT manual_keyboard_input=true")
            finishVoiceAttempt(result: .manualInput)
        }
        .onChange(of: transcriptionAppeared) { appeared in
            guard appeared,
                  voiceSessionEnded,
                  !manualTranscriptInputObserved else { return }
            refreshVoiceAttemptObservableState(atDeadline: false)
            if voiceAttempt.audioDelivery.result == .deliveredToSelectedDevice {
                finishVoiceAttempt(result: .passed)
            } else {
                scheduleVoiceCompletionEvaluation(attemptID: voiceAttempt.attemptID)
            }
        }
        .onChange(of: failureReason) { failure in
            recordFailureTransition(failure)
        }
    }

    private var phaseHeader: some View {
        ZStack(alignment: .topTrailing) {
            VStack(spacing: 14) {
                HStack(spacing: 22) {
                    ForEach(Array(OnboardingPhase.allCases.enumerated()), id: \.element.rawValue) { index, phase in
                        if index > 0 {
                            Image(systemName: "chevron.right")
                                .font(.system(size: 12, weight: .semibold))
                                .foregroundStyle(.tertiary)
                        }
                        Text(localization.text(phase.localizationKey))
                            .font(.system(size: 14, weight: phase == currentPhase ? .semibold : .regular))
                            .foregroundStyle(phase == currentPhase ? Color.primary : Color.secondary)
                    }
                }
                .frame(maxWidth: .infinity)

                GeometryReader { proxy in
                    ZStack(alignment: .leading) {
                        Capsule().fill(Color.primary.opacity(0.09))
                        Capsule()
                            .fill(Color.primary)
                            .frame(width: proxy.size.width * settings.onboardingStep.progress)
                    }
                }
                .frame(height: 3)
                .padding(.horizontal, 28)
            }
            .padding(.top, 12)
            .frame(height: 76)

            // 已进入过主页面的用户从设置或连接页重新运行向导时，可以整体关闭并回到主页面。
            // 首次设置用户没有该入口，避免提供跳过必要检查的旁路。
            if settings.canCancelOnboardingRerun {
                onboardingActionButton(id: "close-onboarding", action: closeOnboardingRerun) {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 22, weight: .semibold))
                        .foregroundStyle(.secondary)
                        .frame(width: 28, height: 28)
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(Text(verbatim: localization.text("common.action.close")))
                .accessibilityIdentifier("onboarding.close")
                .padding(.top, 8)
                .padding(.trailing, 24)
            }
        }
        .frame(maxWidth: .infinity)
        .frame(height: 76)
    }

    private var leftPane: some View {
        VStack(alignment: .leading, spacing: 0) {
            if let previous = previousStep {
                onboardingActionButton(id: "back") {
                    goBack(to: previous)
                } label: {
                    Label {
                        Text(verbatim: localization.text("onboarding.action.back"))
                    } icon: {
                        Image(systemName: "arrow.left")
                    }
                        .font(.system(size: 13, weight: .medium))
                }
                .buttonStyle(.plain)
                .onboardingFocusEffectDisabled()
                .accessibilityIdentifier("onboarding.back")
                .padding(.bottom, 24)
            } else {
                Color.clear.frame(height: 40)
            }

            ScrollView(.vertical) {
                VStack(alignment: .leading, spacing: OnboardingStyle.pageSpacing) {
                    stepContent
                    if let failureReason, shouldShowStandaloneRecoveryCard(failureReason) {
                        recoveryCard(for: failureReason)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .topLeading)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .scrollIndicators(.hidden)

            HStack(alignment: .center, spacing: 16) {
                VStack(alignment: .leading, spacing: 5) {
                    // 内置 AI 配置提示词尚未在外部 AI 工具中可靠完成任务，先隐藏入口。
                    // 无屏配置命令和提示词文案保留，待提示词验收通过后再恢复。
                    if settings.onboardingStep == .voiceTool && !canContinue {
                        Text(verbatim: voiceToolContinueHint)
                            .font(.system(size: 12))
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    onboardingActionButton(id: "community-help", action: {
                        CommunityHelpLog.write("requested", source: .onboarding)
                        isCommunityHelpPresented = true
                    }) {
                        HStack(alignment: .center, spacing: 6) {
                            Image(systemName: "qrcode")
                                .font(.system(size: 13, weight: .medium))
                                .foregroundStyle(Color.accentColor)
                            Text(verbatim: localization.text("community.help.entry"))
                                .font(.system(size: 12))
                                .foregroundStyle(.secondary)
                                .multilineTextAlignment(.leading)
                                .lineLimit(2)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .focusable(false)
                    .accessibilityIdentifier("onboarding.community_help")
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .layoutPriority(1)

                onboardingActionButton(id: "continue", action: continueFlow) {
                    Text(localization.text(primaryActionKey))
                        .font(.system(size: 14, weight: .semibold))
                        .frame(minWidth: 118)
                        .fixedSize(horizontal: true, vertical: false)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
                .disabled(!canContinue)
                .accessibilityIdentifier("onboarding.continue")
            }
            .padding(.top, 14)
        }
        .padding(.top, 28)
        .padding(.horizontal, 48)
        .padding(.bottom, 28)
        .background(Color(nsColor: .windowBackgroundColor))
    }

    @ViewBuilder
    private var stepContent: some View {
        switch settings.onboardingStep {
        case .welcome:
            welcomeContent
        case .voiceTool:
            voiceToolContent
        case .remoteAvailability:
            remoteAvailabilityContent
        case .controlMethod:
            controlMethodContent
        case .permissions:
            permissionsContent
        case .remote:
            remoteContent
        case .audio:
            audioContent
        case .voiceTest:
            voiceTestContent
        case .controls:
            controlsContent
        case .twoKeyClick:
            twoKeyClickContent
        case .complete:
            completeContent
        }
    }

    private var welcomeContent: some View {
        VStack(alignment: .leading, spacing: OnboardingStyle.pageSpacing) {
            onboardingPageHeader(
                "onboarding.welcome.title",
                detailKey: "onboarding.welcome.detail"
            )

            VStack(alignment: .leading, spacing: OnboardingStyle.cardSpacing) {
                featureLine("waveform", "onboarding.welcome.feature.voice")
                featureLine("rectangle.and.hand.point.up.left", "onboarding.welcome.feature.controls")
                featureLine("checkmark.shield", "onboarding.welcome.feature.verify")
            }
        }
    }

    private func onboardingPageHeader(
        _ titleKey: String,
        detailKey: String
    ) -> some View {
        VStack(alignment: .leading, spacing: OnboardingStyle.headerSpacing) {
            onboardingTitle(titleKey)
            Text(verbatim: localization.text(detailKey))
                .font(.system(size: 14))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var voiceToolContent: some View {
        VStack(alignment: .leading, spacing: OnboardingStyle.pageSpacing) {
            onboardingPageHeader(
                "onboarding.voice_tool.title",
                detailKey: "onboarding.voice_tool.detail"
            )

            if allRecognizedVoiceToolsUnavailable {
                HStack(alignment: .top, spacing: 10) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .font(.system(size: 16, weight: .medium))
                        .foregroundStyle(Color.orange)
                    Text(verbatim: localization.text("onboarding.voice_tool.none_detected"))
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(OnboardingStyle.cardPadding)
                .frame(width: OnboardingStyle.voiceToolColumnWidth, alignment: .leading)
                .background(
                    Color.orange.opacity(0.07),
                    in: RoundedRectangle(cornerRadius: OnboardingStyle.cardCornerRadius)
                )
                .overlay {
                    RoundedRectangle(cornerRadius: OnboardingStyle.cardCornerRadius)
                        .stroke(Color.orange.opacity(0.25), lineWidth: 1)
                }
            }

            VStack(spacing: OnboardingStyle.cardSpacing) {
                ForEach(visibleVoiceTools) { tool in
                    let showsAutoSwitch = tool == .other && settings.onboardingVoiceTool == .other
                    VStack(alignment: .leading, spacing: 8) {
                        voiceToolCard(for: tool)
                        if showsAutoSwitch {
                            automaticInputSourceCard
                        }
                    }
                    .zIndex(showsAutoSwitch ? 1 : 0)
                }
            }
            .frame(width: OnboardingStyle.voiceToolColumnWidth, alignment: .leading)

            if selectableGestureModes.count > 1 {
                gestureModeChoice
                    .frame(width: OnboardingStyle.voiceToolColumnWidth, alignment: .leading)
            }
        }
    }

    private var onboardingVoiceKeyControl: some View {
        let profile = VoiceToolAdapterProfile.profile(for: settings.onboardingVoiceTool)
        return VStack(alignment: .leading, spacing: 7) {
            HStack(spacing: 8) {
                Text(verbatim: localization.text("onboarding.voice_tool.binding.title"))
                    .font(.system(size: 13, weight: .semibold))
                Spacer(minLength: 4)
                onboardingActionButton(id: "voice-binding.recommended") {
                    selectVoiceBindingPreference(.documentedDefault)
                } label: {
                    Label {
                        Text(verbatim: localization.text("onboarding.voice_tool.binding.recommended"))
                    } icon: {
                        Image(systemName: settings.onboardingVoiceBindingPreference == .documentedDefault
                            ? "checkmark.circle.fill"
                            : "circle")
                    }
                }
                .buttonStyle(.bordered)

                onboardingActionButton(id: "voice-binding.learn-current") {
                    selectVoiceBindingPreference(.learnCurrent)
                } label: {
                    Label {
                        Text(verbatim: localization.text("onboarding.voice_tool.binding.learn"))
                    } icon: {
                        Image(systemName: settings.onboardingVoiceBindingPreference == .learnCurrent
                            ? "checkmark.circle.fill"
                            : "circle")
                    }
                }
                .buttonStyle(.bordered)
            }

            Text(verbatim: localization.text(
                settings.onboardingVoiceBindingPreference == .learnCurrent
                    ? "onboarding.voice_tool.binding.learn_detail"
                    : "onboarding.voice_tool.binding.recommended_detail"
            ))
            .font(.system(size: 12))
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)

            if settings.onboardingVoiceBindingPreference == .documentedDefault {
                Text(defaultBindingSummary(profile: profile))
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(profile.evidenceState == .verified ? Color.green : Color.orange)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(10)
        .background(Color.primary.opacity(0.035), in: RoundedRectangle(cornerRadius: 10))
    }

    @ViewBuilder
    private var onboardingVoiceKeyMigrationNotice: some View {
        if let voiceKeyMigrationSource {
            HStack(alignment: .top, spacing: 10) {
                Image(systemName: "arrow.triangle.2.circlepath.circle.fill")
                    .font(.system(size: 17, weight: .medium))
                    .foregroundStyle(Color.orange)
                VStack(alignment: .leading, spacing: 5) {
                    Text(
                        LocalizedMessage(
                            "onboarding.voice_key.migration.title",
                            arguments: [localization.text(voiceKeyMigrationSource.localizationKey)]
                        ).text(using: localization)
                    )
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(.primary)
                    Text(verbatim: localization.text("onboarding.voice_key.migration.detail"))
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.orange.opacity(0.10), in: RoundedRectangle(cornerRadius: 12))
            .overlay {
                RoundedRectangle(cornerRadius: 12)
                    .stroke(Color.orange.opacity(0.35), lineWidth: 1)
            }
        }
    }

    private var remoteAvailabilityContent: some View {
        let compact = availablePhysicalControlCards.count > 1
        let physicalColumns = [GridItem(.flexible())]
        return VStack(alignment: .leading, spacing: OnboardingStyle.pageSpacing) {
            onboardingPageHeader(
                "onboarding.control_source.title",
                detailKey: "onboarding.control_source.detail"
            )

            HStack(spacing: 8) {
                Text(verbatim: localization.text("onboarding.control_source.hardware"))
                    .font(.system(size: 13, weight: .semibold))
                Text(verbatim: localization.text("onboarding.control_source.recommended"))
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(Color.accentColor)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 2)
                    .background(Color.accentColor.opacity(0.12), in: Capsule())
            }

            LazyVGrid(
                columns: physicalColumns,
                spacing: compact ? 8 : 10
            ) {
                ForEach(availablePhysicalControlCards) { card in
                    physicalRemoteCard(card, compact: compact)
                }
            }

            if !availableAlternativeControlSources.isEmpty {
                onboardingActionButton(id: "control-source.more") {
                    withAnimation(.easeInOut(duration: 0.18)) {
                        showAlternativeControlSources.toggle()
                    }
                } label: {
                    HStack(spacing: 8) {
                        Image(systemName: showAlternativeControlSources ? "chevron.down" : "chevron.right")
                            .font(.system(size: 11, weight: .bold))
                        Text(verbatim: localization.text("onboarding.control_source.more"))
                            .font(.system(size: 13, weight: .semibold))
                        Spacer()
                        Text(verbatim: "\(availableAlternativeControlSources.count)")
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(.secondary)
                    }
                    .foregroundStyle(.secondary)
                    .padding(.vertical, 4)
                }
                .buttonStyle(.plain)

                if showAlternativeControlSources {
                    VStack(spacing: OnboardingStyle.cardSpacing) {
                        ForEach(availableAlternativeControlSources) { source in
                            controlSourceCard(source, emphasized: false)
                        }
                    }
                    .transition(.opacity.combined(with: .move(edge: .top)))
                }
            }

        }
    }

    /// 组件在向导打开后仍可能被安装完成，因此每次取值都重新判断，
    /// 不在构造视图时固化。组件安装状态只决定是否显示安装入口；
    /// 来源是否显示只看当前构建是否包含苹果遥控器实现。
    private var siriRemoteComponentInstalled: Bool {
        siriRemoteComponentInstalledOverride ?? model.isSiriRemoteHelperInstalled
    }

    private var availableControlSources: [OnboardingControlSource] {
        OnboardingBuildCapabilities.availableControlSources
    }

    private var visibleControlSources: [OnboardingControlSource] {
        OnboardingControlSourceVisibilityPolicy.visibleSources(availableControlSources)
    }

    private var availablePhysicalControlCards: [OnboardingPhysicalRemoteCard] {
        OnboardingPhysicalRemoteCard.ordered(availableSources: visibleControlSources)
    }

    private var availablePhysicalControlSources: [OnboardingControlSource] {
        visibleControlSources.filter {
            [.xiaomiRemote, .siriRemote].contains($0)
        }
    }

    private func physicalRemoteCard(
        _ card: OnboardingPhysicalRemoteCard,
        compact: Bool
    ) -> some View {
        let actionID = "control-source.\(card.id)"
        let isSelected: Bool
        switch card {
        case let .xiaomi(model):
            isSelected = settings.onboardingControlSource == .xiaomiRemote &&
                settings.onboardingXiaomiRemoteModel == model
        case let .apple(generation):
            isSelected = settings.onboardingControlSource == .siriRemote &&
                settings.onboardingAppleRemoteGeneration == generation
        }
        return onboardingActionButton(id: actionID) {
            switch card {
            case let .xiaomi(model):
                selectXiaomiRemote(model)
            case let .apple(generation):
                selectAppleRemote(generation)
            }
        } label: {
            HStack(alignment: .center, spacing: 12) {
                physicalCardThumbnail(card, compact: compact)
                VStack(alignment: .leading, spacing: 3) {
                    Text(localization.text(physicalCardTitleKey(card)))
                        .font(.system(size: 13, weight: .semibold))
                        .lineLimit(1)
                        .truncationMode(.tail)
                        .layoutPriority(1)
                    Text(localization.text(physicalCardDetailKey(card)))
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.leading)
                        .lineLimit(compact ? 2 : 3)
                }
                Spacer(minLength: 4)
                Image(systemName: isSelected
                    ? "checkmark.circle.fill"
                    : "circle")
                    .font(.system(size: 18))
                    .foregroundStyle(isSelected
                        ? Color.accentColor
                        : Color.secondary)
            }
            .padding(OnboardingStyle.cardPadding)
            .frame(
                maxWidth: .infinity,
                minHeight: compact ? 84 : 96,
                alignment: .center
            )
            .background(
                isSelected
                    ? Color.accentColor.opacity(0.09)
                    : Color.primary.opacity(0.035),
                in: RoundedRectangle(cornerRadius: OnboardingStyle.cardCornerRadius)
            )
            .overlay {
                RoundedRectangle(cornerRadius: OnboardingStyle.cardCornerRadius)
                    .stroke(
                        isSelected
                            ? Color.accentColor.opacity(0.65)
                            : Color.primary.opacity(0.08),
                        lineWidth: isSelected ? OnboardingStyle.selectedBorderWidth : 1
                    )
            }
        }
        .buttonStyle(.plain)
    }

    private func physicalCardTitleKey(_ card: OnboardingPhysicalRemoteCard) -> String {
        switch card {
        case let .xiaomi(model): return model.titleKey
        case let .apple(generation): return generation.titleKey
        }
    }

    private func physicalCardDetailKey(_ card: OnboardingPhysicalRemoteCard) -> String {
        switch card {
        case let .xiaomi(model): return model.detailKey
        case .apple: return OnboardingControlSource.siriRemote.detailKey
        }
    }

    @ViewBuilder
    private func physicalCardThumbnail(
        _ card: OnboardingPhysicalRemoteCard,
        compact: Bool
    ) -> some View {
        switch card {
        case let .xiaomi(model):
            let photoKind = OnboardingRemotePhotoKind.resolve(
                source: .xiaomiRemote,
                selectedModel: nil,
                onboardingXiaomiModel: model
            )
            if case let .bundled(resourceName) = photoKind,
               let image = bundledRemoteImage(resourceName: resourceName) {
                Image(nsImage: image)
                    .resizable()
                    .scaledToFit()
                    .frame(width: compact ? 36 : 42, height: compact ? 60 : 72)
                    .clipShape(RoundedRectangle(cornerRadius: 8))
            } else {
                OnboardingIconBadge(
                    systemName: "appletvremote.gen4.fill",
                    size: compact ? 34 : 40,
                    cornerRadius: 10
                )
            }
        case .apple:
            #if SAYALL_SIRI_REMOTE_ENABLED && canImport(SayAllSiriRemote)
            SiriRemoteConnectionPhoto()
                .scaleEffect(compact ? 0.32 : 0.38)
                .frame(width: compact ? 36 : 42, height: compact ? 60 : 72)
                .clipped()
            #else
            OnboardingIconBadge(
                systemName: "appletvremote.gen4.fill",
                size: compact ? 34 : 40,
                cornerRadius: 10
            )
            #endif
        }
    }

    private var availableAlternativeControlSources: [OnboardingControlSource] {
        visibleControlSources.filter {
            [.appleCompanion, .webRemote].contains($0)
        }
    }

    private func controlSourceCard(
        _ source: OnboardingControlSource,
        emphasized: Bool,
        appleGeneration: OnboardingAppleRemoteGeneration? = nil
    ) -> some View {
        let compact = availablePhysicalControlSources.count > 1
        let actionID = appleGeneration.map {
            "control-source.\(source.rawValue).\($0.rawValue)"
        } ?? "control-source.\(source.rawValue)"
        let isSelected = settings.onboardingControlSource == source &&
            (source != .siriRemote || settings.onboardingAppleRemoteGeneration == appleGeneration)
        return onboardingActionButton(id: actionID) {
            if let appleGeneration {
                selectAppleRemote(appleGeneration)
            } else {
                selectControlSource(source)
            }
        } label: {
            HStack(alignment: .top, spacing: 12) {
                controlSourceThumbnail(source, emphasized: emphasized)
                VStack(alignment: .leading, spacing: 3) {
                    Text(localization.text(appleGeneration?.titleKey ?? source.titleKey))
                        .font(.system(size: 13, weight: .semibold))
                        .lineLimit(1)
                        .truncationMode(.tail)
                        .layoutPriority(1)
                    Text(localization.text(source.detailKey))
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.leading)
                        .lineLimit(compact ? 2 : 3)
                }
                Spacer(minLength: 4)
                Image(systemName: isSelected
                    ? "checkmark.circle.fill"
                    : "circle")
                    .font(.system(size: 18))
                    .foregroundStyle(isSelected
                        ? Color.accentColor
                        : Color.secondary)
            }
            .padding(OnboardingStyle.cardPadding)
            .frame(
                maxWidth: .infinity,
                minHeight: emphasized
                    ? (availablePhysicalControlSources.count > 1 ? 116 : 104)
                    : 72,
                alignment: .topLeading
            )
            .background(
                isSelected
                    ? Color.accentColor.opacity(0.09)
                    : Color.primary.opacity(0.035),
                in: RoundedRectangle(cornerRadius: OnboardingStyle.cardCornerRadius)
            )
            .overlay {
                RoundedRectangle(cornerRadius: OnboardingStyle.cardCornerRadius)
                    .stroke(
                        isSelected
                            ? Color.accentColor.opacity(0.65)
                            : Color.primary.opacity(0.08),
                        lineWidth: isSelected ? OnboardingStyle.selectedBorderWidth : 1
                    )
            }
        }
        .buttonStyle(.plain)
    }

    @ViewBuilder
    private func controlSourceThumbnail(
        _ source: OnboardingControlSource,
        emphasized: Bool
    ) -> some View {
        switch source {
        case .xiaomiRemote:
            let photoKind = OnboardingRemotePhotoKind.resolve(
                source: .xiaomiRemote,
                selectedModel: settings.selectedRemoteProfile?.model,
                onboardingXiaomiModel: settings.onboardingXiaomiRemoteModel
            )
            if case let .bundled(resourceName) = photoKind,
               let image = bundledRemoteImage(resourceName: resourceName) {
                Image(nsImage: image)
                    .resizable()
                    .scaledToFit()
                    .frame(width: emphasized ? 42 : 30, height: emphasized ? 72 : 50)
                    .clipShape(RoundedRectangle(cornerRadius: 8))
            } else {
                OnboardingIconBadge(
                    systemName: controlSourceIcon(source),
                    size: emphasized ? 40 : 34,
                    cornerRadius: 10
                )
            }
        case .siriRemote:
            #if SAYALL_SIRI_REMOTE_ENABLED && canImport(SayAllSiriRemote)
            SiriRemoteConnectionPhoto()
                .scaleEffect(emphasized ? 0.38 : 0.28)
                .frame(width: emphasized ? 42 : 34, height: emphasized ? 72 : 52)
                .clipped()
            #else
            OnboardingIconBadge(
                systemName: controlSourceIcon(source),
                size: emphasized ? 40 : 34,
                cornerRadius: 10
            )
            #endif
        default:
            OnboardingIconBadge(
                systemName: controlSourceIcon(source),
                size: emphasized ? 40 : 34,
                cornerRadius: 10
            )
        }
    }

    private var gestureModeChoice: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(verbatim: localization.text("onboarding.gesture.title"))
                .font(.system(size: 13, weight: .semibold))
            HStack(spacing: 8) {
                ForEach(VoiceGestureMode.allCases.filter { selectableGestureModes.contains($0) }) { mode in
                    onboardingActionButton(id: "gesture.\(mode.rawValue)") {
                        selectPreferredGesture(mode)
                    } label: {
                        Label(
                            localization.text("onboarding.gesture.\(mode.rawValue)"),
                            systemImage: effectivePreferredGesture == mode
                                ? "checkmark.circle.fill"
                                : "circle"
                        )
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                }
            }
        }
    }

    private var controlMethodContent: some View {
        VStack(alignment: .leading, spacing: OnboardingStyle.pageSpacing) {
            onboardingPageHeader(
                "onboarding.control_method.title",
                detailKey: "onboarding.control_method.detail"
            )

            VStack(spacing: OnboardingStyle.cardSpacing) {
                ForEach([
                    OnboardingControlMethod.iPhoneApp,
                    .webRemote,
                ]) { method in
                    onboardingActionButton(id: "control-method.\(method.rawValue)") {
                        selectControlMethod(method)
                    } label: {
                        HStack(spacing: 12) {
                            OnboardingIconBadge(systemName: controlMethodIcon(method))

                            VStack(alignment: .leading, spacing: 3) {
                                HStack(spacing: 8) {
                                    Text(localization.text(method.titleKey))
                                        .font(.system(size: 15, weight: .semibold))
                                    if method == .iPhoneApp {
                                        Text(verbatim: localization.text("onboarding.control_method.recommended"))
                                            .font(.system(size: 12, weight: .semibold))
                                            .foregroundStyle(Color.accentColor)
                                            .padding(.horizontal, 7)
                                            .padding(.vertical, 2)
                                            .background(
                                                Color.accentColor.opacity(0.10),
                                                in: Capsule()
                                            )
                                    } else if method == .webRemote {
                                        Text(verbatim: localization.text("onboarding.control_method.no_iphone"))
                                            .font(.system(size: 12, weight: .semibold))
                                            .foregroundStyle(.secondary)
                                    }
                                }
                                Text(localization.text(method.detailKey))
                                    .font(.system(size: 12))
                                    .foregroundStyle(.secondary)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                            Spacer(minLength: 10)
                            Image(systemName: settings.onboardingControlMethod == method
                                ? "checkmark.circle.fill"
                                : "circle")
                                .font(.system(size: 18))
                                .foregroundStyle(
                                    settings.onboardingControlMethod == method
                                        ? Color.accentColor
                                        : Color.secondary
                                )
                        }
                        .padding(OnboardingStyle.cardPadding)
                        .frame(maxWidth: .infinity, minHeight: 84, alignment: .leading)
                        .background(
                            settings.onboardingControlMethod == method
                                ? Color.accentColor.opacity(0.09)
                                : Color.primary.opacity(0.035),
                            in: RoundedRectangle(cornerRadius: OnboardingStyle.cardCornerRadius)
                        )
                        .overlay {
                            RoundedRectangle(cornerRadius: OnboardingStyle.cardCornerRadius)
                                .stroke(
                                    settings.onboardingControlMethod == method
                                        ? Color.accentColor.opacity(0.65)
                                        : Color.primary.opacity(0.08),
                                    lineWidth: settings.onboardingControlMethod == method
                                        ? OnboardingStyle.selectedBorderWidth
                                        : 1
                                )
                        }
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    @ViewBuilder
    private func voiceToolCard(for tool: OnboardingVoiceTool) -> some View {
        let isSelected = settings.onboardingVoiceTool == tool

        VStack(alignment: .leading, spacing: 4) {
            onboardingActionButton(id: "voice-tool.\(tool.rawValue)") {
                selectVoiceTool(tool)
            } label: {
                HStack(alignment: .center, spacing: 12) {
                    OnboardingIconBadge(systemName: voiceToolIcon(tool))

                    VStack(alignment: .leading, spacing: 3) {
                        Text(localization.text(tool.titleKey))
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundStyle(.primary)
                            .fixedSize(horizontal: false, vertical: true)
                        Text(localization.text(isSelected && tool == .other && resolvedVoiceGestureMode == .toggle
                            ? "onboarding.gesture.toggle" : tool.detailKey))
                            .font(.system(size: 12))
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.leading)
                            .fixedSize(horizontal: false, vertical: true)
                        if voiceToolAvailability[tool] == .notInstalled {
                            Text(verbatim: localization.text("onboarding.voice_tool.status.not_installed"))
                                .font(.system(size: 12, weight: .medium))
                                .foregroundStyle(.orange)
                                .lineLimit(1)
                        }
                    }
                    Spacer(minLength: 0)
                    Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                        .font(.system(size: 18))
                        .foregroundStyle(isSelected ? Color.accentColor : Color.secondary)
                }
                .padding(.horizontal, OnboardingStyle.cardPadding)
                .padding(.top, OnboardingStyle.cardPadding)
                .padding(.bottom, tool == .vokie ? 6 : OnboardingStyle.cardPadding)
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(RoundedRectangle(cornerRadius: OnboardingStyle.cardCornerRadius))
            }
            .buttonStyle(.plain)

            if tool == .vokie {
                onboardingLink(id: "voice-tool.vokie.website", destination: AppLinks.vokieWebsite) {
                    Text(verbatim: localization.text("onboarding.voice_tool.vokie.website"))
                }
                .font(.system(size: 12, weight: .semibold))
                .padding(.leading, OnboardingStyle.cardPadding + OnboardingStyle.iconBadgeSize + 12)
                .padding(.bottom, OnboardingStyle.cardPadding)
            }
        }
        .background(
            isSelected
                ? Color.accentColor.opacity(0.09)
                : Color.primary.opacity(0.035),
            in: RoundedRectangle(cornerRadius: OnboardingStyle.cardCornerRadius)
        )
        .overlay {
            RoundedRectangle(cornerRadius: OnboardingStyle.cardCornerRadius)
                .strokeBorder(
                    isSelected
                        ? Color.accentColor.opacity(0.65)
                        : Color.primary.opacity(0.08),
                    lineWidth: isSelected ? OnboardingStyle.selectedBorderWidth : 1
                )
        }
    }

    private var automaticInputSourceCard: some View {
        let blocked = model.isVoiceTriggerShortcutEditingBlocked
        let enabled = settings.automaticInputSourceSwitchEnabled
        let warningText = automaticInputSourceWarningText

        return VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .center, spacing: 8) {
                Text(verbatim: localization.text("voice_input.auto_switch.title"))
                    .font(.system(size: 13, weight: .semibold))
                Spacer(minLength: 4)
                onboardingActionButton(id: "voice-tool.auto-switch", action: toggleOnboardingAutomaticInputSourceSwitch) {
                    Capsule()
                        .fill(enabled ? Color.accentColor : Color.secondary.opacity(0.25))
                        .frame(width: 34, height: 20)
                        .overlay(alignment: enabled ? .trailing : .leading) {
                            Circle()
                                .fill(.white)
                                .frame(width: 16, height: 16)
                                .shadow(color: .black.opacity(0.16), radius: 1, y: 1)
                                .padding(2)
                        }
                }
                .buttonStyle(.plain)
                .accessibilityLabel(localization.text("voice_input.auto_switch.title"))
                .accessibilityValue(automaticInputSourceAccessibilityStatus)
                .disabled(blocked)
            }

            HStack(alignment: .center, spacing: 8) {
                Text(verbatim: localization.text("onboarding.voice_tool.input_source.current"))
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(.secondary)
                Spacer(minLength: 8)
                HStack(spacing: 5) {
                    Circle()
                        .fill(Color.accentColor.opacity(0.8))
                        .frame(width: 5, height: 5)
                    Text(verbatim: currentInputSourceDisplayName)
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                }
            }

            HStack(alignment: .center, spacing: 8) {
                Text(verbatim: localization.text("voice_input.auto_switch.target_label"))
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(.secondary)
                Spacer(minLength: 8)
                if enabled {
                    onboardingActionButton(id: "voice-tool.auto-target") {
                        isInputSourceListExpanded.toggle()
                    } label: {
                        HStack(spacing: 6) {
                            Text(verbatim: automaticInputSourceTargetDisplayText)
                                .font(.system(size: 12, weight: .medium))
                                .foregroundStyle(automaticInputSourceTargetUnavailable ? Color.orange : Color.primary)
                                .lineLimit(1)
                            Image(systemName: "chevron.down")
                                .font(.system(size: 9, weight: .semibold))
                                .foregroundStyle(.secondary)
                                .rotationEffect(.degrees(isInputSourceListExpanded ? 180 : 0))
                        }
                        .padding(.horizontal, 10)
                        .frame(minHeight: 28)
                        .background(
                            Color(nsColor: .textBackgroundColor),
                            in: RoundedRectangle(cornerRadius: 7)
                        )
                        .overlay {
                            RoundedRectangle(cornerRadius: 7)
                                .stroke(
                                    automaticInputSourceTargetUnavailable
                                        ? Color.orange.opacity(0.55)
                                        : Color(nsColor: .separatorColor),
                                    lineWidth: 1
                                )
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .disabled(blocked)
                    .accessibilityLabel(localization.text("voice_input.auto_switch.target_label"))
                    .accessibilityValue(automaticInputSourceTargetDisplayText)
                    .accessibilityAddTraits(isInputSourceListExpanded ? .isSelected : [])
                    .background(
                        OnboardingWindowRectReader { frame in
                            if inputSourceTargetWindowFrame != frame {
                                inputSourceTargetWindowFrame = frame
                            }
                        }
                    )
                } else {
                    HStack(spacing: 5) {
                        Text(verbatim: localization.text("voice_input.auto_switch.disabled_target"))
                            .font(.system(size: 12))
                            .foregroundStyle(.tertiary)
                        Image(systemName: "chevron.down")
                            .font(.system(size: 9, weight: .semibold))
                            .foregroundStyle(.tertiary)
                    }
                }
            }
            .frame(height: 28)
            .overlay(alignment: .topLeading) {
                if enabled && isInputSourceListExpanded {
                    inputSourceDropdownList
                        .background(
                            OnboardingWindowRectReader { frame in
                                if inputSourceDropdownWindowFrame != frame {
                                    inputSourceDropdownWindowFrame = frame
                                }
                            }
                        )
                        .padding(.top, 32)
                }
            }
            .zIndex(2)

            if let warningText {
                HStack(alignment: .top, spacing: 6) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .font(.system(size: 11, weight: .medium))
                    Text(verbatim: warningText)
                        .font(.system(size: 12))
                        .fixedSize(horizontal: false, vertical: true)
                }
                .foregroundStyle(Color.orange)
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color.orange.opacity(0.08), in: RoundedRectangle(cornerRadius: 8))
                .overlay {
                    RoundedRectangle(cornerRadius: 8)
                        .stroke(Color.orange.opacity(0.28), lineWidth: 1)
                }
            }

            if enabled {
                onboardingToggle(
                    id: "voice-tool.auto-restore",
                    isOn: Binding(
                        get: { settings.restorePreviousInputSourceEnabled },
                        set: { model.setRestorePreviousInputSourceEnabled($0) }
                    )
                ) {
                    Text(verbatim: localization.text("voice_input.auto_switch.restore"))
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                }
                .toggleStyle(.checkbox)
                .controlSize(.small)
                .disabled(blocked)
            }
        }
        .padding(OnboardingStyle.cardPadding)
        .frame(width: OnboardingStyle.voiceToolColumnWidth, alignment: .leading)
        .background(
            Color.primary.opacity(0.035),
            in: RoundedRectangle(cornerRadius: OnboardingStyle.cardCornerRadius)
        )
        .overlay {
            RoundedRectangle(cornerRadius: OnboardingStyle.cardCornerRadius)
                .stroke(Color.primary.opacity(0.08), lineWidth: 1)
        }
        .opacity(blocked ? 0.55 : 1)
        .disabled(blocked)
        .zIndex(3)
        .onExitCommand {
            isInputSourceListExpanded = false
        }
    }

    private var inputSourceDropdownList: some View {
        let rowHeight: CGFloat = 28
        let rowSpacing: CGFloat = 2
        let maxRows = OnboardingStyle.inputSourceListMaxVisibleRows
        let maxScrollHeight = CGFloat(maxRows) * rowHeight + CGFloat(maxRows - 1) * rowSpacing

        return Group {
            if availableInputSources.isEmpty {
                Text(verbatim: localization.text("voice_input.auto_switch.empty"))
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 10)
                    .frame(height: rowHeight)
                    .frame(maxWidth: .infinity, alignment: .leading)
            } else {
                let rows = VStack(spacing: rowSpacing) {
                    ForEach(Array(availableInputSources.enumerated()), id: \.element.id) { index, source in
                        let selected = source.id == settings.automaticInputSourceTargetID
                        onboardingActionButton(id: "voice-tool.auto-source.\(index)") {
                            selectAutomaticInputSource(source)
                        } label: {
                            HStack(spacing: 10) {
                                Text(verbatim: source.name)
                                    .font(.system(size: 12, weight: selected ? .semibold : .regular))
                                    .foregroundStyle(.primary)
                                Spacer(minLength: 12)
                                if selected {
                                    Image(systemName: "checkmark")
                                        .font(.system(size: 11, weight: .semibold))
                                        .foregroundStyle(Color.accentColor)
                                }
                            }
                            .padding(.horizontal, 10)
                            .frame(height: rowHeight)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(
                                selected ? Color.accentColor.opacity(0.10) : Color.clear,
                                in: RoundedRectangle(cornerRadius: 6)
                            )
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityAddTraits(selected ? .isSelected : [])
                    }
                }
                if availableInputSources.count > maxRows {
                    ScrollView(.vertical) {
                        rows
                    }
                    .frame(height: maxScrollHeight)
                    .scrollIndicators(.visible)
                } else {
                    rows
                }
            }
        }
        .padding(4)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(nsColor: .textBackgroundColor), in: RoundedRectangle(cornerRadius: 8))
        .overlay {
            RoundedRectangle(cornerRadius: 8)
                .stroke(Color(nsColor: .separatorColor), lineWidth: 1)
        }
        .shadow(color: .black.opacity(0.12), radius: 8, y: 3)
    }

    private var automaticInputSourceTargetAvailable: Bool {
        guard let id = settings.automaticInputSourceTargetID else { return false }
        return availableInputSources.contains { $0.id == id }
    }

    private var automaticInputSourceTargetUnavailable: Bool {
        settings.automaticInputSourceTargetID != nil && !automaticInputSourceTargetAvailable
    }

    private var automaticInputSourceWarningText: String? {
        guard settings.onboardingVoiceTool == .other,
              settings.automaticInputSourceSwitchEnabled else { return nil }
        if settings.automaticInputSourceTargetID == nil {
            return localization.text("voice_input.auto_switch.no_target")
        }
        if !automaticInputSourceTargetAvailable {
            return localization.text("voice_input.auto_switch.unavailable_hint")
        }
        if model.automaticInputSourceSwitchFailed {
            return localization.text("voice_input.auto_switch.failed_hint_target_label")
        }
        return nil
    }

    private var automaticInputSourceConfigurationValid: Bool {
        automaticInputSourceWarningText == nil
    }

    private var voiceToolContinueHint: String {
        if settings.onboardingStep == .voiceTool,
           settings.onboardingVoiceTool == .other,
           !automaticInputSourceConfigurationValid {
            return localization.text("onboarding.voice_tool.guide.input_source_hint")
        }
        return localization.text("onboarding.voice_tool.guide.continue_hint")
    }

    private var automaticInputSourceAccessibilityStatus: String {
        if let warningText = automaticInputSourceWarningText {
            return warningText
        }
        return localization.text(
            settings.automaticInputSourceSwitchEnabled
                ? "voice_input.auto_switch.ready"
                : "voice_input.auto_switch.off_hint"
        )
    }

    private var automaticInputSourceTargetDisplayText: String {
        guard let id = settings.automaticInputSourceTargetID else {
            return localization.text("voice_input.auto_switch.placeholder")
        }
        return availableInputSources.first(where: { $0.id == id })?.name
            ?? localization.text("voice_input.auto_switch.unavailable_short")
    }

    private var currentInputSourceDisplayName: String {
        guard let id = currentInputSourceID,
              let source = availableInputSources.first(where: { $0.id == id })
        else {
            return localization.text("onboarding.voice_tool.input_source.unknown")
        }
        return source.name
    }

    private func syncInputSourceOutsideClickMonitor() {
        if isInputSourceListExpanded {
            guard inputSourceOutsideClickMonitor == nil else { return }
            inputSourceOutsideClickMonitor = NSEvent.addLocalMonitorForEvents(
                matching: [.leftMouseDown, .rightMouseDown]
            ) { event in
                guard isInputSourceListExpanded else { return event }
                let location = event.locationInWindow
                if inputSourceDropdownWindowFrame.contains(location)
                    || inputSourceTargetWindowFrame.contains(location) {
                    return event
                }
                isInputSourceListExpanded = false
                return event
            }
        } else {
            removeInputSourceOutsideClickMonitor()
        }
    }

    private func removeInputSourceOutsideClickMonitor() {
        if let monitor = inputSourceOutsideClickMonitor {
            NSEvent.removeMonitor(monitor)
            inputSourceOutsideClickMonitor = nil
        }
    }

    private func refreshInputSourceState() {
        let snapshot: OnboardingInputSourceSnapshot
        if let inputSourceSnapshotOverride {
            snapshot = inputSourceSnapshotOverride
        } else {
            snapshot = OnboardingInputSourceSnapshot(
                currentSourceID: OnboardingInputSourceSwitcher.currentInputSourceID(),
                selectableSources: SystemInputSourceCatalog.selectableKeyboardSources()
            )
        }
        if availableInputSources != snapshot.selectableSources {
            availableInputSources = snapshot.selectableSources
        }
        if currentInputSourceID != snapshot.currentSourceID {
            currentInputSourceID = snapshot.currentSourceID
        }
    }

    private func toggleOnboardingAutomaticInputSourceSwitch() {
        guard !model.isVoiceTriggerShortcutEditingBlocked else { return }
        if settings.automaticInputSourceSwitchEnabled {
            model.setAutomaticInputSourceSwitchEnabled(false)
            isInputSourceListExpanded = false
            return
        }

        refreshInputSourceState()
        model.setAutomaticInputSourceSwitchEnabled(
            true,
            currentInputSourceID: currentInputSourceID,
            availableInputSourceIDs: Set(availableInputSources.map(\.id))
        )
    }

    private func selectAutomaticInputSource(_ source: SystemInputSource) {
        model.resetAutomaticInputSourceSwitchFeedback()
        model.setAutomaticInputSourceTargetID(source.id)
        isInputSourceListExpanded = false
    }

    private func inputMethodGuide(for tool: OnboardingVoiceTool) -> some View {
        let steps = inputMethodGuideSteps(for: tool)
        let selectedIndex = selectedInputMethodGuideStep.flatMap { index in
            steps.indices.contains(index) ? index : nil
        }

        return VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 5) {
                Text(localization.text("onboarding.voice_tool.guide.title"))
                    .font(.system(size: 15, weight: .semibold))
                Text(localization.text("onboarding.voice_tool.guide.detail"))
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            LazyVGrid(
                columns: [
                    GridItem(.flexible(), spacing: 8, alignment: .top),
                    GridItem(.flexible(), alignment: .top),
                ],
                spacing: 8
            ) {
                ForEach(Array(steps.enumerated()), id: \.element.id) { index, step in
                    let isCompleted = completedInputMethodGuideSteps.contains(step.id)
                    onboardingActionButton(id: "input-guide.\(index)") {
                        selectedInputMethodGuideStep = index
                        completedInputMethodGuideSteps.insert(step.id)
                    } label: {
                        HStack(alignment: .center, spacing: 8) {
                            Group {
                                if isCompleted {
                                    Image(systemName: "checkmark")
                                        .font(.system(size: 11, weight: .bold))
                                } else {
                                    Text(verbatim: "\(step.id)")
                                        .font(.system(size: 12, weight: .bold))
                                }
                            }
                                .frame(width: 22, height: 22)
                                .background(
                                    isCompleted
                                        ? Color.green
                                        : selectedIndex == index
                                        ? Color.accentColor
                                        : Color.primary.opacity(0.08),
                                    in: Circle()
                                )
                                .foregroundStyle(
                                    isCompleted || selectedIndex == index ? Color.white : Color.primary
                                )
                            Text(localization.text(step.titleKey))
                                .font(.system(size: 12, weight: .medium))
                                .foregroundStyle(.primary)
                                .multilineTextAlignment(.leading)
                                .fixedSize(horizontal: false, vertical: true)
                                .frame(maxHeight: .infinity, alignment: .center)
                            Spacer(minLength: 0)
                        }
                        .padding(.horizontal, 10)
                        .frame(minHeight: 54)
                        .background(
                            selectedIndex == index
                                ? Color.accentColor.opacity(0.09)
                                : Color.primary.opacity(0.035),
                            in: RoundedRectangle(cornerRadius: OnboardingStyle.cardCornerRadius)
                        )
                        .overlay {
                            RoundedRectangle(cornerRadius: OnboardingStyle.cardCornerRadius)
                                .stroke(
                                    selectedIndex == index
                                        ? Color.accentColor.opacity(0.55)
                                        : Color.primary.opacity(0.08),
                                    lineWidth: 1
                                )
                        }
                    }
                    .buttonStyle(.plain)
                }
            }

            if let selectedIndex {
                switch steps[selectedIndex].content {
                case let .screenshot(resourceName):
                    onboardingGuideScreenshot(resourceName: resourceName)
                case let .screenshotGroup(items):
                    onboardingGuideScreenshotGroup(items)
                case let .instruction(systemImage, detailKey):
                    onboardingGuideInstruction(systemImage: systemImage, detailKey: detailKey)
                case .systemFunctionKey:
                    systemFunctionKeyInstruction
                }
            } else {
                Text(verbatim: localization.text("onboarding.voice_tool.guide.select_step"))
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, minHeight: 120, alignment: .center)
                    .background(
                        Color.primary.opacity(0.035),
                        in: RoundedRectangle(cornerRadius: OnboardingStyle.cardCornerRadius)
                    )
            }
        }
        .padding(16)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 14))
        .overlay {
            RoundedRectangle(cornerRadius: 14)
                .stroke(Color.primary.opacity(0.08), lineWidth: 1)
        }
    }

    private func onboardingGuideScreenshotGroup(
        _ items: [OnboardingInputMethodGuideStep.ScreenshotItem]
    ) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            ForEach(items) { item in
                VStack(alignment: .leading, spacing: 6) {
                    Text(localization.text(item.labelKey))
                        .font(.system(size: 12, weight: .semibold))
                    onboardingGuideScreenshot(
                        resourceName: item.resourceName,
                        actionID: "guide.screenshot.zoom.\(item.id)",
                        maxHeight: 180
                    )
                }
            }
        }
    }

    private func onboardingGuideScreenshot(
        resourceName: String,
        actionID: String = "guide.screenshot.zoom",
        maxHeight: CGFloat = 220
    ) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            if let image = onboardingGuideImage(resourceName: resourceName) {
                onboardingActionButton(id: actionID) {
                    zoomedGuideImageResourceName = resourceName
                } label: {
                    Image(nsImage: image)
                        .resizable()
                        .scaledToFit()
                        .frame(maxWidth: .infinity, maxHeight: maxHeight)
                        .clipShape(RoundedRectangle(cornerRadius: 10))
                        .overlay {
                            RoundedRectangle(cornerRadius: 10)
                                .stroke(Color.primary.opacity(0.10), lineWidth: 1)
                        }
                        .overlay(alignment: .topTrailing) {
                            Image(systemName: "arrow.up.left.and.arrow.down.right")
                                .font(.system(size: 9, weight: .bold))
                                .foregroundStyle(.white)
                                .frame(width: 20, height: 20)
                                .background(.black.opacity(0.55), in: Circle())
                                .padding(8)
                        }
                }
                .buttonStyle(.plain)
                .accessibilityLabel(localization.text("onboarding.voice_tool.guide.zoom"))
                .help(localization.text("onboarding.voice_tool.guide.zoom"))
            } else {
                Text(verbatim: localization.text("onboarding.voice_tool.guide.image_missing"))
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, minHeight: 120)
                    .background(Color.primary.opacity(0.035), in: RoundedRectangle(cornerRadius: 10))
            }
            if localization.locale.language.languageCode?.identifier == "en" {
                Text(verbatim: localization.text(
                    "onboarding.voice_tool.guide.screenshot." +
                        resourceName.replacingOccurrences(of: "-", with: "_")
                ))
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    /// 引导图放大层。遮罩铺满整窗，点击遮罩、右上角关闭按钮或按 Esc 都能退出；
    /// 卡片本身吞掉点击，避免看图时误关。
    private func onboardingGuideImageZoomOverlay(resourceName: String) -> some View {
        let image = onboardingGuideImage(resourceName: resourceName)

        return ZStack {
            Color.black.opacity(colorScheme == .dark ? 0.70 : 0.50)
                .ignoresSafeArea()
                .onTapGesture {
                    zoomedGuideImageResourceName = nil
                }
                .accessibilityHidden(true)

            ZStack(alignment: .topTrailing) {
                Group {
                    if let image, image.size.height > image.size.width {
                        // 竖版长截图若同样按整卡等比缩放，
                        // 宽度只剩一半，放大了也读不清。改按接近原始宽度显示，
                        // 超出的高度在卡片内滚动。
                        ScrollView(.vertical) {
                            Image(nsImage: image)
                                .resizable()
                                .scaledToFit()
                                .frame(maxWidth: 480)
                                .frame(maxWidth: .infinity)
                                .padding(14)
                        }
                    } else if let image {
                        Image(nsImage: image)
                            .resizable()
                            .scaledToFit()
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                            .padding(14)
                    } else {
                        Text(verbatim: localization.text("onboarding.voice_tool.guide.image_missing"))
                            .font(.system(size: 12))
                            .foregroundStyle(.secondary)
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)

                onboardingActionButton(id: "guide.screenshot.zoom.close") {
                    zoomedGuideImageResourceName = nil
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 11, weight: .bold))
                        .foregroundStyle(.primary)
                        .frame(width: 26, height: 26)
                        .background(.thickMaterial, in: Circle())
                        .overlay {
                            Circle().stroke(Color.primary.opacity(0.12), lineWidth: 1)
                        }
                }
                .buttonStyle(.plain)
                .keyboardShortcut(.cancelAction)
                .accessibilityLabel(localization.text("common.action.close"))
                .help(localization.text("common.action.close"))
                .padding(10)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .clipShape(RoundedRectangle(cornerRadius: 16))
            .background(Color(nsColor: .windowBackgroundColor), in: RoundedRectangle(cornerRadius: 16))
            .overlay {
                RoundedRectangle(cornerRadius: 16)
                    .stroke(Color.primary.opacity(0.12), lineWidth: 1)
            }
            .shadow(color: .black.opacity(0.28), radius: 24, y: 8)
            // 吞掉点击的范围必须与卡片本体一致：放在 padding 之后会把卡片外侧的
            // 边距也吃掉，那圈就点不掉了。
            .contentShape(RoundedRectangle(cornerRadius: 16))
            .onTapGesture {}
            .padding(.horizontal, 36)
            .padding(.vertical, 28)
        }
        .transition(.opacity)
    }

    private func onboardingGuideInstruction(
        systemImage: String,
        detailKey: String
    ) -> some View {
        HStack(alignment: .center, spacing: 12) {
            Image(systemName: systemImage)
                .font(.system(size: 22, weight: .medium))
                .foregroundStyle(Color.accentColor)
                .frame(width: 34)
            Text(verbatim: localization.text(detailKey))
                .font(.system(size: 13))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
        .padding(OnboardingStyle.cardPadding)
        .frame(maxWidth: .infinity, minHeight: 120, alignment: .leading)
        .background(
            Color.primary.opacity(0.035),
            in: RoundedRectangle(cornerRadius: OnboardingStyle.cardCornerRadius)
        )
        .overlay {
            RoundedRectangle(cornerRadius: OnboardingStyle.cardCornerRadius)
                .stroke(Color.primary.opacity(0.08), lineWidth: 1)
        }
    }

    private var systemFunctionKeyInstruction: some View {
        VStack(alignment: .leading, spacing: 12) {
            onboardingGuideScreenshot(resourceName: "system-fn")

            HStack(alignment: .top, spacing: 12) {
                OnboardingIconBadge(
                    systemName: systemFunctionKeyAvailable
                        ? "checkmark.circle.fill"
                        : "exclamationmark.triangle.fill",
                    color: systemFunctionKeyAvailable ? .accentColor : .orange
                )
                VStack(alignment: .leading, spacing: 3) {
                    Text(localization.text(
                        systemFunctionKeyAvailable
                            ? "onboarding.voice_tool.system_fn.ready"
                            : "onboarding.voice_tool.system_fn.conflict"
                    ))
                    .font(.system(size: 14, weight: .semibold))
                    Text(verbatim: localization.text("onboarding.voice_tool.system_fn.detail"))
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 8)
                if systemFunctionKeyAvailable {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.system(size: 19))
                        .foregroundStyle(Color.green)
                } else {
                    onboardingActionButton(id: "keyboard-settings.open") {
                        openKeyboardSettings()
                    } label: {
                        Text(verbatim: localization.text("onboarding.voice_tool.system_fn.open_settings"))
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
                }
            }
        }
        .padding(OnboardingStyle.cardPadding)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            Color.primary.opacity(0.035),
            in: RoundedRectangle(cornerRadius: OnboardingStyle.cardCornerRadius)
        )
        .overlay {
            RoundedRectangle(cornerRadius: OnboardingStyle.cardCornerRadius)
                .stroke(Color.primary.opacity(0.08), lineWidth: 1)
        }
    }

    private var permissionsContent: some View {
        VStack(alignment: .leading, spacing: OnboardingStyle.pageSpacing) {
            onboardingPageHeader(
                "onboarding.permissions.title",
                detailKey: "onboarding.permissions.detail"
            )

            VStack(spacing: OnboardingStyle.cardSpacing) {
                if settings.onboardingControlMethod.requiresBluetoothPermission {
                    permissionRow(
                        id: "permission.bluetooth",
                        icon: "antenna.radiowaves.left.and.right",
                        titleKey: "permission.bluetooth.title",
                        detailKey: "onboarding.permissions.bluetooth.detail",
                        granted: bluetoothAuthorization == .allowedAlways,
                        action: requestBluetoothPermission
                    )
                }
                if settings.onboardingControlMethod.requiresInputMonitoringPermission {
                    permissionRow(
                        id: "permission.input-monitoring",
                        icon: "keyboard",
                        titleKey: "permission.input_monitoring.title",
                        detailKey: "onboarding.permissions.input.detail",
                        granted: inputMonitoringGranted,
                        action: requestInputMonitoringPermission
                    )
                }
                permissionRow(
                    id: "permission.accessibility",
                    icon: "hand.point.up.left",
                    titleKey: "permission.accessibility.title",
                    detailKey: "onboarding.permissions.accessibility.detail",
                    granted: accessibilityGranted,
                    action: requestAccessibilityPermission
                )

                // 清单的第 4 项。上面三条是系统能自动检测的权限，这一条只能由用户自己确认，
                // 所以未勾选时整块染成 accent 6.5% 并加 1pt 描边，成为页面上唯一需要动手的一块；
                // 勾选后底色褪回中性、右侧勾选转绿，避免一直喊。勾选前「继续」保持禁用，
                // 行内文案已经写着「勾选后才能继续」。
                if settings.onboardingControlMethod == .iPhoneApp {
                    iphoneAppInstalledRow
                }
            }

        }
    }

    private var shortcutLearningCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(verbatim: localization.text("onboarding.shortcut_learning.title"))
                .font(.system(size: 14, weight: .semibold))
            Text(verbatim: localization.text("onboarding.shortcut_learning.detail"))
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            if selectableGestureModes.count > 1 {
                gestureModeChoice
            }

            if let binding = settings.stagedVoiceToolBinding,
               binding.source == .userLearned {
                Label(
                    LocalizedMessage(
                        "onboarding.shortcut_learning.captured",
                        arguments: [localization.text(binding.shortcut.localizationKey)]
                    ).text(using: localization),
                    systemImage: "checkmark.circle.fill"
                )
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(Color.green)
            } else {
                onboardingActionButton(id: "shortcut.start") {
                    shortcutCaptureErrorKey = nil
                    isCapturingVoiceShortcut = true
                } label: {
                    Text(verbatim: localization.text(
                        isCapturingVoiceShortcut
                            ? "onboarding.shortcut_learning.waiting"
                            : "onboarding.shortcut_learning.start"
                    ))
                }
                .buttonStyle(.borderedProminent)
                .disabled(!accessibilityGranted || !inputMonitoringGranted)
            }

            if let shortcutCaptureErrorKey {
                Text(localization.text(shortcutCaptureErrorKey))
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(.red)
            }

            if isCapturingVoiceShortcut {
                OnboardingShortcutCaptureView(
                    onCapture: handleLearnedShortcut,
                    onFailure: handleShortcutCaptureFailure
                )
                .frame(width: 1, height: 1)
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.accentColor.opacity(0.07), in: RoundedRectangle(cornerRadius: 12))
        .overlay {
            RoundedRectangle(cornerRadius: 12)
                .stroke(Color.accentColor.opacity(0.18), lineWidth: 1)
        }
    }

    @ViewBuilder
    private var remoteContent: some View {
        switch settings.onboardingControlMethod {
        case .physicalRemote:
            physicalRemoteContent
        case .iPhoneApp:
            iPhoneRemoteContent
        case .webRemote:
            webRemoteContent
        case .unselected:
            remoteAvailabilityContent
        }
    }

    private var physicalRemoteContent: some View {
        VStack(alignment: .leading, spacing: OnboardingStyle.pageSpacing) {
            onboardingPageHeader(
                "onboarding.remote.title",
                detailKey: "onboarding.remote.detail"
            )

            VStack(alignment: .leading, spacing: OnboardingStyle.cardSpacing) {
                VStack(alignment: .leading, spacing: 8) {
                    Text(localization.text(physicalRemotePairingGuide.title))
                        .font(.system(size: 14, weight: .semibold))

                    // 步骤条数由来源决定：小米/Chromecast 两步，苹果遥控器五步。
                    // 不写死 1/2/3，避免「加一步就得改视图」。
                    ForEach(Array(physicalRemotePairingGuide.steps.enumerated()), id: \.offset) { index, key in
                        Label {
                            Text(localization.text(key))
                                .fixedSize(horizontal: false, vertical: true)
                        } icon: {
                            Image(systemName: "\(index + 1).circle.fill")
                                .foregroundStyle(Color.accentColor)
                        }
                    }
                }
                .font(.system(size: 12))
                .padding(OnboardingStyle.cardPadding)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(
                    Color.accentColor.opacity(0.07),
                    in: RoundedRectangle(cornerRadius: OnboardingStyle.cardCornerRadius)
                )
                .overlay {
                    RoundedRectangle(cornerRadius: OnboardingStyle.cardCornerRadius)
                        .stroke(Color.accentColor.opacity(0.18), lineWidth: 1)
                }

                statusCard(
                    icon: "dot.radiowaves.left.and.right",
                    title: physicalRemoteConnectionTitle,
                    detail: physicalRemoteConnectionDetail,
                    isComplete: selectedControlConnected
                )

                statusCard(
                    icon: remoteInputDiagnostic.shouldShowVoiceButtonCorrection
                        ? "exclamationmark.triangle.fill"
                        : "button.programmable",
                    title: localization.text(
                        remoteInputDiagnostic.shouldShowVoiceButtonCorrection
                            ? "onboarding.remote.voice_button_mistake.title"
                            : observedRemoteButtons.isEmpty
                                ? "onboarding.remote.button_waiting"
                                : "onboarding.remote.button_received"
                    ),
                    detail: physicalRemoteButtonStatusDetail,
                    isComplete: !observedRemoteButtons.isEmpty,
                    isWarning: remoteInputDiagnostic.shouldShowVoiceButtonCorrection
                )

                if shouldShowSecureInputWarning {
                    secureInputWarningCard
                }
            }

            if !selectedControlConnected {
                openBluetoothSettingsButton
            }
        }
    }

    private var physicalRemoteConnectionTitle: String {
        if selectedControlConnected {
            if let name = selectedXiaomiModelDisplayName {
                return LocalizedMessage(
                    "onboarding.control_source.connected_model",
                    arguments: [name]
                ).text(using: localization)
            }
            return localization.text("onboarding.remote.connected")
        }
        if !pendingRemoteButtons.isEmpty, let name = selectedXiaomiModelDisplayName {
            return LocalizedMessage(
                "onboarding.control_source.identifying_model",
                arguments: [name]
            ).text(using: localization)
        }
        if !observedRemoteButtons.isEmpty {
            return localization.text("onboarding.remote.hid_connected")
        }
        if let name = selectedXiaomiModelDisplayName {
            return LocalizedMessage(
                "onboarding.control_source.searching_model",
                arguments: [name]
            ).text(using: localization)
        }
        return localization.text("onboarding.remote.searching")
    }

    private var physicalRemoteConnectionDetail: String {
        if selectedControlConnected {
            return localization.text("onboarding.remote.connected_detail")
        }
        if !pendingRemoteButtons.isEmpty {
            return localization.text("onboarding.control_source.identifying_model_detail")
        }
        if !observedRemoteButtons.isEmpty {
            return localization.text("onboarding.remote.hid_connected_detail")
        }
        return localization.text("onboarding.remote.searching_detail")
    }

    private var selectedXiaomiModelDisplayName: String? {
        guard settings.onboardingControlSource == .xiaomiRemote,
              let model = settings.onboardingXiaomiRemoteModel
        else { return nil }
        return localization.text(model.titleKey)
    }

    private var physicalRemoteButtonStatusDetail: String {
        let instructionKey = remoteInputDiagnostic.shouldShowVoiceButtonCorrection
            ? "onboarding.remote.voice_button_mistake.detail"
            : observedRemoteButtons.isEmpty
                ? "onboarding.remote.button_waiting_detail"
                : "onboarding.remote.button_detail"
        return localization.text(instructionKey)
    }

    private var effectiveHIDStatus: LocalizedMessage {
        hidStatusOverride ?? model.hidStatus
    }

    private var hidBusyWarning: OnboardingHIDBusyWarning? {
        OnboardingHIDBusyPolicy.warning(
            step: settings.onboardingStep,
            source: settings.onboardingControlSource,
            buttonObserved: !observedRemoteButtons.isEmpty,
            hidStatusKey: effectiveHIDStatus.key
        )
    }

    private var shouldShowSecureInputWarning: Bool {
        OnboardingSecureInputPolicy.shouldShowWarning(
            step: settings.onboardingStep,
            source: settings.onboardingControlSource,
            remoteConnected: selectedControlConnected,
            remoteButtonObserved: settings.onboardingStep == .controls
                ? !testedControlButtons.isEmpty
                : !observedRemoteButtons.isEmpty,
            secureInputActive: secureInputActive,
            waitStartedAtUptime: secureInputWaitStartedAtUptime,
            nowUptime: ProcessInfo.processInfo.systemUptime
        )
    }

    private var secureInputWarningCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top, spacing: 12) {
                OnboardingIconBadge(
                    systemName: "lock.trianglebadge.exclamationmark.fill",
                    color: .orange
                )
                VStack(alignment: .leading, spacing: 3) {
                    Text(verbatim: localization.text("onboarding.secure_input.title"))
                        .font(.system(size: 13, weight: .semibold))
                    Text(verbatim: localization.text("onboarding.secure_input.detail"))
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }

            HStack(spacing: 10) {
                onboardingActionButton(id: "secure-input.recheck") {
                    recheckSecureInput()
                } label: {
                    Text(verbatim: localization.text("onboarding.secure_input.recheck"))
                        .font(.system(size: 13, weight: .semibold))
                }
                .buttonStyle(.borderedProminent)

                Text(verbatim: localization.text("onboarding.secure_input.help"))
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(OnboardingStyle.cardPadding)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            Color.orange.opacity(0.07),
            in: RoundedRectangle(cornerRadius: OnboardingStyle.cardCornerRadius)
        )
        .overlay {
            RoundedRectangle(cornerRadius: OnboardingStyle.cardCornerRadius)
                .stroke(Color.orange.opacity(0.25), lineWidth: 1)
        }
    }

    private var iPhoneRemoteContent: some View {
        VStack(alignment: .leading, spacing: OnboardingStyle.pageSpacing) {
            onboardingPageHeader(
                "onboarding.apple_companion.title",
                detailKey: "onboarding.apple_companion.detail"
            )

            // 这里不再放「从 App Store 安装」按钮：右栏已经是同一页的下载入口
            // （App Store 二维码 + 官方徽章），左栏再来一条是把同一件事说两遍。

            VStack(alignment: .leading, spacing: OnboardingStyle.cardSpacing) {
                statusCard(
                    icon: "iphone.and.arrow.forward",
                    title: appleCompanionConnectionTitle,
                    detail: appleCompanionConnectionDetail,
                    isComplete: selectedControlConnected
                )

                // 被会员门禁挡住时这张卡也是做不到的指引：连接服务没启动，没有设备能按键。
                if displayedPhoneRemoteState != .membershipRequired {
                    controllerButtonStatusCard(
                        waitingDetailKey: "onboarding.apple_companion.button_detail"
                    )
                }
            }

            // 与小程序页面同一做法：被门禁挡住时左栏留一个重新发起连接的按钮
            // （小程序是 `web.retry` 的「重新生成二维码」）。会员权益一变，这里
            // 点一下就重新过门禁并启动连接服务，不需要切后台、返回上一步或重开 App。
            if displayedPhoneRemoteState == .membershipRequired {
                onboardingActionButton(id: "phone.retry") {
                    model.enablePhoneRemoteConnection()
                } label: {
                    Text(verbatim: localization.text("onboarding.apple_companion.retry"))
                }
                .buttonStyle(.bordered)
            }
        }
    }

    /// 会员权益此刻是否已允许启动手机 / 手表连接。
    ///
    /// 权益可能在引导页停留期间由会员中心开通，而 `phoneRemoteState` 那时仍停在
    /// `.membershipRequired`——没有任何监听者改写它。所以文案要同时看「状态」和
    /// 「权益」：只看状态的话，开通成功回到这页仍会写「此连接是会员功能」。
    private var appleCompanionAccessReady: Bool {
        membershipFeature.canStartCompanionConnection
    }

    /// 状态仍停在门禁、而且权益也确实还没放开——这才是真正被挡住。
    private var appleCompanionConnectionIsBlocked: Bool {
        displayedPhoneRemoteState == .membershipRequired && !appleCompanionAccessReady
    }

    private var displayedPhoneRemoteState: PhoneRemoteSessionState {
        phoneRemoteStateOverride ?? model.phoneRemoteState
    }

    /// 左栏状态卡标题：被会员门禁挡住时写明「这是会员功能」。
    ///
    /// 与小程序页面同一做法——`webRemoteConnectionTitle` 在会员态会把状态卡标题
    /// 换成会员提示，右栏再给出唯一的那个「点击开通会员功能」按钮。
    private var appleCompanionConnectionTitle: String {
        if selectedControlConnected {
            return localization.text("onboarding.apple_companion.connected")
        }
        if appleCompanionConnectionIsBlocked {
            return localization.text("onboarding.apple_companion.membership_title")
        }
        return localization.text("onboarding.apple_companion.waiting")
    }

    /// 左栏状态卡说明：被会员门禁挡住时换成「开通会员后即可连接」。
    ///
    /// 原来这里恒为「保持 iOS App 或 Apple Watch App 打开，并完成当前 Mac 的连接。」——
    /// 门禁下连接服务并没有启动，这句指的是用户此刻做不到的事。
    private var appleCompanionConnectionDetail: String {
        if appleCompanionConnectionIsBlocked {
            return localization.text("onboarding.apple_companion.membership_detail")
        }
        return localization.text("onboarding.apple_companion.connection_detail")
    }

    private var webRemoteContent: some View {
        VStack(alignment: .leading, spacing: OnboardingStyle.pageSpacing) {
            onboardingPageHeader(
                "onboarding.web_remote.title",
                detailKey: "onboarding.web_remote.detail"
            )

            VStack(alignment: .leading, spacing: OnboardingStyle.cardSpacing) {
                statusCard(
                    icon: "qrcode.viewfinder",
                    title: webRemoteConnectionTitle,
                    detail: webRemoteConnectionDetail,
                    isComplete: webRemoteConnected
                )

                controllerButtonStatusCard(
                    waitingDetailKey: "onboarding.web_remote.button_detail"
                )
            }

            if !model.webRemoteState.isEnabled {
                onboardingActionButton(id: "web.retry") {
                    model.enableWebRemoteConnection()
                } label: {
                    Text(verbatim: localization.text("onboarding.web_remote.retry"))
                }
                .buttonStyle(.bordered)
            }
        }
    }

    private func controllerButtonStatusCard(waitingDetailKey: String) -> some View {
        statusCard(
            icon: "button.programmable",
            title: localization.text(
                observedRemoteButtons.isEmpty
                    ? "onboarding.remote.button_waiting"
                    : "onboarding.remote.button_received"
            ),
            detail: localization.text(
                observedRemoteButtons.isEmpty
                    ? waitingDetailKey
                    : "onboarding.remote.button_detail"
            ),
            isComplete: !observedRemoteButtons.isEmpty
        )
    }

    private var openBluetoothSettingsButton: some View {
        onboardingActionButton(id: "bluetooth.settings.open") {
            openBluetoothSettings()
        } label: {
            Text(verbatim: localization.text("onboarding.remote.open_bluetooth"))
        }
            .buttonStyle(.bordered)
    }

    private var audioContent: some View {
        let audioFailure = failureReason.flatMap { failure -> FirstUseFailureReason? in
            switch failure {
            case .audioNoOutputDevice, .audioSelectedDeviceMissing, .audioOutputNotReady:
                return failure
            default:
                return nil
            }
        }
        let showsStandaloneRecovery = audioFailure.map(shouldShowStandaloneRecoveryCard) ?? false

        return VStack(alignment: .leading, spacing: OnboardingStyle.pageSpacing) {
            onboardingPageHeader(
                "onboarding.audio.title",
                detailKey: "onboarding.audio.detail"
            )

            VStack(alignment: .leading, spacing: OnboardingStyle.cardSpacing) {
                if supportedAudioDevices.isEmpty {
                    if !showsStandaloneRecovery {
                        statusCard(
                            icon: "waveform.badge.magnifyingglass",
                            title: localization.text("onboarding.audio.no_devices"),
                            detail: localization.text("onboarding.audio.device_detail"),
                            isComplete: false
                        )
                    }
                } else {
                    ForEach(supportedAudioDevices, id: \.uid) { device in
                        audioDeviceRow(device)
                    }
                }

                if !showsStandaloneRecovery {
                    statusCard(
                        icon: "speaker.wave.2",
                        title: selectedAudioDeviceTitle,
                        detail: selectedAudioDeviceDetail,
                        isComplete: onboardingAudioReady
                    )
                }
            }
        }
    }

    private func audioDeviceRow(_ device: AudioDeviceInfo) -> some View {
        let isSelected = settings.selectedAudioDeviceUID == device.uid
        return onboardingActionButton(id: "audio.device.\(device.uid)") {
            settings.selectedAudioDeviceUID = device.uid
            model.prepareOnboardingAudioOutput(reason: "onboarding_audio_device_selected")
        } label: {
            HStack(spacing: 12) {
                Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                    .font(.system(size: 19))
                    .foregroundStyle(isSelected ? Color.accentColor : Color.secondary)
                Text(device.name)
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(.primary)
                    .lineLimit(2)
                Spacer()
            }
            .padding(.horizontal, 14)
            .padding(.vertical, OnboardingStyle.cardPadding)
            .frame(minHeight: 56)
            .background(
                isSelected ? Color.accentColor.opacity(0.09) : Color.primary.opacity(0.035),
                in: RoundedRectangle(cornerRadius: OnboardingStyle.cardCornerRadius)
            )
            .overlay {
                RoundedRectangle(cornerRadius: OnboardingStyle.cardCornerRadius)
                    .stroke(
                        isSelected ? Color.accentColor.opacity(0.65) : Color.primary.opacity(0.08),
                        lineWidth: isSelected ? OnboardingStyle.selectedBorderWidth : 1
                    )
            }
            .contentShape(RoundedRectangle(cornerRadius: OnboardingStyle.cardCornerRadius))
        }
        .buttonStyle(.plain)
    }

    private var voiceTestContent: some View {
        // 这一页是流程里块数最多的一页（标题、说明、语音键提示条、测试前核对卡、输入框、
        // 等待行、增益卡），在保持全页 14pt 区块间距的同时，卡片内部留白沿用紧凑值，
        // 确保 1020 × 772 首屏完整显示底部增益卡。
        VStack(alignment: .leading, spacing: OnboardingStyle.pageSpacing) {
            onboardingPageHeader(
                "onboarding.voice_test.title",
                detailKey: "onboarding.voice_test.detail"
            )

            HStack(alignment: .top, spacing: 10) {
                Image(systemName: "mic.fill")
                    .foregroundStyle(Color.accentColor)
                Text(voiceGestureInstruction)
                    .font(.system(size: 13, weight: .semibold))
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.horizontal, OnboardingStyle.cardPadding)
            .padding(.vertical, 8)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                Color.accentColor.opacity(0.07),
                in: RoundedRectangle(cornerRadius: OnboardingStyle.cardCornerRadius)
            )

            // 「音频输出设备」是这一侧的状态，不是在语音工具里要核对的东西。放在核对卡
            // 外面单独一行：先说清声音从哪出去，再说对方要选哪个名字，两件事不要混在
            // 一个「在 X 里核对」的标题下面。
            externalToolAudioOutputRow

            externalToolConfigurationConfirmationCard

            OnboardingTranscriptEditor(
                text: $transcript,
                placeholder: localization.text("onboarding.voice_test.placeholder"),
                focusRequest: transcriptFocusRequest,
                isActive: settings.onboardingStep == .voiceTest,
                commitRequest: transcriptCommitRequest,
                onTextStateChanged: captureVoiceTranscriptCandidate
            ) { snapshot in
                updateTranscriptFocus(snapshot)
            }
            .onAppear {
                requestTranscriptFocus()
            }
            .background(
                Color(nsColor: .textBackgroundColor),
                in: RoundedRectangle(cornerRadius: 12)
            )
            .overlay {
                RoundedRectangle(cornerRadius: 12)
                    .strokeBorder(
                        transcriptFirstResponder
                            ? Color.accentColor
                            : Color.primary.opacity(0.12),
                        lineWidth: transcriptFirstResponder ? 1.5 : 1
                    )
            }
            .frame(minHeight: 84, maxHeight: 92)

            HStack(spacing: 12) {
                Image(systemName: inlineVoiceRecoveryReason != nil
                    ? "exclamationmark.triangle.fill"
                    : (voiceSamplesReceived ? "waveform.circle.fill" : "waveform"))
                    .font(.system(size: 24))
                    .foregroundStyle(inlineVoiceRecoveryReason != nil
                        ? Color.orange
                        : (voiceSamplesReceived ? Color.accentColor : Color.secondary))
                Text(voiceTestStatusText)
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                if let failure = inlineVoiceRecoveryReason {
                    Spacer(minLength: 0)
                    onboardingActionButton(id: "voice-test.audio-retry") {
                        performRecovery(for: failure)
                    } label: {
                        Text(localization.text("onboarding.recovery.\(failure.rawValue).action"))
                            .font(.system(size: 13, weight: .semibold))
                            .fixedSize(horizontal: true, vertical: false)
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(model.isStreaming)
                    .help(recoveryDetailText(for: failure))

                    onboardingActionButton(id: "diagnostics.copy") {
                        copyDiagnosticSummary()
                    } label: {
                        Label(localization.text("onboarding.diagnostics.copy"), systemImage: "doc.on.doc")
                            .labelStyle(.iconOnly)
                            .font(.system(size: 13))
                            .frame(width: 24, height: 28)
                    }
                    .buttonStyle(.borderless)
                    .help(localization.text("onboarding.diagnostics.copy"))
                }
            }

            onboardingGainCard
        }
    }

    private var onboardingGainCard: some View {
        VStack(alignment: .leading, spacing: 5) {
            Label {
                Text(verbatim: localization.text("onboarding.voice_test.volume.title"))
                    .font(.system(size: 13, weight: .semibold))
            } icon: {
                Image(systemName: "waveform.path.ecg")
                    .foregroundStyle(Color.accentColor)
            }

            Text(verbatim: localization.text("onboarding.voice_test.volume.detail"))
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            // 与连接页「语音设备」面板是同一个控件、同一个值，不在这里另做一套增益。
            OutputVolumeSlider(
                settings: settings,
                model: model,
                labelWidth: 44,
                spacing: 12,
                labelFont: .system(size: 12, weight: .medium),
                localizedTitle: localization.text("audio.volume.title"),
                accessibilityIdentifier: "onboarding.voice-test.gain",
                onEditingChanged: logOnboardingVolumeEditing
            )

        }
        .padding(.horizontal, OnboardingStyle.cardPadding)
        .padding(.vertical, 8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            Color.accentColor.opacity(0.07),
            in: RoundedRectangle(cornerRadius: OnboardingStyle.cardCornerRadius)
        )
        .overlay {
            RoundedRectangle(cornerRadius: OnboardingStyle.cardCornerRadius)
                .stroke(Color.accentColor.opacity(0.22), lineWidth: 1)
        }
        .onAppear {
            interactionProbe?.registerAction("voice-test.volume.set-400") {
                model.updateOutputVolumePercent(400)
            }
        }
    }

    private func logOnboardingVolumeEditing(_ isEditing: Bool) {
        AppLogger.shared.write(
            "ONBOARDING VOLUME editing=\(isEditing) value_percent=\(Int(settings.outputVolumePercent.rounded()))"
        )
    }

    private var externalToolConfigurationConfirmationCard: some View {
        // 卡内原先 spacing 4 + padding 8，标题、说明、音频输出行、分隔线、三条确认
        // 全挤在一起；改成 8 / 10，并把三条确认包成一组（组内 6），让它们读起来是「一组勾选项」。
        VStack(alignment: .leading, spacing: 8) {
            Label {
                Text(
                    LocalizedMessage(
                        "onboarding.voice_test.configuration.title",
                        arguments: [localization.text(settings.onboardingVoiceTool.titleKey)]
                    ).text(using: localization)
                )
                    .font(.system(size: 13, weight: .semibold))
            } icon: {
                Image(systemName: "exclamationmark.triangle.fill")
                    .foregroundStyle(Color.orange)
            }

            if let automaticInputSourceWarningText {
                Label(automaticInputSourceWarningText, systemImage: "exclamationmark.triangle.fill")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(Color.orange)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                Text(verbatim: localization.text("onboarding.voice_test.configuration.detail"))
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            if let runtimeStatus = selectedVoiceToolRuntimeStatusText {
                HStack(alignment: .top, spacing: 8) {
                    Image(systemName: selectedVoiceToolRuntimeReady ? "checkmark.circle.fill" : "xmark.circle.fill")
                        .foregroundStyle(selectedVoiceToolRuntimeReady ? Color.green : Color.red)
                    Text(runtimeStatus)
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(selectedVoiceToolRuntimeReady ? Color.secondary : Color.red)
                        .fixedSize(horizontal: false, vertical: true)
                    if !selectedVoiceToolRuntimeReady {
                        onboardingActionButton(id: "voice-tool.reopen") {
                            openSelectedVoiceTool()
                        } label: {
                            Text(verbatim: localization.text("onboarding.voice_tool.runtime.reopen"))
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                    }
                }
            }

            Divider()

            VStack(alignment: .leading, spacing: 6) {
                // 第一条勾选按当前手势出文案：遥控器和语音工具都可能是「按住说话」或
                // 「按一下开始、再按一下结束」，泛称一句「使用上方显示的操作方式」等于让
                // 用户自己去猜要去工具里改哪个开关。
                onboardingToggle(id: "voice-test.confirm.voice-key", isOn: $externalToolVoiceKeyConfirmed) {
                    Text(verbatim: voiceGestureConfirmationText)
                    .font(.system(size: 12, weight: .medium))
                    .fixedSize(horizontal: false, vertical: true)
                }
                .toggleStyle(.checkbox)

                // 只有「遥控器只能按住、工具只能按一下」这组组合才会出现 fnTap 换算。
                // 此时两侧动作看着不一致，用户会怀疑自己设错了，必须当场说清楚。
                if bridgedGestureHintVisible {
                    HStack(alignment: .top, spacing: 5) {
                        Image(systemName: "arrow.triangle.swap")
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(.secondary)
                            .padding(.top, 1)
                        Text(verbatim: localization.text("onboarding.voice_test.configuration.gesture_bridged_hint"))
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .padding(.leading, 18)
                }

                if externalToolGlobalVoiceConfirmationRequired {
                    onboardingToggle(id: "voice-test.confirm.global-voice", isOn: $externalToolGlobalVoiceConfirmed) {
                    Text(
                        LocalizedMessage(
                            "onboarding.voice_test.configuration.global_voice_checkbox",
                            arguments: [localization.text(settings.onboardingVoiceTool.titleKey)]
                        ).text(using: localization)
                    )
                            .font(.system(size: 12, weight: .medium))
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .toggleStyle(.checkbox)
                }

                onboardingToggle(id: "voice-test.confirm.microphone", isOn: $externalToolMicrophoneConfirmed) {
                    Text(
                        LocalizedMessage(
                            "onboarding.voice_test.microphone_confirmation.checkbox",
                            arguments: [
                                localization.text(settings.onboardingVoiceTool.titleKey),
                                selectedAudioDevice?.name ?? localization.text("onboarding.audio.select_required"),
                            ]
                        ).text(using: localization)
                    )
                    .font(.system(size: 12, weight: .medium))
                    .fixedSize(horizontal: false, vertical: true)
                }
                .toggleStyle(.checkbox)

                if settings.onboardingVoiceTool == .other {
                    onboardingToggle(id: "voice-test.confirm.input-method", isOn: $inputMethodSwitchAcknowledged) {
                        Text(verbatim: localization.text(inputMethodConfirmationTextKey))
                            .font(.system(size: 12, weight: .medium))
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .toggleStyle(.checkbox)
                }
            }

            if voiceAttempt.result == .externalToolNoCommit {
                Label {
                    Text(verbatim: noCommitHintText)
                } icon: {
                    Image(systemName: "xmark.circle.fill")
                }
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(.red)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(.horizontal, OnboardingStyle.cardPadding)
        .padding(.vertical, 10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            Color.orange.opacity(0.08),
            in: RoundedRectangle(cornerRadius: OnboardingStyle.cardCornerRadius)
        )
        .overlay {
            RoundedRectangle(cornerRadius: OnboardingStyle.cardCornerRadius)
                .stroke(Color.orange.opacity(0.35), lineWidth: 1)
        }
    }

    /// 核对卡上方的一行：这一侧的音频输出状态。
    ///
    /// 它原来在卡内，和三条勾选排在一起，于是被「测试前在 X 里核对」的标题统辖，
    /// 读起来像是要去语音工具里核对「音频输出设备」——但这一行讲的是我们自己把声音
    /// 送到哪个设备，语音工具并不知道这行。移出卡片，作为前置状态单独一行。
    private var externalToolAudioOutputRow: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Image(systemName: "speaker.wave.2.fill")
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
            Text(verbatim: localization.text("onboarding.voice_test.configuration.sayall_audio_output"))
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
            Spacer(minLength: 4)
            Label(
                sayAllAudioOutputConfigurationText,
                systemImage: onboardingAudioReady ? "checkmark.circle.fill" : "xmark.circle.fill"
            )
            .font(.system(size: 12, weight: .semibold))
            .foregroundStyle(onboardingAudioReady ? Color.green : Color.red)
            .multilineTextAlignment(.trailing)
            .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var controlsContent: some View {
        VStack(alignment: .leading, spacing: OnboardingStyle.pageSpacing) {
            onboardingPageHeader(
                "onboarding.controls.title",
                detailKey: controlsDetailKey
            )

            if shouldShowSecureInputWarning {
                secureInputWarningCard
            }

            if let buttons = displayedControlButtons {
                LazyVGrid(
                    columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 3),
                    spacing: OnboardingStyle.cardSpacing
                ) {
                    ForEach(buttons) { button in
                        let tested = testedControlButtons.contains(button)
                        HStack(spacing: 8) {
                            Image(systemName: tested ? "checkmark.circle.fill" : "circle")
                                .foregroundStyle(tested ? Color.green : Color.secondary)
                            Text(button.displayName(using: localization))
                                .font(.system(size: 12, weight: tested ? .semibold : .regular))
                                .lineLimit(1)
                            Spacer(minLength: 0)
                        }
                        .padding(.horizontal, 10)
                        .frame(height: 38)
                        .background(
                            tested ? Color.green.opacity(0.10) : Color.primary.opacity(0.035),
                            in: RoundedRectangle(cornerRadius: 9)
                        )
                    }
                }
            } else {
                HStack(spacing: 8) {
                    ForEach(0..<3, id: \.self) { index in
                        HStack(spacing: 8) {
                            Image(systemName: testedControlButtons.count > index
                                ? "checkmark.circle.fill"
                                : "circle")
                                .foregroundStyle(testedControlButtons.count > index
                                    ? Color.green
                                    : Color.secondary)
                            Text(LocalizedMessage(
                                "onboarding.controls.mobile_slot",
                                arguments: [String(index + 1)]
                            ).text(using: localization))
                            .font(.system(size: 12, weight: .medium))
                        }
                        .padding(.horizontal, 10)
                        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                        .background(
                            Color.primary.opacity(0.035),
                            in: RoundedRectangle(cornerRadius: 9)
                        )
                    }
                }
            }

            HStack(spacing: 8) {
                ForEach(0..<3, id: \.self) { index in
                    Image(systemName: testedControlButtons.count > index ? "checkmark.circle.fill" : "circle")
                        .font(.system(size: 18))
                        .foregroundStyle(testedControlButtons.count > index ? Color.green : Color.secondary)
                }
                Text(verbatim: localization.text(
                    testedControlButtons.count >= 3
                        ? "onboarding.controls.ready"
                        : "onboarding.controls.waiting"
                ))
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(.secondary)
            }
            .padding(.top, 4)
        }
    }

    private var twoKeyClickContent: some View {
        VStack(alignment: .leading, spacing: OnboardingStyle.pageSpacing) {
            VStack(alignment: .leading, spacing: 6) {
                Text(localization.text("onboarding.two_key_click.kicker"))
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(Color.accentColor)
                onboardingPageHeader(
                    "onboarding.two_key_click.title",
                    detailKey: "onboarding.two_key_click.detail"
                )
            }

            VStack(alignment: .leading, spacing: OnboardingStyle.cardSpacing) {
                twoKeyClickInfoCard(
                    icon: FunctionPanelCatalog.twoKeyClickGlyphIcon,
                    titleKey: "onboarding.two_key_click.visible.title",
                    detailKey: "onboarding.two_key_click.visible.detail",
                    showsHints: true
                )
                twoKeyClickInfoCard(
                    icon: "keyboard",
                    titleKey: "onboarding.two_key_click.press.title",
                    detailKey: "onboarding.two_key_click.press.detail"
                )
            }
        }
        .accessibilityIdentifier("onboarding.two-key-click")
    }

    private func twoKeyClickInfoCard(
        icon: String,
        titleKey: String,
        detailKey: String,
        showsHints: Bool = false
    ) -> some View {
        HStack(alignment: .top, spacing: 12) {
            if icon == FunctionPanelCatalog.twoKeyClickGlyphIcon {
                TwoKeyClickGlyph(size: 13, color: .accentColor)
                    .frame(
                        width: OnboardingStyle.iconBadgeSize,
                        height: OnboardingStyle.iconBadgeSize
                    )
                    .background(
                        Color.accentColor.opacity(OnboardingStyle.iconBadgeBackgroundOpacity),
                        in: RoundedRectangle(cornerRadius: OnboardingStyle.iconBadgeCornerRadius)
                    )
            } else {
                OnboardingIconBadge(systemName: icon)
            }
            VStack(alignment: .leading, spacing: 4) {
                Text(localization.text(titleKey))
                    .font(.system(size: 14, weight: .semibold))
                Text(localization.text(detailKey))
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                if showsHints {
                    HStack(spacing: 6) {
                        ForEach(TwoKeyClickTrial.targets.map(\.code), id: \.self) { code in
                            Text(code)
                                .font(.system(size: 11, weight: .bold, design: .monospaced))
                                .foregroundStyle(Color.black.opacity(0.8))
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .background(
                                    Color(red: 0.96, green: 0.85, blue: 0.35),
                                    in: RoundedRectangle(cornerRadius: 5)
                                )
                        }
                    }
                    .padding(.top, 2)
                }
            }
            Spacer(minLength: 0)
        }
        .padding(OnboardingStyle.cardPadding)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            Color.primary.opacity(0.035),
            in: RoundedRectangle(cornerRadius: OnboardingStyle.cardCornerRadius)
        )
    }

    private var twoKeyClickTrialStatus: (text: String, color: Color) {
        switch twoKeyClickTrialState {
        case .idle:
            return (
                localization.text("onboarding.two_key_click.trial.prompt"),
                Color(nsColor: .secondaryLabelColor)
            )
        case let .first(symbol):
            return (String(
                format: localization.text("onboarding.two_key_click.trial.first_pressed"),
                symbol
            ), Color(nsColor: .secondaryLabelColor))
        case .noPrefix(_):
            return (localization.text("onboarding.two_key_click.trial.no_prefix"), .red)
        case .noMatch(_):
            return (localization.text("onboarding.two_key_click.trial.no_match"), .red)
        case let .success(index):
            let titleKey = TwoKeyClickTrial.titleKey(forClickedIndex: index) ?? ""
            return (String(
                format: localization.text("onboarding.two_key_click.trial.success"),
                localization.text(titleKey)
            ), .green)
        }
    }

    private var twoKeyClickIllustration: some View {
        let trialState = twoKeyClickTrialState
        let prefix = trialState.highlightedPrefix
        let clickedIndex = trialState.clickedIndex
        let status = twoKeyClickTrialStatus
        return VStack(spacing: 16) {
            VStack(spacing: 0) {
                HStack(spacing: 6) {
                    Circle().fill(Color.red.opacity(0.8)).frame(width: 8, height: 8)
                    Circle().fill(Color.yellow.opacity(0.9)).frame(width: 8, height: 8)
                    Circle().fill(Color.green.opacity(0.8)).frame(width: 8, height: 8)
                    Spacer()
                    Text(localization.text("onboarding.two_key_click.illustration.window"))
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(.secondary)
                    Spacer()
                    Color.clear.frame(width: 36, height: 8)
                }
                .padding(.horizontal, 14)
                .frame(height: 32)

                Divider().opacity(0.5)

                VStack(alignment: .leading, spacing: 8) {
                    Text(localization.text("onboarding.two_key_click.illustration.note_title"))
                        .font(.system(size: 15, weight: .semibold))
                    Text(localization.text("onboarding.two_key_click.illustration.note"))
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    HStack(alignment: .bottom, spacing: 12) {
                        ForEach(Array(TwoKeyClickTrial.targets.enumerated()), id: \.offset) { index, target in
                            let isHot = prefix.map { target.code.hasPrefix($0) } ?? false
                            let isDimmed = prefix != nil && !isHot
                            twoKeyClickDemoButton(
                                hint: target.code,
                                titleKey: target.titleKey,
                                isSelected: clickedIndex == index,
                                isHighlighted: isHot,
                                isDimmed: isDimmed
                            )
                        }
                    }
                    .padding(.top, 10)
                }
                .padding(16)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(maxWidth: 360)
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 14))
            .overlay {
                RoundedRectangle(cornerRadius: 14)
                    .stroke(Color.primary.opacity(0.10), lineWidth: 1)
            }
            .shadow(color: .black.opacity(0.12), radius: 16, y: 8)

            HStack(spacing: 8) {
                Text("↑")
                    .font(.system(size: 13, weight: .bold, design: .monospaced))
                    .foregroundStyle(Color.accentColor)
                    .frame(width: 26, height: 26)
                    .background(Color.accentColor.opacity(0.14), in: RoundedRectangle(cornerRadius: 6))
                Text(localization.text("onboarding.two_key_click.illustration.key_hint"))
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                Text("↑")
                    .font(.system(size: 13, weight: .bold, design: .monospaced))
                    .foregroundStyle(Color.accentColor)
                    .frame(width: 26, height: 26)
                    .background(Color.accentColor.opacity(0.14), in: RoundedRectangle(cornerRadius: 6))
                Text(localization.text("onboarding.two_key_click.illustration.key_target"))
                    .font(.system(size: 12, weight: .medium))
            }

            Text(status.text)
                .font(.system(size: 13, weight: trialState.isSuccess ? .semibold : .regular))
                .foregroundStyle(status.color)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("onboarding.two-key-click-trial-status")

            Button(localization.text("onboarding.two_key_click.trial.reset")) {
                resetTwoKeyClickTrial()
            }
            .buttonStyle(.plain)
            .font(.system(size: 12, weight: .medium))
            .foregroundStyle(Color.accentColor)
            .accessibilityIdentifier("onboarding.two-key-click-trial-reset")
        }
        .padding(24)
    }

    private func twoKeyClickDemoButton(
        hint: String,
        titleKey: String,
        isSelected: Bool = false,
        isHighlighted: Bool = false,
        isDimmed: Bool = false
    ) -> some View {
        VStack(spacing: 4) {
            Text(hint)
                .font(.system(size: 12, weight: .bold, design: .monospaced))
                .foregroundStyle(Color.black.opacity(0.8))
                .padding(.horizontal, 6)
                .padding(.vertical, 3)
                .background(
                    Color(red: 0.96, green: 0.85, blue: 0.35)
                        .opacity(isDimmed ? 0.35 : 1),
                    in: RoundedRectangle(cornerRadius: 5)
                )
                .overlay {
                    RoundedRectangle(cornerRadius: 5)
                        .stroke(
                            isHighlighted || isSelected
                                ? Color.accentColor
                                : Color.black.opacity(0.25),
                            lineWidth: isHighlighted || isSelected ? 2 : 1
                        )
                }
            Text((isSelected ? "✓ " : "") + localization.text(titleKey))
                .font(.system(size: 12, weight: isSelected ? .semibold : .regular))
                .padding(.horizontal, 12)
                .frame(height: 30)
                .background(
                    isSelected ? Color.accentColor.opacity(0.16) : Color.primary.opacity(0.06),
                    in: RoundedRectangle(cornerRadius: 7)
                )
                .overlay {
                    RoundedRectangle(cornerRadius: 7)
                        .stroke(isSelected ? Color.accentColor.opacity(0.55) : Color.primary.opacity(0.12))
                }
        }
        .opacity(isDimmed ? 0.5 : 1)
    }

    /// 连接页左栏那张「首次连接…」步骤卡的文案来源。
    ///
    /// 用数组而不是三个可选字段：苹果遥控器的配对流程需要五步（关 Apple TV、开蓝牙、
    /// 忽略旧设备、重置遥控器、进配对模式），步骤数由来源决定，视图按数组渲染序号。
    struct PhysicalRemotePairingGuide: Equatable {
        let title: String
        let steps: [String]
    }

    private var physicalRemotePairingGuide: PhysicalRemotePairingGuide {
        Self.physicalRemotePairingGuide(
            for: settings.onboardingControlSource,
            xiaomiModel: settings.onboardingXiaomiRemoteModel
        )
    }

    static func physicalRemotePairingGuide(
        for source: OnboardingControlSource,
        xiaomiModel: OnboardingXiaomiRemoteModel? = nil
    ) -> PhysicalRemotePairingGuide {
        switch source {
        case .siriRemote:
            return PhysicalRemotePairingGuide(
                title: "onboarding.remote.siri_pairing.title",
                steps: [
                    "onboarding.remote.siri_pairing.step1",
                    "onboarding.remote.siri_pairing.step2",
                    "onboarding.remote.siri_pairing.step3",
                    "onboarding.remote.siri_pairing.step4",
                    "onboarding.remote.siri_pairing.step5",
                ]
            )
        case .chromecastRemote:
            return PhysicalRemotePairingGuide(
                title: "onboarding.remote.chromecast_pairing.title",
                steps: [
                    "onboarding.remote.chromecast_pairing.first",
                    "onboarding.remote.chromecast_pairing.second",
                ]
            )
        case .xiaomiRemote:
            // 只有 2 Pro 有底部白灯；小米蓝牙遥控器 2 保留唤醒步骤，但不提示白灯。
            // 型号未知时也使用不带白灯的短文案，避免把 2 当成 2 Pro。
            let wakeKey = xiaomiModel == .rc003
                ? "onboarding.remote.first_pairing.wake"
                : "onboarding.remote.first_pairing.wake_without_light"
            return PhysicalRemotePairingGuide(
                title: "onboarding.remote.first_pairing.title",
                steps: [wakeKey, "onboarding.remote.first_pairing.pair"]
            )
        case .appleCompanion, .webRemote, .unselected:
            return PhysicalRemotePairingGuide(
                title: "onboarding.remote.first_pairing.title",
                steps: [
                    "onboarding.remote.first_pairing.wake_without_light",
                    "onboarding.remote.first_pairing.pair",
                ]
            )
        }
    }

    private var controlsDetailKey: String {
        Self.controlsDetailKey(for: settings.onboardingControlSource)
    }

    static func controlsDetailKey(for source: OnboardingControlSource) -> String {
        switch source {
        case .xiaomiRemote:
            return "onboarding.controls.xiaomi.detail"
        case .siriRemote:
            return "onboarding.controls.siri.detail"
        case .chromecastRemote:
            return "onboarding.controls.chromecast.detail"
        case .appleCompanion:
            return "onboarding.controls.apple_companion.detail"
        case .webRemote:
            return "onboarding.controls.web_remote.detail"
        case .unselected:
            return "onboarding.controls.detail"
        }
    }

    private var displayedControlButtons: [RemoteButton]? {
        Self.displayedControlButtons(for: settings.onboardingControlSource)
    }

    static func displayedControlButtons(
        for source: OnboardingControlSource
    ) -> [RemoteButton]? {
        switch source {
        case .xiaomiRemote:
            return RemoteButton.xiaomiCases
        case .siriRemote:
            return [
                .power, .up, .left, .ok, .right, .down,
                .back, .volumeUp, .volumeDown, .tv, .playPause, .mute,
            ]
        case .chromecastRemote:
            return [
                .power, .up, .left, .ok, .right, .down, .back,
                .home, .volumeUp, .volumeDown, .mute, .youtube, .netflix, .input,
            ]
        case .appleCompanion, .webRemote, .unselected:
            return nil
        }
    }

    private var completeContent: some View {
        VStack(alignment: .leading, spacing: OnboardingStyle.pageSpacing) {
            Image(systemName: "checkmark.circle.fill")
                .font(.system(size: 46))
                .foregroundStyle(Color.green)
            onboardingPageHeader(
                "onboarding.complete.title",
                detailKey: settings.siriRemoteEnabled && !membershipFeature.canUseSiriRemoteVoice
                    ? "onboarding.complete.siri_membership" : "onboarding.complete.detail"
            )

            VStack(alignment: .leading, spacing: OnboardingStyle.cardSpacing) {
                featureLine("mic.fill", "onboarding.complete.voice")
                featureLine("button.programmable", "onboarding.complete.controls")
                featureLine("gearshape", "onboarding.complete.settings")
            }

            if !canContinue {
                recoveryCard(for: .completeRuntimeRegressed)
            }
        }
    }

    private func recoveryCard(for failure: FirstUseFailureReason) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top, spacing: 12) {
                OnboardingIconBadge(
                    systemName: failure == .remoteButtonNotReady && hidBusyWarning != nil
                        ? "exclamationmark.triangle.fill"
                        : "wrench.and.screwdriver.fill",
                    color: .orange
                )
                VStack(alignment: .leading, spacing: 3) {
                    Text(recoveryTitleText(for: failure))
                        .font(.system(size: 14, weight: .semibold))
                        .fixedSize(horizontal: false, vertical: true)
                    Text(recoveryDetailText(for: failure))
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }

            HStack(spacing: 10) {
                onboardingActionButton(id: "recovery.\(failure.rawValue)") {
                    performRecovery(for: failure)
                } label: {
                    Text(localization.text("onboarding.recovery.\(failure.rawValue).action"))
                        .font(.system(size: 13, weight: .semibold))
                }
                .buttonStyle(.borderedProminent)

                onboardingActionButton(id: "diagnostics.copy") {
                    copyDiagnosticSummary()
                } label: {
                    Text(verbatim: localization.text("onboarding.diagnostics.copy"))
                }
                .buttonStyle(.bordered)
            }
        }
        .padding(OnboardingStyle.cardPadding)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            Color.orange.opacity(0.07),
            in: RoundedRectangle(cornerRadius: OnboardingStyle.cardCornerRadius)
        )
        .overlay {
            RoundedRectangle(cornerRadius: OnboardingStyle.cardCornerRadius)
                .stroke(Color.orange.opacity(0.25), lineWidth: 1)
        }
    }

    private func shouldShowStandaloneRecoveryCard(_ failure: FirstUseFailureReason) -> Bool {
        if settings.onboardingStep == .voiceTest, inlineVoiceRecoveryReason == failure {
            return false
        }
        if settings.onboardingStep == .complete, failure == .completeRuntimeRegressed {
            return false
        }
        if settings.onboardingStep == .remote,
           settings.onboardingControlMethod == .physicalRemote,
           failure == .remoteNotFound {
            return false
        }
        // 手机 / 手表路径被会员门禁挡住时，这张卡的补救办法（重开 App、重新连接）
        // 都不成立：连接服务压根没启动，真正的原因和下一步在右栏会员入口那里。
        if settings.onboardingStep == .remote,
           settings.onboardingControlMethod == .iPhoneApp,
           displayedPhoneRemoteState == .membershipRequired {
            return false
        }
        return true
    }

    private func recoveryDetailKey(for failure: FirstUseFailureReason) -> String {
        guard failure == .remoteNotFound else {
            return "onboarding.recovery.\(failure.rawValue).detail"
        }
        return Self.remoteNotFoundRecoveryDetailKey(for: settings.onboardingControlSource)
    }

    private func recoveryTitleText(for failure: FirstUseFailureReason) -> String {
        if failure == .remoteButtonNotReady, let hidBusyWarning {
            return localization.text(hidBusyWarning.titleKey)
        }
        return localization.text("onboarding.recovery.\(failure.rawValue).title")
    }

    private func recoveryDetailText(for failure: FirstUseFailureReason) -> String {
        switch failure {
        case .remoteButtonNotReady:
            if let hidBusyWarning {
                return localization.text(hidBusyWarning.detailKey)
            }
            return localization.text(recoveryDetailKey(for: failure))
        case .voiceSessionNotStarted:
            return LocalizedMessage(
                "onboarding.recovery.voice.session_not_started.detail",
                arguments: [recoveryVoiceGestureInstruction]
            ).text(using: localization)
        case .voiceNoSamples:
            return LocalizedMessage(
                "onboarding.recovery.voice.no_samples.detail",
                arguments: [recoveryVoiceGestureInstruction]
            ).text(using: localization)
        case .voiceSessionNotEnded:
            return LocalizedMessage(
                "onboarding.recovery.voice.session_not_ended.detail",
                arguments: [recoveryVoiceFinishInstruction]
            ).text(using: localization)
        default:
            return localization.text(recoveryDetailKey(for: failure))
        }
    }

    private var recoveryControlGestureMode: VoiceGestureMode {
        proposedPairingPlan?.controlGestureMode ?? effectivePreferredGesture
    }

    private var recoveryVoiceGestureInstruction: String {
        switch recoveryControlGestureMode {
        case .hold:
            return localization.text("onboarding.recovery.voice.gesture.hold")
        case .toggle:
            return localization.text("onboarding.recovery.voice.gesture.toggle")
        }
    }

    private var recoveryVoiceFinishInstruction: String {
        switch recoveryControlGestureMode {
        case .hold:
            return localization.text("onboarding.recovery.voice.finish.hold")
        case .toggle:
            return localization.text("onboarding.recovery.voice.finish.toggle")
        }
    }

    static func remoteNotFoundRecoveryDetailKey(for source: OnboardingControlSource) -> String {
        switch source {
        case .xiaomiRemote, .siriRemote, .chromecastRemote:
            return "onboarding.recovery.remote.not_found.physical_detail"
        case .appleCompanion:
            return "onboarding.recovery.remote.not_found.apple_companion_detail"
        case .webRemote:
            return "onboarding.recovery.remote.not_found.web_remote_detail"
        case .unselected:
            return "onboarding.recovery.remote.not_found.detail"
        }
    }

    private var rightPane: some View {
        GeometryReader { proxy in
            ZStack {
                LinearGradient(
                    colors: rightPaneGradientColors,
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )
                .ignoresSafeArea()

                Circle()
                    .fill(rightPaneHighlightColor)
                    .frame(width: 360, height: 360)
                    .blur(radius: 10)
                    .offset(x: 110, y: -110)

                ScrollView(.vertical, showsIndicators: false) {
                    Group {
                        if settings.onboardingStep == .voiceTool,
                           settings.onboardingVoiceTool != .unselected {
                            inputMethodGuide(for: settings.onboardingVoiceTool)
                                .frame(maxWidth: 440)
                                .padding(.horizontal, 28)
                        } else if settings.onboardingStep == .welcome || settings.onboardingStep == .voiceTool {
                            welcomeIllustration
                        } else if settings.onboardingStep == .remoteAvailability {
                            selectedControlSourceIllustration
                        } else if settings.onboardingStep == .controlMethod {
                            controlMethodIllustration
                        } else if settings.onboardingStep == .twoKeyClick {
                            twoKeyClickIllustration
                        } else if settings.onboardingStep == .complete {
                            completeIllustration
                        } else {
                            selectedControlIllustration
                        }
                    }
                    .frame(
                        maxWidth: .infinity,
                        minHeight: max(0, proxy.size.height - 56),
                        alignment: .center
                    )
                    .padding(.vertical, 28)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var welcomeIllustration: some View {
        VStack(spacing: 24) {
            Image(nsImage: NSApp.applicationIconImage)
                .resizable()
                .frame(width: 118, height: 118)
                .shadow(color: .black.opacity(0.18), radius: 18, y: 8)
            Image(systemName: "waveform")
                .font(.system(size: 72, weight: .medium))
                .foregroundStyle(Color.accentColor)
                Text(verbatim: localization.text("onboarding.illustration.tagline"))
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(.secondary)
        }
    }

    private var remoteIllustration: some View {
        VStack(spacing: 16) {
            onboardingRemotePhoto
            sideStatusPanel
        }
        .padding(28)
    }

    /// 连接页已经把连接与按键结果写在左栏状态卡里，右栏不再重复同一组检查。
    /// 去掉右栏面板后遥控器可以放大，配对步骤也能直接落在遥控器图上。
    private var remotePhotoDisplayWidth: CGFloat {
        settings.onboardingStep == .remote ? 300 : 190
    }

    private var shouldShowXiaomiHomeMenuHoldAnimation: Bool {
        settings.onboardingStep == .remote &&
            settings.onboardingControlSource == .xiaomiRemote &&
            !selectedControlConnected
    }

    private var shouldShowSiriPairingHoldAnimation: Bool {
        settings.onboardingStep == .remote &&
            settings.onboardingControlSource == .siriRemote &&
            !selectedControlConnected
    }

    @ViewBuilder
    private var selectedControlSourceIllustration: some View {
        switch settings.onboardingControlSource {
        case .xiaomiRemote, .siriRemote, .chromecastRemote:
            remoteIllustration
        case .appleCompanion, .webRemote:
            controlMethodIllustration
        case .unselected:
            remoteAvailabilityIllustration
        }
    }

    @ViewBuilder
    private var onboardingRemotePhoto: some View {
        switch OnboardingRemotePhotoKind.resolve(
            source: settings.onboardingControlSource,
            selectedModel: settings.selectedRemoteProfile?.model,
            onboardingXiaomiModel: settings.onboardingXiaomiRemoteModel
        ) {
        case let .bundled(resourceName):
            if let image = bundledRemoteImage(resourceName: resourceName) {
                Image(nsImage: image)
                    .resizable()
                    .scaledToFit()
                    .frame(
                        width: remotePhotoDisplayWidth,
                        height: remotePhotoDisplayWidth * 1.5
                    )
                    .shadow(color: .black.opacity(0.20), radius: 16, y: 10)
                    .overlay {
                        if shouldShowXiaomiHomeMenuHoldAnimation {
                            XiaomiHomeMenuHoldAnimation()
                        }
                    }
            } else {
                remotePhotoPlaceholder
            }
        case .siriRemote:
            #if SAYALL_SIRI_REMOTE_ENABLED && canImport(SayAllSiriRemote)
            SiriRemoteConnectionPhoto()
                .overlay {
                    if shouldShowSiriPairingHoldAnimation {
                        SiriRemotePairingHoldAnimation()
                    }
                }
                .scaleEffect(settings.onboardingStep == .remote ? 2.5 : 1.8)
                .frame(
                    width: settings.onboardingStep == .remote ? 300 : 190,
                    height: settings.onboardingStep == .remote ? 450 : 360
                )
            #else
            remotePhotoPlaceholder
            #endif
        case .chromecastRemote:
            #if SAYALL_CHROMECAST_ENABLED && canImport(SayAllChromecast)
            ChromecastConnectionPhoto()
                .scaleEffect(1.8)
                .frame(width: 190, height: 360)
            #else
            remotePhotoPlaceholder
            #endif
        case .placeholder:
            remotePhotoPlaceholder
        }
    }

    private var remotePhotoPlaceholder: some View {
        Image(systemName: "appletvremote.gen4.fill")
            .font(.system(size: 180))
            .foregroundStyle(.secondary)
    }

    private var controlMethodIllustration: some View {
        VStack(spacing: 26) {
            HStack(spacing: 38) {
                Image(systemName: "iphone")
                Image(systemName: "safari.fill")
            }
            .font(.system(size: 58, weight: .medium))
            .foregroundStyle(Color.accentColor)
                Text(verbatim: localization.text("onboarding.control_method.illustration"))
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(.secondary)
        }
    }

    private var remoteAvailabilityIllustration: some View {
        VStack(spacing: 24) {
            Image(systemName: "appletvremote.gen4.fill")
                .font(.system(size: 150, weight: .medium))
                .foregroundStyle(Color.accentColor)
                Text(verbatim: localization.text("onboarding.remote_availability.illustration"))
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(.secondary)
        }
    }

    @ViewBuilder
    private var selectedControlIllustration: some View {
        switch settings.onboardingControlMethod {
        case .physicalRemote, .unselected:
            remoteIllustration
        case .iPhoneApp:
            iPhoneRemoteIllustration
        case .webRemote:
            webRemoteIllustration
        }
    }

    private var iPhoneRemoteIllustration: some View {
        VStack(spacing: 8) {
            if model.isPhoneRemoteConnected {
                Image(systemName: "iphone.gen3.radiowaves.left.and.right")
                    .font(.system(size: 150, weight: .light))
                    .foregroundStyle(Color.green)
            } else if displayedPhoneRemoteState == .membershipRequired {
                // 会员判断要排在二维码前面。原来 App Store 二维码这个分支永远存在，
                // 会员那一行永远轮不到，被会员挡住的用户只会看到一张扫不上的二维码。
                // 会员入口全 App 只有这一个（私有会员模块提供的那个），仓库不再另画一个。
                // App Store 下载入口同时保留，「先装 App、再开会员、最后重连」这条路是通的。
                companionMembershipRequiredView
                mobileAppDownloadEntry()
            } else if let invitation = displayedPhoneRemoteInvitation,
                      let qrCode = PhoneRemoteInvitationQRCode.image(for: invitation) {
                VStack(spacing: 4) {
                    QRCodeBadge(kind: .phoneConnection)
                    QRCodeImageFrame(
                        image: qrCode,
                        size: 220,
                        padding: 8,
                        cornerRadius: 16,
                        kind: .phoneConnection
                    )
                }
                Text(verbatim: localization.text("onboarding.iphone_remote.scan"))
                    .font(.system(size: 15, weight: .semibold))
                    .multilineTextAlignment(.center)
                Text(verbatim: localization.text("onboarding.iphone_remote.scan_note"))
                    .font(.system(size: 13))
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                Text(verbatim: localization.text("onboarding.iphone_remote.scan_refresh"))
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                androidDownloadEntry()
            } else {
                mobileAppDownloadEntry()
            }
            sideStatusPanel
        }
        .padding(28)
    }

    private var displayedPhoneRemoteInvitation: PhoneRemoteInvitation? {
        phoneRemoteInvitationOverride ?? model.phoneRemoteInvitation
    }

    /// 统一的 SayAll iOS 和 Android 下载页二维码和打开入口。
    /// iOS 与 Android 共用连接二维码，也共用这一个下载页二维码。
    private func mobileAppDownloadEntry() -> some View {
        VStack(spacing: 4) {
            QRCodeBadge(kind: .mobileDownload)
            QRCodeImageFrame(
                image: MobileDownloadQRCode.image(),
                size: 220,
                padding: 8,
                cornerRadius: 16,
                kind: .mobileDownload
            )
            onboardingLink(id: "iphone.mobile_download.open", destination: AppLinks.mobileDownloadPage) {
                Label(
                    localization.text("onboarding.iphone_remote.mobile_download_open"),
                    systemImage: "arrow.up.right.square"
                )
                .font(.system(size: 13, weight: .semibold))
            }
            .buttonStyle(.bordered)
        }
    }

    private func androidDownloadEntry() -> some View {
        onboardingLink(id: "iphone.android.download", destination: AppLinks.androidDownload) {
            Label(
                localization.text("onboarding.iphone_remote.android_download"),
                systemImage: "arrow.down.circle"
            )
            .font(.system(size: 13, weight: .semibold))
        }
        .buttonStyle(.bordered)
    }

    /// 全 App 唯一的会员入口：私有会员模块提供的那个「会员功能，点击开通」按钮。
    ///
    /// 手机 / 手表路径和小程序路径共用它，仓库不再另画一个会员按钮。
    private var companionMembershipRequiredView: some View {
        membershipFeature.membershipRequiredView(remoteAuthorizationDenied: true) {
            isMembershipPresented = true
            membershipFeature.refreshIfNeeded()
        }
    }

    @ViewBuilder
    private var webRemoteIllustration: some View {
        VStack(spacing: 16) {
            switch model.webRemoteState {
            case .waitingForPhone, .awaitingApproval:
                WebRemoteMiniProgramCodeView(
                    model: model,
                    localization: WebRemoteSessionLocalization(
                        locale: localization.locale,
                        text: localization.text
                    ),
                    size: 250,
                    onDiagnostic: { AppLogger.shared.write($0) }
                )
            case .membershipRequired, .plusRequired:
                companionMembershipRequiredView
            case let .connected(deviceName):
                Image(systemName: "checkmark.circle.fill")
                    .font(.system(size: 96))
                    .foregroundStyle(Color.green)
                Text(deviceName)
                    .font(.system(size: 16, weight: .semibold))
            case .connecting:
                ProgressView()
                    .controlSize(.large)
                Text(verbatim: localization.text("onboarding.web_remote.connecting"))
                    .font(.system(size: 15, weight: .semibold))
            case .unavailable, .failed:
                Image(systemName: "wifi.exclamationmark")
                    .font(.system(size: 82))
                    .foregroundStyle(Color.orange)
                Text(verbatim: localization.text("onboarding.web_remote.unavailable"))
                    .font(.system(size: 15, weight: .semibold))
            case .disabled:
                Image(systemName: "qrcode.viewfinder")
                    .font(.system(size: 100))
                    .foregroundStyle(Color.accentColor)
                Text(verbatim: localization.text("onboarding.web_remote.preparing"))
                    .font(.system(size: 15, weight: .semibold))
            }
            sideStatusPanel
        }
        .padding(28)
    }

    private var completeIllustration: some View {
        VStack(spacing: 22) {
            ZStack {
                Circle()
                    .fill(Color.green.opacity(0.14))
                    .frame(width: 170, height: 170)
                Image(systemName: "checkmark")
                    .font(.system(size: 74, weight: .bold))
                    .foregroundStyle(Color.green)
            }
                Text(verbatim: localization.text("onboarding.complete.illustration"))
                .font(.system(size: 18, weight: .semibold))
        }
    }

    @ViewBuilder
    private var sideStatusPanel: some View {
        switch settings.onboardingStep {
        case .permissions:
            sidePanel(titleKey: "onboarding.side.permissions") {
                if settings.onboardingControlMethod.requiresBluetoothPermission {
                    sideCheck(
                        "permission.bluetooth.title",
                        isComplete: bluetoothAuthorization == .allowedAlways
                    )
                }
                if settings.onboardingControlMethod.requiresInputMonitoringPermission {
                    sideCheck(
                        "permission.input_monitoring.title",
                        isComplete: inputMonitoringGranted
                    )
                }
                sideCheck("permission.accessibility.title", isComplete: accessibilityGranted)
            }
        // `.remote` 的连接与按键结果由左栏状态卡展示，右栏不再重复。
        case .audio:
            sidePanel(titleKey: "onboarding.side.audio") {
                sideCheck("onboarding.side.device_found", isComplete: !supportedAudioDevices.isEmpty)
                sideCheck("onboarding.side.device_selected", isComplete: audioOutputSelected)
                sideCheck(audioSideCheckKey, isComplete: onboardingAudioReady)
            }
        case .voiceTest:
            sidePanel(titleKey: "onboarding.side.voice_test") {
                sideCheck("onboarding.side.voice_key", isComplete: voiceSessionStarted && voiceSessionEnded)
                sideCheck("onboarding.side.samples", isComplete: voiceSamplesReceived)
                sideCheck(audioSideCheckKey, isComplete: onboardingAudioReady)
                sideCheck("onboarding.side.transcript", isComplete: verifiedTranscriptionAppeared)
            }
        case .controls:
            sidePanel(titleKey: "onboarding.side.controls") {
                sideCheck("onboarding.side.three_buttons", isComplete: testedControlButtons.count >= 3)
                sideCheck("onboarding.side.mapping_enabled", isComplete: settings.customMappingEnabled)
            }
        default:
            EmptyView()
        }
    }

    private func sidePanel<Content: View>(
        titleKey: String,
        @ViewBuilder content: () -> Content
    ) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(localization.text(titleKey))
                .font(.system(size: 14, weight: .semibold))
            content()
        }
        .padding(16)
        .frame(maxWidth: 300, alignment: .leading)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 14))
        .overlay {
            RoundedRectangle(cornerRadius: 14)
                .stroke(Color.primary.opacity(0.10), lineWidth: 1)
        }
    }

    private func sideCheck(_ titleKey: String, isComplete: Bool) -> some View {
        HStack(spacing: 9) {
            Image(systemName: isComplete ? "checkmark.circle.fill" : "circle")
                .font(.system(size: 16))
                .foregroundStyle(isComplete ? Color.green : Color.secondary)
            Text(localization.text(titleKey))
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.horizontal, 10)
        .frame(maxWidth: .infinity, minHeight: 36, alignment: .leading)
        .background(Color.primary.opacity(0.055), in: RoundedRectangle(cornerRadius: 9))
    }

    private func onboardingActionButton<Label: View>(
        id: String,
        action: @escaping () -> Void,
        @ViewBuilder label: () -> Label
    ) -> some View {
        let wrappedAction = {
            action()
        }
        interactionProbe?.registerAction(id, action: wrappedAction)
        return Button(action: wrappedAction, label: label)
    }

    fileprivate struct OnboardingFocusEffectDisabledModifier: ViewModifier {
        @ViewBuilder
        func body(content: Content) -> some View {
            if #available(macOS 14.0, *) {
                content.focusEffectDisabled()
            } else {
                content
            }
        }
    }

    private func onboardingLink<Label: View>(
        id: String,
        destination: URL,
        @ViewBuilder label: () -> Label
    ) -> some View {
        interactionProbe?.registerAction(id) {
            self.openOnboardingURL(destination)
        }
        return Link(destination: destination, label: label)
    }

    private func onboardingToggle<Label: View>(
        id: String,
        isOn: Binding<Bool>,
        @ViewBuilder label: () -> Label
    ) -> some View {
        interactionProbe?.registerToggle(
            id,
            value: isOn.wrappedValue,
            set: { isOn.wrappedValue = $0 }
        )
        return Toggle(isOn: isOn, label: label)
    }

    private var rightPaneGradientColors: [Color] {
        if colorScheme == .dark {
            return [
                Color(red: 0.10, green: 0.13, blue: 0.18),
                Color(red: 0.13, green: 0.15, blue: 0.20)
            ]
        }
        return [
            Color(red: 0.91, green: 0.96, blue: 1.0),
            Color(red: 0.97, green: 0.98, blue: 1.0)
        ]
    }

    private var rightPaneHighlightColor: Color {
        colorScheme == .dark ? Color.white.opacity(0.055) : Color.white.opacity(0.55)
    }

    private func onboardingTitle(_ key: String) -> some View {
        Text(localization.text(key))
            .font(.system(size: 30, weight: .bold))
            .tracking(-0.5)
            .fixedSize(horizontal: false, vertical: true)
    }

    private func featureLine(_ icon: String, _ titleKey: String) -> some View {
        HStack(spacing: 12) {
            Image(systemName: icon)
                .font(.system(size: 17, weight: .medium))
                .foregroundStyle(Color.accentColor)
                .frame(width: 26)
            Text(localization.text(titleKey))
                .font(.system(size: 14, weight: .medium))
        }
    }

    private func permissionRow(
        id: String,
        icon: String,
        titleKey: String,
        detailKey: String,
        granted: Bool,
        action: @escaping () -> Void
    ) -> some View {
        onboardingActionButton(id: id, action: action) {
            HStack(spacing: 12) {
                OnboardingIconBadge(systemName: icon)
                VStack(alignment: .leading, spacing: 3) {
                    Text(localization.text(titleKey))
                        .font(.system(size: 14, weight: .semibold))
                    Text(localization.text(detailKey))
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                }
                Spacer(minLength: 10)
                Image(systemName: granted ? "checkmark.circle.fill" : "circle")
                    .font(.system(size: 19))
                    .foregroundStyle(granted ? Color.green : Color.secondary)
                Image(systemName: "chevron.right")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(.tertiary)
            }
            .padding(OnboardingStyle.cardPadding)
            .background(
                Color.primary.opacity(0.035),
                in: RoundedRectangle(cornerRadius: OnboardingStyle.cardCornerRadius)
            )
            .contentShape(RoundedRectangle(cornerRadius: OnboardingStyle.cardCornerRadius))
        }
        .buttonStyle(.plain)
    }

    /// 「我已安装 iOS App」勾选项：权限清单里的第 4 项。
    ///
    /// 走 `onboardingToggle` 而不是 `onboardingActionButton`，因为它的语义就是「勾选」：
    /// 离屏探针能读到值、也能直接置值，回归时不用模拟点击。`.toggleStyle(.button)` 让整行
    /// 都成为点击目标并去掉系统 Switch。
    ///
    /// 右侧状态标记必须和 `permissionRow` 完全一致（19pt 的 `checkmark.circle.fill` / `circle`）：
    /// 同一份清单里两种勾选形态会让人以为是两类不同的控件。曾用过自绘的 20pt 圆角方框，
    /// 视觉上更像「复选框」、也更符合原始设计稿，但和上面三项并排时不一致，已改回圆形。
    private var iphoneAppInstalledRow: some View {
        let confirmed = didConfirmPhoneAppInstalled
        return onboardingToggle(
            id: "permission.iphone-app-installed",
            isOn: $didConfirmPhoneAppInstalled
        ) {
            HStack(spacing: 12) {
                OnboardingIconBadge(systemName: "iphone")
                VStack(alignment: .leading, spacing: 3) {
                    Text(verbatim: localization.text(
                        "onboarding.permissions.iphone_app_installed.title"
                    ))
                    .font(.system(size: 14, weight: .semibold))
                    Text(verbatim: localization.text(confirmed
                        ? "onboarding.permissions.iphone_app_installed.confirmed"
                        : "onboarding.permissions.iphone_app_installed.pending"))
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 10)
                Image(systemName: confirmed ? "checkmark.circle.fill" : "circle")
                    .font(.system(size: 19))
                    .foregroundStyle(confirmed ? Color.green : Color.secondary)
            }
            .padding(OnboardingStyle.cardPadding)
            .background(
                confirmed ? Color.primary.opacity(0.035) : Color.accentColor.opacity(0.065),
                in: RoundedRectangle(cornerRadius: OnboardingStyle.cardCornerRadius)
            )
            .overlay {
                if !confirmed {
                    RoundedRectangle(cornerRadius: OnboardingStyle.cardCornerRadius)
                        .strokeBorder(Color.accentColor.opacity(0.18), lineWidth: 1)
                }
            }
            .contentShape(RoundedRectangle(cornerRadius: OnboardingStyle.cardCornerRadius))
        }
        .toggleStyle(.button)
        .buttonStyle(.plain)
        .accessibilityIdentifier("onboarding.permissions.iphone_app_installed")
    }

    private func statusCard(
        icon: String,
        title: String,
        detail: String,
        isComplete: Bool,
        isWarning: Bool = false
    ) -> some View {
        let accentColor = isWarning ? Color.orange : Color.accentColor
        return HStack(alignment: .center, spacing: 12) {
            OnboardingIconBadge(systemName: icon, color: accentColor)
            VStack(alignment: .leading, spacing: 3) {
                Text(title)
                    .font(.system(size: 14, weight: .semibold))
                Text(detail)
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 8)
            if isComplete {
                Image(systemName: "checkmark.circle.fill")
                    .font(.system(size: 19))
                    .foregroundStyle(Color.green)
            }
        }
        .padding(OnboardingStyle.cardPadding)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            isWarning ? Color.orange.opacity(0.07) : Color.primary.opacity(0.035),
            in: RoundedRectangle(cornerRadius: OnboardingStyle.cardCornerRadius)
        )
        .overlay {
            if isWarning {
                RoundedRectangle(cornerRadius: OnboardingStyle.cardCornerRadius)
                    .stroke(Color.orange.opacity(0.25), lineWidth: 1)
            }
        }
    }

    private var currentPhase: OnboardingPhase {
        OnboardingPhase.phase(for: settings.onboardingStep)
    }

    private var capabilities: OnboardingCapabilities {
        OnboardingCapabilities(
            systemFunctionKeyAvailable: systemFunctionKeyAvailable,
            bluetoothGranted: bluetoothAuthorization == .allowedAlways,
            inputMonitoringGranted: inputMonitoringGranted,
            accessibilityGranted: accessibilityGranted,
            remoteConnected: selectedControlConnected,
            remoteButtonObserved: !observedRemoteButtons.isEmpty,
            audioReady: model.isAudioOutputReady,
            audioOutputSelected: audioOutputSelected,
            voiceSessionStarted: voiceSessionStarted,
            voiceSamplesReceived: voiceSamplesReceived,
            voiceSessionEnded: voiceSessionEnded,
            transcriptionAppeared: transcriptionAppeared,
            manualTranscriptInputObserved: manualTranscriptInputObserved,
            testedRemoteButtonCount: testedControlButtons.count
        )
    }

    private var canContinue: Bool {
        if settings.onboardingStep == .complete,
           let completeRuntimeReadyOverride {
            return completeRuntimeReadyOverride
        }
        let policyAllowsContinue = OnboardingFlowPolicy.canContinue(
            from: settings.onboardingStep,
            voiceTool: settings.onboardingVoiceTool,
            remoteAvailability: settings.onboardingRemoteAvailability,
            controlMethod: settings.onboardingControlMethod,
            controlSource: settings.onboardingControlSource,
            voiceKeyMode: settings.voiceKeyMode,
            capabilities: capabilities,
            phoneAppInstallConfirmed: didConfirmPhoneAppInstalled
        )
        if settings.onboardingStep == .voiceTest {
            return OnboardingVoiceTestCompletionPolicy.canContinue(
                policyAllowsContinue: policyAllowsContinue,
                configurationConfirmed: externalToolConfigurationConfirmed,
                requiresInputMethodAcknowledgment: settings.onboardingVoiceTool == .other,
                inputMethodAcknowledged: inputMethodSwitchAcknowledged,
                verifiedTranscriptionAppeared: verifiedTranscriptionAppeared,
                selectedVoiceToolRuntimeReady: selectedVoiceToolRuntimeReady,
                automaticInputSourceReady: automaticInputSourceConfigurationValid
            )
        }
        if settings.onboardingStep == .complete {
            return OnboardingCompletionConfigurationPolicy.canContinue(
                policyAllowsContinue: policyAllowsContinue,
                voiceConfigurationReady: sayAllVoiceKeyConfigurationReady
            )
        }
        if settings.onboardingStep == .twoKeyClick {
            return policyAllowsContinue && twoKeyClickTrialState.isSuccess
        }
        if settings.onboardingStep == .remoteAvailability {
            return visibleControlSources.contains(settings.onboardingControlSource) &&
                OnboardingControlSourceSelectionPolicy.isComplete(
                    source: settings.onboardingControlSource,
                    xiaomiModel: settings.onboardingXiaomiRemoteModel
                )
        }
        return policyAllowsContinue &&
            (settings.onboardingStep != .voiceTool ||
                (voiceToolSelectionIsValid &&
                    proposedPairingPlan != nil &&
                    inputMethodGuideStepsCompleted &&
                    automaticInputSourceConfigurationValid))
    }

    private var inputMethodGuideStepsCompleted: Bool {
        let steps = inputMethodGuideSteps(for: settings.onboardingVoiceTool)
        return !steps.isEmpty && steps.allSatisfy {
            completedInputMethodGuideSteps.contains($0.id)
        }
    }

    private var visibleVoiceTools: [OnboardingVoiceTool] {
        OnboardingVoiceToolVisibilityPolicy.visibleTools(availability: voiceToolAvailability)
    }

    private var allRecognizedVoiceToolsUnavailable: Bool {
        [OnboardingVoiceTool.typeless, .vokie].allSatisfy {
            voiceToolAvailability[$0] == .notInstalled
        }
    }

    private var voiceToolSelectionIsValid: Bool {
        switch settings.onboardingVoiceTool {
        case .unselected:
            return false
        case .other:
            return true
        case .vokie:
            return true
        case .typeless:
            return voiceToolAvailability[settings.onboardingVoiceTool] == .available
        }
    }

    private var selectableGestureModes: Set<VoiceGestureMode> {
        if settings.onboardingVoiceTool == .vokie { return [.hold] }
        return settings.onboardingControlSource.supportedGestureModes.intersection(
            VoiceToolAdapterProfile.profile(for: settings.onboardingVoiceTool).supportedModes
        )
    }

    private var effectivePreferredGesture: VoiceGestureMode {
        settings.onboardingPreferredGesture ?? proposedPairingPlan?.binding.gestureMode ?? .hold
    }

    private var proposedPairingPlan: OnboardingVoicePairingPlan? {
        if settings.onboardingVoiceTool == .other,
           settings.onboardingRerunSnapshot?.hasLegacyGenericFnTap == true {
            return .legacyGenericFnTap(from: settings.onboardingControlSource)
        }
        // New Vokie configurations use hold. A prior verified gesture alone
        // is not proof that Fn conversion was enabled in the running app.
        if settings.onboardingVoiceTool == .vokie {
            let saved = settings.onboardingRerunSnapshot
            let keepTap = saved?.voiceInputTool == .vokie && saved?.voiceKeyMode == .function &&
                saved?.voiceFnTapModeEnabled == true
            return OnboardingVoicePairingPlan.resolveForOnboarding(
                tool: .vokie, controlSource: settings.onboardingControlSource,
                preferredGesture: keepTap ? .toggle : .hold
            )
        }
        let selectedBinding: VoiceToolUserBinding?
        if let staged = settings.stagedVoiceToolBinding,
           staged.tool == settings.onboardingVoiceTool {
            selectedBinding = staged
        } else if let verified = settings.verifiedVoiceToolBinding,
                  verified.tool == settings.onboardingVoiceTool,
                  verified.validationState == .verified {
            // 重跑 Onboarding 时，已验证的用户 Binding 高于工具文档默认值。
            // 如果它与当前来源不兼容，resolveForOnboarding 会回退到可用的推荐路径。
            selectedBinding = verified
        } else {
            selectedBinding = nil
        }
        return OnboardingVoicePairingPlan.resolveForOnboarding(
            tool: settings.onboardingVoiceTool,
            controlSource: settings.onboardingControlSource,
            preferredGesture: settings.onboardingPreferredGesture,
            userBinding: selectedBinding
        )
    }

    private var diagnosticContext: FirstUseDiagnosticContext {
        let isSiriRemoteSource = settings.onboardingControlSource == .siriRemote
        let componentInstalled = siriRemoteComponentInstalled
        return FirstUseDiagnosticContext(
            step: settings.onboardingStep,
            remoteAvailability: settings.onboardingRemoteAvailability,
            controlMethod: settings.onboardingControlMethod,
            controlSource: settings.onboardingControlSource,
            capabilities: capabilities,
            hasSelectedAudioUID: !settings.selectedAudioDeviceUID.isEmpty,
            voiceAttempt: settings.onboardingStep == .voiceTest ? voiceAttempt : nil,
            remoteInput: remoteInputDiagnostic,
            voiceComponentMissing: isSiriRemoteSource && !componentInstalled,
            voiceAuthorizationRequired: isSiriRemoteSource && componentInstalled &&
                settings.siriRemoteNeedsUserAction
        )
    }

    private var failureReason: FirstUseFailureReason? {
        if settings.onboardingStep == .complete,
           let completeRuntimeReadyOverride,
           completeRuntimeReadyOverride {
            return nil
        }
        if settings.onboardingStep == .complete, !sayAllVoiceKeyConfigurationReady {
            return .completeRuntimeRegressed
        }
        return diagnosticContext.failureReason
    }

    private var supportedAudioDevices: [AudioDeviceInfo] {
        model.audioDevices.filter { device in
            OnboardingAudioSelectionPolicy.isSupportedDevice(uid: device.uid, name: device.name)
        }
    }

    private var selectedAudioDevice: AudioDeviceInfo? {
        supportedAudioDevices.first { $0.uid == settings.selectedAudioDeviceUID }
    }

    private var selectedAudioDeviceDiagnosticKind: VirtualAudioDeviceDiagnosticKind {
        .classify(selectedAudioDevice)
    }

    private var audioOutputSelected: Bool {
        OnboardingAudioSelectionPolicy.isSupportedDeviceSelected(
            selectedUID: settings.selectedAudioDeviceUID,
            availableSupportedUIDs: supportedAudioDevices.lazy.map(\.uid)
        )
    }

    /// 当前来源的语音音频是否在按下语音键时才建立。Siri Remote 与小屏来源都是这样，
    /// 只是它们分属不同控制方式，必须同时看来源。
    private var usesOnDemandAudioOutput: Bool {
        OnboardingAudioReadinessPolicy.usesOnDemandAudioOutput(
            controlMethod: settings.onboardingControlMethod,
            controlSource: settings.onboardingControlSource
        )
    }

    private var audioSideCheckKey: String {
        usesOnDemandAudioOutput
            ? "onboarding.side.audio_on_demand"
            : "onboarding.side.audio_ready"
    }

    private var onboardingAudioReady: Bool {
        OnboardingAudioReadinessPolicy.isSatisfied(
            controlMethod: settings.onboardingControlMethod,
            controlSource: settings.onboardingControlSource,
            audioOutputSelected: audioOutputSelected,
            audioReady: model.isAudioOutputReady
        )
    }

    private var selectedAudioDeviceTitle: String {
        guard let selectedAudioDevice else {
            return localization.text("onboarding.audio.select_required")
        }
        return LocalizedMessage(
            "onboarding.audio.selected",
            arguments: [selectedAudioDevice.name]
        ).text(using: localization)
    }

    private var selectedAudioDeviceDetail: String {
        guard audioOutputSelected else {
            return localization.text("onboarding.audio.select_detail")
        }
        if usesOnDemandAudioOutput, !model.isAudioOutputReady {
            // 下一页的动作不同：手机是「开始手机语音」，Siri Remote 是「按住遥控器语音键」。
            return localization.text(
                settings.onboardingControlMethod.usesOnDemandAudioOutput
                    ? "onboarding.audio.on_demand_detail"
                    : "onboarding.audio.on_demand_detail_remote"
            )
        }
        return model.audioStatus.text(using: localization)
    }

    private var transcriptionAppeared: Bool {
        !transcript.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private func captureVoiceTranscriptCandidate(_ text: String) {
        guard settings.onboardingStep == .voiceTest,
              voiceAttempt.phase == .recording || voiceAttempt.phase == .awaitingTranscript,
              !manualTranscriptInputObserved,
              !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return
        }
        lastVoiceTranscriptCandidate = text
    }

    private var verifiedTranscriptionAppeared: Bool {
        OnboardingVoiceTranscriptVerificationPolicy.isVerified(
            transcriptionAppeared: transcriptionAppeared,
            manualInputObserved: manualTranscriptInputObserved,
            attemptPhase: voiceAttempt.phase
        )
    }

    private var selectedControlConnected: Bool {
        if settings.onboardingControlMethod == .physicalRemote {
            return OnboardingFlowPolicy.isPhysicalRemoteRecognized(
                at: settings.onboardingStep,
                voiceConnectionReady: remoteConnectedOverride
                    ?? model.isOnboardingControlSourceConnected(
                        settings.onboardingControlSource,
                        xiaomiModel: settings.onboardingXiaomiRemoteModel
                    ),
                validatedHIDButtonObserved: !observedRemoteButtons.isEmpty
            )
        }
        return model.isOnboardingControlSourceConnected(settings.onboardingControlSource)
    }

    private var webRemoteConnected: Bool {
        if case .connected = model.webRemoteState { return true }
        return false
    }

    private var webRemoteConnectionTitle: String {
        switch model.webRemoteState {
        case .connected:
            return localization.text("onboarding.web_remote.connected")
        case .membershipRequired, .plusRequired:
            // 权益已经放开、只差重新生成一次会话时，不要再写「需要 Plus 会员」——
            // 那会让刚开完会员的用户以为没生效。下一步就是生成二维码（重试按钮在旁边）。
            return localization.text(
                webRemoteConnectionIsBlocked
                    ? "connection.web.plus_required_title"
                    : "onboarding.web_remote.preparing"
            )
        case .unavailable, .failed:
            return localization.text("onboarding.web_remote.unavailable")
        case .connecting:
            return localization.text("onboarding.web_remote.connecting")
        case .disabled:
            return localization.text("onboarding.web_remote.preparing")
        case .waitingForPhone, .awaitingApproval:
            return localization.text("onboarding.web_remote.waiting")
        }
    }

    /// 小程序这屏是否真的还被会员挡着。
    ///
    /// `.plusRequired` 是服务端判定，本地权益即使显示可用也算被挡——这种情况重试
    /// 也过不去，文案必须继续说清楚原因。`.membershipRequired` 则要看本地权益：
    /// 权益一变真，`webRemoteState` 仍停在这个值上（模型里没有监听者改写它），
    /// 只看状态就会一直写「此连接需要 Plus 会员」。
    private var webRemoteConnectionIsBlocked: Bool {
        switch model.webRemoteState {
        case .plusRequired:
            return true
        case .membershipRequired:
            return !membershipFeature.canStartCompanionConnection
        default:
            return false
        }
    }

    private var webRemoteConnectionDetail: String {
        if webRemoteConnectionIsBlocked {
            return localization.text("onboarding.web_remote.membership_detail")
        }
        return localization.text("onboarding.web_remote.connection_detail")
    }

    private var primaryActionKey: String {
        switch settings.onboardingStep {
        case .welcome: return "onboarding.action.start"
        case .complete: return "onboarding.action.open_app"
        default: return "onboarding.action.continue"
        }
    }

    private var aiPromptCopyStatusKey: String {
        switch aiPromptCopyResult {
        case true: return "onboarding.welcome.ai_prompt.copied"
        case false: return "onboarding.welcome.ai_prompt.failed"
        case nil: return "onboarding.welcome.ai_prompt.action"
        }
    }

    private func copyAIAssistantPrompt() {
        let prompt = OnboardingAIAssistantPrompt.text(for: localization.locale)
        guard !prompt.isEmpty else {
            aiPromptCopyResult = false
            AppLogger.shared.write("ONBOARDING AI_PROMPT copied=false reason=resource_missing")
            return
        }
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        let copied = pasteboard.setString(prompt, forType: .string)
        aiPromptCopyResult = copied
        AppLogger.shared.write("ONBOARDING AI_PROMPT copied=\(copied)")
    }

    private var externalToolExpectedVoiceKeyDiagnosticValue: String {
        guard let plan = proposedPairingPlan else { return "unresolved" }
        return "\(plan.binding.shortcut.rawValue)_\(plan.binding.gestureMode.rawValue)"
    }

    private var sayAllVoiceKeyConfigurationReady: Bool {
        guard let plan = proposedPairingPlan else { return false }
        return settings.voiceKeyMode == plan.binding.shortcut &&
            settings.voiceFnTapModeEnabled == plan.fnTapModeEnabled
    }

    /// 用户实际要执行的操作提示必须跟随控制设备的能力。
    /// 小米遥控器与苹果遥控器只支持按住，不能把工具侧 Fn 点按绑定显示成“按一下开始、再按一下结束”。
    private var voiceGestureInstruction: String {
        guard let plan = proposedPairingPlan else {
            return localization.text("onboarding.voice_test.waiting_voice")
        }
        return OnboardingVoiceGesturePrompt.text(
            for: plan.controlGestureMode,
            locale: localization.locale
        )
    }

    private var sayAllAudioOutputConfigurationText: String {
        guard let selectedAudioDevice else {
            return localization.text("onboarding.audio.select_required")
        }
        guard onboardingAudioReady else {
            return LocalizedMessage(
                "onboarding.voice_test.configuration.audio_output_not_ready",
                arguments: [selectedAudioDevice.name]
            ).text(using: localization)
        }
        return selectedAudioDevice.name
    }

    private var externalToolGlobalVoiceConfirmationRequired: Bool {
        OnboardingVoiceTestConfigurationPolicy.requiresGlobalVoiceConfirmation(
            for: settings.onboardingVoiceTool
        )
    }

    /// 第一条勾选确认的是语音工具内部的设置，不是用户在遥控器上的手势。
    /// 工具侧按一次、遥控器只能按住时，这里保留“按一下开始，再按一下结束”，
    /// 并由下方桥接说明解释 SayAll 的 Fn 点按换算。
    private var resolvedVoiceGestureMode: VoiceGestureMode {
        proposedPairingPlan?.binding.gestureMode
            ?? settings.onboardingPreferredGesture
            ?? VoiceToolAdapterProfile.profile(for: settings.onboardingVoiceTool).recommendedMode
            ?? .hold
    }

    private var voiceGestureConfirmationText: String {
        if settings.onboardingVoiceTool == .other && resolvedVoiceGestureMode == .hold {
            return localization.text("onboarding.voice_test.configuration.other_hold_checkbox")
        }
        let key = resolvedVoiceGestureMode == .hold
            ? "onboarding.voice_test.configuration.gesture_checkbox.hold"
            : "onboarding.voice_test.configuration.gesture_checkbox.toggle"
        return LocalizedMessage(
            key,
            arguments: [localization.text(settings.onboardingVoiceTool.titleKey)]
        ).text(using: localization)
    }

    private var inputMethodConfirmationTextKey: String {
        if settings.automaticInputSourceSwitchEnabled,
           automaticInputSourceConfigurationValid {
            return "onboarding.voice_test.configuration.input_method_auto_switch_checkbox"
        }
        return "onboarding.voice_test.configuration.input_method_checkbox"
    }

    /// 只能按住的控制来源与按一次工具之间需要 Fn 点按换算时，提醒用户工具侧仍选“按一下”。
    /// 移动来源本身支持按一次手势，不显示“遥控器只能按住”的提示。
    private var bridgedGestureHintVisible: Bool {
        guard proposedPairingPlan?.fnTapModeEnabled == true else { return false }
        return !settings.onboardingControlSource.supportedGestureModes.contains(.toggle)
    }

    /// 失败提示按工具能力分叉：没有全局唤起的工具不该被指向一个不存在的开关。
    private var noCommitHintText: String {
        let key = externalToolGlobalVoiceConfirmationRequired
            ? "onboarding.voice_test.configuration.no_commit"
            : "onboarding.voice_test.configuration.no_commit.no_global"
        return LocalizedMessage(
            key,
            arguments: [
                localization.text(settings.onboardingVoiceTool.titleKey),
                selectedAudioDevice?.name ?? localization.text("onboarding.audio.select_required"),
            ]
        ).text(using: localization)
    }

    private var externalToolConfigurationConfirmed: Bool {
        sayAllVoiceKeyConfigurationReady &&
            onboardingAudioReady &&
            externalToolVoiceKeyConfirmed &&
            (!externalToolGlobalVoiceConfirmationRequired || externalToolGlobalVoiceConfirmed) &&
            externalToolMicrophoneConfirmed
    }

    private var selectedVoiceToolRuntimeReady: Bool {
        let tool = settings.onboardingVoiceTool
        let runtimeState = voiceToolRuntimeState[tool] ?? .unknown
        return !OnboardingVoiceToolRuntimePolicy.requiresRunningApplication(for: tool) ||
            runtimeState == .running
    }

    private var selectedVoiceToolRuntimeStatusText: String? {
        switch voiceToolRuntimeState[settings.onboardingVoiceTool] ?? .unknown {
        case .running, .notApplicable:
            return nil
        case .notRunning:
            return LocalizedMessage(
                "onboarding.voice_tool.runtime.not_running",
                arguments: [localization.text(settings.onboardingVoiceTool.titleKey)]
            ).text(using: localization)
        case .unknown:
            guard OnboardingVoiceToolRuntimePolicy.requiresRunningApplication(
                for: settings.onboardingVoiceTool
            ) else { return nil }
            return LocalizedMessage(
                "onboarding.voice_tool.runtime.unknown",
                arguments: [localization.text(settings.onboardingVoiceTool.titleKey)]
            ).text(using: localization)
        }
    }

    private func openSelectedVoiceTool() {
        let tool = settings.onboardingVoiceTool
        if let interactionProbe {
            interactionProbe.recordVoiceToolLaunch(tool)
            refreshSelectedVoiceToolRuntimeState()
            return
        }
        _ = OnboardingInputSourceSwitcher.launchApplication(for: tool, activates: true) { success in
            DispatchQueue.main.async {
                AppLogger.shared.write(
                    "ONBOARDING VOICE_TOOL open tool=\(tool.rawValue) success=\(success)"
                )
                refreshSelectedVoiceToolRuntimeState()
            }
        }
    }

    private func ensureSelectedVoiceToolRunning() {
        let tool = settings.onboardingVoiceTool
        guard OnboardingVoiceToolRuntimePolicy.requiresRunningApplication(for: tool),
              voiceToolRuntimeState[tool] != .running else { return }
        if let interactionProbe {
            interactionProbe.recordVoiceToolLaunch(tool)
            return
        }
        _ = OnboardingInputSourceSwitcher.launchApplication(for: tool, activates: false) { success in
            DispatchQueue.main.async {
                AppLogger.shared.write(
                    "ONBOARDING VOICE_TOOL auto_launch tool=\(tool.rawValue) success=\(success)"
                )
                refreshSelectedVoiceToolRuntimeState()
            }
        }
    }

    private var inlineVoiceRecoveryReason: FirstUseFailureReason? {
        switch failureReason {
        case .voiceComponentMissing, .voiceAuthorizationRequired,
             .voiceNoSamples, .voiceAudioDeliveryFailed:
            return failureReason
        default:
            return nil
        }
    }

    private var voiceTestStatusText: String {
        if let failure = inlineVoiceRecoveryReason {
            return localization.text("onboarding.recovery.\(failure.rawValue).title")
        }
        if !selectedVoiceToolRuntimeReady {
            return localization.text("onboarding.voice_test.tool_not_running")
        }
        if manualTranscriptInputObserved {
            return localization.text("onboarding.voice_test.manual_input")
        }
        if verifiedTranscriptionAppeared, voiceSessionEnded {
            return localization.text("onboarding.voice_test.success")
        }
        if voiceSamplesReceived {
            return localization.text("onboarding.voice_test.waiting_text")
        }
        if voiceSessionStarted {
            return localization.text("onboarding.voice_test.receiving")
        }
        return localization.text("onboarding.voice_test.waiting_voice")
    }

    private func bundledRemoteImage(resourceName: String) -> NSImage? {
        BundledImageCache.image(
            in: RemoteMicResourceBundle.mainOrDevelopment,
            resource: resourceName,
            withExtension: "png"
        )
    }

    private func voiceToolIcon(_ tool: OnboardingVoiceTool) -> String {
        switch tool {
        case .typeless: return "waveform.badge.mic"
        case .vokie: return "sparkles.rectangle.stack.fill"
        case .other: return "ellipsis.circle.fill"
        case .unselected: return "circle"
        }
    }

    private func controlSourceIcon(_ source: OnboardingControlSource) -> String {
        switch source {
        case .xiaomiRemote: return "appletvremote.gen4.fill"
        case .siriRemote: return "appletvremote.gen4.fill"
        case .chromecastRemote: return "tv.and.hifispeaker.fill"
        case .appleCompanion: return "iphone.and.arrow.forward"
        case .webRemote: return "safari.fill"
        case .unselected: return "circle"
        }
    }

    private func controlMethodIcon(_ method: OnboardingControlMethod) -> String {
        switch method {
        case .physicalRemote: return "appletvremote.gen4.fill"
        case .iPhoneApp: return "iphone"
        case .webRemote: return "safari.fill"
        case .unselected: return "circle"
        }
    }

    private func remoteAvailabilityIcon(_ availability: OnboardingRemoteAvailability) -> String {
        switch availability {
        case .hasRemote: return "appletvremote.gen4.fill"
        case .noRemote: return "iphone.and.arrow.forward"
        case .unselected: return "circle"
        }
    }

    private var systemFunctionKeyAvailable: Bool {
        systemFunctionKeyAvailableOverride ?? (systemFunctionKeyUsage == .available)
    }

    private func inputMethodGuideSteps(
        for tool: OnboardingVoiceTool
    ) -> [OnboardingInputMethodGuideStep] {
        let toolSteps: [OnboardingInputMethodGuideStep]
        switch tool {
        case .vokie:
            toolSteps = [
                OnboardingInputMethodGuideStep(
                    id: 1,
                    titleKey: resolvedVoiceGestureMode == .toggle
                        ? "onboarding.voice_tool.guide.vokie_toggle" : "onboarding.voice_tool.guide.configure_vokie",
                    content: .screenshot("vokie-step-1")
                ),
                OnboardingInputMethodGuideStep(
                    id: 2,
                    titleKey: "onboarding.voice_tool.guide.vokie_microphone",
                    content: .screenshot("vokie-step-2")
                ),
            ]
        case .typeless:
            toolSteps = [
                OnboardingInputMethodGuideStep(
                    id: 1,
                    titleKey: "onboarding.voice_tool.guide.open_typeless",
                    content: .instruction(
                        systemImage: "waveform.badge.mic",
                        detailKey: "onboarding.voice_tool.guide.open_typeless.detail"
                    )
                ),
                OnboardingInputMethodGuideStep(
                    id: 2,
                    titleKey: "onboarding.voice_tool.guide.configure_typeless",
                    content: .instruction(
                        systemImage: "hand.tap.fill",
                        detailKey: "onboarding.voice_tool.guide.configure_typeless.detail"
                    )
                ),
            ]
        case .other:
            toolSteps = [
                OnboardingInputMethodGuideStep(
                    id: 1,
                    titleKey: "onboarding.voice_tool.guide.open_other",
                    content: .instruction(
                        systemImage: "mic.fill",
                        detailKey: "onboarding.voice_tool.guide.open_other.detail"
                    )
                ),
                OnboardingInputMethodGuideStep(
                    id: 2,
                    titleKey: resolvedVoiceGestureMode == .toggle
                        ? "onboarding.voice_tool.guide.other_toggle" : "onboarding.voice_tool.guide.configure_other",
                    content: .instruction(
                        systemImage: "globe",
                        detailKey: resolvedVoiceGestureMode == .toggle
                            ? "onboarding.voice_tool.guide.other_toggle.detail"
                            : "onboarding.voice_tool.guide.configure_other.detail"
                    )
                ),
            ]
        case .unselected:
            return []
        }

        return toolSteps + [
            OnboardingInputMethodGuideStep(
                id: 3,
                titleKey: "onboarding.voice_tool.guide.release_system_fn",
                content: .systemFunctionKey
            ),
            OnboardingInputMethodGuideStep(
                id: 4,
                titleKey: "onboarding.voice_tool.guide.release_wechat_feishu_fn",
                content: .screenshotGroup([
                    .init(
                        id: "wechat",
                        resourceName: "wechat-app-shortcuts",
                        labelKey: "onboarding.voice_tool.guide.screenshot.wechat_app"
                    ),
                    .init(
                        id: "feishu",
                        resourceName: "feishu-settings-remove-shortcuts",
                        labelKey: "onboarding.voice_tool.guide.screenshot.feishu_app"
                    ),
                ])
            ),
        ]
    }

    private func defaultBindingSummary(profile: VoiceToolAdapterProfile) -> String {
        let descriptions = VoiceGestureMode.allCases.compactMap { mode -> String? in
            guard let shortcut = profile.defaultShortcutByMode[mode] else { return nil }
            return "\(localization.text("onboarding.gesture.\(mode.rawValue)")): " +
                localization.text(shortcut.localizationKey)
        }
        if descriptions.isEmpty {
            return localization.text("onboarding.voice_tool.binding.no_documented_default")
        }
        let evidence = localization.text(
            profile.evidenceState == .verified
                ? "onboarding.voice_tool.binding.evidence_verified"
                : "onboarding.voice_tool.binding.evidence_pending"
        )
        return descriptions.joined(separator: " · ") + " · " + evidence
    }

    private func onboardingGuideImage(resourceName: String) -> NSImage? {
        let appearance = colorScheme == .dark ? "dark" : "light"
        return BundledImageCache.image(
            in: RemoteMicResourceBundle.mainOrDevelopment,
            resource: "\(resourceName)-\(appearance)",
            withExtension: "png",
            subdirectory: "Onboarding"
        )
    }

    private func selectVoiceTool(_ tool: OnboardingVoiceTool) {
        guard !model.isVoiceTriggerShortcutEditingBlocked else { return }
        if settings.onboardingVoiceTool != tool {
            settings.setOnboardingVoiceTool(tool)
            model.resetAutomaticInputSourceSwitchFeedback()
        }
        isInputSourceListExpanded = false
        if tool == .other {
            refreshInputSourceState()
        }
        AppLogger.shared.write(
            "ONBOARDING VOICE_TOOL selected=\(tool.rawValue) binding_policy=function_key"
        )
        selectedInputMethodGuideStep = nil
        completedInputMethodGuideSteps.removeAll()
        refreshSystemFunctionKeyUsage()
    }

    private func selectVoiceBindingPreference(_ preference: OnboardingVoiceBindingPreference) {
        settings.setOnboardingVoiceBindingPreference(preference)
        stageCurrentDocumentedPairingPlanIfPossible()
    }

    private func selectPreferredGesture(_ gesture: VoiceGestureMode) {
        guard selectableGestureModes.contains(gesture) else { return }
        settings.setOnboardingPreferredGesture(gesture)
    }

    private func stageCurrentDocumentedPairingPlanIfPossible() {
        guard settings.onboardingVoiceBindingPreference == .documentedDefault,
              let plan = proposedPairingPlan else { return }
        settings.beginOnboardingVoiceTrial(plan)
        model.setVoiceKeyMode(plan.binding.shortcut)
        model.setVoiceFnTapModeEnabled(plan.fnTapModeEnabled)
        applyChromecastModeIfNeeded(plan)
    }

    private func enforceOnboardingVoiceKeyPolicy() {
        if let pending = settings.consumePendingOnboardingVoiceKeyMigration() {
            voiceKeyMigrationSource = pending
        }
    }

    private func refreshVoiceToolAvailability() {
        if let voiceToolAvailabilityOverride {
            voiceToolAvailability = voiceToolAvailabilityOverride
            refreshSelectedVoiceToolRuntimeState()
            return
        }
        voiceToolAvailability = Self.detectVoiceToolAvailability()
        refreshSelectedVoiceToolRuntimeState()
    }

    private static func detectVoiceToolAvailability()
        -> [OnboardingVoiceTool: OnboardingVoiceToolAvailability] {
        var availability: [OnboardingVoiceTool: OnboardingVoiceToolAvailability] = [:]
        for tool in [
            OnboardingVoiceTool.typeless, .vokie, .other,
        ] {
            availability[tool] = OnboardingInputSourceSwitcher.availability(for: tool)
        }
        return availability
    }

    private func refreshSelectedVoiceToolRuntimeState() {
        let tool = settings.onboardingVoiceTool
        voiceToolRuntimeState[tool] = OnboardingInputSourceSwitcher.runtimeState(for: tool)
    }

    private func selectXiaomiRemote(_ model: OnboardingXiaomiRemoteModel) {
        settings.setOnboardingXiaomiRemoteModel(model)
        selectControlSource(.xiaomiRemote)
    }

    private func selectControlSource(_ source: OnboardingControlSource) {
        if source != .siriRemote {
            settings.setOnboardingAppleRemoteGeneration(nil)
            model.endSiriRemoteOnboardingTrialIfNeeded()
        }
        settings.setOnboardingControlSource(source)
        showAlternativeControlSources = availableAlternativeControlSources.contains(source)
        if source.supportedGestureModes.count == 1 {
            settings.setOnboardingPreferredGesture(source.supportedGestureModes.first)
        } else {
            settings.setOnboardingPreferredGesture(nil)
        }
        observedRemoteButtons.removeAll()
        pendingRemoteButtons.removeAll()
        pendingRemoteButtonProfileID = nil
        remoteInputDiagnostic = FirstUseRemoteInputDiagnostic()
        testedControlButtons.removeAll()
        resetTwoKeyClickTrial()
        secureInputActive = nil
        secureInputWaitStartedAtUptime = nil
        lastLoggedSecureInputState = nil
    }

    private func selectAppleRemote(_ generation: OnboardingAppleRemoteGeneration) {
        guard availableControlSources.contains(.siriRemote) else { return }
        settings.setOnboardingAppleRemoteGeneration(generation)
        selectControlSource(.siriRemote)
        model.enableSiriRemoteForOnboarding()
    }

    private func handleLearnedShortcut(_ shortcut: CustomKeyboardShortcut) {
        isCapturingVoiceShortcut = false
        guard let modifier = shortcut.standaloneModifier,
              let mode = VoiceKeyMode(standaloneModifier: modifier) else {
            shortcutCaptureErrorKey = "onboarding.shortcut_learning.unsupported"
            return
        }
        let gesture = settings.onboardingPreferredGesture ??
            VoiceToolAdapterProfile.profile(for: settings.onboardingVoiceTool).recommendedMode ??
            .hold
        guard let plan = settings.stageLearnedOnboardingBinding(
            shortcut: mode,
            gesture: gesture
        ) else {
            shortcutCaptureErrorKey = "onboarding.shortcut_learning.incompatible"
            return
        }
        shortcutCaptureErrorKey = nil
        model.setVoiceKeyMode(plan.binding.shortcut)
        model.setVoiceFnTapModeEnabled(plan.fnTapModeEnabled)
        applyChromecastModeIfNeeded(plan)
    }

    private func handleShortcutCaptureFailure(_ failure: ShortcutCaptureStartFailure) {
        isCapturingVoiceShortcut = false
        switch failure {
        case .accessibilityPermissionRequired:
            shortcutCaptureErrorKey = "onboarding.shortcut_learning.permission_required"
        case .eventTapUnavailable:
            shortcutCaptureErrorKey = "onboarding.shortcut_learning.unavailable"
        }
    }

    private func selectRemoteAvailability(_ availability: OnboardingRemoteAvailability) {
        guard settings.onboardingRemoteAvailability != availability else { return }
        settings.setOnboardingRemoteAvailability(availability)
        switch availability {
        case .hasRemote:
            selectControlMethod(.physicalRemote)
        case .noRemote:
            selectControlMethod(.unselected)
        case .unselected:
            break
        }
    }

    private func selectControlMethod(_ method: OnboardingControlMethod) {
        guard settings.onboardingControlMethod != method else { return }
        if settings.onboardingControlMethod == .iPhoneApp {
            model.disablePhoneRemoteConnection()
        } else if settings.onboardingControlMethod == .webRemote {
            model.disableWebRemoteConnection()
        }
        settings.setOnboardingControlMethod(method)
        observedRemoteButtons.removeAll()
        remoteInputDiagnostic = FirstUseRemoteInputDiagnostic()
        testedControlButtons.removeAll()
        resetTwoKeyClickTrial()
        secureInputActive = nil
        secureInputWaitStartedAtUptime = nil
        lastLoggedSecureInputState = nil
    }

    private func refreshSystemFunctionKeyUsage() {
        guard systemFunctionKeyAvailableOverride == nil else { return }
        systemFunctionKeyUsage = OnboardingSystemFunctionKeyUsage.current
    }

    /// 周期权限刷新是否应该执行。
    ///
    /// 默认跟随 App 的前后台状态：后台没有用户可见收益，却要付出同步 TCC IPC 的代价。
    /// 离屏渲染没有前台会话，由宿主通过 `permissionRefreshInForegroundOverride` 显式开启。
    private var shouldRefreshPermissionStates: Bool {
        switch permissionRefreshInForegroundOverride {
        case .some(true):
            return true
        case .some(false):
            return false
        case .none:
            return OnboardingPermissionRefreshPolicy.shouldRefreshPermissions(
                isApplicationActive: NSApplication.shared.isActive
            )
        }
    }

    /// 权限状态改到后台查询，主线程只负责回填。
    ///
    /// 三个查询都是同步 IPC 到 tccd，用户在系统设置里改权限的瞬间可能卡住数秒。它们原先
    /// 直接跑在每秒一次的定时器里（见 `permissionRefreshTimer`），把主线程钉死；主线程上
    /// 还挂着两条 active event tap，于是整个系统的输入队列一起停摆。
    /// 2026-10-24 已实际发生：`Bugs/2026-10-24-event-tap-blocks-system-input.md`。
    private func refreshPermissionStates() {
        guard !isPermissionQueryPending else { return }
        isPermissionQueryPending = true
        PermissionStatusProbe.shared.fetch { snapshot in
            isPermissionQueryPending = false
            guard snapshot.bluetooth != bluetoothAuthorization
                || snapshot.inputMonitoring != inputMonitoringGranted
                || snapshot.accessibility != accessibilityGranted
            else { return }
            bluetoothAuthorization = snapshot.bluetooth
            inputMonitoringGranted = snapshot.inputMonitoring
            accessibilityGranted = snapshot.accessibility
        }
    }

    private func refreshSecureInputState() {
        guard OnboardingSecureInputPolicy.shouldMonitor(
            step: settings.onboardingStep,
            source: settings.onboardingControlSource
        ) else {
            secureInputActive = nil
            secureInputWaitStartedAtUptime = nil
            lastLoggedSecureInputState = nil
            return
        }

        let active = SecureInputMonitor.isEnabled()
        secureInputActive = active
        if lastLoggedSecureInputState != active {
            AppLogger.shared.write(
                "ONBOARDING SECURE_INPUT phase=state_changed active=\(active)"
            )
            lastLoggedSecureInputState = active
        }

        let currentStepHasObservedButton = settings.onboardingStep == .controls
            ? !testedControlButtons.isEmpty
            : !observedRemoteButtons.isEmpty
        if selectedControlConnected && !currentStepHasObservedButton {
            if secureInputWaitStartedAtUptime == nil {
                secureInputWaitStartedAtUptime = ProcessInfo.processInfo.systemUptime
            }
        } else {
            secureInputWaitStartedAtUptime = nil
        }
    }

    private func recheckSecureInput() {
        AppLogger.shared.write("ONBOARDING SECURE_INPUT phase=recovery_requested")
        secureInputWaitStartedAtUptime = ProcessInfo.processInfo.systemUptime
        switch settings.onboardingControlSource {
        case .xiaomiRemote, .siriRemote:
            model.applyHIDSettings()
        case .chromecastRemote:
            prepareSelectedControlConnection()
        case .appleCompanion, .webRemote, .unselected:
            break
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) {
            refreshSecureInputState()
            let buttonReceived = settings.onboardingStep == .controls
                ? !testedControlButtons.isEmpty
                : !observedRemoteButtons.isEmpty
            let result = buttonReceived
                ? "button_received"
                : (shouldShowSecureInputWarning ? "retry_required" : "unknown")
            AppLogger.shared.write(
                "ONBOARDING SECURE_INPUT phase=recovery_completed result=\(result)"
            )
        }
    }

    private func reconcileOnboardingXiaomiModel() {
        guard settings.onboardingControlSource == .xiaomiRemote,
              settings.onboardingXiaomiRemoteModel == nil
        else { return }
        if let inferred = inferredOnboardingXiaomiModel() {
            settings.setOnboardingXiaomiRemoteModel(inferred, source: "runtime_inferred")
        }
    }

    private func selectSelectedXiaomiProfileIfNeeded() {
        guard settings.onboardingControlSource == .xiaomiRemote,
              let selectedModel = settings.onboardingXiaomiRemoteModel,
              let profileID = model.profileID(forXiaomiModel: selectedModel),
              model.isRemoteConnected(profileID),
              settings.selectedRemoteProfileID != profileID
        else { return }
        // 同型号可能有多只遥控器：当前选中的档案已经是所选型号时保持不变，
        // 不强制切回该型号的第一个档案，否则后续按键和语音会被判为来源不一致。
        if let current = settings.selectedRemoteProfile,
           current.model == selectedModel.model {
            return
        }
        model.selectRemoteProfile(profileID)
        AppLogger.shared.write(
            "ONBOARDING XIAOMI_CONNECT model=\(selectedModel.rawValue) " +
                "result=profile_selected_after_ready"
        )
    }

    private func inferredOnboardingXiaomiModel() -> OnboardingXiaomiRemoteModel? {
        if let selectedModel = settings.selectedRemoteProfile?.model {
            switch selectedModel {
            case .rc001: return .rc001
            case .rc003: return .rc003
            default: break
            }
        }
        let connected = model.connectedOnboardingXiaomiModels
        if connected.count == 1 {
            return connected.first
        }
        return nil
    }

    private func prepareForStep(_ step: OnboardingStep) {
        refreshPermissionStates()
        if step != .audio {
            model.endOnboardingAudioPreparation(reason: "onboarding_step_\(step.rawValue)")
        }
        if settings.onboardingControlSource == .xiaomiRemote {
            reconcileOnboardingXiaomiModel()
            let stepsRequiringModel: Set<OnboardingStep> = [
                .permissions, .remote, .audio, .voiceTool, .voiceTest, .controls, .twoKeyClick, .complete,
            ]
            if settings.onboardingXiaomiRemoteModel == nil, stepsRequiringModel.contains(step) {
                settings.setOnboardingStep(.remoteAvailability)
                return
            }
        }
        if settings.onboardingControlSource == .chromecastRemote {
            selectControlSource(.unselected)
            settings.setOnboardingStep(.remoteAvailability)
            return
        }
        if settings.onboardingControlSource == .siriRemote,
           !availableControlSources.contains(.siriRemote) {
            selectControlSource(.unselected)
            settings.setOnboardingStep(.remoteAvailability)
            return
        }
        switch step {
        case .voiceTool:
            // The current flow always uses the documented Fn-based path. Keep
            // legacy learn-current state readable, but do not expose or resume
            // that obsolete capture UI in a normal onboarding run.
            if settings.onboardingVoiceBindingPreference != .documentedDefault {
                settings.setOnboardingVoiceBindingPreference(.documentedDefault)
            }
            settings.prepareOnboardingVoiceToolSelectionIfNeeded()
            refreshVoiceToolAvailability()
            refreshSystemFunctionKeyUsage()
            refreshInputSourceState()
            model.applyAutomaticInputSourceSwitchDefaultIfNeeded(
                currentInputSourceID: currentInputSourceID,
                availableInputSourceIDs: Set(availableInputSources.map(\.id))
            )
            if settings.onboardingVoiceTool != .other {
                isInputSourceListExpanded = false
            }
        case .remoteAvailability:
            if settings.onboardingControlSource == .siriRemote,
               settings.onboardingAppleRemoteGeneration == nil {
                let generation: OnboardingAppleRemoteGeneration =
                    settings.selectedRemoteProfile?.model == .appleSiriRemoteA2540
                    ? .generation6
                    : .generation7
                settings.setOnboardingAppleRemoteGeneration(generation)
            }
            routeConnectedPhysicalRemoteIfNeeded()
        case .remote:
            observedRemoteButtons.removeAll()
            pendingRemoteButtons.removeAll()
            pendingRemoteButtonProfileID = nil
            remoteInputDiagnostic = remoteInputDiagnosticOverride ?? FirstUseRemoteInputDiagnostic()
            requestedRemoteConnectionRecovery = false
            secureInputWaitStartedAtUptime = nil
            prepareSelectedControlConnection()
        case .audio:
            model.refreshAudioDevices()
            if audioOutputSelected {
                model.prepareOnboardingAudioOutput(reason: "onboarding_audio_entered")
            }
        case .voiceTest:
            refreshSelectedVoiceToolRuntimeState()
            refreshInputSourceState()
            ensureSelectedVoiceToolRunning()
            // 退出 App 或强制结束后，试用快照会被还原并清掉 staged Binding；
            // 回到语音测试页时必须重新暂存，否则真实测试通过后没有 Binding 可提交。
            if settings.stagedVoiceToolBinding == nil || !sayAllVoiceKeyConfigurationReady {
                stageCurrentDocumentedPairingPlanIfPossible()
            }
            resetVoiceTestForRetry()
        case .controls:
            testedControlButtons.removeAll()
            secureInputWaitStartedAtUptime = nil
        case .twoKeyClick:
            resetTwoKeyClickTrial()
            registerTwoKeyClickTrialProbeActions()
            secureInputWaitStartedAtUptime = nil
        case .complete:
            secureInputActive = nil
            secureInputWaitStartedAtUptime = nil
            lastLoggedSecureInputState = nil
            prepareSelectedControlConnection()
            model.refreshAudioDevices()
        default:
            secureInputActive = nil
            secureInputWaitStartedAtUptime = nil
            lastLoggedSecureInputState = nil
            break
        }
        settings.recordFirstUseEvent(.entered, step: step)
        lastRecordedFailure = nil
        DispatchQueue.main.async {
            recordFailureTransition(failureReason)
        }
    }

    private func recordFailureTransition(_ failure: FirstUseFailureReason?) {
        if settings.onboardingStep == .voiceTest {
            guard failure != lastRecordedFailure else { return }
            if failure == .voiceAuthorizationRequired || failure == .voiceComponentMissing {
                settings.recordFirstUseEvent(.blocked, step: .voiceTest, failureReason: failure)
            }
            if failure == .voiceComponentMissing {
                model.logSiriRemoteComponentState(
                    trigger: "onboarding_voice_test",
                    force: true
                )
            }
            // 清除等待标志只表示用户已重试；音频 ready 和真实语音结果由各自链路记录。
            lastRecordedFailure = failure
            return
        }
        if let failure {
            guard failure != lastRecordedFailure else { return }
            if let previousFailure = lastRecordedFailure {
                settings.recordFirstUseEvent(
                    .recovered,
                    step: settings.onboardingStep,
                    failureReason: previousFailure
                )
            }
            settings.recordFirstUseEvent(.blocked, step: settings.onboardingStep, failureReason: failure)
        } else if let previousFailure = lastRecordedFailure {
            settings.recordFirstUseEvent(
                .recovered,
                step: settings.onboardingStep,
                failureReason: previousFailure
            )
            settings.recordFirstUseEvent(.passed, step: settings.onboardingStep)
        }
        lastRecordedFailure = failure
    }

    private func performRecovery(for failure: FirstUseFailureReason) {
        settings.recordFirstUseEvent(
            .retry,
            step: settings.onboardingStep,
            failureReason: failure
        )
        if settings.onboardingControlSource == .siriRemote {
            switch failure {
            case .voiceSessionNotStarted, .voiceAuthorizationRequired,
                 .voiceNoSamples, .voiceAudioDeliveryFailed:
                model.enableSiriRemoteForOnboarding()
            default:
                break
            }
        }
        switch failure {
        case .voiceComponentMissing:
            model.installSiriRemoteComponentForOnboarding()
            resetVoiceTestForRetry()
        case .bluetoothPermissionDenied:
            requestBluetoothPermission()
        case .inputMonitoringPermissionDenied:
            requestInputMonitoringPermission()
        case .accessibilityPermissionDenied:
            requestAccessibilityPermission()
        case .remoteNotFound:
            restartSelectedControlConnection()
        case .remoteButtonNotReady, .controlsNotConfirmed:
            if settings.onboardingControlMethod == .physicalRemote {
                model.applyHIDSettings()
            } else {
                prepareSelectedControlConnection()
            }
        case .audioNoOutputDevice, .audioSelectedDeviceMissing:
            model.refreshAudioDevices()
        case .audioOutputNotReady:
            model.prepareOnboardingAudioOutput(reason: "onboarding_recovery")
        case .voiceSessionNotStarted,
             .voiceAuthorizationRequired,
             .voiceSessionNotEnded,
             .voiceManualInput,
             .voiceNoTranscript,
             .voiceInputTargetNotReady,
             .voiceInputTargetFocusLost,
             .voiceExternalToolNoCommit:
            resetVoiceTestForRetry()
        case .voiceNoSamples, .voiceAudioDeliveryFailed:
            model.applyAudioSettings(reason: "onboarding_voice_retry")
            resetVoiceTestForRetry()
        case .completeRuntimeRegressed:
            let recoveryStep = OnboardingCompletionRecoveryPolicy.recoveryStep(
                capabilityRecoveryStep: OnboardingFlowPolicy.recoveryStep(
                    from: .complete,
                    voiceTool: settings.onboardingVoiceTool,
                    remoteAvailability: settings.onboardingRemoteAvailability,
                    controlMethod: settings.onboardingControlMethod,
                    controlSource: settings.onboardingControlSource,
                    capabilities: capabilities,
                    hasSelectedAudioUID: !settings.selectedAudioDeviceUID.isEmpty
                ),
                voiceConfigurationReady: sayAllVoiceKeyConfigurationReady
            )
            guard let recoveryStep else { return }
            settings.setOnboardingStep(recoveryStep)
        }
    }

    private func restartSelectedControlConnection() {
        switch settings.onboardingControlSource {
        case .appleCompanion:
            model.disablePhoneRemoteConnection()
            model.enablePhoneRemoteConnection()
        case .webRemote:
            model.disableWebRemoteConnection()
            model.enableWebRemoteConnection()
        case .siriRemote:
            model.enableSiriRemoteForOnboarding()
            prepareSelectedControlConnection()
        case .xiaomiRemote, .chromecastRemote, .unselected:
            prepareSelectedControlConnection()
        }
    }

    private func resetVoiceTestForRetry() {
        voiceTranscriptDeadlineToken = UUID()
        voiceAttemptStartedAtUptime = nil
        voiceTranscriptWaitStartedAtUptime = nil
        activeFocusLossStartedAtUptime = nil
        voiceSessionStarted = false
        voiceSamplesReceived = false
        voiceSessionEnded = false
        lastVoiceTranscriptCandidate = ""
        manualTranscriptInputObserved = false
        transcript = ""
        voiceAttempt = FirstUseVoiceAttemptDiagnostic(
            attemptID: voiceAttempt.attemptID,
            phase: .idle,
            triggerPath: "none",
            triggerReady: false,
            editorMounted: transcriptEditorMounted,
            windowKeyAtStart: false,
            firstResponderAtStart: false,
            firstResponderAtEnd: false,
            focusLost: false,
            firstSampleLatencyMilliseconds: nil,
            sessionDurationMilliseconds: nil,
            transcriptWaitMilliseconds: nil,
            result: .none
        )
        lastRecordedFailure = nil
        requestTranscriptFocus()
    }

    private func requestTranscriptFocus() {
        guard settings.onboardingStep == .voiceTest else { return }
        transcriptFocusRequest &+= 1
    }

    private func updateTranscriptFocus(_ snapshot: OnboardingTranscriptFocusSnapshot) {
        let changed = transcriptEditorMounted != snapshot.editorMounted ||
            transcriptWindowKey != snapshot.windowKey ||
            transcriptFirstResponder != snapshot.firstResponder
        transcriptEditorMounted = snapshot.editorMounted
        transcriptWindowKey = snapshot.windowKey
        transcriptFirstResponder = snapshot.firstResponder
        if voiceAttempt.phase == .recording || voiceAttempt.phase == .awaitingTranscript {
            let now = ProcessInfo.processInfo.systemUptime
            let targetReady = snapshot.editorMounted && snapshot.windowKey && snapshot.firstResponder
            if !targetReady {
                voiceAttempt.focusLost = true
                voiceAttempt.focusEditorUnmounted = voiceAttempt.focusEditorUnmounted || !snapshot.editorMounted
                voiceAttempt.focusWindowNotKey = voiceAttempt.focusWindowNotKey || !snapshot.windowKey
                voiceAttempt.focusFirstResponderChanged =
                    voiceAttempt.focusFirstResponderChanged || !snapshot.firstResponder
                if activeFocusLossStartedAtUptime == nil {
                    activeFocusLossStartedAtUptime = now
                    voiceAttempt.focusLossCount += 1
                    if voiceAttempt.firstFocusLossLatencyMilliseconds == nil,
                       let voiceAttemptStartedAtUptime {
                        voiceAttempt.firstFocusLossLatencyMilliseconds = max(
                            0,
                            Int((now - voiceAttemptStartedAtUptime) * 1_000)
                        )
                    }
                }
            } else if let lossStartedAt = activeFocusLossStartedAtUptime {
                voiceAttempt.totalFocusLossMilliseconds += max(
                    0,
                    Int((now - lossStartedAt) * 1_000)
                )
                activeFocusLossStartedAtUptime = nil
                voiceAttempt.focusRecovered = true
            }
            voiceAttempt.editorMounted = snapshot.editorMounted
        }
        if changed {
            AppLogger.shared.write(
                "ONBOARDING TRANSCRIPT_TARGET attempt=\(voiceAttempt.attemptID) " +
                    "phase=\(voiceAttempt.phase.rawValue) mounted=\(snapshot.editorMounted) " +
                    "window_key=\(snapshot.windowKey) first_responder=\(snapshot.firstResponder) " +
                    "ready=\(snapshot.editorMounted && snapshot.windowKey && snapshot.firstResponder) " +
                    "loss_count=\(voiceAttempt.focusLossCount)"
            )
        }
    }

    private func beginVoiceAttempt(triggerPath: String) {
        voiceTranscriptDeadlineToken = UUID()
        voiceAttemptStartedAtUptime = ProcessInfo.processInfo.systemUptime
        voiceTranscriptWaitStartedAtUptime = nil
        activeFocusLossStartedAtUptime = nil
        voiceSessionStarted = true
        voiceSamplesReceived = false
        voiceSessionEnded = false
        lastVoiceTranscriptCandidate = ""
        manualTranscriptInputObserved = false
        transcript = ""

        let targetReady = transcriptEditorMounted && transcriptWindowKey && transcriptFirstResponder
        voiceAttempt = FirstUseVoiceAttemptDiagnostic(
            attemptID: voiceAttempt.attemptID + 1,
            phase: .recording,
            triggerPath: triggerPath,
            triggerReady: targetReady,
            editorMounted: transcriptEditorMounted,
            windowKeyAtStart: transcriptWindowKey,
            firstResponderAtStart: transcriptFirstResponder,
            firstResponderAtEnd: false,
            focusLost: false,
            firstSampleLatencyMilliseconds: nil,
            sessionDurationMilliseconds: nil,
            transcriptWaitMilliseconds: nil,
            externalToolVoiceKeyUserConfirmed: externalToolVoiceKeyConfirmed,
            externalToolExpectedVoiceKey: externalToolExpectedVoiceKeyDiagnosticValue,
            externalToolGlobalVoiceApplicable: externalToolGlobalVoiceConfirmationRequired,
            externalToolGlobalVoiceUserConfirmed: !externalToolGlobalVoiceConfirmationRequired ||
                externalToolGlobalVoiceConfirmed,
            externalToolMicrophoneUserConfirmed: externalToolMicrophoneConfirmed,
            audioDelivery: model.voiceAudioDeliveryDiagnosticSnapshot(),
            result: .none
        )
        lastRecordedFailure = nil
        if !targetReady {
            requestTranscriptFocus()
        }
        AppLogger.shared.write(
            "ONBOARDING VOICE_ATTEMPT started attempt=\(voiceAttempt.attemptID) " +
                "trigger_path=\(triggerPath) trigger_ready=\(targetReady) " +
                "editor_mounted=\(transcriptEditorMounted) window_key=\(transcriptWindowKey) " +
                "first_responder=\(transcriptFirstResponder) " +
                "external_microphone_observable=false " +
                "external_microphone_user_confirmed=\(externalToolMicrophoneConfirmed) " +
                "audio_generation=\(voiceAttempt.audioDelivery.generation) " +
                "audio_selected=\(voiceAttempt.audioDelivery.outputAtStart.selectedDeviceKind.rawValue) " +
                "audio_actual=\(voiceAttempt.audioDelivery.outputAtStart.actualDeviceKind.rawValue) " +
                "audio_bound=\(voiceAttempt.audioDelivery.outputAtStart.boundToSelectedDevice.map(String.init) ?? "unknown")"
        )
    }

    private func endVoiceAttempt() {
        guard voiceAttempt.phase == .recording else { return }
        voiceSessionEnded = true
        voiceAttempt.phase = .awaitingTranscript
        let attemptID = voiceAttempt.attemptID
        let transcriptCandidate = lastVoiceTranscriptCandidate
        transcriptCommitRequest &+= 1
        scheduleTranscriptRecovery(
            attemptID: attemptID,
            candidate: transcriptCandidate
        )
        let targetReadyAtEnd = transcriptEditorMounted && transcriptWindowKey && transcriptFirstResponder
        voiceAttempt.firstResponderAtEnd = targetReadyAtEnd
        voiceAttempt.focusReadyAtEnd = targetReadyAtEnd
        voiceAttempt.audioDelivery = model.voiceAudioDeliveryDiagnosticSnapshot()
        if let voiceAttemptStartedAtUptime {
            voiceAttempt.sessionDurationMilliseconds = elapsedMilliseconds(
                sinceUptime: voiceAttemptStartedAtUptime
            )
        }
        voiceTranscriptWaitStartedAtUptime = ProcessInfo.processInfo.systemUptime

        let result = FirstUseVoiceAttemptPolicy.terminalResultAfterSession(
            manualInputObserved: manualTranscriptInputObserved,
            samplesReceived: voiceSamplesReceived,
            transcriptionAppeared: transcriptionAppeared,
            triggerReady: voiceAttempt.triggerReady,
            focusReadyAtDeadline: targetReadyAtEnd,
            audioDeliveryResult: voiceAttempt.audioDelivery.result,
            finalObservation: false
        )
        if result == .manualInput || result == .noSamples ||
            result == .audioDeliveryFailed || result == .passed {
            finishVoiceAttempt(result: result)
        } else {
            // 文字可能先于松键出现；音频仍在排空时也要继续观察，排空完成后立即通过。
            scheduleVoiceCompletionEvaluation(attemptID: voiceAttempt.attemptID)
            scheduleVoiceTranscriptDeadline(attemptID: voiceAttempt.attemptID)
        }
    }

    private func scheduleTranscriptRecovery(attemptID: Int, candidate: String) {
        guard !candidate.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        for delay in [0.05, 0.2, 0.5] {
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) {
                guard settings.onboardingStep == .voiceTest,
                      voiceAttempt.attemptID == attemptID,
                      voiceSessionEnded,
                      !manualTranscriptInputObserved,
                      transcript.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                    return
                }
                transcript = candidate
                AppLogger.shared.write(
                    "ONBOARDING TRANSCRIPT restored_after_voice_release=true source=voice_candidate"
                )
            }
        }
    }

    private func scheduleVoiceCompletionEvaluation(attemptID: Int) {
        for delay in [0.05, 0.2, 0.5] {
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) {
                guard settings.onboardingStep == .voiceTest,
                      voiceAttempt.attemptID == attemptID,
                      voiceAttempt.phase == .awaitingTranscript,
                      voiceSessionEnded,
                      !manualTranscriptInputObserved,
                      transcriptionAppeared else {
                    return
                }
                refreshVoiceAttemptObservableState(atDeadline: false)
                if voiceAttempt.audioDelivery.result == .deliveredToSelectedDevice {
                    finishVoiceAttempt(result: .passed)
                }
            }
        }
    }

    private func scheduleVoiceTranscriptDeadline(attemptID: Int) {
        let token = UUID()
        voiceTranscriptDeadlineToken = token
        DispatchQueue.main.asyncAfter(deadline: .now() + FirstUseVoiceAttemptPolicy.transcriptDeadlineSeconds) {
            guard settings.onboardingStep == .voiceTest,
                  voiceTranscriptDeadlineToken == token,
                  voiceAttempt.attemptID == attemptID,
                  voiceAttempt.phase == .awaitingTranscript else { return }
            refreshVoiceAttemptObservableState(atDeadline: true)
            let result = FirstUseVoiceAttemptPolicy.terminalResultAfterSession(
                manualInputObserved: manualTranscriptInputObserved,
                samplesReceived: voiceSamplesReceived,
                transcriptionAppeared: transcriptionAppeared,
                triggerReady: voiceAttempt.triggerReady,
                focusReadyAtDeadline: voiceAttempt.focusReadyAtDeadline == true,
                audioDeliveryResult: voiceAttempt.audioDelivery.result,
                finalObservation: true
            )
            finishVoiceAttempt(result: result)
        }
    }

    private func finishVoiceAttempt(result: FirstUseVoiceAttemptResult) {
        guard voiceAttempt.phase == .awaitingTranscript else { return }
        voiceTranscriptDeadlineToken = UUID()
        refreshVoiceAttemptObservableState(atDeadline: false)
        if let voiceTranscriptWaitStartedAtUptime {
            voiceAttempt.transcriptWaitMilliseconds = elapsedMilliseconds(
                sinceUptime: voiceTranscriptWaitStartedAtUptime
            )
        }
        voiceAttempt.result = result
        voiceAttempt.phase = result == .passed ? .passed : .failed
        let failure = result.failureReason
        settings.recordFirstUseEvent(
            result == .passed ? .passed : .blocked,
            step: .voiceTest,
            failureReason: failure,
            voiceAttemptID: voiceAttempt.attemptID,
            voiceResult: result
        )
        lastRecordedFailure = failure
        let delivery = voiceAttempt.audioDelivery
        let totalElapsedMilliseconds = (voiceAttempt.sessionDurationMilliseconds ?? 0) +
            (voiceAttempt.transcriptWaitMilliseconds ?? 0)
        let publicEvent = PublicDiagnosticEvent(
            operationID: "onboarding_voice_\(voiceAttempt.attemptID)",
            component: "onboarding",
            action: "voice_test",
            phase: "completed",
            result: result == .passed ? "passed" : "failed",
            reason: result.rawValue,
            elapsedMS: totalElapsedMilliseconds,
            receivedSamples: delivery.receivedSamples,
            scheduledSamples: delivery.scheduledSamples,
            playedSamples: delivery.playedSamples,
            interruptedSamples: delivery.interruptedSamples,
            pendingSamples: delivery.outputAtObservation.pendingSamples,
            failureCount: delivery.enqueueFailures,
            source: "onboarding",
            audioDeviceKind: AppEnvironmentSnapshot.audioDeviceKind(
                for: settings.selectedAudioDeviceUID
            ),
            voiceTool: settings.onboardingVoiceTool.rawValue
        )
        if let publicEvent, publicEvent.isApprovedForUpload {
            AppLogger.shared.record(publicEvent)
        }
        AppLogger.shared.write(
            "ONBOARDING VOICE_ATTEMPT terminal attempt=\(voiceAttempt.attemptID) " +
                "result=\(result.rawValue) observed_failure=\(result.observedFailure) " +
                "probable_cause=\(voiceAttempt.probableCause) " +
                "probable_cause_confirmed=\(voiceAttempt.probableCauseConfirmed) " +
                "boundary=\(result.diagnosticBoundary) " +
                "audio_generation=\(voiceAttempt.audioDelivery.generation) " +
                "audio_route=\(voiceAttempt.audioDelivery.route.rawValue) " +
                "audio_result=\(voiceAttempt.audioDelivery.result.rawValue) " +
                "audio_selected=\(voiceAttempt.audioDelivery.outputAtStart.selectedDeviceKind.rawValue) " +
                "audio_actual_start=\(voiceAttempt.audioDelivery.outputAtStart.actualDeviceKind.rawValue) " +
                "audio_bound_start=\(voiceAttempt.audioDelivery.outputAtStart.boundToSelectedDevice.map(String.init) ?? "unknown") " +
                "audio_actual_observation=\(voiceAttempt.audioDelivery.outputAtObservation.actualDeviceKind.rawValue) " +
                "audio_bound_observation=\(voiceAttempt.audioDelivery.outputAtObservation.boundToSelectedDevice.map(String.init) ?? "unknown") " +
                "audio_received_samples=\(voiceAttempt.audioDelivery.receivedSamples) " +
                "audio_scheduled_samples=\(voiceAttempt.audioDelivery.scheduledSamples) " +
                "audio_played_samples=\(voiceAttempt.audioDelivery.playedSamples) " +
                "audio_interrupted_samples=\(voiceAttempt.audioDelivery.interruptedSamples) " +
                "audio_pending_samples=\(voiceAttempt.audioDelivery.outputAtObservation.pendingSamples) " +
                "audio_enqueue_failures=\(voiceAttempt.audioDelivery.enqueueFailures) " +
                "focus_loss_count=\(voiceAttempt.focusLossCount) " +
                "focus_editor_unmounted=\(voiceAttempt.focusEditorUnmounted) " +
                "focus_window_not_key=\(voiceAttempt.focusWindowNotKey) " +
                "focus_first_responder_changed=\(voiceAttempt.focusFirstResponderChanged) " +
                "focus_recovered=\(voiceAttempt.focusRecovered) " +
                "focus_ready_at_end=\(voiceAttempt.focusReadyAtEnd) " +
                "focus_ready_at_deadline=\(voiceAttempt.focusReadyAtDeadline.map(String.init) ?? "unknown") " +
                "focus_total_loss_ms=\(voiceAttempt.totalFocusLossMilliseconds) " +
                "external_voice_key_observable=false " +
                "external_voice_key_user_confirmed=\(voiceAttempt.externalToolVoiceKeyUserConfirmed) " +
                "external_expected_voice_key=\(voiceAttempt.externalToolExpectedVoiceKey) " +
                "external_global_voice_observable=false " +
                "external_global_voice_applicable=\(voiceAttempt.externalToolGlobalVoiceApplicable) " +
                "external_global_voice_user_confirmed=\(voiceAttempt.externalToolGlobalVoiceUserConfirmed) " +
                "external_microphone_observable=false " +
                "external_microphone_user_confirmed=\(voiceAttempt.externalToolMicrophoneUserConfirmed) " +
                "external_next_checks=trigger_matches_binding,global_voice_enabled_if_required," +
                "microphone_matches_selected_device " +
                "first_sample_latency_ms=\(voiceAttempt.firstSampleLatencyMilliseconds.map(String.init) ?? "unavailable") " +
                "session_duration_ms=\(voiceAttempt.sessionDurationMilliseconds.map(String.init) ?? "unavailable") " +
                "session_under_1s=\((voiceAttempt.sessionDurationMilliseconds ?? 1_000) < 1_000) " +
                "transcript_wait_ms=\(voiceAttempt.transcriptWaitMilliseconds.map(String.init) ?? "unavailable")"
        )
    }

    private func refreshVoiceAttemptObservableState(atDeadline: Bool) {
        voiceAttempt.audioDelivery = model.voiceAudioDeliveryDiagnosticSnapshot()
        let targetReady = transcriptEditorMounted && transcriptWindowKey && transcriptFirstResponder
        if atDeadline {
            voiceAttempt.focusReadyAtDeadline = targetReady
        }
        if let lossStartedAt = activeFocusLossStartedAtUptime {
            let now = ProcessInfo.processInfo.systemUptime
            voiceAttempt.totalFocusLossMilliseconds += max(
                0,
                Int((now - lossStartedAt) * 1_000)
            )
            activeFocusLossStartedAtUptime = targetReady ? nil : now
            voiceAttempt.focusRecovered = voiceAttempt.focusRecovered || targetReady
        }
    }

    private func resetExternalToolMicrophoneConfirmation(reason: String) {
        guard externalToolMicrophoneConfirmed else { return }
        externalToolMicrophoneConfirmed = false
        AppLogger.shared.write(
            "ONBOARDING EXTERNAL_MICROPHONE_CONFIRMATION reset reason=\(reason)"
        )
    }

    private func resetExternalToolVoiceKeyConfirmation(reason: String) {
        guard externalToolVoiceKeyConfirmed else { return }
        externalToolVoiceKeyConfirmed = false
        AppLogger.shared.write(
            "ONBOARDING EXTERNAL_VOICE_KEY_CONFIRMATION reset reason=\(reason)"
        )
    }

    private func resetExternalToolGlobalVoiceConfirmation(reason: String) {
        guard externalToolGlobalVoiceConfirmed else { return }
        externalToolGlobalVoiceConfirmed = false
        AppLogger.shared.write(
            "ONBOARDING EXTERNAL_GLOBAL_VOICE_CONFIRMATION reset reason=\(reason)"
        )
    }

    private func elapsedMilliseconds(sinceUptime uptime: TimeInterval) -> Int {
        max(0, Int((ProcessInfo.processInfo.systemUptime - uptime) * 1_000))
    }

    private func copyDiagnosticSummary() {
        guard interactionProbe == nil else { return }
        var diagnosticVoiceAttempt = voiceAttempt
        diagnosticVoiceAttempt.audioDelivery = model.voiceAudioDeliveryDiagnosticSnapshot()
        let snapshot = FirstUseDiagnosticSnapshot(
            appVersion: Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "unknown",
            appBuild: Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "unknown",
            systemMajorVersion: ProcessInfo.processInfo.operatingSystemVersion.majorVersion,
            architecture: FirstUseDiagnosticSnapshot.architecture,
            voiceTool: settings.onboardingVoiceTool,
            voiceKeyMode: settings.voiceKeyMode,
            voiceFnTapModeEnabled: settings.voiceFnTapModeEnabled,
            context: diagnosticContext,
            voiceAttempt: diagnosticVoiceAttempt,
            bluetoothStatus: model.connectionStatus.key,
            buttonStatus: model.hidStatus.key,
            audioStatus: model.audioStatus.key,
            events: settings.firstUseEvents,
            appLanguage: localization.locale.identifier,
            controlSource: settings.onboardingControlSource,
            siriRemoteComponent: model.siriRemoteComponentDiagnosticState,
            voiceBinding: settings.stagedVoiceToolBinding ?? settings.verifiedVoiceToolBinding
        )
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(snapshot.redactedText, forType: .string)
        AppLogger.shared.write(
            "ONBOARDING DIAGNOSTICS copied step=\(settings.onboardingStep.rawValue) " +
                "failure=\(failureReason?.rawValue ?? "none") " +
                "siri_remote_component_installed=\(model.siriRemoteComponentDiagnosticState.isInstalled)"
        )
        AppLogger.shared.writeDiagnosticSummary(
            snapshot.redactedText,
            event: "ONBOARDING DIAGNOSTICS"
        )
    }

    private func recoverRemoteConnectionIfNeeded() {
        guard settings.onboardingControlMethod == .physicalRemote else { return }
        guard OnboardingFlowPolicy.shouldRequestRemoteReconnect(
            remoteConnected: model.isConnected,
            remoteButtonObserved: !observedRemoteButtons.isEmpty,
            recoveryRequested: requestedRemoteConnectionRecovery
        ) else { return }
        requestedRemoteConnectionRecovery = true
        model.reconnect()
    }

    private func recordRemoteVoiceButtonPress() {
        remoteInputDiagnostic.recordVoiceButtonPress()
        AppLogger.shared.write(
            "ONBOARDING REMOTE_INPUT observed=voice " +
                "source=\(model.activeVoiceSource?.rawValue ?? "unknown") " +
                "voice_count=\(remoteInputDiagnostic.voiceButtonPressCount) " +
                "control_count=\(remoteInputDiagnostic.controlButtonObservationCount) " +
                "last_input=\(remoteInputDiagnostic.lastInputKind.rawValue)"
        )
    }

    private func recordRemoteControlButtons(_ buttons: Set<RemoteButton>, source: String) {
        let newlyObserved = buttons.subtracting(observedRemoteButtons)
        guard !newlyObserved.isEmpty else { return }
        observedRemoteButtons.formUnion(newlyObserved)
        for _ in newlyObserved {
            remoteInputDiagnostic.recordControlButtonObservation()
        }
        AppLogger.shared.write(
            "ONBOARDING REMOTE_INPUT observed=control source=\(source) " +
                "new_count=\(newlyObserved.count) " +
                "voice_count=\(remoteInputDiagnostic.voiceButtonPressCount) " +
                "control_count=\(remoteInputDiagnostic.controlButtonObservationCount) " +
                "last_input=\(remoteInputDiagnostic.lastInputKind.rawValue)"
        )
    }

    private func handleXiaomiRemoteButton(_ button: RemoteButton) {
        guard let selectedModel = settings.onboardingXiaomiRemoteModel else { return }
        let profileID = model.lastRemoteButtonPressProfileID
        let profileModel = profileID.flatMap { profileID in
            settings.remoteDeviceProfiles.first { $0.id == profileID }?.model
        }
        let disposition = OnboardingXiaomiEventPolicy.disposition(
            profileModel: profileModel,
            selectedModel: selectedModel,
            controlSource: settings.onboardingControlSource
        )
        switch disposition {
        case .accept:
            let primaryProfileID = model.profileID(forXiaomiModel: selectedModel)
            guard OnboardingXiaomiEventPolicy.acceptsConfirmedButton(
                pressedProfileID: profileID,
                primaryProfileID: primaryProfileID,
                controlSource: settings.onboardingControlSource
            ) else { return }
            if settings.onboardingControlSource == .xiaomiRemote,
               profileID != primaryProfileID {
                AppLogger.shared.write(
                    "ONBOARDING REMOTE_INPUT accepted=same_model_secondary_profile"
                )
            }
            recordConfirmedXiaomiRemoteButton(button)
        case .pendingIdentity:
            if pendingRemoteButtonProfileID != profileID {
                pendingRemoteButtons.removeAll()
            }
            pendingRemoteButtonProfileID = profileID
            pendingRemoteButtons.insert(button)
            AppLogger.shared.write(
                "ONBOARDING REMOTE_INPUT observed=pending_identity " +
                    "control_count=\(pendingRemoteButtons.count)"
            )
            model.recoverOnboardingXiaomiModelIdentity(for: profileID)
        case .rejectOtherModel:
            AppLogger.shared.write(
                "ONBOARDING REMOTE_INPUT ignored=profile_mismatch"
            )
        }
    }

    private func recordConfirmedXiaomiRemoteButton(_ button: RemoteButton) {
        handleOnboardingConfirmedButton(button, source: "physical_remote")
    }

    private func handleOnboardingConfirmedButton(_ button: RemoteButton, source: String) {
        if button == .ok {
            handleOnboardingOKButton(source: source)
            return
        }
        switch settings.onboardingStep {
        case .remote:
            recordRemoteControlButtons(Set([button]), source: source)
            recoverRemoteConnectionIfNeeded()
        case .controls:
            testedControlButtons.insert(button)
        case .twoKeyClick:
            handleTwoKeyClickTrialButton(button)
        default:
            break
        }
    }

    private func handleOnboardingOKButton(source: String) {
        guard !isCommunityHelpPresented, !isMembershipPresented else { return }
        let alreadySatisfied: Bool
        switch settings.onboardingStep {
        case .remote:
            alreadySatisfied = observedRemoteButtons.contains(.ok)
        case .controls:
            alreadySatisfied = testedControlButtons.contains(.ok)
        default:
            alreadySatisfied = false
        }
        let action = OnboardingOKKeyPolicy.action(
            for: settings.onboardingStep,
            okTaskAlreadySatisfied: alreadySatisfied,
            canContinue: canContinue,
            trialSucceeded: twoKeyClickTrialState.isSuccess
        )
        switch action {
        case .recordRemoteButtonThenStop:
            recordRemoteControlButtons(Set([.ok]), source: source)
            recoverRemoteConnectionIfNeeded()
        case .recordRemoteButtonThenContinue:
            recordRemoteControlButtons(Set([.ok]), source: source)
            recoverRemoteConnectionIfNeeded()
            continueFlow()
        case .recordTestedControlThenStop:
            testedControlButtons.insert(.ok)
        case .recordTestedControlThenContinue:
            testedControlButtons.insert(.ok)
            continueFlow()
        case .trialKey:
            handleTwoKeyClickTrialButton(.ok)
        case .continueFlow:
            continueFlow()
        case .ignore:
            break
        }
    }

    private func handleTwoKeyClickTrialButton(_ button: RemoteButton) {
        guard settings.onboardingStep == .twoKeyClick,
              let symbol = TwoKeyClickTrial.symbol(for: button) else { return }
        let nextState = TwoKeyClickTrial.apply(symbol: symbol, to: twoKeyClickTrialState)
        guard nextState != twoKeyClickTrialState else { return }
        twoKeyClickTrialState = nextState
        if case let .success(index) = nextState {
            AppLogger.shared.write(
                "ONBOARDING TWO KEY CLICK phase=trial result=success target=\(index)"
            )
        }
    }

    private func resetTwoKeyClickTrial() {
        twoKeyClickTrialState = .idle
    }

    private func registerTwoKeyClickTrialProbeActions() {
        guard let interactionProbe else { return }
        for entry in TwoKeyClickTrial.keySymbols {
            interactionProbe.registerAction("two-key-click-trial.\(entry.button.rawValue)") {
                if entry.button == .ok {
                    handleOnboardingConfirmedButton(.ok, source: "probe")
                } else {
                    handleTwoKeyClickTrialButton(entry.button)
                }
            }
        }
    }

    private func reconcilePendingRemoteButtons() {
        guard !pendingRemoteButtons.isEmpty,
              let selectedModel = settings.onboardingXiaomiRemoteModel,
              let profileID = pendingRemoteButtonProfileID
        else { return }
        let profileModel = settings.remoteDeviceProfiles.first { $0.id == profileID }?.model
        let disposition = OnboardingXiaomiEventPolicy.disposition(
            profileModel: profileModel,
            selectedModel: selectedModel,
            controlSource: settings.onboardingControlSource
        )
        switch disposition {
        case .accept:
            let confirmed = pendingRemoteButtons
            pendingRemoteButtons.removeAll()
            pendingRemoteButtonProfileID = nil
            recordedPendingButtonsIntoGate(confirmed)
        case .rejectOtherModel:
            pendingRemoteButtons.removeAll()
            pendingRemoteButtonProfileID = nil
            AppLogger.shared.write(
                "ONBOARDING REMOTE_INPUT pending=discarded reason=profile_mismatch"
            )
        case .pendingIdentity:
            model.recoverOnboardingXiaomiModelIdentity(for: pendingRemoteButtonProfileID)
        }
    }

    private func recordedPendingButtonsIntoGate(_ buttons: Set<RemoteButton>) {
        for button in buttons.sorted(by: { $0.rawValue < $1.rawValue }) {
            handleOnboardingConfirmedButton(button, source: "physical_remote")
        }
    }

    private func prepareSelectedControlConnection() {
        switch settings.onboardingControlSource {
        case .xiaomiRemote:
            prepareSelectedXiaomiRemoteConnection()
        case .siriRemote:
            model.applyHIDSettings()
        case .chromecastRemote:
            #if SAYALL_CHROMECAST_ENABLED
            model.applyChromecastSettings()
            model.reconnectChromecast()
            #endif
        case .appleCompanion:
            model.enablePhoneRemoteConnection()
        case .webRemote:
            if !model.webRemoteState.isEnabled {
                model.enableWebRemoteConnection()
            }
        case .unselected:
            break
        }
    }

    private func prepareSelectedXiaomiRemoteConnection() {
        guard let selectedModel = settings.onboardingXiaomiRemoteModel else {
            model.findRemoteDevices()
            model.applyHIDSettings()
            return
        }
        if let profileID = model.profileID(forXiaomiModel: selectedModel) {
            if settings.selectedRemoteProfileID != profileID {
                model.selectRemoteProfile(profileID)
            }
            if !model.isRemoteConnected(profileID) {
                model.connectRemoteProfile(profileID)
            }
            AppLogger.shared.write(
                "ONBOARDING XIAOMI_CONNECT model=\(selectedModel.rawValue) " +
                    "result=profile_found"
            )
        } else {
            AppLogger.shared.write(
                "ONBOARDING XIAOMI_CONNECT model=\(selectedModel.rawValue) " +
                    "result=discovery_started"
            )
            model.recoverOnboardingXiaomiModelIdentity(for: settings.selectedRemoteProfileID)
        }
        model.findRemoteDevices()
        model.applyHIDSettings()
    }

    private func routeConnectedPhysicalRemoteIfNeeded() {
        let suppressForUserBack = suppressConnectedPhysicalRemoteAutoRouteOnce
        suppressConnectedPhysicalRemoteAutoRouteOnce = false
        guard !suppressForUserBack,
              settings.onboardingStep == .remoteAvailability,
              settings.onboardingControlSource == .unselected,
              model.isOnboardingControlSourceConnected(.xiaomiRemote),
              let connectedModel = preferredConnectedXiaomiModel else { return }
        // Keep the control-device page visible so the user can see and confirm the
        // selected hardware; an existing connection only preselects the card.
        settings.setOnboardingXiaomiRemoteModel(connectedModel)
        selectControlSource(.xiaomiRemote)
        AppLogger.shared.write(
            "ONBOARDING CONTROL_SOURCE preselected=xiaomi_remote " +
                "model=\(connectedModel.rawValue) reason=connected_physical_remote"
        )
    }

    private var preferredConnectedXiaomiModel: OnboardingXiaomiRemoteModel? {
        let connected = model.connectedOnboardingXiaomiModels
        if let selectedModel = settings.selectedRemoteProfile?.model {
            switch selectedModel {
            case .rc001:
                if connected.contains(.rc001) { return .rc001 }
            case .rc003:
                if connected.contains(.rc003) { return .rc003 }
            default:
                break
            }
        }
        return OnboardingXiaomiRemoteModel.allCases.first { connected.contains($0) }
    }

    private func selectedControlAccepts(_ source: UsageEventSource) -> Bool {
        switch settings.onboardingControlMethod {
        case .iPhoneApp:
            return source == .nearbyPhone
        case .webRemote:
            return source == .webRemote
        case .physicalRemote, .unselected:
            return false
        }
    }

    private func selectedControlAcceptsVoice(_ source: UsageEventSource?) -> Bool {
        switch settings.onboardingControlSource {
        case .xiaomiRemote:
            guard source == .bluetoothRemote,
                  model.activePhysicalVoiceControlSource == .xiaomiRemote
            else { return false }
            let activeProfileID = model.activePhysicalVoiceProfileID
            let activeProfileModel = activeProfileID.flatMap { profileID in
                settings.remoteDeviceProfiles.first { $0.id == profileID }?.model
            }
            return OnboardingXiaomiEventPolicy.acceptsVoiceSessionProfile(
                activeProfileModel: activeProfileModel,
                selectedModel: settings.onboardingXiaomiRemoteModel,
                activeProfileID: activeProfileID
            )
        case .siriRemote, .chromecastRemote:
            return source == .bluetoothRemote &&
                (model.activePhysicalVoiceControlSource == settings.onboardingControlSource ||
                    selectedPhysicalRemoteProfileMatchesSource)
        case .appleCompanion:
            return source == .nearbyPhone
        case .webRemote:
            return source == .webRemote
        case .unselected:
            return false
        }
    }

    private var selectedPhysicalRemoteProfileMatchesSource: Bool {
        guard let profileModel = settings.selectedRemoteProfile?.model else { return false }
        switch settings.onboardingControlSource {
        case .xiaomiRemote:
            guard let selectedModel = settings.onboardingXiaomiRemoteModel else {
                return !profileModel.usesPrivateAdapter
            }
            return profileModel == selectedModel.model
        case .siriRemote:
            guard profileModel.isAppleSiriRemote else { return false }
            guard let generation = settings.onboardingAppleRemoteGeneration else { return true }
            return profileModel == generation.model
        case .chromecastRemote:
            return profileModel.isChromecastRemote
        case .appleCompanion, .webRemote, .unselected:
            return false
        }
    }

    private func continueFlow() {
        guard canContinue else { return }
        if settings.onboardingStep == .voiceTool {
            stageCurrentDocumentedPairingPlanIfPossible()
        }
        if settings.onboardingStep == .voiceTest {
            settings.verifyOnboardingVoiceBinding()
        }
        if settings.onboardingStep != .voiceTest {
            settings.recordFirstUseEvent(.passed, step: settings.onboardingStep)
        }
        if settings.onboardingStep == .remoteAvailability {
            settings.setOnboardingStep(.permissions)
            return
        }
        if settings.onboardingStep == .permissions {
            if settings.onboardingControlMethod == .physicalRemote {
                settings.customMappingEnabled = true
            }
        }
        if settings.onboardingStep == .twoKeyClick {
            settings.markTwoKeyClickOnboardingSeen()
        }
        if settings.onboardingStep == .complete {
            model.completeOnboarding()
            return
        }
        if let next = settings.onboardingStep.next {
            settings.setOnboardingStep(next)
        }
    }

    private var previousStep: OnboardingStep? {
        return settings.onboardingStep.previous
    }

    private func goBack(to previous: OnboardingStep) {
        AppLogger.shared.write(
            "ONBOARDING NAVIGATION from=\(settings.onboardingStep.rawValue) " +
                "to=\(previous.rawValue) reason=user_back"
        )
        if settings.stagedVoiceToolBinding != nil {
            settings.discardOnboardingVoiceTrial()
            model.applyHIDSettings()
        }
        settings.setOnboardingStep(previous)
    }

    private func closeOnboardingRerun() {
        guard settings.canCancelOnboardingRerun else { return }
        AppLogger.shared.write(
            "ONBOARDING NAVIGATION from=\(settings.onboardingStep.rawValue) " +
                "to=main_surface reason=user_close"
        )
        let audioDeviceBeforeClose = settings.selectedAudioDeviceUID
        model.endSiriRemoteOnboardingTrialIfNeeded()
        if settings.cancelOnboardingRerun() {
            model.updateOutputVolumePercent(settings.outputVolumePercent)
            if settings.selectedAudioDeviceUID != audioDeviceBeforeClose {
                model.endOnboardingAudioPreparation(reason: "onboarding_closed_audio_restore")
                model.applyAudioSettings(reason: "onboarding_closed_audio_restore")
            }
            model.resetAutomaticInputSourceSwitchFeedback()
            model.applyHIDSettings()
            applyRestoredChromecastSettingsIfNeeded()
        }
    }

    private func applyRestoredChromecastSettingsIfNeeded() {
        #if SAYALL_CHROMECAST_ENABLED
        model.applyChromecastSettings()
        #endif
    }

    private func applyChromecastModeIfNeeded(_ plan: OnboardingVoicePairingPlan) {
        guard plan.chromecastVoiceMode != nil else { return }
        #if SAYALL_CHROMECAST_ENABLED
        model.applyChromecastSettings()
        #endif
    }

    private func requestBluetoothPermission() {
        guard interactionProbe == nil else { return }
        if bluetoothAuthorization == .allowedAlways {
            openBluetoothPrivacySettings()
            return
        }

        model.reconnect()
        if bluetoothAuthorization == .denied || bluetoothAuthorization == .restricted {
            openBluetoothPrivacySettings()
        }
    }

    private func requestInputMonitoringPermission() {
        guard interactionProbe == nil else { return }
        model.requestInputMonitoringPermission(source: .onboarding)
    }

    private func requestAccessibilityPermission() {
        guard interactionProbe == nil else { return }
        model.requestAccessibilityPermission(source: .onboarding)
    }

    private func openBluetoothPrivacySettings() {
        guard let url = URL(
            string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Bluetooth"
        ) else { return }
        openOnboardingURL(url)
    }

    private func openBluetoothSettings() {
        guard let url = URL(string: "x-apple.systempreferences:com.apple.BluetoothSettings") else {
            return
        }
        openOnboardingURL(url)
    }

    private func openKeyboardSettings() {
        guard let url = URL(
            string: "x-apple.systempreferences:com.apple.Keyboard-Settings.extension"
        ) else { return }
        openOnboardingURL(url)
    }

    private func openOnboardingURL(_ url: URL) {
        if let interactionProbe {
            interactionProbe.recordOpenedURL(url)
        } else {
            NSWorkspace.shared.open(url)
        }
    }
}

private extension View {
    func onboardingFocusEffectDisabled() -> some View {
        modifier(OnboardingView.OnboardingFocusEffectDisabledModifier())
    }
}

struct OnboardingTranscriptFocusSnapshot: Equatable {
    let editorMounted: Bool
    let windowKey: Bool
    let firstResponder: Bool
}

final class OnboardingTranscriptTextView: NSTextView {
    var placeholder = "" {
        didSet {
            if placeholder != oldValue { needsDisplay = true }
        }
    }

    // 输入法组字时，编辑器中的文字可能先于 SwiftUI 绑定更新。
    var showsPlaceholder: Bool { string.isEmpty && !hasMarkedText() }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        guard showsPlaceholder else { return }
        let origin = textContainerOrigin
        let inset = origin.x + (textContainer?.lineFragmentPadding ?? 0)
        let rect = bounds.insetBy(dx: inset, dy: origin.y)
        (placeholder as NSString).draw(in: rect, withAttributes: [
            .font: font ?? NSFont.systemFont(ofSize: 15),
            .foregroundColor: NSColor.placeholderTextColor
        ])
    }
}

struct OnboardingTranscriptEditor: NSViewRepresentable {
    @Binding var text: String
    let placeholder: String
    let focusRequest: Int
    let isActive: Bool
    let commitRequest: Int
    let onTextStateChanged: (String) -> Void
    let onFocusStateChanged: (OnboardingTranscriptFocusSnapshot) -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(parent: self)
    }

    func makeNSView(context: Context) -> NSScrollView {
        let scrollView = OnboardingTranscriptScrollView()
        scrollView.borderType = .noBorder
        scrollView.drawsBackground = false
        scrollView.hasVerticalScroller = true
        scrollView.hasHorizontalScroller = false

        let textView = OnboardingTranscriptTextView(frame: .zero)
        textView.placeholder = placeholder
        textView.delegate = context.coordinator
        textView.drawsBackground = false
        textView.isRichText = false
        textView.allowsUndo = true
        textView.font = .systemFont(ofSize: 15)
        textView.textContainerInset = NSSize(width: 10, height: 10)
        textView.minSize = .zero
        textView.maxSize = NSSize(
            width: CGFloat.greatestFiniteMagnitude,
            height: CGFloat.greatestFiniteMagnitude
        )
        textView.isVerticallyResizable = true
        textView.isHorizontallyResizable = false
        textView.autoresizingMask = [.width]
        textView.textContainer?.widthTracksTextView = true
        textView.string = text
        scrollView.documentView = textView

        context.coordinator.attach(scrollView: scrollView, textView: textView)
        return scrollView
    }

    func updateNSView(_ scrollView: NSScrollView, context: Context) {
        (scrollView.documentView as? OnboardingTranscriptTextView)?.placeholder = placeholder
        context.coordinator.update(parent: self)
    }

    static func dismantleNSView(_ scrollView: NSScrollView, coordinator: Coordinator) {
        coordinator.detach()
    }

    final class Coordinator: NSObject, NSTextViewDelegate {
        private var parent: OnboardingTranscriptEditor
        private weak var scrollView: OnboardingTranscriptScrollView?
        private weak var textView: NSTextView?
        private var appliedFocusRequest: Int?
        private var appliedCommitRequest: Int?
        private var lastPublishedSnapshot: OnboardingTranscriptFocusSnapshot?

        init(parent: OnboardingTranscriptEditor) {
            self.parent = parent
            super.init()
            NotificationCenter.default.addObserver(
                self,
                selector: #selector(windowFocusChanged),
                name: NSWindow.didBecomeKeyNotification,
                object: nil
            )
            NotificationCenter.default.addObserver(
                self,
                selector: #selector(windowFocusChanged),
                name: NSWindow.didResignKeyNotification,
                object: nil
            )
        }

        deinit {
            NotificationCenter.default.removeObserver(self)
        }

        fileprivate func attach(scrollView: OnboardingTranscriptScrollView, textView: NSTextView) {
            self.scrollView = scrollView
            self.textView = textView
            scrollView.didMoveToWindowHandler = { [weak self] in
                self?.applyFocusRequestIfPossible()
                self?.publishFocusSnapshot()
            }
            applyFocusRequestIfPossible()
            publishFocusSnapshot()
        }

        func update(parent: OnboardingTranscriptEditor) {
            self.parent = parent
            if appliedCommitRequest != parent.commitRequest {
                appliedCommitRequest = parent.commitRequest
                commitMarkedTextIfNeeded()
            }
            if let textView,
               !textView.hasMarkedText(),
               textView.string != parent.text {
                textView.string = parent.text
            }
            applyFocusRequestIfPossible()
            publishFocusSnapshot()
        }

        func detach() {
            textView?.delegate = nil
            scrollView?.didMoveToWindowHandler = nil
            scrollView = nil
            textView = nil
        }

        func textDidChange(_ notification: Notification) {
            guard let textView else { return }
            let updatedText = textView.string
            parent.onTextStateChanged(updatedText)
            guard parent.text != updatedText else { return }
            parent.text = updatedText
        }

        func textDidBeginEditing(_ notification: Notification) {
            publishFocusSnapshot()
        }

        func textDidEndEditing(_ notification: Notification) {
            publishFocusSnapshot()
        }

        @objc private func windowFocusChanged(_ notification: Notification) {
            guard let window = notification.object as? NSWindow,
                  window === scrollView?.window else { return }
            applyFocusRequestIfPossible()
            publishFocusSnapshot()
        }

        private func applyFocusRequestIfPossible() {
            guard parent.isActive,
                  appliedFocusRequest != parent.focusRequest,
                  let textView,
                  let window = textView.window else { return }
            if window.makeFirstResponder(textView) {
                appliedFocusRequest = parent.focusRequest
            }
        }

        private func commitMarkedTextIfNeeded() {
            guard let textView, textView.hasMarkedText() else { return }
            textView.unmarkText()
            let committedText = textView.string
            parent.onTextStateChanged(committedText)
            if parent.text != committedText {
                parent.text = committedText
            }
            AppLogger.shared.write(
                "ONBOARDING TRANSCRIPT marked_text_commit=true"
            )
        }

        private func publishFocusSnapshot() {
            let snapshot = OnboardingTranscriptFocusSnapshot(
                editorMounted: textView?.window != nil,
                windowKey: textView?.window?.isKeyWindow == true,
                firstResponder: textView?.window?.firstResponder === textView
            )
            guard snapshot != lastPublishedSnapshot else { return }
            lastPublishedSnapshot = snapshot
            DispatchQueue.main.async { [weak self] in
                self?.parent.onFocusStateChanged(snapshot)
            }
        }
    }
}

private final class OnboardingTranscriptScrollView: NSScrollView {
    var didMoveToWindowHandler: (() -> Void)?

    override func layout() {
        super.layout()
        guard let textView = documentView as? NSTextView else { return }
        var frame = textView.frame
        let targetWidth = contentSize.width
        let targetHeight = max(frame.height, contentSize.height)
        guard frame.width != targetWidth || frame.height != targetHeight else { return }
        frame.size = NSSize(width: targetWidth, height: targetHeight)
        textView.frame = frame
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        didMoveToWindowHandler?()
    }
}

/// 在遥控器图的指定按键上同步呼吸。两个遥控器只在坐标、直径和内容尺寸上不同，
/// 视觉节奏共用一套实现，避免两套动画在交互页上出现速度或透明度差异。
/// 坐标是相对图片容器的归一化值，窗口放大或缩小时圆环随图片一起缩放。
private struct OnboardingHoldPulsePair: View {
    let points: [UnitPoint]
    let diameterRatio: CGFloat
    let minimumDiameter: CGFloat

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isPressed = false

    var body: some View {
        GeometryReader { proxy in
            let diameter = max(minimumDiameter, proxy.size.width * diameterRatio)
            ZStack {
                ForEach(Array(points.enumerated()), id: \.offset) { _, point in
                    indicator(at: point, diameter: diameter, in: proxy.size)
                }
            }
            .onAppear {
                guard !reduceMotion else { return }
                withAnimation(.easeInOut(duration: 0.9).repeatForever(autoreverses: true)) {
                    isPressed = true
                }
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    private func indicator(
        at point: UnitPoint,
        diameter: CGFloat,
        in size: CGSize
    ) -> some View {
        ZStack {
            Circle()
                .fill(Color.accentColor.opacity(isPressed ? 0.45 : 0.16))
            Circle()
                .stroke(
                    Color.accentColor.opacity(isPressed ? 0.95 : 0.5),
                    lineWidth: 2
                )
        }
        .frame(width: diameter, height: diameter)
        .scaleEffect(isPressed ? 1.06 : 0.98)
        .shadow(
            color: Color.accentColor.opacity(isPressed ? 0.55 : 0.18),
            radius: isPressed ? 6 : 2
        )
        .position(x: size.width * point.x, y: size.height * point.y)
    }
}

/// 小米遥控器首次配对时，在 Home 与 Menu 两颗实体键上同时呼吸，
/// 把左栏「同时长按」的文字变成遥控器上可直接对位的动作。
private struct XiaomiHomeMenuHoldAnimation: View {
    // 坐标按图片原始 1024 × 1536 的按键中心归一化。RC001 与 RC003 的按键位置
    // 相差不到 1pt，取共同值即可；圆环直径贴合按键本体，避免盖到相邻按键。
    private static let homeButton = UnitPoint(x: 0.428, y: 0.471)
    private static let menuButton = UnitPoint(x: 0.428, y: 0.557)

    var body: some View {
        OnboardingHoldPulsePair(
            points: [Self.homeButton, Self.menuButton],
            diameterRatio: 0.116,
            minimumDiameter: 32
        )
    }
}

/// 苹果遥控器首次配对时，在「返回 + 音量加」组合上同时呼吸。
/// 坐标基于 SayAllSiriRemote 的 82 × 166 缩略图容器；图片本体按比例居中。
private struct SiriRemotePairingHoldAnimation: View {
    private static let backButton = UnitPoint(x: 0.3827, y: 0.3731)
    private static let volumeUpButton = UnitPoint(x: 0.5985, y: 0.4741)

    var body: some View {
        OnboardingHoldPulsePair(
            points: [Self.backButton, Self.volumeUpButton],
            diameterRatio: 0.152,
            minimumDiameter: 12
        )
    }
}

private struct OnboardingShortcutCaptureView: NSViewRepresentable {
    let onCapture: (CustomKeyboardShortcut) -> Void
    let onFailure: (ShortcutCaptureStartFailure) -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(onCapture: onCapture, onFailure: onFailure)
    }

    func makeNSView(context: Context) -> NSView {
        let view = NSView()
        context.coordinator.startMonitoring()
        return view
    }

    func updateNSView(_ nsView: NSView, context: Context) {
        context.coordinator.onCapture = onCapture
        context.coordinator.onFailure = onFailure
    }

    static func dismantleNSView(_ nsView: NSView, coordinator: Coordinator) {
        coordinator.stopMonitoring()
    }

    final class Coordinator {
        var onCapture: (CustomKeyboardShortcut) -> Void
        var onFailure: (ShortcutCaptureStartFailure) -> Void
        private var monitor: ShortcutCaptureMonitor?

        init(
            onCapture: @escaping (CustomKeyboardShortcut) -> Void,
            onFailure: @escaping (ShortcutCaptureStartFailure) -> Void
        ) {
            self.onCapture = onCapture
            self.onFailure = onFailure
        }

        func startMonitoring() {
            guard monitor == nil else { return }
            let monitor = ShortcutCaptureMonitor(onCapture: onCapture)
            self.monitor = monitor
            if case let .failure(failure) = monitor.start() {
                self.monitor = nil
                DispatchQueue.main.async { [weak self] in
                    self?.onFailure(failure)
                }
            }
        }

        func stopMonitoring() {
            monitor?.stop()
            monitor = nil
        }

        deinit {
            stopMonitoring()
        }
    }
}
