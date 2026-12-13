import AppKit
import SwiftUI

/// Dedicated Voice Input settings page.
///
/// The page owns the tool/mode guide and the voice-key controls that used to be
/// shown inside the Mapping page. It only sends public shortcuts through the
/// existing Fn-tap session; it never reads or edits a third-party app.
private enum VoiceToolHandoffRole: Equatable {
    case old
    case current
}

private struct VoiceToolActionFeedback: Equatable {
    let tool: VoiceInputTool
    let outcome: VoiceInputToolActionOutcome
}

struct VoiceInputSettingsView: View {
    @ObservedObject var model: BridgeAppModel
    @ObservedObject var settings: AppSettings
    @EnvironmentObject private var localization: LocalizationStore

    @State private var isCapturingTrigger = false
    @State private var triggerErrorKey: String?
    @State private var triggerCaptureID = UUID()
    @State private var installation: [VoiceInputTool: VoiceInputToolInstallationState] = [:]
    @State private var accessibilityGranted = KeyboardInjector.isAccessibilityTrusted
    @State private var handoff: VoiceToolHandoff?
    @State private var toolActionFeedback: VoiceToolActionFeedback?
    @State private var settingsFeedback: VoiceToolActionFeedback?

    private let columnSpacing: CGFloat = 0
    private let contentPadding: CGFloat = 22

    var body: some View {
        ScrollView(.vertical, showsIndicators: false) {
            VStack(alignment: .leading, spacing: 16) {
                pageHeader
                if let handoff {
                    handoffCard(handoff)
                }
                voiceKeyPanel
                guidePanel
            }
            .padding(.horizontal, contentPadding)
            .padding(.top, 8)
            .padding(.bottom, contentPadding)
            .frame(maxWidth: .infinity, alignment: .topLeading)
        }
        .background(Color(nsColor: .controlBackgroundColor).ignoresSafeArea())
        .onAppear {
            refreshSystemState()
            if handoff == nil {
                handoff = model.pendingVoiceToolHandoff
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            refreshSystemState()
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
            if handoff?.isComplete == true {
                handoff = nil
                model.setPendingVoiceToolHandoff(nil)
            }
        }
    }

    private var visibleTools: [VoiceInputTool] {
        VoiceInputTool.pageTools { tool in
            installationState(for: tool)
        }
    }

    private func installationState(for tool: VoiceInputTool) -> VoiceInputToolInstallationState {
        if let cached = installation[tool] {
            return cached
        }
        let state = VoiceInputToolActionService.availability(for: tool)
        return state
    }

    private func refreshSystemState() {
        var updated: [VoiceInputTool: VoiceInputToolInstallationState] = [:]
        for tool in VoiceInputTool.allCases {
            updated[tool] = VoiceInputToolActionService.availability(for: tool)
        }
        installation = updated
        accessibilityGranted = KeyboardInjector.isAccessibilityTrusted

        let selected = settings.voiceInputTool
        if selected == .qianwen ||
            (selected.hidesWhenUnavailable && updated[selected] != .installed) {
            model.setVoiceInputTool(.typeless)
        }
    }

    private func selectTool(_ tool: VoiceInputTool) {
        guard !model.isVoiceTriggerShortcutEditingBlocked else { return }
        let previousTool = settings.voiceInputTool
        let previousKey = settings.voiceKeyMode
        model.setVoiceInputTool(tool)
        guard settings.voiceInputTool == tool, previousTool != tool else { return }
        let newHandoff = VoiceToolHandoff(oldTool: previousTool, oldKey: previousKey)
        handoff = newHandoff
        model.setPendingVoiceToolHandoff(newHandoff)
        toolActionFeedback = nil
        settingsFeedback = nil
        isCapturingTrigger = false
        triggerErrorKey = nil

        guard installationState(for: tool) == .installed else { return }
        let selected = tool
        VoiceInputToolActionService.activate(tool: tool) { outcome in
            guard settings.voiceInputTool == selected else { return }
            toolActionFeedback = VoiceToolActionFeedback(tool: selected, outcome: outcome)
        }
    }

    private var pageHeader: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("voice_input.title")
                .font(.system(size: 24, weight: .semibold))
            Text("voice_input.subtitle")
                .font(.system(size: 13))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func handoffCard(_ handoff: VoiceToolHandoff) -> some View {
        let done = handoff.completedCount == 2
        return VStack(alignment: .leading, spacing: 9) {
            HStack(alignment: .top, spacing: 12) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(done ? "voice_input.handoff.done" : "voice_input.handoff.title")
                        .font(.system(size: 14, weight: .semibold))
                    Text(done ? "voice_input.handoff.done_detail" : "voice_input.handoff.detail")
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 8)
                Text(done
                    ? localization.text("voice_input.handoff.aligned")
                    : String(format: localization.text("voice_input.handoff.progress"), handoff.completedCount))
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(done ? .green : .orange)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(
                        (done ? Color.green : Color.orange).opacity(0.1),
                        in: Capsule()
                    )
            }
            ProgressView(value: Double(handoff.completedCount), total: 2)
                .tint(done ? .green : .orange)
            HStack(alignment: .top, spacing: 9) {
                handoffStep(.old, handoff: handoff)
                handoffStep(.current, handoff: handoff)
            }
            Text(done ? "voice_input.handoff.done_foot" : "voice_input.handoff.foot")
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
        }
        .padding(13)
        .background(
            (done ? Color.green : Color.orange).opacity(0.07),
            in: RoundedRectangle(cornerRadius: 14)
        )
        .overlay {
            RoundedRectangle(cornerRadius: 14)
                .stroke((done ? Color.green : Color.orange).opacity(0.22))
        }
    }

    private func handoffStep(_ role: VoiceToolHandoffRole, handoff: VoiceToolHandoff) -> some View {
        let tool = role == .old ? handoff.oldTool : settings.voiceInputTool
        let keyMode = role == .old ? handoff.oldKey : settings.voiceKeyMode
        let opened = role == .old ? handoff.oldOpened : handoff.currentOpened
        let confirmed = role == .old ? handoff.oldConfirmed : handoff.currentConfirmed
        let destination = tool.settingsDestination
        let canOpen = destination != .manual
        let toolName = localizedName(tool)
        let keyName = localization.text(keyMode.localizationKey)
        let roleKey = role == .old ? "voice_input.handoff.old" : "voice_input.handoff.current"
        let noteKey = confirmed
            ? "voice_input.handoff.note.done"
            : role == .old ? "voice_input.handoff.note.old" : "voice_input.handoff.note.current"
        let instruction = handoffInstruction(
            role: role,
            tool: tool,
            toolName: toolName,
            keyName: keyName
        )
        return VStack(alignment: .leading, spacing: 7) {
            HStack(spacing: 6) {
                Text(LocalizedStringKey(roleKey))
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(role == .current ? Color.accentColor : .secondary)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(
                        (role == .current ? Color.accentColor : Color.secondary).opacity(0.1),
                        in: Capsule()
                    )
                Text(toolName)
                    .font(.system(size: 12.5, weight: .semibold))
                shortcutChip(keyName, accent: role == .current)
                Text(LocalizedStringKey(noteKey))
                    .font(.system(size: 12))
                    .foregroundStyle(confirmed ? .green : .secondary)
            }
            Text(instruction)
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 6) {
                if canOpen {
                    Button(currentHandoffOpenTitle(tool: tool, toolName: toolName)) {
                        openHandoffSettings(role)
                    }
                    .compatibilityButtonStyle(.standard)
                    .controlSize(.small)
                    .font(.system(size: 12))
                }
                Button(confirmed
                    ? localization.text("voice_input.handoff.confirmed")
                    : localization.text("voice_input.handoff.confirm")) {
                    toggleHandoffConfirmation(role)
                }
                .compatibilityButtonStyle(confirmed ? .prominent : .standard)
                .controlSize(.small)
                .font(.system(size: 12))
                .disabled(canOpen && !opened)
            }
            if canOpen && !opened {
                Text(tool.settingsDestination == .keyboardSettings
                    ? "voice_input.handoff.hint_open_keyboard"
                    : "voice_input.handoff.hint_open")
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
            } else if opened && !confirmed {
                Text("voice_input.handoff.hint_confirm")
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
            }
            if let feedback = settingsFeedback, feedback.tool == tool {
                let text = settingsFeedbackText(feedback)
                if !text.isEmpty {
                    Text(text)
                        .font(.system(size: 12))
                        .foregroundStyle(feedback.outcome == .failed || feedback.outcome == .permissionRequired
                            ? Color.red
                            : Color.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 10))
        .overlay {
            RoundedRectangle(cornerRadius: 10)
                .stroke(confirmed ? Color.green.opacity(0.3) : Color.primary.opacity(0.08))
        }
    }

    private func handoffInstruction(
        role: VoiceToolHandoffRole,
        tool: VoiceInputTool,
        toolName: String,
        keyName: String
    ) -> String {
        switch (role, tool.settingsDestination) {
        case (.old, .applicationOnly):
            return String(format: localization.text("voice_input.handoff.instruction.app_only"), toolName)
        case (.current, .applicationOnly):
            return String(format: localization.text("voice_input.handoff.instruction.app_only_current"), toolName, keyName)
        case (.old, .keyboardSettings):
            return String(format: localization.text("voice_input.handoff.instruction.keyboard_old"), toolName)
        case (.current, .keyboardSettings):
            return String(format: localization.text("voice_input.handoff.instruction.keyboard_current"), toolName, keyName)
        case (.old, .manual):
            return String(format: localization.text("voice_input.handoff.instruction.app_only"), toolName)
        case (.current, .manual):
            return String(format: localization.text("voice_input.handoff.instruction.app_only_current"), toolName, keyName)
        case (.old, .applicationMenu):
            return String(format: localization.text("voice_input.handoff.instruction.old"), toolName)
        case (.current, .applicationMenu):
            return String(format: localization.text("voice_input.handoff.instruction.current"), toolName, keyName)
        }
    }

    private func currentHandoffOpenTitle(tool: VoiceInputTool, toolName: String) -> String {
        switch tool.settingsDestination {
        case .applicationMenu:
            return String(format: localization.text("voice_input.settings.open_app_settings"), toolName)
        case .applicationOnly:
            return String(format: localization.text("voice_input.handoff.open_app"), toolName)
        case .keyboardSettings:
            return localization.text("voice_input.handoff.open_keyboard")
        case .manual:
            return localization.text("voice_input.handoff.manual")
        }
    }

    private func openHandoffSettings(_ role: VoiceToolHandoffRole) {
        guard var handoff else { return }
        let tool = role == .old ? handoff.oldTool : settings.voiceInputTool
        VoiceInputToolActionService.openSettings(tool: tool) { outcome in
            settingsFeedback = VoiceToolActionFeedback(tool: tool, outcome: outcome)
            accessibilityGranted = KeyboardInjector.isAccessibilityTrusted
            guard [.settingsOpened, .applicationOpenedWithoutSettings, .keyboardSettingsOpened].contains(outcome) else {
                return
            }
            if role == .old { handoff.oldOpened = true } else { handoff.currentOpened = true }
            self.handoff = handoff
            model.setPendingVoiceToolHandoff(handoff)
        }
    }

    private func toggleHandoffConfirmation(_ role: VoiceToolHandoffRole) {
        guard var handoff else { return }
        let tool = role == .old ? handoff.oldTool : settings.voiceInputTool
        let opened = role == .old ? handoff.oldOpened : handoff.currentOpened
        guard opened || tool.settingsDestination == .manual else { return }
        if role == .old {
            handoff.oldConfirmed.toggle()
        } else {
            handoff.currentConfirmed.toggle()
        }
        self.handoff = handoff
        model.setPendingVoiceToolHandoff(handoff)
    }

    private var voiceKeyPanel: some View {
        GlassPanel {
            VStack(alignment: .leading, spacing: 12) {
                VStack(alignment: .leading, spacing: 10) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("voice_input.voice_key.title")
                            .font(.system(size: 13, weight: .semibold))
                        Text("voice_input.voice_key.detail")
                            .font(.system(size: 12))
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    voiceKeyModeRows
                }

                if settings.voiceKeyMode != .function, settings.voiceInputTool.requiresFunctionTap {
                    NoticeInline(
                        tier: .warning,
                        title: LocalizedMessage("voice_input.voice_key.fn_required.title").text(using: localization),
                        text: localization.text("voice_input.voice_key.fn_required.detail"),
                        action: NoticeAction(title: localization.text("voice_input.voice_key.fn_required.action")) {
                            model.setVoiceKeyMode(.function)
                        }
                    )
                }

                if settings.voiceKeyMode.requiresAccessibility, !accessibilityGranted {
                    NoticeInline(
                        tier: .warning,
                        title: LocalizedMessage("voice_input.permission.title").text(using: localization),
                        text: localization.text("voice_input.permission.detail"),
                        action: NoticeAction(title: localization.text("voice_input.permission.action")) {
                            model.requestAccessibilityPermission(source: .settings)
                            accessibilityGranted = KeyboardInjector.isAccessibilityTrusted
                        }
                    )
                }

                #if SAYALL_CHROMECAST_ENABLED
                if settings.selectedRemoteProfile?.model.isChromecastRemote == true {
                    Divider()
                    chromecastVoiceModeControl
                }
                #endif
            }
        }
    }

    private var voiceKeyModeRows: some View {
        VStack(alignment: .leading, spacing: 5) {
            voiceKeyModeRow([.function])
            voiceKeyModeRow([.leftCommand, .rightCommand])
            voiceKeyModeRow([.leftOption, .rightOption])
        }
    }

    private func voiceKeyModeRow(_ modes: [VoiceKeyMode]) -> some View {
        HStack(spacing: 5) {
            ForEach(modes) { mode in
                let selected = settings.voiceKeyMode == mode
                Button {
                    model.setVoiceKeyMode(mode)
                } label: {
                    Text(LocalizedStringKey(mode.localizationKey))
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(selected ? Color.accentColor : .secondary)
                        .frame(width: 132, height: 24)
                        .background(
                            selected ? Color.accentColor.opacity(0.11) : Color.primary.opacity(0.04),
                            in: RoundedRectangle(cornerRadius: 7)
                        )
                        .overlay {
                            RoundedRectangle(cornerRadius: 7)
                                .stroke(selected ? Color.accentColor.opacity(0.45) : Color.primary.opacity(0.08))
                        }
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(selected ? .isSelected : [])
            }
        }
    }

    private var guidePanel: some View {
        GlassPanel {
            HStack(alignment: .top, spacing: columnSpacing) {
                toolColumn
                columnDivider
                triggerColumn
                columnDivider
                instructionsColumn
            }
            .padding(.vertical, 4)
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
        VStack(alignment: .leading, spacing: 12) {
            columnHeader(
                number: 1,
                title: "voice_input.column.tool.title",
                detail: "voice_input.column.tool.detail"
            )
            VStack(spacing: 7) {
                ForEach(visibleTools) { tool in
                    toolButton(tool)
                }
            }
        }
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
                    .stroke(selected ? Color.accentColor : Color.secondary.opacity(0.45), lineWidth: selected ? 5 : 1.5)
                    .frame(width: 16, height: 16)
                    .background(Circle().fill(Color(nsColor: .controlBackgroundColor)))
                    .padding(.top, 2)
                VStack(alignment: .leading, spacing: 2) {
                    Text(LocalizedStringKey(tool.titleKey))
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(.primary)
                    Text(LocalizedStringKey(tool.detailKey))
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
                toolStatusBadge(tool)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 9)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                selected ? Color.accentColor.opacity(0.09) : Color.primary.opacity(0.035),
                in: RoundedRectangle(cornerRadius: 10)
            )
            .overlay {
                RoundedRectangle(cornerRadius: 10)
                    .stroke(selected ? Color.accentColor.opacity(0.5) : Color.primary.opacity(0.08))
            }
            .opacity(blocked ? 0.55 : 1)
        }
        .buttonStyle(.plain)
        .disabled(blocked)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private func toolStatusBadge(_ tool: VoiceInputTool) -> some View {
        let state = installationState(for: tool)
        let textKey: String
        let color: Color
        switch state {
        case .installed:
            textKey = "voice_input.tool.status.installed"
            color = .green
        case .notInstalled:
            textKey = "voice_input.tool.status.not_installed"
            color = .orange
        case .manual:
            textKey = "voice_input.tool.status.manual"
            color = .secondary
        }
        return Text(LocalizedStringKey(textKey))
            .font(.system(size: 12, weight: .semibold))
            .foregroundStyle(color)
            .padding(.horizontal, 6)
            .padding(.vertical, 3)
            .background(color.opacity(0.1), in: Capsule())
    }

    private var triggerColumn: some View {
        VStack(alignment: .leading, spacing: 12) {
            columnHeader(
                number: 2,
                title: "voice_input.column.trigger.title",
                detail: triggerColumnDetail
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
                    .font(.system(size: 12, weight: .medium))
                }
                .buttonStyle(.plain)
            }
            toolAvailabilityCard
            if installationState(for: settings.voiceInputTool) != .notInstalled {
                if settings.voiceInputTool == .typeless {
                    typelessModeCards
                } else if settings.voiceInputTool == .other {
                    customTriggerCard(title: "voice_input.custom.title")
                } else {
                    holdModeInfo
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .topLeading)
    }

    @ViewBuilder
    private var toolAvailabilityCard: some View {
        let tool = settings.voiceInputTool
        let state = installationState(for: tool)
        let toolName = localizedName(tool)
        switch state {
        case .notInstalled:
            HStack(alignment: .top, spacing: 10) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .foregroundStyle(.orange)
                VStack(alignment: .leading, spacing: 3) {
                    Text(String(format: localization.text("voice_input.tool.unavailable.title"), toolName))
                        .font(.system(size: 12.5, weight: .semibold))
                    Text(String(
                        format: localization.text(tool.isInputMethod
                            ? "voice_input.tool.unavailable.input_detail"
                            : "voice_input.tool.unavailable.app_detail"),
                        toolName
                    ))
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 8)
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
            .background(Color.orange.opacity(0.08), in: RoundedRectangle(cornerRadius: 10))
            .overlay {
                RoundedRectangle(cornerRadius: 10)
                    .stroke(Color.orange.opacity(0.25))
            }
        case .installed:
            VStack(alignment: .leading, spacing: 7) {
                let feedback = toolActionFeedbackText(for: tool)
                if !feedback.isEmpty {
                    Text(feedback)
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                }
                HStack(spacing: 7) {
                    if tool.isInputMethod {
                        Button(localization.text("voice_input.tool.action.switch_input")) {
                            activateTool(tool)
                        }
                        .compatibilityButtonStyle(.standard)
                        .controlSize(.small)
                        .font(.system(size: 12))
                        Button(localization.text("voice_input.settings.open_keyboard")) {
                            openToolSettings(tool)
                        }
                        .compatibilityButtonStyle(.standard)
                        .controlSize(.small)
                        .font(.system(size: 12))
                    } else if tool.isApplication {
                        Button(localization.text("voice_input.tool.action.open_app")) {
                            activateTool(tool)
                        }
                        .compatibilityButtonStyle(.standard)
                        .controlSize(.small)
                        .font(.system(size: 12))
                        if tool.settingsDestination == .applicationMenu {
                            Button(String(
                                format: localization.text("voice_input.settings.open_app_settings"),
                                toolName
                            )) {
                                openToolSettings(tool)
                            }
                            .compatibilityButtonStyle(.standard)
                            .controlSize(.small)
                            .font(.system(size: 12))
                        }
                    }
                }
                if tool.isApplication && tool.settingsDestination == .applicationOnly {
                    Text(String(
                        format: localization.text("voice_input.settings.app_only_hint"),
                        toolName
                    ))
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                }
                if let feedback = settingsFeedback, feedback.tool == tool {
                    Text(settingsFeedbackText(feedback))
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .padding(10)
            .background(Color.primary.opacity(0.035), in: RoundedRectangle(cornerRadius: 10))
            .overlay {
                RoundedRectangle(cornerRadius: 10)
                    .stroke(Color.primary.opacity(0.08))
            }
        case .manual:
            EmptyView()
        }
    }

    private func toolActionFeedbackText(for tool: VoiceInputTool) -> String {
        guard let feedback = toolActionFeedback, feedback.tool == tool else { return "" }
        let name = localizedName(tool)
        switch feedback.outcome {
        case .inputSourceSwitched:
            return String(format: localization.text("voice_input.tool.activate.switched"), name)
        case .applicationOpened:
            return String(format: localization.text("voice_input.tool.activate.opened"), name)
        case .failed, .unavailable:
            return localization.text("voice_input.settings.result.failed")
        default:
            return ""
        }
    }

    private func settingsFeedbackText(_ feedback: VoiceToolActionFeedback) -> String {
        let name = localizedName(feedback.tool)
        switch feedback.outcome {
        case .applicationOpenedWithoutSettings:
            return String(format: localization.text("voice_input.settings.result.app_only"), name)
        case .keyboardSettingsOpened:
            return localization.text("voice_input.settings.result.keyboard")
        case .permissionRequired:
            return localization.text("voice_input.settings.result.permission")
        case .failed, .unavailable:
            return localization.text("voice_input.settings.result.failed")
        case .settingsOpened, .applicationOpened, .inputSourceSwitched, .manual:
            return ""
        }
    }

    private func activateTool(_ tool: VoiceInputTool) {
        VoiceInputToolActionService.activate(tool: tool) { outcome in
            toolActionFeedback = VoiceToolActionFeedback(tool: tool, outcome: outcome)
        }
    }

    private func openToolSettings(_ tool: VoiceInputTool) {
        VoiceInputToolActionService.openSettings(tool: tool) { outcome in
            settingsFeedback = VoiceToolActionFeedback(tool: tool, outcome: outcome)
            accessibilityGranted = KeyboardInjector.isAccessibilityTrusted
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
            ForEach(VoiceInputMode.allCases) { mode in
                typelessModeButton(mode)
            }
            if settings.voiceInputMode == .custom {
                customTriggerCard(title: "voice_input.custom.title")
            }
        }
    }

    private func typelessModeButton(_ mode: VoiceInputMode) -> some View {
        let selected = settings.voiceInputMode == mode
        let enabled = fnTapReadyForVoiceInput && !model.isVoiceTriggerShortcutEditingBlocked
        return Button {
            model.setVoiceInputMode(mode)
        } label: {
            HStack(alignment: .top, spacing: 9) {
                Text(LocalizedStringKey(mode.titleKey))
                    .font(.system(size: 13, weight: .semibold))
                    .frame(width: 68, alignment: .leading)
                    .multilineTextAlignment(.leading)
                VStack(alignment: .leading, spacing: 2) {
                    Text(modeSubtitle(mode))
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
                if selected {
                    Image(systemName: "checkmark")
                        .font(.system(size: 11, weight: .bold))
                        .foregroundStyle(Color.accentColor)
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 9)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                selected ? Color.accentColor.opacity(0.09) : Color.primary.opacity(0.035),
                in: RoundedRectangle(cornerRadius: 10)
            )
            .overlay {
                RoundedRectangle(cornerRadius: 10)
                    .stroke(selected ? Color.accentColor.opacity(0.5) : Color.primary.opacity(0.08))
            }
            .opacity(enabled ? 1 : 0.55)
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private var fnTapReadyForVoiceInput: Bool {
        settings.voiceKeyMode == .function && settings.voiceFnTapModeEnabled
    }

    private func modeSubtitle(_ mode: VoiceInputMode) -> LocalizedStringKey {
        let keyName = localization.text(settings.voiceKeyMode.localizationKey)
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

    @ViewBuilder
    private var triggerPreview: some View {
        if let shortcut = previewStartShortcut {
            VStack(alignment: .leading, spacing: 7) {
                Text("voice_input.preview.title")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(.secondary)
                HStack(spacing: 7) {
                    shortcutChip(shortcut.displayName(using: localization), accent: true)
                    Text("→")
                        .foregroundStyle(.secondary)
                    shortcutChip(previewEndShortcut, accent: true)
                }
                Text("voice_input.preview.start_end")
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
            }
            .padding(10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.primary.opacity(0.035), in: RoundedRectangle(cornerRadius: 10))
        }
    }

    private var previewStartShortcut: CustomKeyboardShortcut? {
        settings.voiceInputTool.triggerPlan(
            mode: settings.voiceInputMode,
            customShortcut: settings.voiceTriggerShortcut
        ).startShortcut
    }

    private var previewEndShortcut: String {
        settings.voiceInputTool.triggerPlan(
            mode: settings.voiceInputMode,
            customShortcut: settings.voiceTriggerShortcut
        ).stopsWithFunctionKey ? "fn" : (settings.voiceTriggerShortcut?.displayName(using: localization) ?? "fn")
    }

    private func shortcutChip(_ text: String, accent: Bool) -> some View {
        Text(text)
            .font(.system(size: 12, weight: .semibold, design: .monospaced))
            .padding(.horizontal, 7)
            .padding(.vertical, 4)
            .background(
                accent ? Color.accentColor.opacity(0.12) : Color.primary.opacity(0.06),
                in: RoundedRectangle(cornerRadius: 6)
            )
            .overlay {
                RoundedRectangle(cornerRadius: 6)
                    .stroke(accent ? Color.accentColor.opacity(0.3) : Color.primary.opacity(0.12))
            }
    }

    private var holdModeInfo: some View {
        VStack(alignment: .leading, spacing: 8) {
            NoticeInline(
                tier: .tip,
                title: LocalizedMessage("voice_input.hold.title").text(using: localization),
                text: localization.text("voice_input.hold.detail")
            )
        }
    }

    private var instructionsColumn: some View {
        VStack(alignment: .leading, spacing: 12) {
            columnHeader(
                number: 3,
                title: "voice_input.column.instructions.title",
                detail: "voice_input.column.instructions.detail"
            )
            if installationState(for: settings.voiceInputTool) == .notInstalled {
                Text(String(
                    format: localization.text("voice_input.tool.unavailable.steps_hint"),
                    localizedToolName ?? ""
                ))
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 2)
            } else {
                if settings.voiceInputTool.requiresFunctionTap {
                    fnTapControl
                }
                instructionSection(title: "voice_input.setup.title", steps: setupSteps)
                instructionSection(title: "voice_input.use.title", steps: useSteps)
                relationshipNote
                if settings.voiceInputTool == .other {
                    VStack(alignment: .leading, spacing: 3) {
                        Text("voice_input.relationship.custom.title")
                            .font(.system(size: 12, weight: .semibold))
                        Text("voice_input.relationship.custom.detail")
                            .font(.system(size: 12))
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .padding(10)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Color.orange.opacity(0.08), in: RoundedRectangle(cornerRadius: 10))
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .topLeading)
    }

    private var fnTapControl: some View {
        HStack(alignment: .top, spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text("voice_input.fn_tap.title")
                    .font(.system(size: 13, weight: .semibold))
                Text("voice_input.fn_tap.detail")
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 8)
            Toggle("", isOn: Binding(
                get: { settings.voiceFnTapModeEnabled },
                set: { model.setVoiceFnTapModeEnabled($0) }
            ))
            .labelsHidden()
            .toggleStyle(.switch)
            .controlSize(.small)
            .font(.system(size: 12))
            .disabled(settings.voiceKeyMode != .function)
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.accentColor.opacity(0.07), in: RoundedRectangle(cornerRadius: 10))
        .overlay {
            RoundedRectangle(cornerRadius: 10)
                .stroke(Color.accentColor.opacity(0.2))
        }
    }

    private func instructionSection(title: LocalizedStringKey, steps: [String]) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title)
                .font(.system(size: 12.5, weight: .semibold))
            VStack(alignment: .leading, spacing: 5) {
                ForEach(Array(steps.enumerated()), id: \.offset) { index, step in
                    HStack(alignment: .top, spacing: 7) {
                        Text("\(index + 1).")
                            .font(.system(size: 12, weight: .semibold, design: .monospaced))
                            .foregroundStyle(Color.accentColor)
                        Text(attributedInstruction(step))
                            .font(.system(size: 12))
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
        }
        .padding(.top, 2)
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
        let keyName = localization.text(settings.voiceKeyMode.localizationKey)
        let typelessKeyName = localization.text(VoiceKeyMode.function.localizationKey)
        switch settings.voiceInputTool {
        case .typeless:
            switch settings.voiceInputMode {
            case .dictation:
                return [
                    mic,
                    String(format: localization.text("voice_input.steps.typeless_keep_key"), typelessKeyName),
                    localization.text("voice_input.steps.typeless_enable_fn_tap"),
                ]
            case .translate:
                return [
                    mic,
                    String(format: localization.text("voice_input.steps.typeless_translate_shortcut_key"), typelessKeyName),
                    localization.text("voice_input.steps.typeless_enable_fn_tap"),
                ]
            case .ask:
                return [
                    mic,
                    String(format: localization.text("voice_input.steps.typeless_ask_shortcut_key"), typelessKeyName),
                    localization.text("voice_input.steps.typeless_enable_fn_tap"),
                ]
            case .custom:
                return [
                    mic,
                    String(format: localization.text("voice_input.steps.custom_shortcut"), toolName),
                    localization.text("voice_input.steps.typeless_enable_fn_tap"),
                ]
            }
        case .other:
            return [
                mic,
                String(format: localization.text("voice_input.steps.custom_shortcut"), toolName),
                localization.text("voice_input.steps.enable_fn_tap"),
            ]
        case .qianwen:
            let alignment = settings.voiceKeyMode == .rightOption
                ? localization.text("voice_input.steps.qianwen_aligned")
                : String(
                    format: localization.text("voice_input.steps.hold_align_key"),
                    keyName,
                    toolName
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
                    keyName,
                    toolName
                ),
            ]
        }
    }

    private var useSteps: [String] {
        guard let toolName = localizedToolName else { return [] }
        switch settings.voiceInputTool {
        case .typeless:
            return [
                localization.text("voice_input.steps.hold_remote"),
                localization.text("voice_input.steps.speak_release"),
                localization.text("voice_input.steps.typeless_finish"),
            ]
        case .other:
            return [
                localization.text("voice_input.steps.hold_remote"),
                localization.text("voice_input.steps.speak_release"),
                localization.text("voice_input.steps.custom_finish"),
            ]
        default:
            return [
                localization.text("voice_input.steps.hold_remote"),
                localization.text("voice_input.steps.speak_release"),
                String(format: localization.text("voice_input.steps.hold_finish"), toolName),
            ]
        }
    }

    @ViewBuilder
    private var relationshipNote: some View {
        if settings.voiceInputTool == .typeless {
            let isCombo = settings.voiceInputMode == .translate || settings.voiceInputMode == .ask
            let isCustom = settings.voiceInputMode == .custom
            VStack(alignment: .leading, spacing: 3) {
                Text(isCombo
                    ? "voice_input.relationship.combo.title"
                    : isCustom
                        ? "voice_input.relationship.custom.title"
                        : "voice_input.relationship.dictation.title")
                    .font(.system(size: 12, weight: .semibold))
                Text(isCombo
                    ? "voice_input.relationship.combo.detail"
                    : isCustom
                        ? "voice_input.relationship.custom.detail"
                        : "voice_input.relationship.dictation.detail")
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                isCustom ? Color.orange.opacity(0.08) : Color.accentColor.opacity(0.06),
                in: RoundedRectangle(cornerRadius: 10)
            )
        }
    }

    private var customTriggerCard: some View {
        customTriggerCard(title: "voice_input.custom.title")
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
                    .compatibilityButtonStyle(.standard)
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
                .frame(width: 22, height: 22)
                .background(Circle().fill(Color.accentColor))
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.system(size: 14, weight: .semibold))
                Text(detail)
                    .font(.system(size: 12))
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

    #if SAYALL_CHROMECAST_ENABLED
    private var chromecastVoiceModeControl: some View {
        let capabilities = model.selectedRemoteVoiceCapabilities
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
    #endif
}
