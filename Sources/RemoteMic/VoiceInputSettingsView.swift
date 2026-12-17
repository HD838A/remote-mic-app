import AppKit
import SwiftUI

/// Dedicated Voice Input settings page.
///
/// The page owns the tool/mode guide and the voice-key controls that used to be
/// shown inside the Mapping page. It only sends public shortcuts through the
/// existing Fn-tap session; it never reads or edits a third-party app.
private struct VoiceToolActionFeedback: Equatable {
    let tool: VoiceInputTool
    let outcome: VoiceInputToolActionOutcome
}


private enum VoicePlanTone {
    case ok
    case info
    case warn
}

private struct VoicePlan {
    let tone: VoicePlanTone
    let title: String
    let detail: String
    let blocked: Bool
}

struct VoiceInputSettingsView: View {
    @ObservedObject var model: BridgeAppModel
    @ObservedObject var settings: AppSettings
    @EnvironmentObject private var localization: LocalizationStore
    @Environment(\.colorScheme) private var colorScheme

    @State private var isCapturingTrigger = false
    @State private var triggerErrorKey: String?
    @State private var triggerCaptureID = UUID()
    @State private var installation: [VoiceInputTool: VoiceInputToolInstallationState] = [:]
    @State private var runningTools: Set<VoiceInputTool> = []
    @State private var didEnsureFnTapMode = false
    @State private var accessibilityGranted = KeyboardInjector.isAccessibilityTrusted
    @State private var toolActionFeedback: VoiceToolActionFeedback?
    @State private var availableInputSources: [SystemInputSource] = []
    @State private var isInputSourceMenuPresented = false
    @State private var voiceTestText = ""
    @FocusState private var isVoiceTestFieldFocused: Bool

    private let columnSpacing: CGFloat = 0
    private let contentPadding: CGFloat = 28
    private var designAccent: Color { Color(nsColor: .controlAccentColor) }
    private let designGreen = Color(red: 35 / 255, green: 122 / 255, blue: 53 / 255)
    private let designGreenSoft = Color(red: 233 / 255, green: 248 / 255, blue: 236 / 255)
    private let designWarn = Color(red: 155 / 255, green: 104 / 255, blue: 18 / 255)
    private let designWarnSoft = Color(red: 255 / 255, green: 243 / 255, blue: 220 / 255)

    private var adaptiveGreen: Color {
        colorScheme == .dark
            ? Color(red: 108 / 255, green: 214 / 255, blue: 141 / 255)
            : designGreen
    }

    private var adaptiveWarn: Color {
        colorScheme == .dark
            ? Color(red: 242 / 255, green: 184 / 255, blue: 94 / 255)
            : designWarn
    }

    private var greenSoft: Color {
        colorScheme == .dark ? Color(red: 24 / 255, green: 64 / 255, blue: 38 / 255) : designGreenSoft
    }

    private var warnSoft: Color {
        colorScheme == .dark ? Color(red: 64 / 255, green: 45 / 255, blue: 19 / 255) : designWarnSoft
    }

    var body: some View {
        ScrollView(.vertical, showsIndicators: false) {
            VStack(alignment: .leading, spacing: 14) {
                pageHeader
                voiceTestCard
                guidePanel
            }
            .padding(.horizontal, contentPadding)
            .padding(.top, 24)
            .padding(.bottom, 30)
            .frame(maxWidth: 1110, alignment: .topLeading)
            .frame(maxWidth: .infinity, alignment: .top)
        }
        .background(Color(nsColor: .controlBackgroundColor).ignoresSafeArea())
        .onAppear {
            refreshSystemState()
            if !didEnsureFnTapMode {
                didEnsureFnTapMode = true
                if settings.voiceInputTool.requiresFunctionTap,
                   settings.voiceKeyMode == .function,
                   !settings.voiceFnTapModeEnabled,
                   !model.isStreaming {
                    model.setVoiceInputTool(settings.voiceInputTool)
                }
            }
            DispatchQueue.main.async {
                isVoiceTestFieldFocused = true
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            refreshSystemState()
            ensureFnTapModeIfAccessibilityGranted()
        }
        .onChange(of: settings.voiceInputTool) { _ in
            isCapturingTrigger = false
            triggerErrorKey = nil
        }
        .onChange(of: settings.voiceInputMode) { _ in
            isCapturingTrigger = false
            triggerErrorKey = nil
        }
        .onChange(of: settings.voiceKeyMode) { _ in
            accessibilityGranted = KeyboardInjector.isAccessibilityTrusted
        }
        .onChange(of: settings.automaticInputSourceSwitchEnabled) { _ in
            availableInputSources = SystemInputSourceCatalog.selectableKeyboardSources()
            if !settings.automaticInputSourceSwitchEnabled {
                isInputSourceMenuPresented = false
            }
        }
    }

    private var visibleTools: [VoiceInputTool] {
        VoiceInputTool.pageTools()
    }

    private func installationState(for tool: VoiceInputTool) -> VoiceInputToolInstallationState {
        if let cached = installation[tool] {
            return cached
        }
        let state = VoiceInputToolActionService.availability(for: tool)
        return state
    }

    /// Re-applies Typeless' automatic Fn-tap setting after the user grants
    /// accessibility from System Settings while the page stays open.
    private func ensureFnTapModeIfAccessibilityGranted() {
        guard settings.voiceInputTool.requiresFunctionTap,
              settings.voiceKeyMode == .function,
              !settings.voiceFnTapModeEnabled,
              !model.isStreaming,
              KeyboardInjector.isAccessibilityTrusted else { return }
        model.setVoiceInputTool(settings.voiceInputTool)
    }

    private func refreshSystemState() {
        var updated: [VoiceInputTool: VoiceInputToolInstallationState] = [:]
        for tool in VoiceInputTool.allCases {
            updated[tool] = VoiceInputToolActionService.availability(for: tool)
        }
        installation = updated
        runningTools = Set(VoiceInputTool.allCases.filter { VoiceInputToolActionService.isRunning($0) })
        accessibilityGranted = KeyboardInjector.isAccessibilityTrusted
        availableInputSources = SystemInputSourceCatalog.selectableKeyboardSources()

        if !settings.voiceInputTool.isVisibleInSettingsPage {
            model.setVoiceInputTool(.other)
        }
    }

    private var selectedRemoteProfile: RemoteDeviceProfile? {
        settings.selectedRemoteProfile
    }

    private var selectedRemoteConnected: Bool {
        guard let profile = selectedRemoteProfile else { return false }
        return model.isRemoteConnected(profile.id)
    }

    private var selectedRemoteIsChromecast: Bool {
        selectedRemoteProfile?.model.isChromecastRemote == true
    }

    private var remoteSupportsHold: Bool {
        selectedRemoteConnected
    }

    private var remoteSupportsNativeTap: Bool {
        guard selectedRemoteConnected else { return false }
        if selectedRemoteIsChromecast {
            return model.effectiveChromecastVoiceMode == .toggle
        }
        return model.selectedRemoteVoiceCapabilities.supportsToggleVoiceRecording
    }

    private var remoteSupportsSimulatedTap: Bool {
        selectedRemoteConnected && !remoteSupportsNativeTap
    }

    private var selectedToolName: String {
        localizedName(settings.voiceInputTool)
    }

    private func shortKeyName(_ mode: VoiceKeyMode) -> String {
        localization.text(mode.shortLocalizationKey)
    }

    private var currentShortKeyName: String {
        shortKeyName(settings.voiceKeyMode)
    }

    private var selectedToolInstalled: Bool {
        let state = installationState(for: settings.voiceInputTool)
        return state == .installed || (settings.voiceInputTool == .other && state == .manual)
    }

    private var headerSubtitle: String {
        if installationState(for: settings.voiceInputTool) == .notInstalled {
            return String(format: localization.text("voice_input.header.missing"), selectedToolName)
        }
        switch settings.voiceInputTool {
        case .typeless:
            return localization.text("voice_input.header.typeless")
        case .other:
            return localization.text("voice_input.header.other")
        default:
            return String(format: localization.text("voice_input.header.hold"), selectedToolName)
        }
    }

    private var triggerTitle: String {
        switch settings.voiceInputTool {
        case .typeless:
            return localization.text("voice_input.trigger.title.typeless")
        case .other:
            return localization.text("voice_input.trigger.title.other")
        default:
            return String(format: localization.text("voice_input.trigger.title.hold"), selectedToolName)
        }
    }

    private var triggerDetail: String {
        switch settings.voiceInputTool {
        case .typeless:
            return localization.text("voice_input.trigger.hint.typeless")
        case .other:
            return String(format: localization.text("voice_input.trigger.hint.hold"), selectedToolName)
        default:
            return String(format: localization.text("voice_input.trigger.hint.hold"), selectedToolName)
        }
    }

    private var triggerSummary: String {
        switch settings.voiceInputTool {
        case .typeless:
            return localization.text("voice_input.trigger.summary.typeless")
        case .other:
            return localization.text("voice_input.trigger.summary.hold")
        default:
            return localization.text("voice_input.trigger.summary.hold")
        }
    }

    private var stepsHint: String {
        if !selectedToolInstalled {
            return localization.text("voice_input.steps.hint.missing")
        }
        if !selectedRemoteConnected {
            return localization.text("voice_input.steps.hint.blocked")
        }
        switch settings.voiceInputTool {
        case .typeless:
            return remoteSupportsNativeTap
                ? localization.text("voice_input.steps.hint.native_tap")
                : String(format: localization.text("voice_input.steps.hint.typeless_sim"), currentShortKeyName)
        case .other:
            return localization.text("voice_input.steps.hint.hold")
        default:
            return localization.text("voice_input.steps.hint.hold")
        }
    }

    private var voicePlan: VoicePlan {
        if !selectedRemoteConnected {
            return VoicePlan(
                tone: .warn,
                title: localization.text("voice_input.capability.no_remote.title"),
                detail: localization.text("voice_input.capability.no_remote.detail"),
                blocked: true
            )
        }
        switch settings.voiceInputTool {
        case .typeless:
            if remoteSupportsNativeTap {
                return VoicePlan(
                    tone: .ok,
                    title: localization.text("voice_input.capability.native.title"),
                    detail: localization.text("voice_input.capability.native.detail"),
                    blocked: false
                )
            }
            return VoicePlan(
                tone: .info,
                title: localization.text("voice_input.capability.hold.title"),
                detail: String(
                    format: localization.text("voice_input.capability.sim.detail"),
                    currentShortKeyName
                ),
                blocked: false
            )
        case .other:
            return VoicePlan(
                tone: .ok,
                title: localization.text("voice_input.capability.hold.title"),
                detail: localization.text("voice_input.capability.hold.detail"),
                blocked: false
            )
        default:
            if remoteSupportsHold {
                return VoicePlan(
                    tone: .ok,
                    title: localization.text("voice_input.capability.hold.title"),
                    detail: localization.text("voice_input.capability.hold.detail"),
                    blocked: false
                )
            }
            return VoicePlan(
                tone: .warn,
                title: localization.text("voice_input.capability.no_hold.title"),
                detail: String(
                    format: localization.text("voice_input.capability.no_hold.detail"),
                    selectedToolName
                ),
                blocked: true
            )
        }
    }

    private var toolSummary: String {
        let count = visibleTools.filter {
            $0 != .other && installationState(for: $0) == .installed
        }.count
        return count == 0
            ? localization.text("voice_input.tool.summary.none")
            : String(format: localization.text("voice_input.tool.summary"), count)
    }

    private func selectTool(_ tool: VoiceInputTool) {
        guard !model.isVoiceTriggerShortcutEditingBlocked else { return }
        let previousTool = settings.voiceInputTool
        model.setVoiceInputTool(tool)
        guard settings.voiceInputTool == tool, previousTool != tool else { return }
        toolActionFeedback = nil
        isCapturingTrigger = false
        triggerErrorKey = nil
    }

    private var pageHeader: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("voice_input.title")
                .font(.system(size: 24, weight: .semibold))
            Text(headerSubtitle)
                .font(.system(size: 13))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 2)
        .padding(.bottom, 4)
    }

    private var voiceTestCard: some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: "waveform")
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(designAccent)
                .frame(width: 34, height: 34)
                .background(
                    designAccent.opacity(colorScheme == .dark ? 0.18 : 0.10),
                    in: Circle()
                )
            VStack(alignment: .leading, spacing: 8) {
                Text("voice_input.test.title")
                    .font(.system(size: 13.5, weight: .semibold))
                ZStack(alignment: .trailing) {
                    TextField(
                        "",
                        text: $voiceTestText,
                        prompt: Text("voice_input.test.placeholder"),
                        axis: .vertical
                    )
                    .textFieldStyle(.plain)
                    .font(.system(size: 13))
                    .lineLimit(1...3)
                    .focused($isVoiceTestFieldFocused)
                    .padding(.leading, 12)
                    .padding(.trailing, voiceTestText.isEmpty ? 12 : 34)
                    .padding(.vertical, 10)
                    .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                    .background(Color(nsColor: .textBackgroundColor), in: RoundedRectangle(cornerRadius: 10))
                    .overlay {
                        RoundedRectangle(cornerRadius: 10)
                            .stroke(
                                isVoiceTestFieldFocused
                                    ? designAccent.opacity(0.65)
                                    : designAccent.opacity(0.22),
                                lineWidth: isVoiceTestFieldFocused ? 1.5 : 1
                            )
                    }
                    .accessibilityLabel(Text("voice_input.test.field_label"))
                    if !voiceTestText.isEmpty {
                        Button {
                            voiceTestText = ""
                        } label: {
                            Image(systemName: "xmark.circle.fill")
                                .font(.system(size: 14, weight: .medium))
                                .foregroundStyle(.secondary)
                        }
                        .buttonStyle(.plain)
                        .padding(.trailing, 10)
                        .help(Text("voice_input.test.clear"))
                        .accessibilityLabel(Text("voice_input.test.clear"))
                    }
                }
            }
        }
        .padding(14)
        .background(
            LinearGradient(
                colors: [
                    designAccent.opacity(colorScheme == .dark ? 0.14 : 0.065),
                    Color(nsColor: .controlBackgroundColor)
                ],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            ),
            in: RoundedRectangle(cornerRadius: 16, style: .continuous)
        )
        .overlay {
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .stroke(designAccent.opacity(colorScheme == .dark ? 0.25 : 0.18), lineWidth: 1)
        }
    }

    private var voiceKeySection: some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Text("voice_input.voice_key.title")
                    .font(.system(size: 13, weight: .semibold))
                Spacer(minLength: 4)
                Text("voice_input.trigger.key.default")
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
            }
            voiceKeyModeRows

            if settings.voiceKeyMode != .function, settings.voiceInputTool.requiresFunctionTap {
                compactNotice(
                    tone: .warning,
                    title: localization.text("voice_input.voice_key.fn_required.title"),
                    detail: localization.text("voice_input.voice_key.fn_required.detail"),
                    actionTitle: localization.text("voice_input.voice_key.fn_required.action")
                ) {
                    model.setVoiceKeyMode(.function)
                }
            }

            if settings.voiceKeyMode.requiresAccessibility, !accessibilityGranted {
                compactNotice(
                    tone: .warning,
                    title: localization.text("voice_input.permission.title"),
                    detail: localization.text("voice_input.permission.detail"),
                    actionTitle: localization.text("voice_input.permission.action")
                ) {
                    model.requestAccessibilityPermission(source: .settings)
                    accessibilityGranted = KeyboardInjector.isAccessibilityTrusted
                }
            }

            if model.isChromecastVoiceRemoteAvailable {
                Divider()
                chromecastVoiceModeControl
            }

        }
    }

    private var voiceKeyModeRows: some View {
        VStack(alignment: .leading, spacing: 4) {
            voiceKeyModeRow([.function], single: true)
            voiceKeyModeRow([.leftCommand, .rightCommand])
            voiceKeyModeRow([.leftOption, .rightOption])
        }
    }

    private func voiceKeyModeRow(_ modes: [VoiceKeyMode], single: Bool = false) -> some View {
        Group {
            if single, let mode = modes.first {
                GeometryReader { proxy in
                    HStack(spacing: 4) {
                        voiceKeyModeButton(mode)
                            .frame(width: max(0, (proxy.size.width - 4) / 2))
                    }
                }
                .frame(height: 28)
            } else {
                HStack(spacing: 4) {
                    ForEach(modes) { mode in
                        voiceKeyModeButton(mode)
                    }
                }
            }
        }
    }

    private func voiceKeyModeButton(_ mode: VoiceKeyMode) -> some View {
        let selected = settings.voiceKeyMode == mode
        return Button {
            model.setVoiceKeyMode(mode)
        } label: {
            Text(LocalizedStringKey(mode.shortLocalizationKey))
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(selected ? designAccent : .secondary)
                .frame(maxWidth: .infinity, minHeight: 28)
                .background(
                    selected ? designAccent.opacity(0.10) : Color(nsColor: .controlBackgroundColor),
                    in: RoundedRectangle(cornerRadius: 7)
                )
                .overlay {
                    RoundedRectangle(cornerRadius: 7)
                        .stroke(
                            selected ? designAccent.opacity(0.55) : Color(nsColor: .separatorColor),
                            lineWidth: 1
                        )
                }
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private enum CompactNoticeTone {
        case warning
        case tip
    }

    private func compactNotice(
        tone: CompactNoticeTone,
        title: String,
        detail: String,
        actionTitle: String,
        action: @escaping () -> Void
    ) -> some View {
        let tint = tone == .warning ? adaptiveWarn : designAccent
        let background = tone == .warning ? warnSoft : designAccent.opacity(0.07)
        return HStack(alignment: .top, spacing: 8) {
            Image(systemName: tone == .warning ? "exclamationmark.triangle.fill" : "info.circle.fill")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(tint)
                .padding(.top, 1)
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(tone == .warning ? adaptiveWarn : .primary)
                Text(detail)
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 6)
            Button(actionTitle, action: action)
                .compatibilityButtonStyle(.standard)
                .controlSize(.small)
                .font(.system(size: 12))
        }
        .padding(9)
        .background(background, in: RoundedRectangle(cornerRadius: 10))
        .overlay {
            RoundedRectangle(cornerRadius: 10)
                .stroke(tint.opacity(0.28), lineWidth: 1)
        }
    }

    private var guidePanel: some View {
        HStack(alignment: .top, spacing: columnSpacing) {
            toolColumn
            columnDivider
            triggerColumn
            columnDivider
            instructionsColumn
        }
        .background(Color(nsColor: .controlBackgroundColor))
        .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .stroke(Color(nsColor: .separatorColor), lineWidth: 1)
        }
    }

    private var columnDivider: some View {
        Rectangle()
            .fill(Color(nsColor: .separatorColor))
            .frame(width: 1)
            .frame(maxHeight: .infinity)
            .padding(.vertical, 2)
    }

    private var toolColumn: some View {
        VStack(alignment: .leading, spacing: 16) {
            columnHeader(
                number: 1,
                title: "voice_input.column.tool.title",
                detail: "voice_input.column.tool.detail"
            )
            VStack(spacing: 9) {
                ForEach(visibleTools) { tool in
                    toolButton(tool)
                }
            }
            Text(toolSummary)
                .font(.system(size: 12))
                .foregroundStyle(toolSummary.hasPrefix(localization.text("voice_input.tool.summary.none"))
                    ? adaptiveWarn
                    : .secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.horizontal, 26)
        .padding(.top, 24)
        .padding(.bottom, 26)
        .frame(maxWidth: .infinity, alignment: .topLeading)
    }

    private func toolButton(_ tool: VoiceInputTool) -> some View {
        let selected = settings.voiceInputTool == tool
        let blocked = model.isVoiceTriggerShortcutEditingBlocked
        return Button {
            selectTool(tool)
        } label: {
            HStack(alignment: .top, spacing: 10) {
                Circle()
                    .stroke(selected ? designAccent : Color.secondary.opacity(0.5), lineWidth: selected ? 5 : 1.5)
                    .frame(width: 16, height: 16)
                    .background(Circle().fill(Color(nsColor: .controlBackgroundColor)))
                    .padding(.top, 2)
                VStack(alignment: .leading, spacing: 2) {
                    Text(LocalizedStringKey(tool.titleKey))
                        .font(.system(size: 13.5, weight: .semibold))
                        .foregroundStyle(.primary)
                    Text(LocalizedStringKey(tool.detailKey))
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
                toolStatusBadge(tool)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 11)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                selected ? designAccent.opacity(0.07) : Color(nsColor: .controlBackgroundColor),
                in: RoundedRectangle(cornerRadius: 13)
            )
            .overlay {
                RoundedRectangle(cornerRadius: 13)
                    .stroke(selected ? designAccent.opacity(0.55) : Color(nsColor: .separatorColor), lineWidth: 1)
            }
            .shadow(color: selected ? designAccent.opacity(0.10) : .clear, radius: 3, y: 1)
            .opacity(blocked ? 0.55 : 1)
        }
        .buttonStyle(.plain)
        .disabled(blocked)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private func toolStatusBadge(_ tool: VoiceInputTool) -> some View {
        let state = installationState(for: tool)
        switch state {
        case .installed:
            return statusChip(localization.text("voice_input.tool.status.installed"), tone: .ok)
        case .notInstalled:
            return statusChip(localization.text("voice_input.tool.status.not_installed"), tone: .warn)
        case .manual:
            return statusChip(localization.text("voice_input.tool.status.manual"), tone: .neutral)
        }
    }

    private var triggerColumn: some View {
        VStack(alignment: .leading, spacing: 14) {
            columnHeader(
                number: 2,
                title: LocalizedStringKey(triggerTitle),
                detail: LocalizedStringKey(triggerDetail)
            )
            if let website = settings.voiceInputTool.websiteURL {
                Link(destination: website) {
                    HStack(spacing: 5) {
                        Text("voice_input.website")
                            .foregroundStyle(.secondary)
                        Text(website.host ?? website.absoluteString)
                        Image(systemName: "arrow.up.right")
                            .font(.system(size: 12, weight: .semibold))
                    }
                    .font(.system(size: 12.5, weight: .medium))
                }
                .buttonStyle(.plain)
                .foregroundStyle(designAccent)
            }
            if selectedToolInstalled {
                voiceKeySection
            }
            if selectedToolInstalled {
                if settings.voiceInputTool == .other {
                    automaticInputSourceCard
                } else if settings.voiceInputTool == .typeless {
                    typelessModeCards
                } else {
                    Text(triggerSummary)
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    capabilityCard
                }
            }
        }
        .padding(.horizontal, 26)
        .padding(.top, 24)
        .padding(.bottom, 26)
        .frame(maxWidth: .infinity, alignment: .topLeading)
    }

    private var automaticInputSourceTargetName: String? {
        guard let id = settings.automaticInputSourceTargetID else { return nil }
        return availableInputSources.first(where: { $0.id == id })?.name
    }

    private var automaticInputSourceTargetAvailable: Bool {
        guard let id = settings.automaticInputSourceTargetID else { return false }
        return availableInputSources.contains(where: { $0.id == id })
    }

    private var automaticInputSourceCard: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack(alignment: .center, spacing: 8) {
                Text("voice_input.auto_switch.title")
                    .font(.system(size: 13, weight: .semibold))
                Spacer(minLength: 4)
                Button {
                    model.setAutomaticInputSourceSwitchEnabled(
                        !settings.automaticInputSourceSwitchEnabled
                    )
                } label: {
                    Capsule()
                        .fill(
                            settings.automaticInputSourceSwitchEnabled
                                ? designAccent
                                : Color.secondary.opacity(0.25)
                        )
                        .frame(width: 34, height: 20)
                        .overlay(alignment: settings.automaticInputSourceSwitchEnabled ? .trailing : .leading) {
                            Circle()
                                .fill(.white)
                                .frame(width: 16, height: 16)
                                .shadow(color: .black.opacity(0.16), radius: 1, y: 1)
                                .padding(2)
                        }
                }
                .buttonStyle(.plain)
                .accessibilityLabel(localization.text("voice_input.auto_switch.title"))
                .accessibilityValue(
                    settings.automaticInputSourceSwitchEnabled
                        ? autoSwitchStatusText
                        : localization.text("voice_input.auto_switch.off_hint")
                )
                .disabled(model.isStreaming)
            }

            Divider()

            HStack(spacing: 8) {
                Text("voice_input.auto_switch.target")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(.secondary)
                if settings.automaticInputSourceSwitchEnabled {
                    Button {
                        isInputSourceMenuPresented.toggle()
                    } label: {
                        HStack(spacing: 6) {
                            Text(
                                automaticInputSourceTargetName
                                    ?? (settings.automaticInputSourceTargetID == nil
                                        ? localization.text("voice_input.auto_switch.placeholder")
                                        : localization.text("voice_input.auto_switch.unavailable"))
                            )
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(
                                automaticInputSourceTargetAvailable || settings.automaticInputSourceTargetID == nil
                                    ? Color.primary : adaptiveWarn
                            )
                            Spacer(minLength: 4)
                            Image(systemName: "chevron.up.chevron.down")
                                .font(.system(size: 9, weight: .semibold))
                                .foregroundStyle(.secondary)
                        }
                        .padding(.horizontal, 9)
                        .frame(maxWidth: .infinity, minHeight: 28)
                        .background(
                            Color(nsColor: .textBackgroundColor),
                            in: RoundedRectangle(cornerRadius: 7)
                        )
                        .overlay {
                            RoundedRectangle(cornerRadius: 7)
                                .stroke(
                                    automaticInputSourceTargetAvailable || settings.automaticInputSourceTargetID == nil
                                        ? Color(nsColor: .separatorColor)
                                        : adaptiveWarn.opacity(0.55),
                                    lineWidth: 1
                                )
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(localization.text("voice_input.auto_switch.target"))
                    .popover(isPresented: $isInputSourceMenuPresented, arrowEdge: .bottom) {
                        inputSourceMenuContent
                    }
                } else {
                    HStack(spacing: 6) {
                        Text("voice_input.auto_switch.disabled_target")
                            .font(.system(size: 12))
                            .foregroundStyle(.tertiary)
                        Spacer(minLength: 4)
                        Image(systemName: "lock")
                            .font(.system(size: 9))
                            .foregroundStyle(.tertiary)
                    }
                    .padding(.horizontal, 9)
                    .frame(maxWidth: .infinity, minHeight: 28)
                    .background(
                        Color(nsColor: .controlBackgroundColor),
                        in: RoundedRectangle(cornerRadius: 7)
                    )
                    .overlay {
                        RoundedRectangle(cornerRadius: 7)
                            .stroke(Color(nsColor: .separatorColor), lineWidth: 1)
                    }
                }
            }

            if settings.automaticInputSourceSwitchEnabled {
                Toggle(isOn: Binding(
                    get: { settings.restorePreviousInputSourceEnabled },
                    set: { model.setRestorePreviousInputSourceEnabled($0) }
                )) {
                    Text("voice_input.auto_switch.restore")
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                }
                .toggleStyle(.checkbox)
                .controlSize(.small)

                if automaticInputSourceNeedsAttention {
                    HStack(alignment: .top, spacing: 5) {
                        Image(systemName: "exclamationmark.circle.fill")
                            .font(.system(size: 11, weight: .medium))
                        Text(autoSwitchStatusText)
                            .font(.system(size: 12))
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .foregroundStyle(adaptiveWarn)
                }
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 12))
        .overlay {
            RoundedRectangle(cornerRadius: 12)
                .stroke(
                    automaticInputSourceNeedsAttention
                        ? adaptiveWarn.opacity(0.35)
                        : Color(nsColor: .separatorColor),
                    lineWidth: 1
                )
        }
        .disabled(model.isStreaming)
    }

    private var inputSourceMenuContent: some View {
        VStack(alignment: .leading, spacing: 2) {
            if availableInputSources.isEmpty {
                Text("voice_input.auto_switch.empty")
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 6)
            } else {
                ForEach(availableInputSources) { source in
                    let selected = source.id == settings.automaticInputSourceTargetID
                    Button {
                        model.setAutomaticInputSourceTargetID(source.id)
                        isInputSourceMenuPresented = false
                    } label: {
                        HStack(spacing: 12) {
                            Text(source.name)
                                .font(.system(size: 12))
                            Spacer(minLength: 24)
                            if selected {
                                Image(systemName: "checkmark")
                                    .font(.system(size: 11, weight: .semibold))
                            }
                        }
                        .padding(.horizontal, 8)
                        .padding(.vertical, 5)
                        .frame(minWidth: 200, alignment: .leading)
                        .background(
                            selected ? designAccent.opacity(0.10) : Color.clear,
                            in: RoundedRectangle(cornerRadius: 5)
                        )
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(selected ? .isSelected : [])
                }
            }
        }
        .padding(4)
        .frame(minWidth: 220)
    }

    private var automaticInputSourceNeedsAttention: Bool {
        settings.automaticInputSourceSwitchEnabled &&
            (!automaticInputSourceTargetAvailable || model.automaticInputSourceSwitchFailed)
    }

    private var autoSwitchStatusText: String {
        if settings.automaticInputSourceTargetID == nil {
            return localization.text("voice_input.auto_switch.no_target")
        }
        if !automaticInputSourceTargetAvailable {
            return localization.text("voice_input.auto_switch.unavailable_hint")
        }
        if model.automaticInputSourceSwitchFailed {
            return localization.text("voice_input.auto_switch.failed_hint")
        }
        return localization.text("voice_input.auto_switch.ready")
    }

    private var capabilityCard: some View {
        let plan = voicePlan
        let tint: Color = plan.tone == .ok
            ? adaptiveGreen
            : plan.tone == .info ? designAccent : adaptiveWarn
        let background: Color = plan.tone == .ok
            ? greenSoft
            : plan.tone == .info ? designAccent.opacity(0.07) : warnSoft
        let icon = plan.tone == .ok ? "checkmark" : plan.tone == .info ? "info" : "exclamationmark"
        return HStack(alignment: .top, spacing: 9) {
            Image(systemName: icon)
                .font(.system(size: 10, weight: .bold))
                .foregroundStyle(tint)
                .frame(width: 18, height: 18)
                .background(tint.opacity(0.12), in: Circle())
                .padding(.top, 1)
            VStack(alignment: .leading, spacing: 3) {
                Text(plan.title)
                    .font(.system(size: 12.5, weight: .semibold))
                Text(plan.detail)
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(background, in: RoundedRectangle(cornerRadius: 12))
        .overlay {
            RoundedRectangle(cornerRadius: 12)
                .stroke(tint.opacity(0.25), lineWidth: 1)
        }
    }

    @ViewBuilder
    private var toolAvailabilityCard: some View {
        let tool = settings.voiceInputTool
        let state = installationState(for: tool)
        let toolName = localizedName(tool)
        let needsOpen = tool.isApplication && !runningTools.contains(tool)
        switch state {
        case .notInstalled:
            HStack(alignment: .top, spacing: 8) {
                statusChip(localization.text("voice_input.tool.status.not_installed"), tone: .warn)
                VStack(alignment: .leading, spacing: 2) {
                    Text(String(format: localization.text("voice_input.tool.unavailable.title"), toolName))
                        .font(.system(size: 12.5, weight: .semibold))
                    Text(String(
                        format: localization.text("voice_input.tool.unavailable.app_detail"),
                        toolName
                    ))
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 6)
                if let website = tool.websiteURL {
                    Button(localization.text("voice_input.tool.install")) {
                        NSWorkspace.shared.open(website)
                    }
                    .compatibilityButtonStyle(.standard)
                    .controlSize(.small)
                    .font(.system(size: 12))
                }
            }
            .padding(10)
            .background(warnSoft, in: RoundedRectangle(cornerRadius: 12))
            .overlay {
                RoundedRectangle(cornerRadius: 12)
                    .stroke(adaptiveWarn.opacity(0.25), lineWidth: 1)
            }
        case .installed:
            VStack(alignment: .leading, spacing: 7) {
                HStack(alignment: .center, spacing: 8) {
                    statusChip(localization.text("voice_input.tool.status.installed"), tone: .ok)
                    Text(toolStateTitle(for: tool, toolName: toolName))
                        .font(.system(size: 12.5, weight: .semibold))
                        .lineLimit(2)
                        .fixedSize(horizontal: true, vertical: false)
                    Spacer(minLength: 6)
                    if tool.isApplication {
                        toolPrimaryButton(
                            String(
                                format: localization.text("voice_input.settings.open_app"),
                                toolName
                            ),
                            isWarning: needsOpen
                        ) {
                            activateTool(tool)
                        }
                    }
                }
                Text(statusDetailText(for: tool, toolName: toolName))
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                if tool.isApplication && tool.settingsDestination == .applicationOnly {
                    Text(String(
                        format: localization.text("voice_input.settings.app_only_hint"),
                        toolName
                    ))
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                }
            }
            .padding(10)
            .background(Color.primary.opacity(0.025), in: RoundedRectangle(cornerRadius: 12))
            .overlay {
                RoundedRectangle(cornerRadius: 12)
                    .stroke(Color(nsColor: .separatorColor), lineWidth: 1)
            }
        case .manual:
            HStack(alignment: .top, spacing: 8) {
                statusChip(localization.text("voice_input.tool.status.manual"), tone: .neutral)
                VStack(alignment: .leading, spacing: 2) {
                    Text(toolName)
                        .font(.system(size: 12.5, weight: .semibold))
                    Text(String(format: localization.text("voice_input.tool.other.manual_detail"), toolName))
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .padding(10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.primary.opacity(0.025), in: RoundedRectangle(cornerRadius: 12))
            .overlay {
                RoundedRectangle(cornerRadius: 12)
                    .stroke(Color(nsColor: .separatorColor), lineWidth: 1)
            }
        }
    }

    private func toolPrimaryButton(
        _ title: String,
        isWarning: Bool = false,
        action: @escaping () -> Void
    ) -> some View {
        let warningColor = Color(nsColor: .systemRed)
        return Button(action: action) {
            Text(title)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(isWarning ? warningColor : .primary)
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .background(
                    isWarning ? warningColor.opacity(0.10) : Color.primary.opacity(0.06),
                    in: RoundedRectangle(cornerRadius: 6)
                )
                .overlay {
                    RoundedRectangle(cornerRadius: 6)
                        .stroke(
                            isWarning ? warningColor.opacity(0.55) : Color(nsColor: .separatorColor),
                            lineWidth: 1
                        )
                }
        }
        .buttonStyle(.plain)
        .fixedSize()
    }

    private enum StatusChipTone {
        case ok
        case warn
        case neutral
    }

    private func statusChip(_ text: String, tone: StatusChipTone) -> some View {
        let color: Color = tone == .ok ? adaptiveGreen : tone == .warn ? adaptiveWarn : .secondary
        let background: Color = tone == .ok
            ? greenSoft
            : tone == .warn ? warnSoft : Color.primary.opacity(0.06)
        return Text(text)
            .font(.system(size: 12, weight: .semibold))
            .foregroundStyle(color)
            .lineLimit(1)
            .fixedSize(horizontal: true, vertical: false)
            .padding(.horizontal, 6)
            .padding(.vertical, 3)
            .background(background, in: Capsule())
    }

    private func toolStateTitle(for tool: VoiceInputTool, toolName: String) -> String {
        if let feedback = toolActionFeedback, feedback.tool == tool,
           feedback.outcome == .applicationOpened {
            return String(format: localization.text("voice_input.tool.activate.opened"), toolName)
        }
        return toolName
    }

    private func statusDetailText(for tool: VoiceInputTool, toolName: String) -> String {
        if tool.isApplication {
            return String(format: localization.text("voice_input.tool.installed.app_detail"), toolName)
        }
        return String(format: localization.text("voice_input.custom.detail"), toolName)
    }

    private func activateTool(_ tool: VoiceInputTool) {
        VoiceInputToolActionService.activate(tool: tool) { outcome in
            toolActionFeedback = VoiceToolActionFeedback(tool: tool, outcome: outcome)
            refreshSystemState()
            if outcome == .applicationOpened {
                runningTools.insert(tool)
            }
        }
    }

    private func localizedName(_ tool: VoiceInputTool) -> String {
        localization.text(tool.titleKey)
    }

    private var triggerColumnDetail: LocalizedStringKey {
        switch settings.voiceInputTool {
        case .typeless:
            "voice_input.column.trigger.typeless_detail"
        case .other:
            "voice_input.column.trigger.custom_detail"
        default:
            "voice_input.column.trigger.hold_detail"
        }
    }

    private var typelessModeCards: some View {
        VStack(spacing: 7) {
            ForEach([VoiceInputMode.dictation, .translate, .ask]) { mode in
                typelessModeButton(mode)
            }
            customModeAccessory
            if settings.voiceInputMode == .custom {
                customTriggerCard(title: "voice_input.custom.title")
            }
        }
    }

    private var customModeAccessory: some View {
        let selected = settings.voiceInputMode == .custom
        let shortcut = settings.voiceTriggerShortcut?.displayName(using: localization)
            ?? localization.text("voice_input.custom.unset")
        return VStack(spacing: 0) {
            Button {
                model.setVoiceInputMode(.custom)
            } label: {
                HStack(spacing: 8) {
                    Text("voice_input.mode.custom.title")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(selected ? designAccent : .secondary)
                    Spacer(minLength: 6)
                    Text(shortcut)
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                    if selected {
                        Image(systemName: "checkmark")
                            .font(.system(size: 12, weight: .bold))
                            .foregroundStyle(designAccent)
                    }
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 7)
                .background(
                    selected ? designAccent.opacity(0.06) : Color.clear,
                    in: RoundedRectangle(cornerRadius: 9)
                )
                .overlay {
                    RoundedRectangle(cornerRadius: 9)
                        .stroke(selected ? designAccent.opacity(0.35) : Color(nsColor: .separatorColor), lineWidth: 1)
                }
            }
            .buttonStyle(.plain)
        }
    }

    private func typelessModeButton(_ mode: VoiceInputMode) -> some View {
        let selected = settings.voiceInputMode == mode
        let enabled = fnTapReadyForVoiceInput && !model.isVoiceTriggerShortcutEditingBlocked
        return Button {
            model.setVoiceInputMode(mode)
        } label: {
            HStack(alignment: .top, spacing: 10) {
                Text(mode.icon)
                    .font(.system(size: 12, weight: .bold))
                    .foregroundStyle(selected ? designAccent : .secondary)
                    .frame(width: 25, height: 25)
                    .background(
                        selected ? designAccent.opacity(0.12) : Color.primary.opacity(0.05),
                        in: RoundedRectangle(cornerRadius: 8)
                    )
                VStack(alignment: .leading, spacing: 2) {
                    Text(LocalizedStringKey(mode.titleKey))
                        .font(.system(size: 13, weight: .semibold))
                    Text(modeSubtitle(mode))
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
                if selected {
                    Image(systemName: "checkmark")
                        .font(.system(size: 15, weight: .bold))
                        .foregroundStyle(designAccent)
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                selected ? designAccent.opacity(0.07) : Color(nsColor: .controlBackgroundColor),
                in: RoundedRectangle(cornerRadius: 12)
            )
            .overlay {
                RoundedRectangle(cornerRadius: 12)
                    .stroke(selected ? designAccent.opacity(0.55) : Color(nsColor: .separatorColor), lineWidth: 1)
            }
            .opacity(enabled ? 1 : 0.55)
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private var fnTapReadyForVoiceInput: Bool {
        if settings.voiceInputTool == .other {
            return settings.voiceKeyMode == .function
        }
        guard settings.voiceInputTool.requiresFunctionTap else { return true }
        return settings.voiceKeyMode == .function && settings.voiceFnTapModeEnabled
    }

    private func modeSubtitle(_ mode: VoiceInputMode) -> LocalizedStringKey {
        let keyName = currentShortKeyName
        switch mode {
        case .dictation:
            return LocalizedStringKey(String(
                format: localization.text("voice_input.mode.dictation.subtitle_key"),
                keyName
            ))
        case .translate:
            return LocalizedStringKey(String(
                format: localization.text("voice_input.mode.translate.subtitle_key"),
                keyName
            ))
        case .ask:
            return LocalizedStringKey(String(
                format: localization.text("voice_input.mode.ask.subtitle_key"),
                keyName
            ))
        case .custom:
            return settings.voiceTriggerShortcut == nil
                ? "voice_input.mode.custom.subtitle"
                : LocalizedStringKey(settings.voiceTriggerShortcut!.displayName(using: localization))
        }
    }

    private func shortcutChip(_ text: String, accent: Bool) -> some View {
        Text(text)
            .font(.system(size: 12, weight: .semibold, design: .monospaced))
            .padding(.horizontal, 7)
            .padding(.vertical, 4)
            .background(
                accent ? designAccent.opacity(0.1) : Color.primary.opacity(0.06),
                in: RoundedRectangle(cornerRadius: 6)
            )
            .overlay {
                RoundedRectangle(cornerRadius: 6)
                    .stroke(accent ? designAccent.opacity(0.32) : Color.primary.opacity(0.12))
            }
    }

    private var instructionsColumn: some View {
        VStack(alignment: .leading, spacing: 16) {
            columnHeader(
                number: 3,
                title: "voice_input.column.instructions.title",
                detail: LocalizedStringKey(stepsHint)
            )
            toolAvailabilityCard
            if installationState(for: settings.voiceInputTool) != .notInstalled {
                if voicePlan.blocked {
                    blockedStateCard(
                        title: voicePlan.title,
                        detail: voicePlan.detail,
                        actionTitle: nil,
                        action: nil
                    )
                } else {
                    instructionSection(title: "voice_input.setup.title", steps: setupSteps)
                    Divider()
                    instructionSection(title: "voice_input.use.title", steps: useSteps)
                }
            }
        }
        .padding(.horizontal, 26)
        .padding(.top, 24)
        .padding(.bottom, 26)
        .frame(maxWidth: .infinity, alignment: .topLeading)
    }

    private func blockedStateCard(
        title: String,
        detail: String,
        actionTitle: String?,
        action: (() -> Void)?
    ) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title)
                .font(.system(size: 13, weight: .semibold))
            Text(detail)
                .font(.system(size: 12.5))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            if let actionTitle, let action {
                Button(actionTitle, action: action)
                    .compatibilityButtonStyle(.standard)
                    .controlSize(.small)
                    .font(.system(size: 12))
                    .padding(.top, 4)
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 14))
        .overlay {
            RoundedRectangle(cornerRadius: 14)
                .strokeBorder(
                    Color(nsColor: .separatorColor),
                    style: StrokeStyle(lineWidth: 1, dash: [4, 4])
                )
        }
    }

    private func instructionSection(title: LocalizedStringKey, steps: [String]) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Circle()
                    .fill(designAccent)
                    .frame(width: 6, height: 6)
                Text(title)
                    .font(.system(size: 12.5, weight: .semibold))
            }
            VStack(alignment: .leading, spacing: 5) {
                ForEach(Array(steps.enumerated()), id: \.offset) { index, step in
                    HStack(alignment: .top, spacing: 6) {
                        Text("\(index + 1).")
                            .font(.system(size: 12.5, weight: .semibold))
                            .foregroundStyle(designAccent)
                        Text(attributedInstruction(step))
                            .font(.system(size: 12.5))
                            .foregroundStyle(.primary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
        }
    }

    private func attributedInstruction(_ text: String) -> AttributedString {
        var result = AttributedString()
        for (index, part) in text.components(separatedBy: "**").enumerated() {
            var segment = AttributedString(part)
            if index.isMultiple(of: 2) == false {
                segment.inlinePresentationIntent = .stronglyEmphasized
            }
            result.append(segment)
        }
        return result
    }

    private var setupSteps: [String] {
        guard let toolName = localizedToolName else { return [] }
        let mic = String(
            format: localization.text("voice_input.steps.microphone"),
            toolName
        )
        let keyName = currentShortKeyName
        let typelessKeyName = shortKeyName(.function)
        switch settings.voiceInputTool {
        case .typeless:
            switch settings.voiceInputMode {
            case .dictation:
                return [
                    mic,
                    String(format: localization.text("voice_input.steps.typeless_keep_key"), typelessKeyName),
                    String(format: localization.text("voice_input.steps.typeless_select_dictation"), typelessKeyName),
                ]
            case .translate:
                return [
                    mic,
                    String(format: localization.text("voice_input.steps.typeless_translate_shortcut_key"), typelessKeyName),
                    String(format: localization.text("voice_input.steps.typeless_select_translate"), typelessKeyName),
                ]
            case .ask:
                return [
                    mic,
                    String(format: localization.text("voice_input.steps.typeless_ask_shortcut_key"), typelessKeyName),
                    String(format: localization.text("voice_input.steps.typeless_select_ask"), typelessKeyName),
                ]
            case .custom:
                return [
                    mic,
                    String(format: localization.text("voice_input.steps.custom_shortcut"), toolName),
                    String(format: localization.text("voice_input.steps.typeless_select_custom"), typelessKeyName),
                ]
            }
        case .other:
            return [
                localization.text("voice_input.steps.microphone.other"),
                String(format: localization.text("voice_input.steps.hold_shortcut"), toolName),
                String(
                    format: localization.text("voice_input.steps.hold_align_key"),
                    keyName
                ),
            ]
        case .qianwen:
            let alignment = settings.voiceKeyMode == .rightOption
                ? localization.text("voice_input.steps.qianwen_aligned")
                : String(
                    format: localization.text("voice_input.steps.hold_align_key"),
                    keyName
                )
            return [
                mic,
                localization.text("voice_input.steps.qianwen_default_shortcut"),
                alignment,
            ]
        default:
            return [
                mic,
                String(format: localization.text("voice_input.steps.hold_shortcut"), toolName),
                String(
                    format: localization.text("voice_input.steps.hold_align_key"),
                    keyName
                ),
            ]
        }
    }

    private var useSteps: [String] {
        switch settings.voiceInputTool {
        case .typeless:
            return [
                localization.text("voice_input.steps.tap_remote"),
                localization.text("voice_input.steps.speak_release"),
                localization.text("voice_input.steps.typeless_finish"),
            ]
        case .other, .vokie:
            return [
                localization.text("voice_input.steps.hold_remote"),
                localization.text("voice_input.steps.speak_release"),
                localization.text("voice_input.steps.hold_finish"),
            ]
        default:
            return [
                localization.text("voice_input.steps.hold_remote"),
                localization.text("voice_input.steps.speak_release"),
                localization.text("voice_input.steps.hold_finish"),
            ]
        }
    }

    private func customTriggerCard(title: LocalizedStringKey) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(title)
                    .font(.system(size: 13, weight: .semibold))
                Spacer()
                if !isCapturingTrigger {
                    Button(settings.voiceTriggerShortcut == nil
                        ? "voice_input.custom.record"
                        : "voice_input.custom.record_again") {
                        triggerErrorKey = nil
                        triggerCaptureID = UUID()
                        isCapturingTrigger = true
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
                    .font(.system(size: 12))
                    if settings.voiceTriggerShortcut != nil {
                        Button("voice_input.custom.clear") {
                            if model.setVoiceTriggerShortcut(nil) {
                                triggerErrorKey = nil
                            }
                        }
                        .compatibilityButtonStyle(.standard)
                        .controlSize(.small)
                        .font(.system(size: 12))
                    }
                }
            }
            Text(settings.voiceTriggerShortcut?.displayName(using: localization)
                ?? localization.text("voice_input.custom.unset"))
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
            if isCapturingTrigger {
                HStack {
                    Text("voice_input.custom.recording")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(Color.accentColor)
                    Spacer()
                    Button("common.action.cancel") {
                        isCapturingTrigger = false
                    }
                    .compatibilityButtonStyle(.standard)
                    .controlSize(.small)
                    .font(.system(size: 12))
                }
                ShortcutCaptureView(
                    allowsModifierChord: true,
                    onCapture: { shortcut in
                        guard shortcut.isValidVoiceTriggerShortcut else {
                            triggerErrorKey = "connection.voice_trigger_shortcut.error.modifier_required"
                            isCapturingTrigger = false
                            return
                        }
                        guard model.setVoiceTriggerShortcut(shortcut) else {
                            triggerErrorKey = "connection.voice_trigger_shortcut.error.voice_active"
                            isCapturingTrigger = false
                            return
                        }
                        triggerErrorKey = nil
                        isCapturingTrigger = false
                    },
                    onFailure: { failure in
                        isCapturingTrigger = false
                        triggerErrorKey = failure == .accessibilityPermissionRequired
                            ? "shortcut.editor.permission_required"
                            : "shortcut.editor.capture_unavailable"
                        if failure == .accessibilityPermissionRequired {
                            _ = KeyboardInjector.requestAccessibilityAccess()
                        }
                    }
                )
                .id(triggerCaptureID)
                .frame(height: 1)
            }
            if let triggerErrorKey {
                Text(LocalizedStringKey(triggerErrorKey))
                    .font(.system(size: 12))
                    .foregroundStyle(.red)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Text("voice_input.custom.detail")
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.primary.opacity(0.035), in: RoundedRectangle(cornerRadius: 10))
        .overlay {
            RoundedRectangle(cornerRadius: 10)
                .stroke(Color.primary.opacity(0.08))
        }
        .disabled(model.isVoiceTriggerShortcutEditingBlocked || !fnTapReadyForVoiceInput)
        .onChange(of: model.isVoiceTriggerShortcutEditingBlocked) { blocked in
            if blocked { isCapturingTrigger = false }
        }
        .onChange(of: fnTapReadyForVoiceInput) { ready in
            if !ready { isCapturingTrigger = false }
        }
    }

    private func columnHeader(number: Int, title: LocalizedStringKey, detail: LocalizedStringKey) -> some View {
        HStack(alignment: .top, spacing: 9) {
            Text("\(number)")
                .font(.system(size: 12, weight: .bold))
                .foregroundStyle(.white)
                .frame(width: 25, height: 25)
                .background(Circle().fill(designAccent))
            VStack(alignment: .leading, spacing: 3) {
                Text(title)
                    .font(.system(size: 15, weight: .semibold))
                Text(detail)
                    .font(.system(size: 12.5))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private var localizedToolName: String? {
        let key = settings.voiceInputTool.titleKey
        let name = localization.text(key)
        return name == key ? nil : name
    }

    private var chromecastVoiceModeControl: some View {
        let capabilities = model.chromecastVoiceCapabilities
        let offeredModes = ChromecastVoiceMode.allCases.filter { mode in
            mode != .toggle || capabilities.supportsToggleVoiceRecording
        }
        return VStack(alignment: .leading, spacing: 8) {
            Text("chromecast.mode.title")
                .font(.system(size: 12, weight: .medium))
            Picker("", selection: Binding(
                get: { model.effectiveChromecastVoiceMode },
                set: { newValue in
                    settings.chromecastVoiceMode = newValue
                    model.applyChromecastSettings()
                }
            )) {
                ForEach(offeredModes) { mode in
                    Text(localization.text(mode.localizationKey)).tag(mode)
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .controlSize(.small)
            .font(.system(size: 12))
            .frame(maxWidth: 320, alignment: .leading)
            .disabled(!settings.chromecastEnabled)
            Text(LocalizedStringKey(model.effectiveChromecastVoiceMode.detailLocalizationKey))
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

private extension VoiceKeyMode {
    var shortLocalizationKey: String {
        "voice_input.trigger.key.short.\(rawValue)"
    }
}
