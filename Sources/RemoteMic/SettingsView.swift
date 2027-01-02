import AppKit
import Charts
import Combine
import CoreBluetooth
import CoreText
import SayAllMacRemoteCore
import SayAllMacRemoteUI
#if SAYALL_CHROMECAST_ENABLED && canImport(SayAllChromecast)
import SayAllChromecast
#endif
#if SAYALL_SIRI_REMOTE_ENABLED && canImport(SayAllSiriRemote)
import SayAllSiriRemote
#endif
import SwiftUI
import UniformTypeIdentifiers

struct SettingsSection: RawRepresentable, Hashable, CaseIterable, Identifiable {
    let rawValue: String
    init(rawValue: String) { self.rawValue = rawValue }
    static let connection = SettingsSection(rawValue: "connection")
    static let privateFeature = SettingsSection(rawValue: "privateFeature")
    static let macros = SettingsSection(rawValue: "macros")
    static let buttonProfiles = SettingsSection(rawValue: "buttonProfiles")
    static let membership = SettingsSection(rawValue: "membership")
    static let mapping = SettingsSection(rawValue: "mapping")
    static let voiceInput = SettingsSection(rawValue: "voiceInput")
    /// 「聚焦与翻页」：输入框聚焦与翻页滚动按 App 单独配置，和按键页的按键绑定互不影响。
    static let applications = SettingsSection(rawValue: "applications")
    static let statistics = SettingsSection(rawValue: "statistics")
    static let transcripts = SettingsSection(rawValue: "transcripts")
    static let commonPhrases = SettingsSection(rawValue: "commonPhrases")
    static let permissions = SettingsSection(rawValue: "permissions")
    static let about = SettingsSection(rawValue: "about")
    static let allCases: [SettingsSection] = [.connection, .privateFeature, .macros, .buttonProfiles, .membership, .mapping, .voiceInput, .applications, .statistics, .transcripts, .commonPhrases, .permissions, .about]
    static func supplemental(_ id: String) -> SettingsSection { SettingsSection(rawValue: "supplemental:" + id) }
    var supplementalID: String? { rawValue.hasPrefix("supplemental:") ? String(rawValue.dropFirst(13)) : nil }
    var id: String { rawValue }

    var titleKey: String {
        switch self {
        case .connection: return "settings.section.connection"
        case .privateFeature: return ""
        case .macros: return ""
        case .buttonProfiles: return ""
        case .membership: return ""
        case .mapping: return "settings.section.buttons"
        case .voiceInput: return "settings.section.voice_input"
        case .applications: return "settings.section.applications"
        case .statistics: return "settings.section.statistics"
        case .commonPhrases: return "common_phrases.title"
        case .transcripts: return "settings.section.transcripts"
        case .permissions: return "settings.section.permissions"
        case .about: return "settings.section.settings"
        default: return ""
        }
    }

    var title: String {
        titleKey
    }

    var systemImage: String {
        switch self {
        case .connection: return "link"
        case .privateFeature: return "sparkles"
        case .macros: return "command.square"
        case .buttonProfiles: return "rectangle.3.group"
        case .membership: return "crown.fill"
        case .mapping: return "keyboard"
        case .voiceInput: return "waveform"
        case .applications: return "square.grid.2x2"
        case .statistics: return "person.crop.circle"
        case .commonPhrases: return "text.quote"
        case .transcripts: return "text.bubble.fill"
        case .permissions: return "shield.lefthalf.filled"
        case .about: return "gearshape"
        default: return "square"
        }
    }
}

enum SettingsPermissionKind {
    case bluetooth
    case inputMonitoring
    case accessibility
    case automation
}

enum SettingsPermissionAction: Equatable {
    case request
    case openSystemSettings(String)

    var titleKey: String {
        switch self {
        case .request:
            "permission.action.request"
        case .openSystemSettings:
            "permission.action.open_settings"
        }
    }
}

enum SettingsAutomationAuthorizationResult: Equatable {
    case granted
    case denied
    case refresh
}

struct SettingsDiagnosticSnapshot: Equatable {
    let appVersion: String
    let bluetoothGranted: Bool
    let inputMonitoringGranted: Bool
    let accessibilityGranted: Bool
    let runtimeLogAvailable: Bool
    var remoteSessionError: HostRemoteSessionError? = nil

    var summary: String {
        [
            "SayAll settings diagnostics",
            "app_version=\(appVersion)",
            "permission_bluetooth=\(bluetoothGranted)",
            "permission_input_monitoring=\(inputMonitoringGranted)",
            "permission_accessibility=\(accessibilityGranted)",
            "runtime_log_available=\(runtimeLogAvailable)",
        ].joined(separator: "\n") + (remoteSessionError.map {
            "\nremote_session " + $0.diagnosticFields
        } ?? "")
    }

    var auditLog: String {
        "SETTINGS DIAGNOSTICS copied permission_bluetooth=\(bluetoothGranted) " +
            "permission_input_monitoring=\(inputMonitoringGranted) " +
            "permission_accessibility=\(accessibilityGranted)"
    }
}

enum RemoteBatteryPresentationPolicy {
    static func shouldShowBattery(
        model: XiaomiRemoteModel,
        level: Int?,
        powerState: RemotePowerState?
    ) -> Bool {
        // Chromecast 不宣告电池能力，界面不得显示永远是「未知」的电量位。
        guard !model.isChromecastRemote else { return false }
        guard model.isAppleSiriRemote else { return true }
        guard level == nil else { return true }
        return powerState == .charging || powerState == .externalPower
    }
}

enum SettingsPageBehavior {
    static let sidebarTopDragHeight: CGFloat = 5

    /// 按键页设备区的固定卡片尺寸。三行设备卡的自然高度为 `72`，
    /// 未连接空状态必须使用同一宽高，切换连接状态时页头才不会被撑高或压矮。
    static let mappingRemoteCardWidth: CGFloat = 232
    static let mappingRemoteCardHeight: CGFloat = 72

    /// 侧边栏宽度按内容量出来：文字到左边界和到右边界都保持 `sidebarRowInset`，
    /// 不再用固定宽度把多余空白全部堆在文字右侧。
    static let sidebarRowInset: CGFloat = 15
    static let sidebarRowIconWidth: CGFloat = 18
    static let sidebarRowIconSpacing: CGFloat = 8
    static let sidebarRowFontSize: CGFloat = 13
    static let sidebarHeaderIconWidth: CGFloat = 44
    static let sidebarHeaderIconSpacing: CGFloat = 8
    static let sidebarHeaderTitleFontSize: CGFloat = 16
    static let sidebarHeaderVersionFontSize: CGFloat = 12
    static let sidebarWidthBounds: ClosedRange<CGFloat> = 104...136

    static func sidebarWidth(
        headerTitleWidth: CGFloat,
        headerVersionWidth: CGFloat,
        rowLabelWidths: [CGFloat]
    ) -> CGFloat {
        let headerTextWidth = max(headerTitleWidth, headerVersionWidth)
        let headerWidth = sidebarRowInset * 2
            + sidebarHeaderIconWidth
            + sidebarHeaderIconSpacing
            + headerTextWidth
        let rowWidth = (rowLabelWidths.max() ?? 0)
            + sidebarRowInset * 2
            + sidebarRowIconWidth
            + sidebarRowIconSpacing
        let natural = max(headerWidth, rowWidth).rounded(.up)
        return min(max(natural, sidebarWidthBounds.lowerBound), sidebarWidthBounds.upperBound)
    }

    /// 与 `SettingsSidebarRow`、侧边栏页头一致的字重，用于预估文字宽度。
    static func sidebarTextWidth(
        _ text: String,
        size: CGFloat,
        weight: NSFont.Weight = .semibold
    ) -> CGFloat {
        let font = NSFont.systemFont(ofSize: size, weight: weight)
        return text
            .split(separator: "\n", omittingEmptySubsequences: false)
            .map { ($0 as NSString).size(withAttributes: [.font: font]).width }
            .max() ?? 0
    }

    /// 侧边栏页头使用品牌字体（Oxanium），宽度必须按同一字体测量，否则会低估。
    static func sidebarHeaderTextWidth(_ text: String) -> CGFloat {
        let font = NSFont(name: "Oxanium-SemiBold", size: sidebarHeaderTitleFontSize)
            ?? NSFont.systemFont(ofSize: sidebarHeaderTitleFontSize, weight: .semibold)
        return text
            .split(separator: "\n", omittingEmptySubsequences: false)
            .map { ($0 as NSString).size(withAttributes: [.font: font]).width }
            .max() ?? 0
    }

    static let sidebarSectionOrder: [SettingsSection] = [
        .mapping,
        .voiceInput,
        .applications,
        .macros,
        .buttonProfiles,
        .membership,
        .connection,
        .transcripts,
        .privateFeature,
        .about,
        .statistics,
    ]

    /// ⌘1–⌘9 的固定页签映射。
    ///
    /// 用固定身份而不是「当前可见顺序」：会员开通 / 私有功能启停会增删侧边栏行，
    /// `sidebarSections()` 还会在第 5 项后插入 supplemental 动态页，按位置映射会让
    /// 同一个 ⌘N 悄悄指向别的页面。固定映射下不可见的目标只是「无效」，不会串位。
    static let sidebarShortcutOrder: [SettingsSection] = [
        .mapping,
        .applications,
        .macros,
        .buttonProfiles,
        .membership,
        .connection,
        .transcripts,
        .about,
        .statistics,
        .voiceInput,
    ]

    /// 返回页签对应的单字符快捷键；第 10 项使用 `0`，避免给已有页签改号。
    static func shortcutKey(for index: Int) -> String? {
        guard sidebarShortcutOrder.indices.contains(index) else { return nil }
        return index < 9 ? String(index + 1) : "0"
    }

    /// 把用户按下的数字键映射成 `sidebarShortcutOrder` 的 1-based 下标。
    static func shortcutIndex(forDigit digit: String) -> Int? {
        if digit == "0" {
            return sidebarShortcutOrder.indices.contains(9) ? 10 : nil
        }
        guard let number = Int(digit), (1...9).contains(number),
              number <= sidebarShortcutOrder.count
        else { return nil }
        return number
    }

    static func sidebarSections(
        privateFeatureVisible: Bool,
        macroFeatureVisible: Bool,
        buttonProfilesVisible: Bool,
        membershipVisible: Bool,
        supplementalPageIDs: [String] = []
    ) -> [SettingsSection] {
        // 补充页插在固定入口之后；「按键 / 聚焦与翻页」属于最前面的固定入口。
        let sections = Array(sidebarSectionOrder.prefix(5)) + supplementalPageIDs.map(SettingsSection.supplemental) + Array(sidebarSectionOrder.dropFirst(5))
        return sections.filter {
            switch $0 {
            case .privateFeature: privateFeatureVisible
            case .macros: macroFeatureVisible
            case .buttonProfiles: buttonProfilesVisible
            case .membership: membershipVisible
            default: true
            }
        }
    }

    static func initialSection(
        requestedSection: SettingsSection?,
        privateFeatureVisible: Bool,
        macroFeatureVisible: Bool,
        buttonProfilesVisible: Bool,
        membershipVisible: Bool
    ) -> SettingsSection {
        requestedSection ?? sidebarSections(
            privateFeatureVisible: privateFeatureVisible,
            macroFeatureVisible: macroFeatureVisible,
            buttonProfilesVisible: buttonProfilesVisible,
            membershipVisible: membershipVisible
        ).first ?? .about
    }

    static func visibleSection(for requestedSection: SettingsSection) -> SettingsSection {
        requestedSection == .permissions ? .about : requestedSection
    }

    static func showsUpdateBadge(
        for section: SettingsSection,
        hasUnseenUpdate: Bool
    ) -> Bool {
        section == .about && hasUnseenUpdate
    }

    static func marksUpdateAsSeen(whenSelecting section: SettingsSection) -> Bool {
        section == .about
    }

    static func sidebarAccountTitle(accountDisplayName: String?, loginTitle: String) -> String {
        guard let accountDisplayName else { return loginTitle }
        let title = accountDisplayName.trimmingCharacters(in: .whitespacesAndNewlines)
        return title.isEmpty ? loginTitle : title
    }

    static func permissionAction(
        for permission: SettingsPermissionKind,
        isGranted: Bool
    ) -> SettingsPermissionAction {
        switch permission {
        case .bluetooth:
            .openSystemSettings("x-apple.systempreferences:com.apple.BluetoothSettings")
        case .inputMonitoring:
            isGranted
                ? .openSystemSettings(
                    "x-apple.systempreferences:com.apple.preference.security?Privacy_ListenEvent"
                )
                : .request
        case .accessibility:
            isGranted
                ? .openSystemSettings(
                    "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility"
                )
                : .request
        case .automation:
            isGranted
                ? .openSystemSettings(SystemAppearanceController.automationSettingsURL)
                : .request
        }
    }

    static func automationAuthorizationResult(
        for outcome: SystemAppearanceAuthorizationOutcome
    ) -> SettingsAutomationAuthorizationResult {
        switch outcome {
        case .authorized:
            .granted
        case .permissionDenied:
            .denied
        case .timedOut, .failed:
            .refresh
        }
    }

    static let bluetoothPrivacyAction = SettingsPermissionAction.openSystemSettings(
        "x-apple.systempreferences:com.apple.preference.security?Privacy_Bluetooth"
    )

    static func perform(
        _ action: SettingsPermissionAction,
        requestPermission: () -> Void,
        openSystemSettings: (String) -> Void
    ) {
        switch action {
        case .request:
            requestPermission()
        case let .openSystemSettings(url):
            openSystemSettings(url)
        }
    }

    static func copyDiagnosticSummary(
        _ snapshot: SettingsDiagnosticSnapshot,
        writeToPasteboard: (String) -> Void,
        writeAuditLog: (String) -> Void
    ) {
        writeToPasteboard(snapshot.summary)
        writeAuditLog(snapshot.auditLog)
    }
}

private enum BrandFont {
    static func sidebarTitleFont(size: CGFloat) -> Font {
        _ = font
        return NSFont(name: "Oxanium-SemiBold", size: size).map(Font.init)
            ?? .system(size: size, weight: .semibold)
    }

    static let font: Font = {
        if let url = RemoteMicResourceBundle.mainOrDevelopment.url(
            forResource: "oxanium-semibold",
            withExtension: "ttf",
            subdirectory: "Fonts"
        ) {
            CTFontManagerRegisterFontsForURL(url as CFURL, .process, nil)
        }
        return NSFont(name: "Oxanium-SemiBold", size: 18).map(Font.init)
            ?? .system(size: 18, weight: .semibold)
    }()
}

extension BridgeAppModel: WebRemoteSessionModel {}

private enum PermissionVisualState {
    case granted
    case pending

    func title(using localization: LocalizationStore) -> String {
        switch self {
        case .granted: return localization.text("permission.status.enabled")
        case .pending: return localization.text("permission.status.pending")
        }
    }

    var tint: Color {
        switch self {
        case .granted: return .green
        case .pending: return .orange
        }
    }
}

private final class ScrollRegionLearningSession {
    var point: CGPoint?
    var monitor: Any?

    static func finish(_ session: ScrollRegionLearningSession) {
        if let monitor = session.monitor { NSEvent.removeMonitor(monitor) }
        session.monitor = nil
    }
}

private struct ShortcutEditingTarget: Identifiable, Equatable {
    let button: RemoteButton
    let trigger: ButtonTrigger

    var id: String { "\(button.rawValue)-\(trigger.rawValue)" }
}

private struct ShortcutCaptureFeedback: Equatable {
    enum Result: Equatable {
        case succeeded
        case failed(ShortcutCaptureStartFailure)
    }

    let contextID: String
    let result: Result
}

private enum CustomApplicationLearningState: Equatable {
    case recording
    case succeeded
    case failed
    case applicationMissing
    case openFailed

    var messageKey: String {
        switch self {
        case .recording: return "custom_application.accessibility.learning"
        case .succeeded: return "custom_application.accessibility.learn_succeeded"
        case .failed: return "custom_application.accessibility.learn_failed"
        case .applicationMissing: return "custom_application.error.not_installed"
        case .openFailed: return "custom_application.error.open_failed"
        }
    }

    var tint: Color {
        switch self {
        case .recording: return .orange
        case .succeeded: return .green
        case .failed, .applicationMissing, .openFailed: return .red
        }
    }

    var systemImage: String {
        switch self {
        case .recording: return "timer"
        case .succeeded: return "checkmark.circle.fill"
        case .failed, .applicationMissing, .openFailed: return "exclamationmark.triangle.fill"
        }
    }
}

private struct ConfigurationStatus {
    let message: LocalizedMessage
    let tier: NoticeTier
}

enum MappingActionFilter: String, CaseIterable, Identifiable {
    case all
    /// 按住和按键速度不是动作分类：它们各自渲染一整块设置面板，
    /// 因此不参与 `includes(_:)` 的候选过滤。
    case basicKeys
    case customShortcuts
    case systemAndMedia
    case custom
    case combinations
    case commonPhrases
    case panels
    case applications
    /// Apple Remote 的触摸面设置，替换鼠标动作分类。
    case touch
    case mouse
    case hold
    case buttonSpeed

    var id: String { rawValue }

    /// 把动作分类映射成对应的胶囊：点按键时直接落在它已配置的那一类。
    init(category: ButtonActionCategory) {
        switch category {
        case .basicKeys: self = .basicKeys
        case .customShortcuts: self = .customShortcuts
        case .systemAndMedia: self = .systemAndMedia
        case .mouse: self = .mouse
        case .custom: self = .custom
        case .combinations: self = .combinations
        case .commonPhrases: self = .commonPhrases
        case .panels: self = .panels
        case .applications: self = .applications
        }
    }

    /// 点按键时落在哪颗胶囊：已配置动作决定分类，未配置（禁用）回落到「全部」。
    /// 触摸面遥控器用「触摸」胶囊替代「鼠标」；动作分类为鼠标时回落到「全部」，
    /// 保留动作编辑入口，同时胶囊行始终由 `visibleCases` 提供「触摸」。
    static func configuredAction(
        _ category: ButtonActionCategory?,
        macroFeatureVisible: Bool,
        touchSurfaceVisible: Bool
    ) -> Self {
        guard let category else { return .all }
        let filter = MappingActionFilter(category: category)
        let visible = visibleCases(
            macroFeatureVisible: macroFeatureVisible,
            touchSurfaceVisible: touchSurfaceVisible
        )
        return visible.contains(filter) ? filter : .all
    }

    /// 公开构建没有注入 Macro Package：此时不显示「组合动作」胶囊，
    /// 而不是让用户点进一个空分类。
    static func visibleCases(
        macroFeatureVisible: Bool,
        touchSurfaceVisible: Bool = false
    ) -> [Self] {
        var cases: [Self] = [.all, .basicKeys, .customShortcuts, .systemAndMedia, .custom]
        if macroFeatureVisible {
            cases.append(.combinations)
        }
        cases.append(contentsOf: [.commonPhrases, .panels, .applications])
        cases.append(touchSurfaceVisible ? .touch : .mouse)
        cases.append(contentsOf: [.hold, .buttonSpeed])
        return cases
    }

    /// 胶囊按钮空间有限：标签只描述"去哪一类"，分组标题仍用全称。
    /// 两种语言分开维护，避免英文长名称在 800pt 宽窗口被截断。
    var localizationKey: String {
        switch self {
        case .all: return "button_mapping.action_filter.all"
        case .basicKeys: return "button_mapping.action_filter.basic_keys"
        case .customShortcuts: return "button_mapping.action_filter.custom_shortcuts"
        case .systemAndMedia: return "button_mapping.action_filter.system_and_media"
        case .touch: return "button_mapping.action_filter.touch"
        case .mouse: return "button_mapping.action_filter.mouse"
        case .custom: return "button_mapping.action_filter.custom"
        case .combinations: return "button_mapping.action_filter.combinations"
        case .commonPhrases: return "button_mapping.action_filter.common_phrases"
        case .panels: return "button_mapping.action_filter.panels"
        case .applications: return "button_mapping.action_filter.applications"
        case .hold: return "button_mapping.action_filter.hold"
        case .buttonSpeed: return "button_mapping.action_filter.button_speed"
        }
    }

    func includes(_ category: ButtonActionCategory) -> Bool {
        switch self {
        case .all:
            return true
        case .touch, .hold, .buttonSpeed:
            // 这几块是整块设置面板，不是动作候选的过滤器。
            return false
        case .basicKeys:
            return category == .basicKeys
        case .customShortcuts:
            return category == .customShortcuts
        case .systemAndMedia:
            return category == .systemAndMedia
        case .mouse:
            return category == .mouse
        case .custom:
            return category == .custom
        case .combinations:
            return category == .combinations
        case .commonPhrases:
            return category == .commonPhrases
        case .panels:
            return category == .panels
        case .applications:
            return category == .applications
        }
    }
}

private struct MouseMoveDistanceEditor: View {
    @EnvironmentObject private var localization: LocalizationStore
    let distance: Int
    let onSave: (Int) -> Void

    @State private var draft: String
    @State private var errorKey: String?
    @FocusState private var focused: Bool

    init(distance: Int, onSave: @escaping (Int) -> Void) {
        self.distance = distance
        self.onSave = onSave
        _draft = State(initialValue: String(distance))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Text(localization.text("button_mapping.mouse_distance.label"))
                    .font(.system(size: 12))
                TextField("" as String, text: $draft)
                    .textFieldStyle(.roundedBorder)
                    .font(.system(size: 12))
                    .frame(width: 64)
                    .focused($focused)
                    .onSubmit(save)
                    .accessibilityLabel(localization.text("button_mapping.mouse_distance.label"))
                Text(localization.text("button_mapping.mouse_distance.unit"))
                    .font(.system(size: 12))
            }
            if let errorKey {
                Text(localization.text(errorKey))
                    .font(.system(size: 12))
                    .foregroundStyle(.red)
            } else {
                Text(localization.text("button_mapping.mouse_distance.hint"))
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                Text(localization.text("button_mapping.mouse_distance.acceleration_hint"))
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
            }
        }
        .onChange(of: focused) { isFocused in
            if !isFocused { save() }
        }
        .onChange(of: distance) { value in
            guard !focused else { return }
            draft = String(value)
            errorKey = nil
        }
    }

    private func save() {
        let trimmed = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let value = Int(trimmed),
              ConfiguredButtonAction.mouseMoveDistanceRange.contains(value)
        else {
            errorKey = "button_mapping.mouse_distance.error"
            return
        }
        errorKey = nil
        if value != distance {
            onSave(value)
        } else {
            draft = String(distance)
        }
    }
}

private struct MouseHoldGuidance: View {
    @EnvironmentObject private var localization: LocalizationStore
    let onSet: () -> Void
    let onKeep: () -> Void

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: "hand.tap")
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(Color.accentColor)
                .frame(width: 20, height: 20)
            VStack(alignment: .leading, spacing: 4) {
                Text(localization.text("button_mapping.mouse_hold_guidance.title"))
                    .font(.system(size: 12, weight: .semibold))
                Text(localization.text("button_mapping.mouse_hold_guidance.detail"))
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 8)
            VStack(alignment: .trailing, spacing: 6) {
                Button(localization.text("button_mapping.mouse_hold_guidance.set")) {
                    onSet()
                }
                .compatibilityButtonStyle(.prominent)
                .controlSize(.small)
                .frame(minWidth: 96)
                Button(localization.text("button_mapping.mouse_hold_guidance.keep")) {
                    onKeep()
                }
                .compatibilityButtonStyle(.standard)
                .controlSize(.small)
                .frame(minWidth: 96)
            }
        }
        .padding(12)
        .background(
            Color.accentColor.opacity(0.06),
            in: RoundedRectangle(cornerRadius: 10)
        )
        .overlay {
            RoundedRectangle(cornerRadius: 10)
                .stroke(Color.accentColor.opacity(0.14), lineWidth: 1)
        }
    }
}

enum MappingPermissionPolicy {
    static func requiresPrompt(
        enabled: Bool,
        inputMonitoringGranted: Bool,
        accessibilityGranted: Bool
    ) -> Bool {
        enabled && (!inputMonitoringGranted || !accessibilityGranted)
    }
}

struct VersionTapRevealCounter {
    private(set) var tapCount = 0
    let requiredTaps: Int

    init(requiredTaps: Int = 5) {
        self.requiredTaps = max(1, requiredTaps)
    }

    mutating func registerTap() -> Bool {
        tapCount += 1
        guard tapCount >= requiredTaps else { return false }
        tapCount = 0
        return true
    }
}

private struct StatisticsColumnsLayout: Layout {
    private let spacing: CGFloat = 14

    func sizeThatFits(
        proposal: ProposedViewSize,
        subviews: Subviews,
        cache: inout ()
    ) -> CGSize {
        guard subviews.count == 2 else { return .zero }

        let width = proposal.width ?? 0
        let availableWidth = max(0, width - spacing)
        let rankingWidth = max(360, availableWidth * 0.42)
        let rightWidth = max(0, availableWidth - rankingWidth)
        let leftSize = subviews[0].sizeThatFits(
            ProposedViewSize(width: rankingWidth, height: nil)
        )
        let rightSize = subviews[1].sizeThatFits(
            ProposedViewSize(width: rightWidth, height: nil)
        )
        return CGSize(width: width, height: max(leftSize.height, rightSize.height))
    }

    func placeSubviews(
        in bounds: CGRect,
        proposal: ProposedViewSize,
        subviews: Subviews,
        cache: inout ()
    ) {
        guard subviews.count == 2 else { return }

        let availableWidth = max(0, bounds.width - spacing)
        let rankingWidth = max(360, availableWidth * 0.42)
        subviews[0].place(
            at: CGPoint(x: bounds.minX, y: bounds.minY),
            anchor: .topLeading,
            proposal: ProposedViewSize(width: rankingWidth, height: bounds.height)
        )
        subviews[1].place(
            at: CGPoint(x: bounds.minX + rankingWidth + spacing, y: bounds.minY),
            anchor: .topLeading,
            proposal: ProposedViewSize(
                width: max(0, availableWidth - rankingWidth),
                height: bounds.height
            )
        )
    }
}

struct SettingsView: View {
    @ObservedObject var model: BridgeAppModel
    @ObservedObject var settings: AppSettings
    @ObservedObject private var privateFeature: PrivateFeatureIntegration
    @State private var preservesMappingContextOnNavigation = false
    @State private var editingMappingProfileID: UUID?
    @State private var mappingActionSave = ButtonMappingSaveState()
    @State private var mappingHoldSave = ButtonMappingSaveState()
    @State private var mappingProfileCreation: ButtonMappingProfileCreation?
    @State private var savingMappingProfileError: String?
    @State private var mappingMacroSearch = ""

    @ObservedObject private var macroFeature: MacroFeatureIntegration
    @ObservedObject private var buttonProfileImportRequests: ButtonProfileImportRequestStore
    /// AppKit 菜单与 ⌘1–⌘9 的导航桥。带默认值，直接渲染 SettingsView 的测试夹具无需改动。
    @ObservedObject private var settingsNavigation: SettingsNavigationStore
    @ObservedObject private var membershipFeature: MembershipFeatureIntegration
    @ObservedObject private var loginItemService: LoginItemService
    @ObservedObject private var updateInformation: UpdateInformationStore
    @ObservedObject private var hardwareAnnouncements: HardwareAnnouncementStore
    @EnvironmentObject private var localization: LocalizationStore
    @Environment(\.colorScheme) private var colorScheme

    private let checkForUpdates: () -> Void
    private let refreshUpdateInformation: () -> Void
    private let setDockIconVisible: (Bool) -> Void
    private let setStatusBarIconVisible: (Bool) -> Void
    private let syncEntryPointVisibility: () -> Void
    private let appIconCatalog: AppIconCatalog
    private let minimumContentSize: CGSize
    private let initialShortcutPickerShowsKeyboard: Bool
    private let initialMappingScrollsToGestureTiming: Bool
    private let sidebarAccountDisplayName: String?

    @State private var supplementalSettings = SupplementalSettingsIntegration()
    @State private var supplementalPagesRevision = 0
    @State private var selectedSection: SettingsSection
    /// 「按键」页组合动作搜索框的焦点。⌘F 由宿主广播，这里只响应，
    /// 不改 `selectedSection` 或任何既有页面状态。
    @FocusState private var isMappingMacroSearchFocused: Bool
    @State private var selectedRemoteButton: RemoteButton = .ok
    @State private var selectedSiriRemoteControlID = "select"
    @State private var selectedChromecastControlID = "select"
    @State private var selectedStatisticsDate: Date?
    @State private var mappingEditingTarget: ShortcutEditingTarget?
    /// 当前动作编辑状态属于哪台遥控器。跨型号切换会替换整个页面子树，
    /// 这个设备标识让旧编辑区在清理完成前也不会显示到新遥控器页面上。
    @State private var mappingPageStateDeviceID: UUID?
    @State private var mappingHoldEditingButton: RemoteButton?
    /// Clicking the same hold entry twice must still bring the editor into view, so the
    /// scroll is driven by a request token instead of the selection identity.
    @State private var mappingEditorScrollTarget = "mapping-action-editor"
    /// 按键页内容滚动后，方案行下边缘要有一条阴影提示「下面还有内容」。
    @State private var mappingContentIsScrolled = false
    @State private var mappingEditorScrollRequest = 0
    @State private var mappingActionFilter: MappingActionFilter = .all
    @State private var isFunctionPanelFavoritesPresented = false
    @State private var shortcutEditorNavigationID = UUID()
    /// 点胶囊后请求把内容区滚到视口顶部。
    @State private var mappingFilterScrollRequest = 0
    /// 鼠标动作的按住引导请求把内容区滚到「按住」面板。
    @State private var mappingHoldScrollRequest = 0
    /// 用户选择「保持单次」后，同一按键/触发器的引导不再反复出现。
    @State private var dismissedMouseHoldGuidance: Set<String> = []
    @State private var gestureTimingDraft = RemoteButtonGestureTiming()
    @State private var gestureTimingDraftModel: XiaomiRemoteModel?
    @State private var gestureTimingSaveConfirmed = false
    @State private var isCapturingMacMicrophoneShortcut = false
    @State private var isHoveringMacMicrophoneButton = false
    @State private var shortcutCaptureTarget: ShortcutEditingTarget?
    @State private var applicationShortcutCaptureProfileID: UUID?
    /// 「App 输入框和滚动」里正在配置哪个 App。它只决定编辑对象，不写按键绑定：
    /// 聚焦与翻页滚动按 App 生效，App 在前台即可使用，和「打开 App」动作无关。
    /// 「聚焦与翻页」页面当前展开的 App；与按键页的编辑对象完全分开。
    @State private var applicationDetailProfileID: UUID?
    /// 正在确认移除的 APP 档案；非空时弹确认框。
    @State private var applicationPendingRemoval: CustomApplicationProfile?
    @State private var shortcutCaptureFeedback: ShortcutCaptureFeedback?
    @State private var customApplicationLearningStates: [UUID: CustomApplicationLearningState] = [:]
    @State private var scrollRegionCountdowns: [UUID: Int] = [:]
    @State private var scrollRegionMessages: [UUID: String] = [:]
    @State private var bluetoothAuthorization = CBManager.authorization
    @State private var inputMonitoringGranted = HIDRemoteMonitor.isInputMonitoringGranted
    @State private var accessibilityGranted = KeyboardInjector.isAccessibilityTrusted
    @State private var automationPermission: SystemAppearanceAutomationStatus = .unknown
    @State private var automationDeniedNoticeID: UUID?
    @State private var configurationExportSequence = 0
    @State private var configurationImportSequence = 0
    @State private var configurationStatus: ConfigurationStatus?
    @State private var isConfigurationDropTargeted = false
    @State private var isClearTrustedPhonesConfirmationPresented = false
    @State private var isWebRemoteSessionPresented = false
    @State private var isCommunityHelpPresented = false
    @State private var isMappingPermissionAlertPresented = false
    @State private var isWaitingForMappingPermissions = false
    @State private var expandedShareSection: SettingsSection?
    @State private var showsPreviouslyConnectedDevices = true
    @State private var isNewDeviceRowHovered = false
    @State private var versionTapRevealCounter = VersionTapRevealCounter()

    init(
        model: BridgeAppModel,
        buttonProfileImportRequests: ButtonProfileImportRequestStore = ButtonProfileImportRequestStore(),
        settingsNavigation: SettingsNavigationStore = SettingsNavigationStore(),
        updateInformation: UpdateInformationStore,
        hardwareAnnouncements: HardwareAnnouncementStore = HardwareAnnouncementStore(),
        checkForUpdates: @escaping () -> Void = {},
        refreshUpdateInformation: @escaping () -> Void = {},
        setDockIconVisible: @escaping (Bool) -> Void = { _ in },
        setStatusBarIconVisible: @escaping (Bool) -> Void = { _ in },
        syncEntryPointVisibility: @escaping () -> Void = {},
        appIconCatalog: AppIconCatalog? = nil,
        initialSection: SettingsSection? = nil,
        initialShareSection: SettingsSection? = nil,
        initialMappingEditingButton: RemoteButton? = nil,
        initialMappingHoldEditingButton: RemoteButton? = nil,
        initialMappingEditingTrigger: ButtonTrigger = .singleClick,
        initialMappingProfileID: UUID? = nil,
        initialMappingSaveScenario: String? = nil,
        initialShortcutPickerShowsKeyboard: Bool = false,
        initialMappingActionFilter: String? = nil,
        initialFunctionPanelFavoritesPresented: Bool = false,
        initialMappingScrollsToGestureTiming: Bool = false,
        initialConfigurationDropTargeted: Bool = false,
        supplementalSettings: SupplementalSettingsIntegration? = nil,
        sidebarAccountDisplayName: String? = nil,
        minimumContentSize: CGSize = CGSize(width: 980, height: 732)
    ) {
        self.model = model
        self.buttonProfileImportRequests = buttonProfileImportRequests
        self.settingsNavigation = settingsNavigation
        settings = model.settings
        privateFeature = model.privateFeature
        macroFeature = model.macroFeature
        membershipFeature = model.membershipFeature
        _editingMappingProfileID = State(initialValue: initialMappingProfileID)
        if let initialMappingSaveScenario {
            var initialState = ButtonMappingSaveState()
            let outcome: ButtonMappingWriteRecovery.Outcome? = switch initialMappingSaveScenario {
            case "success", "hold_cleared", "hold_clear_failed": .saved
            case "failure": .failed
            case "unknown": .unknown
            default: nil
            }
            if let outcome {
                initialState.record(outcome, retry: .action(.init(action: .commandPaste, shortcut: nil)),
                    target: .init(profileID: initialMappingProfileID, deviceID: model.settings.selectedRemoteProfileID,
                        button: initialMappingEditingButton ?? .ok, trigger: initialMappingEditingTrigger))
                initialState.holdClearedByActionChange = initialMappingSaveScenario == "hold_cleared"
                initialState.holdClearFailedByActionChange = initialMappingSaveScenario == "hold_clear_failed"
                _mappingActionSave = State(initialValue: initialState)
            }
            if initialMappingSaveScenario == "create" || initialMappingSaveScenario == "copy" {
                let sourceName = model.macroFeature.mappingProfiles(device: model.settings.selectedRemoteProfileID)
                    .first { $0.id == initialMappingProfileID }?.name ?? "Base keys"
                _mappingProfileCreation = State(initialValue: .init(sourceProfileID: initialMappingProfileID,
                    deviceID: model.settings.selectedRemoteProfileID, sourceName: sourceName,
                    name: initialMappingProfileID == nil ? "New Key Profile" : "Key Profile Copy"))
            }
        }
        loginItemService = model.loginItemService
        self.updateInformation = updateInformation
        self.hardwareAnnouncements = hardwareAnnouncements
        self.checkForUpdates = checkForUpdates
        self.refreshUpdateInformation = refreshUpdateInformation
        self.setDockIconVisible = setDockIconVisible
        self.setStatusBarIconVisible = setStatusBarIconVisible
        self.syncEntryPointVisibility = syncEntryPointVisibility
        self.appIconCatalog = appIconCatalog ?? .live()
        self.minimumContentSize = minimumContentSize
        _mappingActionFilter = State(
            initialValue: initialMappingActionFilter.flatMap(MappingActionFilter.init(rawValue:)) ?? .all
        )
        _isFunctionPanelFavoritesPresented = State(
            initialValue: initialFunctionPanelFavoritesPresented
        )
        self.initialShortcutPickerShowsKeyboard = initialShortcutPickerShowsKeyboard
        self.initialMappingScrollsToGestureTiming = initialMappingScrollsToGestureTiming
        self.sidebarAccountDisplayName = sidebarAccountDisplayName
        _supplementalSettings = State(initialValue: supplementalSettings ?? SupplementalSettingsIntegration())
        _selectedSection = State(initialValue: SettingsPageBehavior.initialSection(
            requestedSection: initialSection,
            privateFeatureVisible: model.privateFeature.isFeatureVisible,
            macroFeatureVisible: model.macroFeature.isFeatureVisible,
            buttonProfilesVisible: model.macroFeature.isButtonProfilesVisible,
            membershipVisible: model.membershipFeature.isFeatureVisible
        ))
        _expandedShareSection = State(initialValue: initialShareSection)
        _selectedRemoteButton = State(
            initialValue: initialMappingHoldEditingButton ?? initialMappingEditingButton ?? .ok
        )
        _mappingEditingTarget = State(
            initialValue: initialMappingHoldEditingButton == nil ? initialMappingEditingButton.map {
                ShortcutEditingTarget(button: $0, trigger: initialMappingEditingTrigger)
            } : nil
        )
        _mappingPageStateDeviceID = State(initialValue: model.settings.selectedRemoteProfileID)
        _mappingHoldEditingButton = State(initialValue: initialMappingHoldEditingButton)
        _isConfigurationDropTargeted = State(initialValue: initialConfigurationDropTargeted)
    }

    private var hideAllActionFeedback: Binding<Bool> {
        Binding(
            get: { !settings.showActionFeedback },
            set: { isOff in
                settings.showActionFeedback = !isOff
                if isOff {
                    Task { @MainActor in
                        ActionFeedbackCenter.shared.dismiss()
                    }
                }
            }
        )
    }

    private var hideActionSuccessFeedback: Binding<Bool> {
        Binding(
            get: { !settings.showActionSuccessFeedback },
            set: { settings.showActionSuccessFeedback = !$0 }
        )
    }

    var body: some View {
        ZStack {
            HStack(spacing: 0) {
                sidebar
                    .frame(width: sidebarWidth)
                Color(nsColor: .separatorColor)
                    .frame(width: 1)
                    .frame(maxHeight: .infinity)
                    .ignoresSafeArea(.container, edges: .top)
                selectedPage
            }
            .accessibilityHidden(isCommunityHelpPresented)

            if isCommunityHelpPresented {
                CommunityHelpOverlay(
                    localization: localization,
                    source: .settings,
                    onClose: { isCommunityHelpPresented = false }
                )
            }
        }
        .background(Color(nsColor: .controlBackgroundColor).ignoresSafeArea())
        .environment(\.locale, localization.locale)
        .environment(\.openURL, OpenURLAction { url in
            guard url == URL(string: "sayall://membership") else { return .systemAction }
            guard membershipFeature.isFeatureVisible else { return .discarded }
            selectedSection = .membership
            return .handled
        })
        .frame(
            minWidth: minimumContentSize.width,
            minHeight: minimumContentSize.height
        )
        .overlay {
            if isConfigurationDropTargeted {
                ConfigurationFileDropOverlay(localization: localization)
                    .transition(.opacity)
            }
        }
        .animation(.easeOut(duration: 0.12), value: isConfigurationDropTargeted)
        .onDrop(of: [UTType.fileURL], isTargeted: $isConfigurationDropTargeted) { providers in
            handleConfigurationFileDrop(providers)
        }
        .onAppear {
            // onChange 不对初始值触发，首次出现时也要把当前页签与可见页签上报给 AppKit 菜单。
            settingsNavigation.update(section: selectedSection, visible: visibleSections)
            model.setMappingPageVisible(selectedSection == .mapping)
            if selectedSection == .mapping {
                model.selectDefaultMappingRemoteIfAvailable()
            }
            model.refreshRemoteDeviceNames(reason: .page)
            refreshPermissionStates()
            loginItemService.refresh()
            macroFeature.setEditorActive(false)
            routePendingButtonProfileImportIfNeeded()
            if ButtonProfileMacroRefreshPolicy.shouldRefresh(section: selectedSection) {
                macroFeature.reloadButtonProfileMacroLibrary()
            }
        }
        .onReceive(settingsNavigation.$requestedSection) { section in
            guard let section else { return }
            // 复用既有方法，保留「标记更新已读」等副作用；不绕过 selectedSection 的写入路径。
            selectSidebarSection(section)
            settingsNavigation.consumeRequestedSection()
        }
        .onReceive(NotificationCenter.default.publisher(for: .sayAllSupplementalSettingsPagesDidChange)) { _ in
            supplementalPagesRevision &+= 1
        }
        .onChange(of: visibleSections) { sections in
            settingsNavigation.update(section: selectedSection, visible: sections)
        }
        .onChange(of: selectedSection) { section in
            settingsNavigation.update(section: section, visible: visibleSections)
            model.setMappingPageVisible(section == .mapping)
            if isCapturingMacMicrophoneShortcut { endMacMicrophoneShortcutCapture() }
            // 只取消进行中的学习；已完成的结果要留着，否则离开页面就显示“未开始”。
            if section != .mapping, model.buttonGestureLearningStatus.isActive {
                model.cancelButtonGestureLearning(reason: "left_mapping_page")
            }
            if section == .mapping {
                if preservesMappingContextOnNavigation { preservesMappingContextOnNavigation = false }
                else { model.selectDefaultMappingRemoteIfAvailable() }
            }
            if section == .connection || section == .mapping {
                model.refreshRemoteDeviceNames(reason: .page)
            }
            if section != .macros, section != .buttonProfiles {
                macroFeature.setEditorActive(false)
            }
            if ButtonProfileMacroRefreshPolicy.shouldRefresh(section: section) {
                // 组合动作改名后，键位方案页要显示新名字。跨进程写入收不到组件内部的通知，
                // 进入页面时主动重读一次宏库。
                macroFeature.reloadButtonProfileMacroLibrary()
            }
        }
        // 监听器必须挂在会跨型号页面替换保留的父层。按键页按型号在小米、Siri 和
        // Chromecast 页面之间切换，挂在页内的 onChange 在跨型号切换时会被移除。
        .onChange(of: settings.selectedRemoteProfileID) { _ in
            guard !mappingInteractionBelongsToSelectedRemote else { return }
            resetMappingPageForRemoteChange()
        }
        .onDisappear {
            model.setMappingPageVisible(false)
            endMacMicrophoneShortcutCapture()
            model.cancelButtonGestureLearning(reason: "settings_closed")
            macroFeature.setEditorActive(false)
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            refreshPermissionStates()
            loginItemService.refresh()
            resumeCustomMappingIfPermissionsGranted()
        }
        .onReceive(privateFeature.$isFeatureVisible.removeDuplicates()) { isVisible in
            if !isVisible, selectedSection == .privateFeature {
                selectedSection = .about
            }
        }
        .onReceive(macroFeature.$isFeatureVisible.removeDuplicates()) { isVisible in
            if !isVisible,
               (selectedSection == .macros ||
                (selectedSection == .buttonProfiles && !macroFeature.isButtonProfilesVisible)) {
                selectedSection = .about
            }
        }
        .onReceive(membershipFeature.$isFeatureVisible.removeDuplicates()) { isVisible in
            if !isVisible, selectedSection == .membership {
                selectedSection = .about
            }
        }
        // Finder requests are events. Receive them after @Published has stored
        // the value, even when SwiftUI coalesces the first page updates.
        .onReceive(buttonProfileImportRequests.$pendingRequest.receive(on: RunLoop.main)) { _ in
            routePendingButtonProfileImportIfNeeded()
        }
        .sheet(isPresented: $isWebRemoteSessionPresented) {
            webRemoteSessionView
                .onAppear { model.webRemoteSessionDidOpen() }
                .onDisappear { model.webRemoteSessionDidClose() }
        }
        .sheet(isPresented: $isFunctionPanelFavoritesPresented) {
            FunctionPanelFavoritesView(
                model: model,
                settings: settings,
                localization: localization
            )
        }
        .alert(
            localization.text("connection.trusted_devices.clear_confirm.title"),
            isPresented: $isClearTrustedPhonesConfirmationPresented
        ) {
            Button(
                localization.text("connection.trusted_devices.clear"),
                role: .destructive
            ) {
                settings.clearTrustedPhoneIdentities()
            }
            Button(localization.text("common.action.cancel"), role: .cancel) {}
        } message: {
            Text(verbatim: localization.text("connection.trusted_devices.clear_confirm.message"))
        }
        .alert(
            localization.text("button_mapping.permission_prompt.title"),
            isPresented: $isMappingPermissionAlertPresented
        ) {
            Button(localization.text("button_mapping.permission_prompt.open")) {
                isWaitingForMappingPermissions = true
                selectedSection = .permissions
                model.applyHIDSettings()
            }
            Button(localization.text("common.action.cancel"), role: .cancel) {
                settings.customMappingEnabled = false
                model.applyHIDSettings()
            }
        } message: {
            Text(verbatim: localization.text("button_mapping.permission_prompt.message"))
        }
    }

    private var webRemoteSessionView: some View {
        WebRemoteSessionView(
            model: model,
            localization: WebRemoteSessionLocalization(
                locale: localization.locale,
                text: localization.text
            ),
            membershipRequiredView: membershipFeature.membershipRequiredView(remoteAuthorizationDenied: true) {
                isWebRemoteSessionPresented = false
                selectedSection = .membership
            },
            onDiagnostic: { AppLogger.shared.write($0) }
        )
    }

    /// 侧边栏宽度只由最宽的一行（或页头）决定，文字左右留白保持相等。
    private var sidebarWidth: CGFloat {
        let rowLabelWidths = visibleSections.map { section in
            SettingsPageBehavior.sidebarTextWidth(
                sidebarTitleString(section),
                size: SettingsPageBehavior.sidebarRowFontSize
            ) + (showsSidebarBadge(for: section) ? 12 : 0)
        }
        return SettingsPageBehavior.sidebarWidth(
            headerTitleWidth: SettingsPageBehavior.sidebarHeaderTextWidth("SayAll"),
            headerVersionWidth: SettingsPageBehavior.sidebarTextWidth(
                currentVersion,
                size: SettingsPageBehavior.sidebarHeaderVersionFontSize,
                weight: .regular
            ),
            rowLabelWidths: rowLabelWidths
        )
    }

    private func sidebarTitleString(_ section: SettingsSection) -> String {
        if section == .statistics {
            return SettingsPageBehavior.sidebarAccountTitle(
                accountDisplayName: sidebarAccountDisplayName ?? membershipFeature.accountDisplayName,
                loginTitle: localization.text("settings.section.login")
            )
        }
        if section == .privateFeature || section == .macros || section == .buttonProfiles
            || section == .membership || section.supplementalID != nil {
            return sectionTitle(section)
        }
        if section == .applications {
            return localization.text("settings.section.applications.sidebar")
        }
        return localization.text(section.titleKey)
    }

    private var sidebar: some View {
        VStack(spacing: 0) {
            WindowDragArea()
                .frame(height: SettingsPageBehavior.sidebarTopDragHeight)
                .accessibilityHidden(true)
            HStack(alignment: .top, spacing: SettingsPageBehavior.sidebarHeaderIconSpacing) {
                Image(nsImage: appIconCatalog.image(for: settings.appIconIdentifier))
                    .resizable()
                    .scaledToFit()
                    .frame(
                        width: SettingsPageBehavior.sidebarHeaderIconWidth,
                        height: SettingsPageBehavior.sidebarHeaderIconWidth
                    )
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: -2) {
                    Text(verbatim: "SayAll")
                        .font(BrandFont.sidebarTitleFont(size: SettingsPageBehavior.sidebarHeaderTitleFontSize))
                    Text(currentVersion)
                        .font(.system(size: SettingsPageBehavior.sidebarHeaderVersionFontSize))
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                }
                .padding(.top, 6)
            }
            .padding(.horizontal, SettingsPageBehavior.sidebarRowInset)
            .padding(.top, 11)
            .frame(maxWidth: .infinity, alignment: .leading)
            .frame(height: 75, alignment: .topLeading)
            .accessibilityElement(children: .combine)
            ScrollView(.vertical, showsIndicators: false) {
                VStack(spacing: 0) {
                    ForEach(visibleSections.filter { $0 != .statistics }) { section in
                        sidebarButton(section)
                    }
                }
            }
            if visibleSections.contains(.statistics) {
                sidebarButton(.statistics)
                    .padding(.vertical, 6)
                    .overlay(alignment: .top) {
                        Color(nsColor: .separatorColor)
                            .frame(height: 0.5)
                            .padding(.horizontal, 12)
                    }
            }
        }
        .background(Color(nsColor: .controlBackgroundColor))
    }

    private var supplementalPages: [SupplementalSettingsPage] {
        _ = supplementalPagesRevision
        return supplementalSettings.pages(localeIdentifier: localization.locale.identifier)
    }

    private var supplementalGeneralSettingsRows: [SupplementalSettingsRow] {
        _ = supplementalPagesRevision
        return supplementalSettings.generalSettingsRows(localeIdentifier: localization.locale.identifier)
    }

    private var supplementalFeedbackSettingsRows: [SupplementalSettingsRow] {
        _ = supplementalPagesRevision
        return supplementalSettings.feedbackSettingsRows(localeIdentifier: localization.locale.identifier)
    }

    private func showsSupplementalBadge(for section: SettingsSection) -> Bool {
        guard let id = section.supplementalID else { return false }
        return supplementalPages.first { $0.id == id }?.showsBadge ?? false
    }

    private func showsSidebarBadge(for section: SettingsSection) -> Bool {
        SettingsPageBehavior.showsUpdateBadge(for: section, hasUnseenUpdate: updateInformation.hasUnseenUpdate)
            || showsSupplementalBadge(for: section)
    }

    private var visibleSections: [SettingsSection] {
        SettingsPageBehavior.sidebarSections(
            privateFeatureVisible: privateFeature.isFeatureVisible,
            macroFeatureVisible: macroFeature.isFeatureVisible,
            buttonProfilesVisible: macroFeature.isButtonProfilesVisible,
            membershipVisible: membershipFeature.isFeatureVisible,
            supplementalPageIDs: supplementalPages.map(\.id)
        )
    }

    private func sidebarButton(_ section: SettingsSection) -> some View {
        let isSelected = (selectedSection == .commonPhrases ? .mapping : selectedSection) == section
        let showsBadge = showsSidebarBadge(for: section)
        let selectedTint = Color.accentColor
        return Button {
            selectSidebarSection(section)
        } label: {
            SettingsSidebarRow(
                title: sidebarTitle(section),
                systemImage: sectionSystemImage(section),
                showsUpdateBadge: showsBadge
            )
            .background {
                RoundedRectangle(cornerRadius: 7)
                    .fill(isSelected ? selectedTint.opacity(0.10) : Color.clear)
            }
            .padding(.vertical, 2)
        }
        .buttonStyle(.plain)
        .compatibilityFocusEffectDisabled()
        .foregroundStyle(isSelected ? selectedTint : Color.secondary)
        .padding(.horizontal, 6)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .accessibilityValue(
            showsBadge
                ? Text(badgeAccessibilityText(for: section))
                : Text(verbatim: "")
        )
    }

    private func badgeAccessibilityText(for section: SettingsSection) -> String {
        return localization.text(
            showsSupplementalBadge(for: section)
                ? "settings.supplemental_badge.accessibility_value"
                : "settings.update_badge.accessibility_value"
        )
    }

    private func sidebarTitle(_ section: SettingsSection) -> Text {
        if section == .statistics {
            return Text(SettingsPageBehavior.sidebarAccountTitle(
                accountDisplayName: sidebarAccountDisplayName ?? membershipFeature.accountDisplayName,
                loginTitle: localization.text("settings.section.login")
            ))
        }
        if section == .privateFeature || section == .macros || section == .buttonProfiles
            || section == .membership || section.supplementalID != nil {
            return Text(sectionTitle(section))
        }
        if section == .applications {
            return Text(localization.text("settings.section.applications.sidebar"))
        }
        return Text(verbatim: localization.text(section.title))
    }

    private func selectSidebarSection(_ section: SettingsSection) {
        selectedSection = section
        if SettingsPageBehavior.marksUpdateAsSeen(whenSelecting: section) {
            updateInformation.markAvailableUpdateSeen()
        }
    }

    @ViewBuilder
    private var selectedPage: some View {
        switch SettingsPageBehavior.visibleSection(for: selectedSection) {
        case .connection:
            connectionPage
        case .privateFeature:
            if privateFeature.isFeatureVisible {
                privateFeature.settingsView()
            } else {
                aboutPage
            }
        case .macros:
            if macroFeature.isFeatureVisible {
                VStack(spacing: 0) {
                    macroFeature.settingsView(
                        selectedRemoteProfileID: settings.selectedRemoteProfileID,
                        remoteModel: settings.selectedRemoteProfile?.model,
                        configuredActionTitle: { buttonValue, triggerValue in
                            guard let button = RemoteButton(rawValue: buttonValue),
                                  let trigger = ButtonTrigger(rawValue: triggerValue)
                            else { return nil }
                            return mappingActionSummary(for: button, trigger: trigger)
                        },
                        settings: settings,
                        onEditBinding: { device, profile, button, trigger in
                            preservesMappingContextOnNavigation = true
                            if let device { settings.selectRemoteProfile(device) }
                            // 从组合动作页点进来只选择方案对象；写权限仍由
                            // direct-edit 的会员与只读判定决定，不绕过限制。
                            if let profile {
                                selectMappingProfile(profile)
                            } else {
                                selectMappingProfile(nil)
                            }
                            // 跳转明确选择的是新设备；父层设备监听不得把这次编辑目标清掉。
                            mappingPageStateDeviceID = settings.selectedRemoteProfileID
                            mappingEditingTarget = nil
                            mappingHoldEditingButton = nil
                            shortcutCaptureTarget = nil
                            applicationShortcutCaptureProfileID = nil
                            mappingActionFilter = mappingFilterForConfiguredAction(
                                button: button,
                                trigger: trigger
                            )
                            mappingFilterScrollRequest &+= 1
                            mappingEditingTarget = ShortcutEditingTarget(button: button, trigger: trigger)
                            selectedSection = .mapping
                        },
                        onBindToButton: {
                            preservesMappingContextOnNavigation = true
                            mappingEditingTarget = nil
                            mappingHoldEditingButton = nil
                            mappingActionFilter = .combinations
                            mappingMacroSearch = ""
                            selectedSection = .mapping
                        }
                    )
                }
            } else {
                aboutPage
            }
        case .buttonProfiles:
            Group {
                if macroFeature.isButtonProfilesVisible {
                    VStack(spacing: 0) {
                        macroFeature.buttonProfilesView(
                            selectedRemoteProfileID: settings.selectedRemoteProfileID,
                            remoteModel: settings.selectedRemoteProfile?.model,
                            hostActionSections: buttonProfileHostActionSections,
                            settings: settings,
                            holdSummaryProvider: { profileID, buttonRaw in
                                guard let button = RemoteButton(rawValue: buttonRaw) else { return "" }
                                return profileHoldSummary(for: button, profileID: profileID)
                            },
                            holdModeProvider: { profileID, buttonRaw in
                                guard let button = RemoteButton(rawValue: buttonRaw) else { return nil }
                                return profileHoldMode(for: button, profileID: profileID)
                            },
                            onChooseApplication: { completion in
                                chooseApplicationForProfile(completion)
                            },
                            onEditKeys: { profile in
                                preservesMappingContextOnNavigation = true
                                selectMappingProfile(profile)
                                selectedSection = .mapping
                            },
                            onChooseCustomApplication: { completion in
                                chooseCustomApplicationForButtonProfile { id, displayName, payload in
                                    completion(id, displayName, payload)
                                }
                            },
                            chromecastReservedControlIDs: buttonProfilesChromecastReservedControls,
                            membershipNotice: membershipFeature.membershipRequiredView(forButtonProfiles: true) {
                                selectedSection = .membership
                            }
                        )
                    }
                } else {
                    aboutPage
                }
            }
            .task(id: buttonProfileImportRequests.pendingRequest?.operationID) {
                // Submit only after this page has mounted its import observer.
                consumePendingButtonProfileImportIfNeeded()
            }
        case .applications:
            applicationsPage
        case .membership:
            if membershipFeature.isFeatureVisible {
                membershipFeature.settingsView()
                    .onAppear { membershipFeature.refreshIfNeeded() }
            } else {
                aboutPage
            }
        case .voiceInput:
            VoiceInputSettingsView(
                model: model,
                settings: settings,
                onOpenMapping: { selectedSection = .mapping }
            )
        case .mapping:
            if settings.selectedRemoteProfile?.model.isAppleSiriRemote == true {
                #if SAYALL_SIRI_REMOTE_ENABLED && canImport(SayAllSiriRemote)
                siriRemoteMappingPage
                #else
                mappingPage
                #endif
            } else if settings.selectedRemoteProfile?.model.isChromecastRemote == true {
                #if SAYALL_CHROMECAST_ENABLED && canImport(SayAllChromecast)
                chromecastMappingPage
                #else
                mappingPage
                #endif
            } else {
                mappingPage
            }
        case .statistics:
            statisticsPage
        case .commonPhrases:
            if membershipFeature.canUseCommonPhrases {
                membershipFeature.commonPhrasesSettingsView(
                    onOpenMembership: {
                        selectedSection = .membership
                    },
                    onReturn: { selectedSection = .mapping }
                )
            } else {
                membershipFeature.membershipRequiredView {
                    selectedSection = .membership
                }
            }
        case .transcripts:
            transcriptHistoryPage
        case .permissions:
            aboutPage
        case .about:
            aboutPage
                .task(id: buttonProfileImportRequests.pendingRequest?.operationID) {
                    consumePendingButtonProfileImportIfNeeded()
                }
        default:
            if let pageID = selectedSection.supplementalID,
               let content = supplementalSettings.view(pageID: pageID, localeIdentifier: localization.locale.identifier) {
                content
            } else { aboutPage }

        }
    }

    private func settingsPage<Header: View, Content: View>(
        contentPadding: CGFloat = 22,
        @ViewBuilder header: () -> Header,
        @ViewBuilder content: @escaping () -> Content
    ) -> some View {
        VStack(spacing: 0) {
            // 页头：上 8 / 下 8，标题 24、副标题 13，见产品界面规范「Mac 设置窗口页头」。
            header()
                .padding(.horizontal, 22)
                .padding(.top, 8)
                .padding(.bottom, 8)
                .frame(maxWidth: .infinity, alignment: .leading)

            Divider()

            ScrollView(.vertical, showsIndicators: false) {
                content()
                    .padding(contentPadding)
                    .frame(maxWidth: .infinity, alignment: .topLeading)
            }
            .compatibilityScrollEdgeEffect()
        }
    }

    private var connectionPage: some View {
        settingsPage {
            PageHeader(title: localization.text("connection.page.title"))
        } content: {
            if let warning = model.voiceKeyCompatibilityWarning {
                voiceKeyCompatibilityWarningPanel(warning)
            }
            CompatibilityGlassContainer(spacing: 14) {
                HStack(alignment: .top, spacing: 14) {
                    VStack(spacing: 14) {
                        connectionDevicePanel
                        devicesPanel
#if SAYALL_SIRI_REMOTE_ENABLED
                        if showsAppleRemoteComponentInstallation {
                            appleRemoteComponentInstallation
                        }
#endif
                    }
                        .frame(width: SettingsPageBehavior.mappingRemoteCardWidth + 32, alignment: .top)
                    VStack(spacing: 14) {
                        phoneConnectionsPanel
                        audioSettingsPanel
                    }
                    .frame(maxWidth: .infinity, alignment: .topLeading)
                }
            }
        }
        .onAppear {
            model.refreshRemoteDiscovery()
            model.refreshVoiceKeyCompatibilityWarning()
            model.selectConnectedRemoteForConnectionPage()
        }
        .onChange(of: model.connectedRemoteProfileIDs) { _ in
            model.selectConnectedRemoteForConnectionPage()
        }
    }

#if SAYALL_SIRI_REMOTE_ENABLED
    /// Upgrade users can have the App without the optional PKG component.
    /// This module only installs the component; it does not touch remote cards.
    private var showsAppleRemoteComponentInstallation: Bool {
        !model.isSiriRemoteHelperInstalled
    }

    private var appleRemoteComponentInstallation: some View {
        let showsRetry = settings.siriRemoteNeedsUserAction
            || model.siriRemoteAudioStatus.hasPrefix("unavailable:authorization_helper_upgrade")
        let isInstalling = settings.siriRemoteEnabled && model.siriRemoteAudioStatus == "preparing_hci"
        return GlassPanel {
            VStack(alignment: .leading, spacing: 8) {
                Text(verbatim: localization.text("connection.siri_remote_component.title"))
                    .font(.system(size: 13, weight: .semibold))
                Text(verbatim: localization.text("connection.siri_remote_component.detail"))
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                if showsRetry {
                    Text(verbatim: localization.text("connection.siri_remote_component.retry_detail"))
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if isInstalling {
                    HStack(spacing: 7) {
                        ProgressView()
                            .controlSize(.small)
                        Text(verbatim: localization.text("connection.siri_remote_component.installing"))
                            .font(.system(size: 12))
                            .foregroundStyle(.secondary)
                    }
                } else {
                    Button {
                        model.installSiriRemoteComponent()
                    } label: {
                        Text(
                            showsRetry
                                ? "connection.siri_remote_component.retry"
                                : "connection.siri_remote_component.install"
                        )
                    }
                    .compatibilityButtonStyle(.standard)
                    .controlSize(.small)
                    .disabled(model.isStreaming || model.activePhysicalVoiceControlSource == .siriRemote)
                    .accessibilityIdentifier("apple-remote-component-install")
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
#endif

    private func voiceKeyCompatibilityWarningPanel(
        _ warning: VoiceKeyCompatibilityWarning
    ) -> some View {
        GlassPanel {
            VStack(alignment: .leading, spacing: 10) {
                Label {
                    Text(verbatim: localization.text("connection.voice_key_compatibility.title"))
                        .font(.system(size: 13, weight: .semibold))
                } icon: {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .foregroundStyle(.orange)
                }

                Text(LocalizedMessage(warning.messageKey).text(using: localization))
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)

                Button(localization.text("connection.voice_key_compatibility.recheck")) {
                    model.recheckRemoteInput()
                }
                .compatibilityButtonStyle(.standard)
            }
        }
    }

    private var connectionMembershipRequiredView: some View {
        membershipFeature.membershipRequiredView {
            selectedSection = .membership
        }
    }

    private var phoneConnectionsPanel: some View {
        GlassPanel {
            VStack(alignment: .leading, spacing: 14) {
                Text(verbatim: localization.text("connection.phone.section_title"))
                    .font(.headline)

                VStack(alignment: .leading, spacing: 10) {
                    HStack(alignment: .center, spacing: 12) {
                        SettingsRowHeader(systemName: "iphone", spacing: 12, detailSpacing: 3, title: {
                            HStack(spacing: 8) {
                                Text(verbatim: localization.text("connection.phone.app_title"))
                                    .font(.subheadline.weight(.semibold))
                                Link(destination: AppLinks.mobileDownloadPage) {
                                    Text(verbatim: localization.text("connection.phone.download_page"))
                                        .font(.system(size: 12, weight: .medium))
                                        .foregroundStyle(.secondary)
                                        .padding(.horizontal, 7)
                                        .padding(.vertical, 2)
                                        .background(Color.secondary.opacity(0.10), in: Capsule())
                                        .fixedSize(horizontal: true, vertical: false)
                                }
                                .buttonStyle(.plain)
                            }
                        }, detail: {
                            Text(verbatim: localization.text("connection.phone.app_help"))
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                        })
                        Spacer(minLength: 8)

                        Text(localization.text(
                            model.isPhoneRemoteConnected
                                ? "connection.phone.connected"
                                : model.isPhoneRemoteConnectionEnabled
                                    ? "connection.phone.enabled"
                                    : "connection.phone.not_enabled"
                        ))
                        .font(.caption)
                        .foregroundStyle(model.isPhoneRemoteConnected
                            ? Color.green
                            : model.isPhoneRemoteConnectionEnabled ? .orange : .secondary)
                        .lineLimit(1)

                        if membershipFeature.canStartCompanionConnection {
                            Button(
                                model.isPhoneRemoteConnected
                                    ? "connection.phone.disconnect"
                                    : model.isPhoneRemoteConnectionEnabled
                                        ? "connection.phone.cancel_waiting"
                                        : "connection.phone.connect"
                            ) {
                                model.togglePhoneRemoteConnection()
                            }
                            .compatibilityButtonStyle(.standard)
                            .controlSize(.regular)
                        } else {
                            connectionMembershipRequiredView
                        }
                    }

                    if membershipFeature.canStartCompanionConnection, let invitation = model.phoneRemoteInvitation {
                        Divider()
                        PhoneRemoteInvitationCard(invitation: invitation)
                    }
                }

                Divider()

                HStack(alignment: .center, spacing: 12) {
                    SettingsRowHeader(systemName: "applewatch", spacing: 12, detailSpacing: 3, title: {
                        Text(verbatim: localization.text("connection.watch.title"))
                            .font(.subheadline.weight(.semibold))
                    }, detail: {
                        Text(verbatim: localization.text("connection.watch.help"))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    })
                    Spacer(minLength: 8)

                    Text(localization.text(
                        model.isWatchRemoteConnected
                            ? "connection.watch.connected"
                            : model.isWatchRemoteConnectionEnabled
                                ? "connection.watch.enabled"
                                : "connection.phone.not_enabled"
                    ))
                    .font(.caption)
                    .foregroundStyle(model.isWatchRemoteConnected
                        ? Color.green
                        : model.isWatchRemoteConnectionEnabled ? .orange : .secondary)
                    .lineLimit(1)

                    if membershipFeature.canStartCompanionConnection {
                        Button(
                            model.isWatchRemoteConnected
                                ? "connection.watch.disconnect"
                                : model.isWatchRemoteConnectionEnabled
                                    ? "connection.watch.cancel_waiting"
                                    : "connection.watch.connect"
                        ) {
                            model.toggleWatchRemoteConnection()
                        }
                        .compatibilityButtonStyle(.standard)
                        .controlSize(.regular)
                    } else {
                        connectionMembershipRequiredView
                    }
                }

                Divider()

                HStack(alignment: .center, spacing: 12) {
                    SettingsRowHeader(systemName: "globe", spacing: 12, detailSpacing: 3, title: {
                        Text(verbatim: localization.text("connection.web.title"))
                            .font(.subheadline.weight(.semibold))
                    }, detail: {
                        Text(verbatim: localization.text("connection.web.help_short"))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    })
                    Spacer(minLength: 8)
                    Text(webRemoteStatusText)
                        .font(.caption)
                        .foregroundStyle(webRemoteStatusTint)
                        .lineLimit(1)
                    if membershipFeature.canStartCompanionConnection || model.webRemoteState.isEnabled {
                        Button(
                            model.webRemoteState.isEnabled
                                ? "connection.web.show_qr"
                                : "connection.web.connect"
                        ) {
                            requestWebRemoteSession()
                        }
                        .compatibilityButtonStyle(.standard)
                        .controlSize(.regular)
                    } else {
                        connectionMembershipRequiredView
                    }
                }

                Divider()

                HStack(spacing: 10) {
                    Label(
                        LocalizedMessage(
                            "connection.trusted_devices.count_long",
                            arguments: [String(settings.trustedPhoneIdentityFingerprints.count)]
                        ).text(using: localization),
                        systemImage: "checkmark.shield"
                    )
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    Spacer()
                    Button(localization.text("connection.trusted_devices.clear")) {
                        isClearTrustedPhonesConfirmationPresented = true
                    }
                    .compatibilityButtonStyle(.standard)
                    .disabled(settings.trustedPhoneIdentityFingerprints.isEmpty)
                }
            }
        }
    }

    private var connectionDevicePanel: some View {
        GlassPanel {
            VStack(spacing: 16) {
                if settings.remoteDeviceProfiles.contains(where: { model.isRemoteConnected($0.id) }) {
                remoteDeviceSelector(vertical: true)

                connectionRemotePhoto

                if let profile = settings.selectedRemoteProfile,
                   model.isRemoteConnected(profile.id) {
                    let hint = model.isStreaming ? nil : remoteCardPresentation(profile).hint
                    VStack(alignment: .leading, spacing: 9) {
                        connectionStatusLine(
                            symbol: "antenna.radiowaves.left.and.right",
                            text: model.connectionStatusText(using: localization),
                            tint: connectionTint
                        )
                        connectionStatusLine(
                            symbol: "waveform",
                            text: localization.text(
                                model.isStreaming
                                    ? "connection.status.voice_streaming"
                                    : hint?.statusKey ?? "connection.status.voice_ready"
                            ),
                            tint: model.isStreaming ? .orange : .blue,
                            font: hint == nil ? .caption : .system(size: 12)
                        )
                        connectionStatusLine(
                            symbol: "mic.fill",
                            text: model.voiceShortcutStatus.text(using: localization),
                            tint: .blue
                        )
                    }
                }

                } else {
                    Image(systemName: "appletvremote.gen4.fill")
                        .font(.system(size: 30))
                        .foregroundStyle(.secondary)
                    Text(verbatim: localization.text("connection.history.empty"))
                        .font(.system(size: 14, weight: .semibold))
                    Text(verbatim: localization.text("connection.history.keep_configuration"))
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                    if previouslyConnectedProfiles.isEmpty {
                        Text(model.connectionStatusText(using: localization))
                            .font(.system(size: 12))
                            .fixedSize(horizontal: false, vertical: true)
                        Button(localization.text(model.remoteDiscoveryIsActive ? "connection.history.cancel" : "connection.history.find")) {
                            if model.remoteDiscoveryIsActive { model.cancelRemoteDiscovery() }
                            else { model.findRemoteDevices() }
                        }
                        .compatibilityButtonStyle(.standard)
                    }
                }
            }
            .frame(maxWidth: .infinity)
        }
    }

    private var previouslyConnectedProfiles: [RemoteDeviceProfile] {
        RemoteDeviceNamePolicy.sortedForCards(
            settings.remoteDeviceProfiles.filter { profile in
                profile.bluetoothIdentifier != nil || profile.hidFingerprint != nil || profile.model.usesPrivateAdapter
            }, modelName: remoteModelName, systemName: { model.systemDeviceName(for: $0) }
        )
    }

    private var devicesPanel: some View {
        let profiles = previouslyConnectedProfiles.filter { !model.isRemoteConnected($0.id) }
        return GlassPanel {
            VStack(alignment: .leading, spacing: 10) {
                Text(verbatim: localization.text("connection.devices.title"))
                    .font(.system(size: 13, weight: .semibold))

                Button {
                    AppLogger.shared.write(
                        "CONNECTION NEW DEVICE phase=requested action=restart_onboarding source=connection_page"
                    )
                    settings.restartOnboarding(returnDestination: .connection)
                } label: {
                    HStack(spacing: 10) {
                        Image(systemName: "plus")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(Color.accentColor)
                            .frame(width: 28, height: 28)
                            .background(
                                Color.accentColor.opacity(0.12),
                                in: Circle()
                            )
                        VStack(alignment: .leading, spacing: 2) {
                            Text(verbatim: localization.text("connection.devices.new.title"))
                                .font(.system(size: 13, weight: .semibold))
                            Text(verbatim: localization.text("connection.devices.new.detail"))
                                .font(.system(size: 12))
                                .foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        Spacer(minLength: 4)
                        Image(systemName: "chevron.right")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(.secondary)
                    }
                    .padding(.horizontal, 6)
                    .padding(.vertical, 9)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(
                        isNewDeviceRowHovered ? Color.primary.opacity(0.045) : Color.clear,
                        in: RoundedRectangle(cornerRadius: 9, style: .continuous)
                    )
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .onHover { isNewDeviceRowHovered = $0 }
                .accessibilityIdentifier("connection-connect-new-device")
                .accessibilityLabel(Text(verbatim: localization.text("connection.devices.new.title")))
                .accessibilityHint(Text(verbatim: localization.text("connection.devices.new.detail")))

                Divider()

                if profiles.isEmpty {
                    Text(verbatim: localization.text("connection.history.title"))
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(.secondary)
                    if previouslyConnectedProfiles.isEmpty {
                        Text(verbatim: localization.text("connection.devices.history.empty"))
                            .font(.system(size: 12))
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    } else {
                        Text(verbatim: localization.text("connection.history.all_connected"))
                            .font(.system(size: 12))
                            .foregroundStyle(.secondary)
                    }
                } else {
                    Button { showsPreviouslyConnectedDevices.toggle() } label: {
                        HStack {
                            Text(verbatim: localization.text("connection.history.title"))
                                .font(.system(size: 12, weight: .semibold))
                                .foregroundStyle(.secondary)
                            Spacer(minLength: 4)
                            Image(systemName: showsPreviouslyConnectedDevices ? "chevron.down" : "chevron.right")
                                .font(.system(size: 12))
                        }
                        .frame(maxWidth: .infinity, minHeight: 24, alignment: .leading)
                    }
                    .buttonStyle(.plain)
                    .accessibilityValue(
                        localization.text(
                            showsPreviouslyConnectedDevices
                                ? "connection.history.expanded"
                                : "connection.history.collapsed"
                        )
                    )
                    if showsPreviouslyConnectedDevices {
                        ForEach(profiles) { profile in
                            remoteDeviceCard(profile, history: true)
                        }
                    }
                }

                if let block = model.bluetoothConnectionBlock {
                    Text(block.text(using: localization)).font(.system(size: 12)).foregroundStyle(.orange)
                    Button(localization.text("connection.history.open_bluetooth")) { model.openBluetoothPrivacySettings() }
                        .compatibilityButtonStyle(.standard)
                }
            }
        }
    }

    @ViewBuilder
    private var connectionRemotePhoto: some View {
        if settings.selectedRemoteProfile?.model.isAppleSiriRemote == true {
            #if SAYALL_SIRI_REMOTE_ENABLED && canImport(SayAllSiriRemote)
            SiriRemoteConnectionPhoto()
            #else
            UnrecognizedRemotePhoto()
                .frame(width: 82, height: 166)
            #endif
        } else if settings.selectedRemoteProfile?.model.isChromecastRemote == true {
            #if SAYALL_CHROMECAST_ENABLED && canImport(SayAllChromecast)
            ChromecastConnectionPhoto()
            #else
            UnrecognizedRemotePhoto()
                .frame(width: 82, height: 166)
            #endif
        } else if let model = settings.selectedRemoteProfile?.model,
                  let resource = VoiceRemoteCatalog.photoResource(for: model) {
            // 型号在目录里 → 用目录指定的那张真机图。
            RemoteCatalogPhoto(resourceName: resource)
                .frame(width: 82, height: 166)
        } else {
            // 型号目录里没有这个型号（.unknown、或还没选设备）：**不套用任何一款真机图**。
            // App 里每张图都对应一个验证过的型号，给未识别设备画上 RC003 等于界面声称
            // 支持一台从未验证过的遥控器。
            UnrecognizedRemotePhoto()
                .frame(width: 82, height: 166)
        }
    }

    private func connectionStatusLine(symbol: String, text: String, tint: Color, font: Font = .caption) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Image(systemName: symbol)
                .foregroundStyle(tint)
                .frame(width: 18)
            Text(text)
                .font(font)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var inputMethodHint: some View {
        Label(localization.text("connection.voice_key_mode.input_method_hint"), systemImage: "info.circle")
            .font(.system(size: 12, weight: .medium))
            .fixedSize(horizontal: false, vertical: true)
    }

    private var virtualMicrophoneGuide: some View {
        DisclosureGroup(localization.text("audio.virtual_mic.guide.title")) {
            VStack(alignment: .leading, spacing: 8) {
                Text(verbatim: localization.text("audio.virtual_mic.guide.install"))
                Link(destination: AppLinks.githubRepository.appendingPathComponent("releases/latest")) {
                    Label(localization.text("audio.virtual_mic.guide.download"), systemImage: "arrow.up.right.square")
                }
                Text(verbatim: localization.text("audio.virtual_mic.guide.refresh"))
                Text(verbatim: localization.text("audio.virtual_mic.guide.select"))
            }
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.top, 6)
        }
        .font(.system(size: 12))
    }

    /// 音频输出面板：设备选择 + 唯一的用户音量（0–1000%）+ 状态与刷新。
    private var audioSettingsPanel: some View {
        GlassPanel {
            VStack(alignment: .leading, spacing: 13) {
                Text(verbatim: localization.text("audio.voice_output.section_title"))
                    .font(.headline)

                macMicrophoneControls
                inputMethodHint
                Divider()

                HStack(spacing: 14) {
                    Text(verbatim: localization.text("audio.output.title"))
                        .frame(width: 92, alignment: .leading)
                    Picker("" as String, selection: Binding(
                        get: { settings.selectedAudioDeviceUID },
                        set: { value in
                            let previous = settings.selectedAudioDeviceUID
                            settings.selectedAudioDeviceUID = value
                            let event: String
                            switch NSApp.currentEvent?.type {
                            case .leftMouseDown, .leftMouseUp, .rightMouseDown, .rightMouseUp: event = "pointer"
                            case .keyDown, .keyUp: event = "keyboard"
                            case nil: event = "unknown"
                            default: event = "other"
                            }
                            AppLogger.shared.write(
                                "AUDIO SELECTION phase=assigned source=settings_picker event=\(event) " +
                                "changed=\(previous != value) before_empty=\(previous.isEmpty) after_empty=\(value.isEmpty)"
                            )
                            model.applyAudioSettings()
                        }
                    )) {
                        Text(verbatim: localization.text("audio.output.disabled")).tag("")
                        ForEach(model.audioDevices, id: \.uid) { device in
                            Text(device.name).tag(device.uid)
                        }
                    }
                    .labelsHidden()
                    .frame(maxWidth: 270)
                    .disabled(model.macMicrophoneState.isActive)
                }

                if !model.hasCompatibleVoiceOutputDevice {
                    HStack(alignment: .firstTextBaseline, spacing: 10) {
                        Label {
                            Text(verbatim: localization.text("audio.compatibility.missing_notice"))
                                .fixedSize(horizontal: false, vertical: true)
                        } icon: {
                            Image(systemName: "exclamationmark.triangle.fill")
                        }
                        .font(.system(size: 12))
                        .foregroundStyle(.orange)
                    }
                }

                virtualMicrophoneGuide

                VStack(alignment: .leading, spacing: 5) {
                    OutputVolumeSlider(settings: settings, model: model)

                    Text(verbatim: localization.text("audio.volume.help"))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .padding(.leading, 106)
                        .fixedSize(horizontal: false, vertical: true)
                }

                HStack(alignment: .firstTextBaseline) {
                    Text(verbatim: localization.text("audio.status.title"))
                        .frame(width: 92, alignment: .leading)
                    Spacer(minLength: 10)
                    Text(model.audioStatus.text(using: localization))
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.trailing)
                }

                HStack(spacing: 10) {
                    Button {
                        model.refreshAudioDevices()
                    } label: {
                        Text(verbatim: localization.text("audio.action.refresh_devices"))
                    }
                        .compatibilityButtonStyle(.standard)
                }

                Text(verbatim: localization.text("audio.output.privacy_help"))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private var macMicrophoneControls: some View {
        VStack(alignment: .leading, spacing: 9) {
            // 先说清楚当前用哪个麦克风，再谈备用麦克风，避免把「所选麦克风」误读成当前输入。
            HStack(spacing: 6) {
                Text(verbatim: localization.text("audio.mac_microphone.current"))
                Text(verbatim: localization.text("audio.mac_microphone.current.remote"))
            }
            .font(.system(size: 12))
            .foregroundStyle(.secondary)
            HStack(spacing: 14) {
                Text(verbatim: localization.text("audio.mac_microphone.fallback")).frame(width: 92, alignment: .leading)
                Group {
                    Picker(localization.text("audio.mac_microphone.input"), selection: Binding(
                        get: {
                            model.macMicrophoneDevices.contains { $0.uid == settings.macMicrophoneInputUID }
                                ? settings.macMicrophoneInputUID
                                : (model.macMicrophoneDevices.first?.uid ?? "")
                        },
                        set: { model.selectMacMicrophoneInput($0) }
                    )) {
                        if model.macMicrophoneDevices.isEmpty {
                            Text(verbatim: localization.text("audio.mac_microphone.none")).tag("")
                        } else {
                            ForEach(model.macMicrophoneDevices, id: \.uid) { device in
                                Text(device.name).tag(device.uid)
                            }
                        }
                    }
                    .labelsHidden()
                    .disabled(model.macMicrophoneDevices.isEmpty || model.macMicrophoneEnabled)
                }
                .lineLimit(1)
                .truncationMode(.tail)
                .frame(minWidth: 50, maxWidth: .infinity, alignment: .leading)
                .layoutPriority(-1)
                .help(model.macMicrophoneDevices.first(where: { $0.uid == settings.macMicrophoneInputUID })?.name ?? "")
                HStack(spacing: 5) {
                    Circle()
                        .fill(model.macMicrophoneState == .recording ? Color.green : Color.secondary)
                        .frame(width: 6, height: 6)
                        .accessibilityHidden(true)
                    Text(verbatim: localization.text(model.macMicrophoneState == .armed || model.macMicrophoneState.isActive
                        ? model.macMicrophoneState.statusKey : "audio.mac_microphone.idle"))
                        .font(.system(size: 12))
                        .foregroundStyle(model.macMicrophoneState == .recording ? Color.green : Color.secondary)
                }
                .fixedSize()
                if model.macMicrophoneSelectedDeviceIsReady {
                    Button {
                        endMacMicrophoneShortcutCapture()
                        model.toggleMacMicrophone(from: .connectionPage)
                    } label: {
                        Text(model.macMicrophoneButtonTitle(using: localization))
                            .foregroundStyle(model.macMicrophoneEnabled ? Color.red : Color.primary)
                    }
                    .compatibilityButtonStyle(.standard)
                    .accessibilityHint(Text(verbatim: localization.text("audio.mac_microphone.help")))
                    .onHover { isHoveringMacMicrophoneButton = $0 }
                    .overlay(alignment: .bottom) {
                        if isHoveringMacMicrophoneButton {
                            Text(verbatim: localization.text("audio.mac_microphone.help"))
                                .font(.system(size: 12))
                                .foregroundStyle(Color.primary)
                                .padding(.horizontal, 9)
                                .padding(.vertical, 6)
                                .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 6))
                                .overlay(
                                    RoundedRectangle(cornerRadius: 6)
                                        .stroke(Color(nsColor: .separatorColor).opacity(0.55), lineWidth: 1)
                                )
                                .fixedSize()
                                .offset(y: -34)
                                .allowsHitTesting(false)
                                .zIndex(1)
                        }
                    }
                    .disabled(model.macMicrophoneState == .stopping)
                    .fixedSize()
                }
            }
            Text(verbatim: localization.text("audio.mac_microphone.fallback_help"))
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            if case .failed = model.macMicrophoneState {
                Text(verbatim: localization.text(model.macMicrophoneState.statusKey))
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if model.macMicrophoneState == .failed(.permission) || model.macMicrophoneState == .failed(.accessibility) || model.macMicrophoneState == .failed(.inputMonitoring) {
                Button(localization.text("permission.action.open_settings")) {
                    let pane = model.macMicrophoneState == .failed(.permission) ? "Privacy_Microphone" :
                        (model.macMicrophoneState == .failed(.inputMonitoring) ? "Privacy_ListenEvent" : "Privacy_Accessibility")
                    if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?\(pane)") {
                        NSWorkspace.shared.open(url)
                    }
                }.compatibilityButtonStyle(.standard)
            }
            HStack(spacing: 14) {
                Text(verbatim: localization.text("audio.mac_microphone.voice_key")).font(.system(size: 12))
                    .frame(width: 92, alignment: .leading)
                Text(verbatim: localization.text(settings.voiceKeyMode.localizationKey)).font(.system(size: 12))
                Text(verbatim: localization.text(model.macMicrophoneVoiceGesture == .hold
                    ? "audio.mac_microphone.voice_hold" : "audio.mac_microphone.voice_toggle"))
                    .font(.system(size: 12)).foregroundStyle(.secondary)
            }
        }
    }

    private func endMacMicrophoneShortcutCapture() {
        guard isCapturingMacMicrophoneShortcut else { return }
        isCapturingMacMicrophoneShortcut = false
        model.suspendMacMicrophoneShortcutCapture(false)
    }

    #if SAYALL_SIRI_REMOTE_ENABLED && canImport(SayAllSiriRemote)
    private var siriRemoteMappingPage: some View {
        hardwareMappingPage {
            RemoteInputActivityRefreshView(activity: model.inputActivity) {
                siriRemoteMappingCanvas
            }
        }
    }

    /// 点击任意非语音键卡片都进入单击动作编辑器，胶囊行因此始终显示；触发格仍会
    /// 在同一次更新中把目标覆盖成被点击的单击/双击/长按。保留原有触发选择语义。
    private var siriRemoteSelectedControlBinding: Binding<String> {
        Binding(
            get: { selectedSiriRemoteControlID },
            set: { controlID in
                selectedSiriRemoteControlID = controlID
                guard let button = siriRemoteButton(for: controlID),
                      mappingEditingTarget?.button != button
                else { return }
                mappingPageStateDeviceID = settings.selectedRemoteProfileID
                mappingActionFilter = mappingFilterForConfiguredAction(
                    button: button,
                    trigger: .singleClick
                )
                mappingHoldEditingButton = nil
                shortcutCaptureTarget = nil
                applicationShortcutCaptureProfileID = nil
                mappingEditingTarget = ShortcutEditingTarget(
                    button: button,
                    trigger: .singleClick
                )
                mappingFilterScrollRequest &+= 1
            }
        )
    }

    #if SAYALL_SIRI_PROFILE_ACTION_STYLE
    /// 与宿主共享画布同一套来源/主题色语义；旧私有组件没有这些闭包时走下面的兼容分支。
    private var siriRemoteMappingCanvas: some View {
        SiriRemoteMappingCanvas(
            selectedControlID: siriRemoteSelectedControlBinding,
            activeControlIDs: model.activeAppleRemoteControlIDs,
            voiceActive: model.activeAppleRemoteControlIDs.contains("siri"),
            labels: siriRemoteMappingLabels,
            buttonTitle: siriRemoteCanvasButtonTitle,
            triggerTitle: siriRemoteCanvasTriggerTitle,
            actionSummary: siriRemoteCanvasActionSummary,
            holdSummary: siriRemoteCanvasHoldSummary,
            actionConfigured: siriRemoteCanvasActionConfigured,
            actionSource: siriRemoteCanvasActionSource,
            reservedControlIDs: profileScopeReservedSiriControlIDs,
            onEdit: editSiriRemoteControl,
            onEditHold: editSiriRemoteHold,
            onVoiceSettings: openVoiceInputSettings
        )
    }
    #else
    private var siriRemoteMappingCanvas: some View {
        SiriRemoteMappingCanvas(
            selectedControlID: siriRemoteSelectedControlBinding,
            activeControlIDs: model.activeAppleRemoteControlIDs,
            voiceActive: model.activeAppleRemoteControlIDs.contains("siri"),
            labels: siriRemoteMappingLabels,
            buttonTitle: siriRemoteCanvasButtonTitle,
            triggerTitle: siriRemoteCanvasTriggerTitle,
            actionSummary: siriRemoteCanvasActionSummary,
            holdSummary: siriRemoteCanvasHoldSummary,
            reservedControlIDs: profileScopeReservedSiriControlIDs,
            onEdit: editSiriRemoteControl,
            onEditHold: editSiriRemoteHold,
            onVoiceSettings: openVoiceInputSettings
        )
    }
    #endif

    private var siriRemoteMappingLabels: SiriRemoteMappingCanvas.Labels {
        #if SAYALL_SIRI_PROFILE_ACTION_STYLE
        return SiriRemoteMappingCanvas.Labels(
            voiceTitle: localization.text("siri_remote.mapping.voice.title"),
            voiceFixed: localization.text("siri_remote.mapping.voice.fixed"),
            voiceDetail: localization.text("siri_remote.mapping.voice.detail"),
            missingPhoto: localization.text("siri_remote.mapping.photo.missing"),
            inherited: localization.text("button_mapping.binding.inherited"),
            unavailable: localization.text("button_mapping.binding.unavailable_short")
        )
        #else
        return SiriRemoteMappingCanvas.Labels(
            voiceTitle: localization.text("siri_remote.mapping.voice.title"),
            voiceFixed: localization.text("siri_remote.mapping.voice.fixed"),
            voiceDetail: localization.text("siri_remote.mapping.voice.detail"),
            missingPhoto: localization.text("siri_remote.mapping.photo.missing")
        )
        #endif
    }

    private var siriRemoteCanvasButtonTitle: (String) -> String {
        { controlID in
            siriRemoteButton(for: controlID)?.displayName(using: localization)
                ?? controlID
        }
    }

    private var siriRemoteCanvasTriggerTitle: (String) -> String {
        { triggerID in
            ButtonTrigger(rawValue: triggerID)?.displayName(using: localization)
                ?? triggerID
        }
    }

    private var siriRemoteCanvasActionSummary: (String, String) -> String {
        { controlID, triggerID in
            guard let button = siriRemoteButton(for: controlID),
                  let trigger = ButtonTrigger(rawValue: triggerID)
            else { return localization.text("action.disabled") }
            return mappingActionSummary(for: button, trigger: trigger)
        }
    }

    private var siriRemoteCanvasHoldSummary: (String) -> String {
        { controlID in
            guard let button = siriRemoteButton(for: controlID) else {
                return localization.text("button_mapping.hold.entry")
            }
            return mappingHoldSummary(for: button)
        }
    }

    #if SAYALL_SIRI_PROFILE_ACTION_STYLE
    private var siriRemoteCanvasActionConfigured: (String, String) -> Bool {
        { controlID, triggerID in
            guard let button = siriRemoteButton(for: controlID),
                  let trigger = ButtonTrigger(rawValue: triggerID)
            else { return false }
            return mappingActionIsConfigured(for: button, trigger: trigger)
        }
    }

    private var siriRemoteCanvasActionSource:
        (String, String) -> SiriRemoteMappingCanvas.ActionSource {
        { controlID, triggerID in
            guard let button = siriRemoteButton(for: controlID),
                  let trigger = ButtonTrigger(rawValue: triggerID)
            else { return .base }
            switch mappingActionSource(for: button, trigger: trigger) {
            case .base: return .base
            case .inherited: return .inherited
            case .explicit: return .explicit
            case .unavailable: return .unavailable
            }
        }
    }
    #endif

    private func editSiriRemoteControl(_ controlID: String, _ triggerID: String) {
        guard let button = siriRemoteButton(for: controlID),
              let trigger = ButtonTrigger(rawValue: triggerID)
        else { return }
        selectedSiriRemoteControlID = controlID
        selectedRemoteButton = button
        mappingPageStateDeviceID = settings.selectedRemoteProfileID
        mappingActionFilter = mappingFilterForConfiguredAction(
            button: button,
            trigger: trigger
        )
        // 重复点同一颗键时 mappingEditingTarget 不变，光靠 onChange 不会再滚，
        // 所以每次都单独发一次滚动请求。
        mappingFilterScrollRequest &+= 1
        // 点按键只打开它的动作编辑器；按住是独立分类，不能连带展开。
        mappingHoldEditingButton = nil
        mappingEditingTarget = ShortcutEditingTarget(
            button: button,
            trigger: trigger
        )
    }

    private func editSiriRemoteHold(_ controlID: String) {
        guard let button = siriRemoteButton(for: controlID) else { return }
        selectedSiriRemoteControlID = controlID
        selectedRemoteButton = button
        mappingPageStateDeviceID = settings.selectedRemoteProfileID
        mappingEditingTarget = nil
        shortcutCaptureTarget = nil
        applicationShortcutCaptureProfileID = nil
        mappingHoldEditingButton = button
        requestMappingEditorScroll(focusHold: true)
    }

    private func siriRemoteButton(for controlID: String) -> RemoteButton? {
        switch controlID {
        case "power": return .power
        case "up": return .up
        case "left": return .left
        case "select": return .ok
        case "right": return .right
        case "down": return .down
        case "back": return .back
        case "tv": return .tv
        case "play_pause": return .playPause
        case "volume_up": return .volumeUp
        case "mute": return .mute
        case "volume_down": return .volumeDown
        default: return nil
        }
    }
    #endif

    #if SAYALL_CHROMECAST_ENABLED && canImport(SayAllChromecast)
    /// Chromecast 按键页。
    ///
    /// 与小米/苹果按键页共用同一个页面框架（页头、设备选择器、动作编辑器、页脚），
    /// 只有中间的遥控器画布由私有包提供，因此三种遥控器的页面功能完全一致。
    private var chromecastMappingPage: some View {
        hardwareMappingPage {
            RemoteInputActivityRefreshView(activity: model.inputActivity) {
                chromecastMappingCanvas
            }
        }
    }

    private var chromecastMappingCanvas: some View {
        ChromecastMappingCanvas(
                selectedControlID: $selectedChromecastControlID,
                activeControlIDs: model.activeChromecastControlIDs,
                voiceActive: model.isChromecastVoiceActive,
                labels: ChromecastMappingCanvas.Labels(
                    voiceTitle: localization.text("chromecast.mapping.voice.title"),
                    voiceFixed: localization.text("chromecast.mapping.voice.fixed"),
                    voiceDetail: localization.text("chromecast.mapping.voice.detail"),
                    missingPhoto: localization.text("chromecast.mapping.photo.missing")
                ),
                buttonTitle: { controlID in
                    chromecastButton(for: controlID)?.displayName(using: localization)
                        ?? controlID
                },
                triggerTitle: { triggerID in
                    ButtonTrigger(rawValue: triggerID)?.displayName(using: localization)
                        ?? triggerID
                },
                actionSummary: { controlID, triggerID in
                    guard let button = chromecastButton(for: controlID),
                          let trigger = ButtonTrigger(rawValue: triggerID)
                    else { return localization.text("action.disabled") }
                    // 系统占用键（left/right/select）不在本 App 的映射范围内：单击槽位展示该键
                    // 在系统侧的实际行为，其余槽位无动作。行为由 macOS 配件服务（BT-AACP）产生。
                    if let control = ChromecastRemoteControl(rawValue: controlID),
                       ChromecastRemoteControl.isSystemManaged(
                           control,
                           allowSystemReservedKeys: settings.chromecastAllowSystemReservedKeys,
                           exceptions: settings.chromecastSystemReservedExceptions
                       ) {
                        guard trigger == .singleClick else { return "—" }
                        return localization.text("chromecast.mapping.system.\(controlID)")
                    }
                    return mappingActionSummary(for: button, trigger: trigger)
                },
                holdSummary: { controlID in
                    guard let button = chromecastButton(for: controlID) else {
                        return localization.text("button_mapping.hold.entry")
                    }
                    return mappingHoldSummary(for: button)
                },
                onEdit: { controlID, triggerID in
                    guard let button = chromecastButton(for: controlID),
                          let trigger = ButtonTrigger(rawValue: triggerID)
                    else { return }
                    selectedChromecastControlID = controlID
                    selectedRemoteButton = button
                    mappingPageStateDeviceID = settings.selectedRemoteProfileID
                    mappingActionFilter = mappingFilterForConfiguredAction(
                        button: button,
                        trigger: trigger
                    )
                    // 重复点同一颗键时 mappingEditingTarget 不变，光靠 onChange 不会再滚，
                    // 所以每次都单独发一次滚动请求。
                    mappingFilterScrollRequest &+= 1
                    // 点按键只打开它的动作编辑器；按住是独立分类，不能连带展开。
                    mappingHoldEditingButton = nil
                    mappingEditingTarget = ShortcutEditingTarget(
                        button: button,
                        trigger: trigger
                    )
                },
                onEditHold: { controlID in
                    guard let button = chromecastButton(for: controlID) else { return }
                    selectedChromecastControlID = controlID
                    selectedRemoteButton = button
                    mappingPageStateDeviceID = settings.selectedRemoteProfileID
                    mappingEditingTarget = nil
                    shortcutCaptureTarget = nil
                    applicationShortcutCaptureProfileID = nil
                    mappingHoldEditingButton = button
                    requestMappingEditorScroll(focusHold: true)
                },
                // 置灰表 = 默认表去掉已放开的键（主开关全放开 / 按键级豁免）；方案作用域再并入非 10 键。
                systemReservedControlIDs: ChromecastRemoteControl.canvasReservedControlIDs(
                    allowSystemReservedKeys: settings.chromecastAllowSystemReservedKeys,
                    exceptions: settings.chromecastSystemReservedExceptions
                ).union(profileScopeReservedChromecastControlIDs),
                onVoiceSettings: openVoiceInputSettings
            )
    }

    private func chromecastButton(for controlID: String) -> RemoteButton? {
        ChromecastRemoteControl(rawValue: controlID)?.remoteButton
    }
    #endif

    private var buttonProfilesChromecastReservedControls: Set<String> {
        #if SAYALL_CHROMECAST_ENABLED && canImport(SayAllChromecast)
        ChromecastRemoteControl.canvasReservedControlIDs(
            allowSystemReservedKeys: settings.chromecastAllowSystemReservedKeys,
            exceptions: settings.chromecastSystemReservedExceptions)
        #else
        ["left", "right", "select"]
        #endif
    }

    /// Asks the mapping scroll view to bring the hold editor into view. The token makes a
    /// repeated click on the same button still scroll, instead of looking like a dead control.
    /// 点按键时落在哪颗胶囊：已配置的动作决定分类，未配置（禁用）回落到「全部」。
    private func mappingFilterForConfiguredAction(
        button: RemoteButton,
        trigger: ButtonTrigger
    ) -> MappingActionFilter {
        let action = mappingConfiguration(for: button, trigger: trigger).action
        return MappingActionFilter.configuredAction(
            action == .disabled ? nil : action.category,
            macroFeatureVisible: macroFeature.isFeatureVisible,
            touchSurfaceVisible: showsTouchSurfaceTab
        )
    }

    private func requestMappingEditorScroll(focusHold: Bool) {
        mappingEditorScrollTarget = focusHold ? "mapping-hold-editor" : "mapping-action-editor"
        mappingEditorScrollRequest &+= 1
    }

    private func requestMouseHoldGuidanceScroll() {
        mappingEditorScrollTarget = "mapping-mouse-hold-guidance"
        mappingEditorScrollRequest &+= 1
    }

    /// 语音键卡片：只展开语音键自己的设置面板。
    ///
    /// 语音键没有可配置的单击/双击/长按动作，所以它不打开普通按键的编辑器；反之，打开普通按键
    /// 或按住编辑器时也会收起本面板（见 `hardwareMappingPage` 的 onChange），保证点击之后页面上
    /// 只有这一份与语音键有关的设置。再点一次语音键卡片收起。
    /// 旧遥控器的编辑状态在新页面出现前不得参与布局或滚动。
    private var mappingInteractionBelongsToSelectedRemote: Bool {
        mappingPageStateDeviceID == settings.selectedRemoteProfileID
    }

    /// 切换到另一台遥控器后，按键页必须从干净状态开始：旧编辑目标、胶囊筛选、
    /// 方案选择、语音面板和快捷键捕获都属于上一台设备，不能带到新页面。
    /// 设备切换后固定在页面顶部；每个遥控器独立滚动位置留待后续单独实现。
    private func resetMappingPageForRemoteChange() {
        model.cancelButtonGestureLearning(reason: "remote_changed")
        loadGestureTimingDraft()
        mappingPageStateDeviceID = settings.selectedRemoteProfileID
        mappingEditingTarget = nil
        mappingHoldEditingButton = nil
        shortcutCaptureTarget = nil
        applicationShortcutCaptureProfileID = nil
        mappingActionFilter = .all
        mappingMacroSearch = ""
        mappingActionSave = .init()
        mappingHoldSave = .init()
        mappingProfileCreation = nil
        shortcutCaptureFeedback = nil
        gestureTimingSaveConfirmed = false
        mappingContentIsScrolled = false
        mappingEditorScrollTarget = "mapping-action-editor"
        selectedRemoteButton = .ok
        selectedSiriRemoteControlID = "select"
        selectedChromecastControlID = "select"
        // 方案属于具体设备；切换后回到基础映射，避免旧方案胶囊或作用域提示串到新设备。
        editingMappingProfileID = nil
    }

    private func openVoiceInputSettings() {
        selectedSection = .voiceInput
    }

    private func mappingDisplayConfiguration(for button: RemoteButton, trigger: ButtonTrigger) -> MappingDisplayValue<MappingBindingDisplay> {
        guard let profile = editingMappingProfileID else {
            return .explicit(.init(configured: settings.configuredBaseAction(for: button, trigger: trigger),
                compact: "", detailed: "", isEditable: true))
        }
        guard macroFeature.supportsProfileButton(button.rawValue) else {
            return .explicit(.init(configured: settings.configuredBaseAction(for: button, trigger: trigger),
                compact: "", detailed: "", isEditable: false))
        }
        return macroFeature.displayProfileBinding(device: settings.selectedRemoteProfileID,
            profile: profile, button: button, trigger: trigger)
    }

    private func mappingConfiguration(for button: RemoteButton, trigger: ButtonTrigger) -> ConfiguredButtonAction {
        switch mappingDisplayConfiguration(for: button, trigger: trigger) {
        case let .explicit(value): return value.configured ?? .disabled
        case .inherited, .unavailable:
            // 失效引用在运行时回退基础映射，编辑器和按住判断必须使用同一个实际动作。
            return settings.configuredBaseAction(for: button, trigger: trigger).normalizedForExecution
        }
    }

    /// 按指定方案解析动作。方案总览可能正在查看 A 方案，而按键页正在编辑 B 方案；
    /// 任何方案作用域的摘要都必须显式传入要解析的方案。
    private func mappingConfiguration(
        for button: RemoteButton,
        trigger: ButtonTrigger,
        profileID: UUID?
    ) -> ConfiguredButtonAction {
        guard let profileID, macroFeature.supportsProfileButton(button.rawValue) else {
            return settings.configuredBaseAction(for: button, trigger: trigger).normalizedForExecution
        }
        switch macroFeature.displayProfileBinding(
            device: settings.selectedRemoteProfileID,
            profile: profileID,
            button: button,
            trigger: trigger
        ) {
        case let .explicit(value):
            return (value.configured ?? .disabled).normalizedForExecution
        case .inherited, .unavailable:
            return settings.configuredBaseAction(for: button, trigger: trigger).normalizedForExecution
        }
    }

    private func canWriteMappingBinding(button: RemoteButton, trigger: ButtonTrigger) -> Bool {
        guard !isMappingProfilePreviewOnly else { return false }
        switch mappingDisplayConfiguration(for: button, trigger: trigger) {
        case let .explicit(value): return value.isEditable
        case .inherited: return true
        // A stale reference must be replaceable without clearing it first. The
        // write goes through the same profile API as any other explicit value.
        case .unavailable: return true
        }
    }

    private func saveMappingBinding(_ configured: ConfiguredButtonAction?, button: RemoteButton, trigger: ButtonTrigger) {
        guard canWriteMappingBinding(button: button, trigger: trigger) else { return }
        let previousAction = mappingConfiguration(for: button, trigger: trigger)
        let previousHold = mappingHoldMode(for: button)
        mappingHoldSave = .init()
        let profile = editingMappingProfileID
        let device = settings.selectedRemoteProfileID
        let operationID = UUID().uuidString
        AppLogger.shared.write("BUTTON CONFIGURATION operation_id=\(operationID) scope=\(profile == nil ? "base" : "profile") button=\(button.rawValue) trigger=\(trigger.rawValue) action=write phase=requested result=requested")
        let outcome = ButtonMappingWriteRecovery.perform {
            if let profile {
                return macroFeature.writeProfileBinding(configured, profile: profile, button: button, trigger: trigger,
                    displayName: configured.map { $0.action == .disabled ? localization.text("button_mapping.action.no_action") : actionSummary($0) })
            }
            guard let configured else { return false }
            return settings.writeBaseBinding(configured, for: button, trigger: trigger, profileID: device)
        } reload: {
            profile == nil ? settings.reloadBaseMapping() : macroFeature.reloadMappingProfiles()
        } matches: {
            if let profile {
                return macroFeature.profileBindingMatches(configured, profile: profile, button: button, trigger: trigger)
            }
            return settings.configuredBaseAction(for: button, trigger: trigger) == configured
        }
        mappingActionSave.record(outcome, retry: .action(configured), target: .init(profileID: profile, deviceID: device, button: button, trigger: trigger))
        if outcome == .saved {
            reconcileHoldAfterActionChange(
                button: button,
                trigger: trigger,
                previousAction: previousAction,
                previousHold: previousHold,
                operationID: operationID
            )
        }
        AppLogger.shared.write("BUTTON CONFIGURATION operation_id=\(operationID) action=write phase=completed result=\(String(describing: outcome)) reason=\(outcome == .saved ? "storage_confirmed" : outcome == .unknown ? "reload_failed" : "storage_failed")")
    }

    private func setMappingAction(_ action: ButtonAction, for button: RemoteButton, trigger: ButtonTrigger) {
        var configured = mappingConfiguration(for: button, trigger: trigger)
        configured.action = action
        saveMappingBinding(configured, button: button, trigger: trigger)
    }

    private func setMappingShortcut(_ shortcut: CustomKeyboardShortcut?, for button: RemoteButton, trigger: ButtonTrigger) {
        var configured = mappingConfiguration(for: button, trigger: trigger)
        configured.shortcut = shortcut
        if shortcut != nil {
            // A recorded shortcut is an executable action in its own right.
            // Keeping the previous preset action (for example arrowRight or
            // volumeDown) would make runtime dispatch ignore this shortcut.
            configured.action = .customShortcut
        } else if configured.action == .customShortcut {
            configured.action = .disabled
        }
        saveMappingBinding(configured, button: button, trigger: trigger)
    }

    private func setMappingApplicationProfileID(_ id: UUID?, for button: RemoteButton, trigger: ButtonTrigger) {
        var configured = mappingConfiguration(for: button, trigger: trigger)
        configured.applicationProfileID = id
        saveMappingBinding(configured, button: button, trigger: trigger)
    }

    /// 方案作用域只覆盖 10 个普通按键，其余控制项置灰且不可点。
    private var profileScopeReservedButtons: Set<RemoteButton> {
        guard editingMappingProfileID != nil else { return [] }
        return Set(RemoteButton.allCases.filter { !macroFeature.supportsProfileButton($0.rawValue) })
    }

    /// 键位方案实际覆盖的按键名单，按固定顺序排列，方向键四颗合并成「方向键」。
    ///
    /// 名单来自私有组件的白名单（`supportsProfileButton`），换遥控器型号就会变；
    /// 因此界面上的「10 个普通按键」既不能写死数量，也不能只报数量——用户无从知道是哪 10 个。
    private var profileScopeItems: [ButtonProfileScopeItem] {
        RemoteButton.profileScopeItems(
            for: RemoteButton.allCases.filter { macroFeature.supportsProfileButton($0.rawValue) }
        )
    }

    /// 纯文本形式的同一份名单，供作用域提示这类只能塞一句话的位置使用。
    private var profileScopedButtonNames: String {
        profileScopeItems
            .map { $0.displayName(using: localization) }
            .joined(separator: localization.text("common.list.separator"))
    }

    /// 当前方案里已存在原始绑定、但引用目标无法解析的按键手势。
    /// 只有原始绑定存在时才允许批量清理；整份方案读取失败或组件不可用不能被误报成“失效覆盖”。
    private var unavailableProfileBindings: [(button: RemoteButton, trigger: ButtonTrigger)] {
        #if canImport(SayAllButtonProfiles) && SAYALL_UNIFIED_BUTTON_CONFIGURATION
        guard let profile = editingMappingProfileID else { return [] }
        return RemoteButton.allCases
            .filter { macroFeature.supportsProfileButton($0.rawValue) }
            .flatMap { button in
                ButtonTrigger.allCases.compactMap { trigger in
                    guard macroFeature.rawProfileBinding(
                        device: settings.selectedRemoteProfileID,
                        profile: profile,
                        button: button,
                        trigger: trigger
                    ) != nil,
                        case .unavailable = mappingDisplayConfiguration(
                            for: button,
                            trigger: trigger
                        )
                    else { return nil }
                    return (button, trigger)
                }
            }
        #else
        return []
        #endif
    }

    #if SAYALL_SIRI_REMOTE_ENABLED && canImport(SayAllSiriRemote)
    private var profileScopeReservedSiriControlIDs: Set<String> {
        guard editingMappingProfileID != nil else { return [] }
        return Set(SiriRemoteControl.allCases.map(\.rawValue).filter { controlID in
            guard let button = siriRemoteButton(for: controlID) else { return true }
            return !macroFeature.supportsProfileButton(button.rawValue)
        })
    }
    #endif

    #if SAYALL_CHROMECAST_ENABLED && canImport(SayAllChromecast)
    private var profileScopeReservedChromecastControlIDs: Set<String> {
        guard editingMappingProfileID != nil else { return [] }
        return Set(ChromecastRemoteControl.allCases.map(\.rawValue).filter { controlID in
            guard let button = chromecastButton(for: controlID) else { return true }
            return !macroFeature.supportsProfileButton(button.rawValue)
        })
    }
    #endif

    private func mappingSaveAsProfileSheet(_ creation: ButtonMappingProfileCreation) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(creation.sourceProfileID == nil ? localization.text("button_mapping.profile.create") : localization.text("button_mapping.profile.copy"))
                .font(.system(size: 15, weight: .semibold))
            VStack(alignment: .leading, spacing: 6) {
                Text(localization.text("button_mapping.save_as_profile.name"))
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                TextField(localization.text("button_mapping.save_as_profile.name"), text: Binding(get: { mappingProfileCreation?.name ?? creation.name }, set: { mappingProfileCreation?.name = $0 }))
                    .textFieldStyle(.roundedBorder)
            }
            VStack(alignment: .leading, spacing: 6) {
                Text(localization.text("button_mapping.save_as_profile.note"))
                    .fixedSize(horizontal: false, vertical: true)
                if !profileScopeItems.isEmpty {
                    Text(localization.text("button_mapping.save_as_profile.scope"))
                    LazyVGrid(
                        columns: [
                            GridItem(.adaptive(minimum: 82), spacing: 6, alignment: .leading),
                        ],
                        alignment: .leading,
                        spacing: 6
                    ) {
                        ForEach(profileScopeItems, id: \.self) { item in
                            HStack(spacing: 4) {
                                Image(systemName: item.systemImage)
                                    .frame(width: 12)
                                Text(item.displayName(using: localization))
                                    .lineLimit(1)
                            }
                            .padding(.horizontal, 7)
                            .padding(.vertical, 3)
                            .background(.quaternary, in: RoundedRectangle(cornerRadius: 5))
                        }
                    }
                }
            }
            .font(.system(size: 12))
            .foregroundStyle(.secondary)
            Text(localization.text("button_mapping.profile.source") + " " + creation.sourceName)
                .font(.system(size: 12))
                .lineLimit(2)
            HStack {
                Spacer()
                Button(localization.text("common.action.cancel")) {
                    mappingProfileCreation = nil
                }
                .keyboardShortcut(.cancelAction)
                Button(localization.text(creation.sourceProfileID == nil ? "button_mapping.profile.create" : "button_mapping.profile.copy")) {
                    saveMappingAsProfile(creation)
                }
                .buttonStyle(.borderedProminent)
                .disabled((mappingProfileCreation?.name ?? creation.name).trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
        .frame(width: 420)
    }

    private var mappingCreateTitle: String {
        localization.text(editingMappingProfileID == nil ? "button_mapping.profile.create" : "button_mapping.profile.copy")
    }

    private var mappingMembershipHint: String {
        localization.text(editingMappingProfileID == nil
            ? "button_mapping.profile.membership.create_hint"
            : "button_mapping.profile.membership.copy_hint")
    }

    private func beginSavingMappingProfile() {
        guard canEditMappingProfiles else { return }
        let profiles = macroFeature.mappingProfiles(device: settings.selectedRemoteProfileID)
        let sourceName = profiles.first { $0.id == editingMappingProfileID }?.name
            ?? localization.text("button_mapping.base_profile")
        mappingProfileCreation = .init(sourceProfileID: editingMappingProfileID,
            deviceID: settings.selectedRemoteProfileID, sourceName: sourceName,
            name: editingMappingProfileID == nil
                ? "\(localization.text("button_mapping.save_as_profile.default_name")) \(profiles.count + 1)"
                : sourceName + localization.text("button_mapping.profile.copy_suffix"))
        savingMappingProfileError = nil
    }

    @MainActor private func saveMappingAsProfile(_ creation: ButtonMappingProfileCreation) {
        guard let current = mappingProfileCreation, current.id == creation.id, canEditMappingProfiles,
              creation.deviceID == settings.selectedRemoteProfileID,
              creation.sourceProfileID == editingMappingProfileID else {
            mappingProfileCreation = nil
            return
        }
        let name = current.name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return }
        var bindings: [UnifiedButtonBinding] = []
        var holdModes: [String: String] = [:]
        var displayNames: [String: String] = [:]
        if creation.sourceProfileID == nil {
            let snapshot = settings.mappingProfileSnapshot(deviceID: creation.deviceID) {
                macroFeature.supportsProfileButton($0)
            }
            bindings = snapshot.bindings
            holdModes = snapshot.holdModes
            for binding in bindings {
                displayNames["\(binding.button.rawValue).\(binding.trigger.rawValue)"] =
                    binding.configured.action == .disabled
                        ? localization.text("button_mapping.action.no_action")
                        : actionSummary(binding.configured)
            }
        }
        let operationID = UUID().uuidString
        let operation = creation.sourceProfileID == nil ? "create" : "copy"
        AppLogger.shared.write("BUTTON CONFIGURATION operation_id=\(operationID) scope=\(creation.sourceProfileID == nil ? "base" : "profile") action=\(operation) phase=requested result=requested")
        let created = macroFeature.createMappingProfile(named: name, copying: creation.sourceProfileID,
            bindings: bindings, holdModes: holdModes, displayNames: displayNames)
        mappingProfileCreation = nil
        var recovered = true
        if let created {
            selectMappingProfile(created)
            NoticeCenter.shared.show(Notice(
                tier: .tip,
                title: localization.text("button_mapping.profile.created"),
                text: localization.text("button_mapping.profile.created.detail"),
                position: .bottom,
                dismissible: false
            ))
        } else {
            if macroFeature.supportsMappingProfileAutosave {
                recovered = macroFeature.reloadMappingProfiles()
            }
            savingMappingProfileError = localization.text(recovered ? "button_mapping.save_as_profile.failed" : "button_mapping.save.unknown")
            NoticeCenter.shared.show(Notice(tier: .error, title: savingMappingProfileError ?? ""))
        }
        AppLogger.shared.write("BUTTON CONFIGURATION operation_id=\(operationID) action=\(operation) phase=completed result=\(created == nil ? "failed" : "stored") reason=\(created != nil ? "storage_confirmed" : recovered ? "storage_failed" : "reload_failed")")
    }

    /// Profile capsules stay fixed above the mapping canvas. Create/copy stays in the same
    /// row for both the autosave and older private-component paths.
    private var mappingProfileToolbar: some View {
        VStack(spacing: 0) {
            mappingProfileSelector
                .padding(.horizontal, 22)
                .padding(.top, 8)
                .padding(.bottom, 5)
        }
        .background(Color(nsColor: .controlBackgroundColor))
        // 内容滚到工具行下面后，只在下边缘投影，明确「上面这条是固定的」。
        // 直接给整行加 .shadow 会四条边一起投；这里用一条只向下的渐变代替。
        .background(alignment: .bottom) {
            LinearGradient(
                colors: [
                    // 深色背景上同样的黑色阴影几乎看不见，按外观加重一档。
                    .black.opacity(colorScheme == .dark ? 0.22 : 0.06),
                    .black.opacity(0)
                ],
                startPoint: .top,
                endPoint: .bottom
            )
            .frame(height: 10)
            .offset(y: 10)
            .opacity(mappingContentIsScrolled ? 1 : 0)
            .allowsHitTesting(false)
        }
        // 不抬高层级时阴影会被后绘制的滚动内容盖住。
        .zIndex(1)
        .onReceive(settings.objectWillChange) { _ in
            DispatchQueue.main.async { invalidateChangedMappingHoldRetry() }
        }
        .onReceive(macroFeature.objectWillChange) { _ in
            DispatchQueue.main.async { invalidateChangedMappingHoldRetry() }
        }
        .onChange(of: macroFeature.mappingImportGeneration) { _ in clearMappingSaveFeedback() }
        .onChange(of: membershipFeature.buttonProfilesAccessDecision) { _ in clearMappingSaveFeedback() }
        .onChange(of: macroFeature.canUseMappingProfiles) { _ in clearMappingSaveFeedback() }
    }

    /// Both providers must permit writes while membership changes propagate.
    private var canEditMappingProfiles: Bool {
        guard macroFeature.canUseMappingProfiles else { return false }
        // 会员模块整个不在的构建里没有可点开通的入口，不拦。
        guard membershipFeature.isFeatureVisible else { return true }
        switch membershipFeature.buttonProfilesAccessDecision {
        case .allowed, .temporarilyOffline, .authorized:
            return true
        case .requiresPlus, .unavailable:
            return false
        }
    }

    private var isMappingProfilePreviewOnly: Bool {
        guard let profile = editingMappingProfileID else { return false }
        return !macroFeature.supportsMappingProfileAutosave || !canEditMappingProfiles
            || !macroFeature.isMappingProfileEditable(profile)
    }

    /// 只有明确的 Plus 门禁才换成会员入口；组件不可用等其它只读原因仍保留原按钮禁用态。
    private var showsMappingProfileMembershipCTA: Bool {
        membershipFeature.isFeatureVisible
            && membershipFeature.buttonProfilesAccessDecision == .requiresPlus
            && !canEditMappingProfiles
    }

    private func clearMappingSaveFeedback() {
        mappingActionSave = .init()
        mappingHoldSave = .init()
        shortcutCaptureTarget = nil
        applicationShortcutCaptureProfileID = nil
    }

    private func selectMappingProfile(_ profile: UUID?) {
        editingMappingProfileID = profile
        clearMappingSaveFeedback()
    }

    /// Profile selection and create/copy share one toolbar.
    ///
    /// 方案数量不固定，因此只有方案一侧横向滚动；右侧动作入口留在滚动区域之外、固定在行右端，
    /// 不会随方案数量左右漂移，也不再是小号按钮挤在方案后面。
    private var mappingProfileSelector: some View {
        let profiles = macroFeature.mappingProfiles(device: settings.selectedRemoteProfileID)
        let baseProfile = baseMappingProfile(in: profiles)
        let listedProfiles = baseProfile.map { base in profiles.filter { $0.id != base.id } } ?? profiles
        return HStack(spacing: 12) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    mappingProfileChip(
                        // 私有的「默认」方案就是基础映射，有它时直接用它的名字，不再重复一项「基础映射」。
                        baseProfile?.name ?? localization.text("button_mapping.base_profile"),
                        selected: editingMappingProfileID == nil
                    ) {
                        selectMappingProfile(nil)
                    }
                    ForEach(listedProfiles) { profile in
                        mappingProfileChip(
                            profile.name,
                            selected: editingMappingProfileID == profile.id
                        ) {
                            selectMappingProfile(profile.id)
                        }
                    }
                }
                // 横向滚动会裁掉贴着边界的描边和圆角，内容两侧各留 2pt。
                .padding(.horizontal, 2)
                .padding(.vertical, 2)
            }

            if macroFeature.isButtonProfilesVisible {
                if showsMappingProfileMembershipCTA {
                    mappingProfileMembershipCTA
                } else {
                    mappingSaveAsProfileButton.disabled(!canEditMappingProfiles)
                }
            }
        }
        .sheet(item: $mappingProfileCreation) { creation in mappingSaveAsProfileSheet(creation) }
        .onAppear { macroFeature.prepareMappingDevice(settings.selectedRemoteProfileID) }
        .onChange(of: macroFeature.mappingProfiles(device: settings.selectedRemoteProfileID).map(\.id)) { ids in
            if let profile = editingMappingProfileID, !ids.contains(profile) {
                selectMappingProfile(nil)
            }
        }
        .onChange(of: mappingEditingTarget?.id) { _ in
            mappingActionSave = .init()
        }
        .onChange(of: mappingEditingTarget?.button) { _ in clearMappingHoldFeedbackForChangedButton() }
        .onChange(of: mappingHoldEditingButton) { _ in clearMappingHoldFeedbackForChangedButton() }
        .onChange(of: settings.selectedRemoteProfileID) { _ in
            clearMappingSaveFeedback()
            macroFeature.prepareMappingDevice(settings.selectedRemoteProfileID)
            if let profile = editingMappingProfileID,
               !macroFeature.mappingProfiles(device: settings.selectedRemoteProfileID).contains(where: { $0.id == profile }) {
                selectMappingProfile(nil)
            }
        }
    }

    /// Default identity is independent of membership and editability.
    private func baseMappingProfile(in profiles: [ButtonMappingProfile]) -> ButtonMappingProfile? {
        profiles.first(where: \.isDefault)
    }

    /// 基础映射与所有键位方案共用同一尺寸的胶囊：选中只改变配色，不改变大小与描边宽度。
    private func mappingProfileChip(
        _ title: String,
        selected: Bool,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 12, weight: selected ? .semibold : .regular))
                .foregroundStyle(selected ? Color.accentColor : Color.primary)
                .lineLimit(1)
                .padding(.horizontal, 10)
                .padding(.vertical, 4)
                .background(
                    selected ? Color.accentColor.opacity(0.16) : Color.primary.opacity(0.06),
                    in: Capsule(style: .continuous)
                )
                .overlay {
                    // 胶囊是横向滚动内容的第一项，`.stroke` 有一半落在形状外，
                    // 会被滚动容器在左边缘裁掉；`strokeBorder` 画在内侧，四条边才一样粗。
                    Capsule(style: .continuous)
                        .strokeBorder(
                            selected ? Color.accentColor.opacity(0.65) : Color.secondary.opacity(0.22),
                            lineWidth: 1
                        )
                }
                .contentShape(Capsule(style: .continuous))
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
        .help(title)
    }

    /// 方案行右端的动作入口，与方案胶囊同高同字号，靠稍重的描边区分为动作而非状态。
    ///
    /// Create and copy use the same metrics as the profile capsules.
    private func mappingProfileRowButton(
        _ title: String,
        help: String,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 12))
                .foregroundStyle(Color.primary)
                .lineLimit(1)
                .padding(.horizontal, 10)
                .padding(.vertical, 4)
                .background(Color.primary.opacity(0.06), in: Capsule(style: .continuous))
                .overlay {
                    Capsule(style: .continuous)
                        .stroke(Color.secondary.opacity(0.32), lineWidth: 1)
                }
                .contentShape(Capsule(style: .continuous))
        }
        .buttonStyle(.plain)
        .fixedSize()
        .help(help)
    }

    /// Copy the currently selected configuration into a new profile.
    private var mappingSaveAsProfileButton: some View {
        mappingProfileRowButton(
            mappingCreateTitle,
            help: localization.text("button_mapping.save_as_profile.note")
        ) {
            beginSavingMappingProfile()
        }
    }

    /// 非会员页头入口：保留短按钮，旁边的一行说明告诉用户开通后能做什么。
    private var mappingProfileMembershipCTA: some View {
        HStack(spacing: 8) {
            Text(mappingMembershipHint)
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
                .lineLimit(1)

            Button {
                AppLogger.shared.write(
                    "MEMBERSHIP ENTRY source=mapping_profile_toolbar state=\(editingMappingProfileID == nil ? "create" : "copy") phase=requested result=requested"
                )
                selectedSection = .membership
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: "crown.fill")
                        .font(.system(size: 10, weight: .semibold))
                    Text(localization.text("button_mapping.profile.membership.open"))
                        .font(.system(size: 12, weight: .semibold))
                }
                .foregroundStyle(.white)
                .padding(.horizontal, 10)
                .padding(.vertical, 4)
                .background(Color.accentColor, in: Capsule(style: .continuous))
                .contentShape(Capsule(style: .continuous))
            }
            .buttonStyle(.plain)
            .help(mappingMembershipHint)
            .accessibilityLabel(Text(localization.text("button_mapping.profile.membership.open")))
            .accessibilityIdentifier("mapping-profile-membership")
        }
        .fixedSize(horizontal: true, vertical: false)
    }

    private func mappingMacroChoices(button: RemoteButton, trigger: ButtonTrigger,
                                     configured: ConfiguredButtonAction) -> some View {
        let searchQuery = mappingMacroSearch.trimmingCharacters(in: .whitespacesAndNewlines)
        let matchingActions = macroFeature.libraryActions.filter {
            searchQuery.isEmpty ||
                $0.name.localizedCaseInsensitiveContains(searchQuery) ||
                $0.id.localizedCaseInsensitiveContains(searchQuery)
        }
        let visibleActions = searchQuery.isEmpty ? Array(matchingActions.prefix(10)) : matchingActions
        return VStack(alignment: .leading, spacing: 10) {
            Text(localization.text("action.combination_action")).font(.system(size: 14, weight: .semibold))
            TextField(localization.text("button_mapping.search_macros"), text: $mappingMacroSearch)
                .textFieldStyle(.roundedBorder)
                .font(.system(size: 13))
                .frame(maxWidth: 280)
                .focused($isMappingMacroSearchFocused)
                .onAppear {
                    SearchFieldRegistration.post(
                        section: SettingsSection.mapping.rawValue, isRegistered: true)
                }
                .onDisappear {
                    SearchFieldRegistration.post(
                        section: SettingsSection.mapping.rawValue, isRegistered: false)
                }
                .onReceive(NotificationCenter.default.publisher(
                    for: SearchFocusRequest.focusNotification)) { _ in
                    isMappingMacroSearchFocused = true
                }
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(alignment: .top, spacing: 8) {
                    ForEach(visibleActions) { action in
                        Button {
                            var binding = configured
                            binding.action = .combinationAction
                            binding.macroID = action.id
                            saveMappingBinding(binding, button: button, trigger: trigger)
                        } label: {
                            VStack(alignment: .leading, spacing: 6) {
                                HStack(spacing: 8) {
                                    Image(systemName: "square.stack.3d.up")
                                    Text(action.name)
                                        .font(.system(size: 13, weight: .medium))
                                        .lineLimit(2)
                                        .multilineTextAlignment(.leading)
                                    Spacer()
                                    if configured.action == .combinationAction && configured.macroID == action.id {
                                        Image(systemName: "checkmark.circle.fill").foregroundStyle(Color.accentColor)
                                    }
                                }
                                Text(String(format: localization.text("button_mapping.macro_step_count"), action.stepCount))
                                    .font(.system(size: 12)).foregroundStyle(.secondary)
                            }
                            .padding(10)
                            .frame(width: 180, alignment: .leading)
                            .contentShape(Rectangle())
                        }.buttonStyle(.plain)
                            .background(configured.action == .combinationAction && configured.macroID == action.id
                                ? Color.accentColor.opacity(0.10) : Color.primary.opacity(0.035), in: RoundedRectangle(cornerRadius: 8))
                    }
                }
                .padding(.horizontal, 2)
            }
            if configured.action == .combinationAction,
               !macroFeature.libraryActions.contains(where: { $0.id == configured.macroID }) {
                // 提示条把「管理组合动作」收进动作位，避免和下面那个常驻按钮重复。
                NoticeInline(
                    tier: .warning,
                    title: localization.text("button_mapping.macro_unavailable"),
                    text: localization.text("button_mapping.macro_unavailable.detail"),
                    action: NoticeAction(title: localization.text("button_mapping.manage_macros")) {
                        mappingActionFilter = .combinations
                        mappingMacroSearch = ""
                        selectedSection = .macros
                    }
                )
            } else {
                Button(localization.text("button_mapping.manage_macros")) {
                    mappingActionFilter = .combinations
                    mappingMacroSearch = ""
                    selectedSection = .macros
                }
                    .buttonStyle(.bordered)
            }
        }
    }

    private var mappingPageHeader: some View {
        VStack(alignment: .leading, spacing: 6) {
            PageHeader(title: localization.text("button_mapping.page.title"))
            Text(localization.text("button_mapping.page.subtitle"))
                .font(.system(size: 13))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 12) {
                mappingHeaderToggle
                mappingRestoreDefaultsButton
            }
        }
    }

    private var mappingPage: some View {
        hardwareMappingPage {
            RemoteInputActivityRefreshView(activity: model.inputActivity) {
                RemoteMappingCanvas(
                    selectedButton: $selectedRemoteButton,
                    activeButtons: model.activeRemoteButtons,
                    voiceActive: model.isStreaming,
                    remoteModel: settings.selectedRemoteProfile?.model,
                    actionSummary: { button, trigger in mappingActionSummary(for: button, trigger: trigger) },
                    holdSummary: { button in mappingHoldSummary(for: button) },
                    actionDetail: { button, trigger in mappingActionDetail(for: button, trigger: trigger) },
                    actionSource: { button, trigger in mappingActionSource(for: button, trigger: trigger) },
                    actionConfigured: { button, trigger in
                        mappingActionIsConfigured(for: button, trigger: trigger)
                    },
                    onEdit: { button, trigger in
                        selectedRemoteButton = button
                        mappingPageStateDeviceID = settings.selectedRemoteProfileID
                        mappingActionFilter = mappingFilterForConfiguredAction(
                            button: button,
                            trigger: trigger
                        )
                        // 重复点同一颗键时 mappingEditingTarget 不变，光靠 onChange 不会再滚，
                        // 所以每次都单独发一次滚动请求。
                        mappingFilterScrollRequest &+= 1
                        // 点按键只打开它的动作编辑器；按住是独立分类，不能连带展开。
                        mappingHoldEditingButton = nil
                        mappingEditingTarget = ShortcutEditingTarget(
                            button: button,
                            trigger: trigger
                        )
                    },
                    onEditHold: { button in
                        selectedRemoteButton = button
                        mappingPageStateDeviceID = settings.selectedRemoteProfileID
                        mappingEditingTarget = nil
                        shortcutCaptureTarget = nil
                        applicationShortcutCaptureProfileID = nil
                        mappingHoldEditingButton = button
                        requestMappingEditorScroll(focusHold: true)
                    },
                    onVoiceSettings: openVoiceInputSettings,
                    reservedButtons: profileScopeReservedButtons
                )
            }
            // 按下实体遥控器时只让对应卡片显示按下态（橙色），不移动选中项：
            // 选中项决定高亮和编辑落点，跟着按键跳会把手里的编辑顶掉。
            // 这个“锁定”以前是一个开关，现在固定生效，不再占页面位置。
        }
    }

    private func hardwareMappingPage<HardwareCanvas: View>(
        @ViewBuilder hardwareCanvas: @escaping () -> HardwareCanvas
    ) -> some View {
        VStack(spacing: 0) {
            // 控制器卡片按底边与页头对齐：卡片高度随控制器和连接状态变化，
            // 只有底边固定在分隔线上，卡片到下方工具行的间距才不会跟着控制器变。
            HStack(alignment: .bottom, spacing: 14) {
                mappingPageHeader
                    .fixedSize(horizontal: true, vertical: false)
                remoteDeviceSelector()
                    .frame(maxWidth: .infinity, alignment: .trailing)
            }
            .padding(.horizontal, 22)
            .padding(.top, 8)
            .padding(.bottom, 8)
            .frame(maxWidth: .infinity, alignment: .leading)

            Divider()

            // 方案切换与右侧动作入口固定在页头下方的横带里：它不随内容滚动，宽度等于页面可视宽度，
            // 因此「保存为键位方案 / 编辑」能稳定贴住右边缘，也不会被画布撑出的溢出宽度带出屏幕。
            // 上下留白都在滚动区域之外，滚动时不会塌掉。
            // 画布第一张卡片自带约 6.5pt 内部留白，所以静止时下侧会比纯 padding 多这一段：
            // 上 8pt、下 5pt 是让「静止」和「滚动中」两种状态都尽量接近 10pt 的取值。
            if macroFeature.isButtonProfilesVisible { mappingProfileToolbar }

            ScrollViewReader { proxy in
                Group {
                    ScrollView(.vertical, showsIndicators: false) {
                        VStack(spacing: 16) {
                            if editingMappingProfileID != nil, !profileScopedButtonNames.isEmpty {
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(String(
                                        format: localization.text("button_mapping.profile_scope_hint"),
                                        profileScopedButtonNames
                                    ))
                                    .font(.system(size: 11))
                                    .foregroundStyle(.secondary)
                                    .fixedSize(horizontal: false, vertical: true)

                                }
                                .frame(maxWidth: .infinity, alignment: .leading)
                            }
                            configurationImportBanner
                            mappingProfileUnavailableBanner

                            hardwareCanvas()

                            if mappingInteractionBelongsToSelectedRemote,
                               let target = mappingEditingTarget {
                                // 分类胶囊和语音键、按键速度两块全局面板都不属于某一颗按键，
                                // 因此放在编辑面板外面：胶囊在上，全局面板在面板之后。
                                VStack(alignment: .leading, spacing: 16) {
                                    mappingActionFilterControl
                                        .id("mapping-action-filter")
                                    // 选中「按住」或「按键速度」时整块不显示动作编辑面板：
                                    // 否则会同时出现两层边框和两个「主键键」标题。
                                    if mappingActionFilter != .touch,
                                       mappingActionFilter != .hold,
                                       mappingActionFilter != .buttonSpeed {
                                        mappingEditorPanel(target)
                                            .id("mapping-action-editor")
                                    }
                                    if mappingActionFilter == .touch {
                                        mappingTouchSettingsPanel
                                            .id("mapping-touch-settings")
                                    }
                                    if mappingActionFilter == .all || mappingActionFilter == .hold {
                                        mappingHoldEditorPanel(target.button)
                                            .id("mapping-hold-tab")
                                    }
                                    if mappingActionFilter == .all || mappingActionFilter == .buttonSpeed {
                                        mappingGestureTimingSection
                                            .id("mapping-button-speed-tab")
                                    }
                                }
                            } else if mappingInteractionBelongsToSelectedRemote,
                                      let button = mappingHoldEditingButton {
                                mappingHoldEditorPanel(button)
                                    .id("mapping-hold-editor")
                            }

                            // 「按键速度」已移进动作分类胶囊，只在「全部」或选中它时出现，
                            // 不再常驻页面底部。
                            Color.clear.frame(height: 1).id("mapping-page-bottom")
                        }
                        .padding(.horizontal, 22)
                        .padding(.bottom, 22)
                        .frame(maxWidth: .infinity, alignment: .topLeading)
                        // 锚点直接落在内容本身：再放一个零高度占位会在它与首行之间多出一段会滚走的间距。
                        .id("mapping-page-top")
                        .background {
                            // 只读取滚动偏移，用来决定工具行下边缘是否显示阴影。
                            GeometryReader { geometry in
                                let offset = geometry.frame(in: .named("mapping-scroll")).minY
                                Color.clear
                                    .onAppear { mappingContentIsScrolled = offset < -0.5 }
                                    .onChange(of: offset) { value in
                                        mappingContentIsScrolled = value < -0.5
                                    }
                            }
                        }
                    }
                    .coordinateSpace(name: "mapping-scroll")
                    .id(settings.selectedRemoteProfileID)
                    .compatibilityScrollEdgeEffect()
                }
                .onChange(of: settings.selectedRemoteProfile?.model) { _ in
                    model.cancelButtonGestureLearning(reason: "remote_model_changed")
                    loadGestureTimingDraft()
                }
                .onAppear {
                    loadGestureTimingDraft()
                    if initialMappingScrollsToGestureTiming {
                        DispatchQueue.main.async {
                            proxy.scrollTo("mapping-gesture-timing", anchor: .top)
                        }
                    }
                    // 只恢复属于当前遥控器的编辑区。跨型号切换时旧状态可能还没被父层清理，
                    // 设备标识会先把它挡在布局和滚动之外，避免“先到顶部再滚下去”。
                    guard mappingInteractionBelongsToSelectedRemote else { return }
                    let wantsAction = mappingEditingTarget != nil
                    let wantsHold = mappingHoldEditingButton != nil
                    guard wantsAction || wantsHold else { return }
                    let anchor = wantsAction ? "mapping-action-filter" : "mapping-hold-editor"
                    DispatchQueue.main.async {
                        proxy.scrollTo(anchor, anchor: .top)
                    }
                }
                .onChange(of: mappingEditingTarget?.id) { targetID in
                    mappingActionSave = .init()
                    guard targetID != nil, mappingInteractionBelongsToSelectedRemote else { return }
                    DispatchQueue.main.async {
                        withAnimation(.easeInOut(duration: 0.25)) {
                            // 滚到胶囊而不是面板：面板顶部对齐会让上面的胶囊被顶出视口。
                            proxy.scrollTo("mapping-action-filter", anchor: .top)
                        }
                    }
                }
                .onChange(of: mappingHoldEditingButton?.rawValue) { buttonID in
                    clearMappingHoldFeedbackForChangedButton()
                    guard buttonID != nil, mappingInteractionBelongsToSelectedRemote else { return }
                    DispatchQueue.main.async {
                        withAnimation(.easeInOut(duration: 0.25)) {
                            proxy.scrollTo("mapping-hold-editor", anchor: .top)
                        }
                    }
                }
                .onChange(of: mappingEditorScrollRequest) { _ in
                    DispatchQueue.main.async {
                        withAnimation(.easeInOut(duration: 0.25)) {
                            proxy.scrollTo(mappingEditorScrollTarget, anchor: .top)
                        }
                    }
                }
                .onChange(of: mappingFilterScrollRequest) { _ in
                    // 胶囊切换只改候选列表，滚到内容区顶部让整组内容完整露出。
                    DispatchQueue.main.async {
                        withAnimation(.easeInOut(duration: 0.25)) {
                            proxy.scrollTo("mapping-action-filter", anchor: .top)
                        }
                    }
                }
                .onChange(of: mappingHoldScrollRequest) { _ in
                    // 鼠标按住引导先切到按住胶囊；面板要等下一轮布局才存在。
                    guard mappingInteractionBelongsToSelectedRemote else { return }
                    DispatchQueue.main.async {
                        withAnimation(.easeInOut(duration: 0.25)) {
                            proxy.scrollTo("mapping-hold-tab", anchor: .top)
                        }
                    }
                }
                .onChange(of: model.buttonGestureLearningResult) { result in
                    guard let result,
                          model.buttonGestureLearningStatus.model == gestureTimingDraftModel
                    else { return }
                    gestureTimingDraft = result.suggestedTiming
                    gestureTimingSaveConfirmed = false
                    if let learnedModel = gestureTimingDraftModel {
                        settings.setButtonGestureLearning(
                            StoredButtonGestureLearning(
                                singleClickMilliseconds: result.singleClickMilliseconds,
                                doubleClickMilliseconds: result.doubleClickMilliseconds,
                                longPressMilliseconds: result.longPressMilliseconds,
                                suggestedDoubleClickMilliseconds:
                                    result.suggestedTiming.doubleClickMilliseconds,
                                suggestedLongPressMilliseconds:
                                    result.suggestedTiming.longPressMilliseconds
                            ),
                            for: learnedModel
                        )
                    }
                }
            }
        }
    }

    /// Inline on purpose: an import that quietly dropped an entry must leave a trace the user
    /// can still read afterwards, and the repository's interface rules keep page-level notices
    /// flat inside the page rather than behind a sheet. Renders nothing when the last import
    /// adopted everything, so a clean import keeps the page's layout.
    @ViewBuilder
    private var configurationImportBanner: some View {
        if let notice = settings.configurationImportNotice {
            let rejected = ConfigurationImportNoticeText.rejectedSummary(
                for: notice.rejectedEntryStorageKeys,
                localize: localization.text
            )
            let missing = ConfigurationImportNoticeText.missingApplicationSummary(
                for: notice.applicationsMissingOnThisMac,
                localize: localization.text
            )
            GlassPanel {
                HStack(alignment: .top, spacing: 11) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(.orange)
                        .frame(width: 22)
                    VStack(alignment: .leading, spacing: 5) {
                        Text(localization.text(ConfigurationImportNoticeText.titleKey))
                            .font(.system(size: 12, weight: .semibold))
                        if let rejected {
                            Text(rejected)
                                .font(.system(size: 12))
                        }
                        if let missing {
                            Text(missing)
                                .font(.system(size: 12))
                        }
                        Text(localization.text(ConfigurationImportNoticeText.nextStepKey))
                            .font(.system(size: 12))
                            .foregroundStyle(.secondary)
                    }
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
        }
    }

    /// 方案覆盖引用的快捷键/动作已不存在时，页面必须明确指出并给出批量恢复入口。
    /// 执行路径已经回退基础映射，这里不能继续用笼统的「配置不可用」让用户以为整颗键失效。
    @ViewBuilder
    private var mappingProfileUnavailableBanner: some View {
        let bindings = unavailableProfileBindings
        if !bindings.isEmpty {
            GlassPanel {
                HStack(alignment: .top, spacing: 11) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(.orange)
                        .frame(width: 22)
                    VStack(alignment: .leading, spacing: 5) {
                        Text(String(
                            format: localization.text("button_mapping.profile_unavailable.title"),
                            bindings.count
                        ))
                        .font(.system(size: 13, weight: .semibold))
                        Text(localization.text("button_mapping.profile_unavailable.detail"))
                            .font(.system(size: 12))
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    if !isMappingProfilePreviewOnly {
                        Button {
                            clearUnavailableProfileBindings(bindings)
                        } label: {
                            Text(localization.text("button_mapping.profile_unavailable.clear"))
                                .font(.system(size: 12))
                        }
                        .compatibilityButtonStyle(.standard)
                        .controlSize(.small)
                    }
                }
            }
        }
    }

    private var mappingHeaderToggle: some View {
        Toggle(localization.text("button_mapping.toggle.enabled"), isOn: Binding(
            get: { settings.customMappingEnabled },
            set: setCustomMappingEnabled
        ))
        .font(.system(size: 13, weight: .medium))
        .toggleStyle(.switch)
        .fixedSize(horizontal: true, vertical: false)
    }

    private var mappingRestoreDefaultsButton: some View {
        Button(localization.text("common.action.restore_defaults")) {
            if let profile = editingMappingProfileID {
                for button in RemoteButton.allCases {
                    for trigger in ButtonTrigger.allCases {
                        macroFeature.setProfileBinding(nil, profile: profile, button: button, trigger: trigger)
                    }
                }
            } else {
                settings.resetBindings()
            }
            selectedRemoteButton = .ok
        }
        .compatibilityButtonStyle(.standard)
        .controlSize(.small)
        .disabled(isMappingProfilePreviewOnly)
    }

    @ViewBuilder
    private func mappingSaveStatus(button: RemoteButton, trigger: ButtonTrigger?, holdOnly: Bool = false) -> some View {
        let canWrite = holdOnly ? canWriteMappingHold(button) : trigger.map { canWriteMappingBinding(button: button, trigger: $0) } == true
        let displayTriggers = trigger.map { [$0] } ?? ButtonTrigger.allCases
        let incompatible = displayTriggers.contains { value in
            if case let .explicit(binding) = mappingDisplayConfiguration(for: button, trigger: value) { return !binding.isEditable }
            return false
        }
        let unavailable = displayTriggers.contains { value in
            if case .unavailable = mappingDisplayConfiguration(for: button, trigger: value) { return true }
            return false
        }
        let holdTarget = ButtonMappingSaveTarget(
            profileID: editingMappingProfileID,
            deviceID: settings.selectedRemoteProfileID,
            button: button,
            trigger: nil
        )
        let actionTarget = ButtonMappingSaveTarget(
            profileID: editingMappingProfileID,
            deviceID: settings.selectedRemoteProfileID,
            button: button,
            trigger: trigger
        )
        let state = holdOnly
            ? (mappingHoldSave.target == holdTarget ? mappingHoldSave : ButtonMappingSaveState())
            : (mappingActionSave.target == actionTarget ? mappingActionSave : ButtonMappingSaveState())
        let membershipCanUnlock = !canEditMappingProfiles &&
            (!incompatible || !macroFeature.supportsMappingProfileAutosave)
        HStack(spacing: 6) {
            if state.outcome == .unknown {
                Text(localization.text("button_mapping.save.unknown")).foregroundStyle(.red)
                    .help(localization.text("button_mapping.save.unknown"))
            } else if unavailable {
                // 具体原因和基础回退由下方状态行说明；标题只保留短状态，避免再次变成
                // 一个无法定位失败的笼统「配置不可用」。
                Text(localization.text("button_mapping.binding.unavailable_short"))
                    .foregroundStyle(.orange)
            } else if !canWrite {
                if editingMappingProfileID != nil && membershipCanUnlock {
                    Text(localization.text("button_mapping.save.read_only"))
                    Button(localization.text("button_mapping.save.membership")) {
                        selectedSection = .membership
                    }.buttonStyle(.link)
                } else if incompatible {
                    Text(localization.text("button_mapping.save.unsupported"))
                } else {
                    Text(localization.text("button_mapping.save.read_only"))
                }
            } else if state.holdClearFailedByActionChange {
                Text(localization.text("button_mapping.hold.clear_failed_by_action"))
                    .foregroundStyle(.red)
            } else if state.holdClearedByActionChange {
                Text(localization.text("button_mapping.hold.cleared_by_action"))
                    .foregroundStyle(Color.white)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(
                        Capsule().fill(Color(hex: NoticePalette.inlineAccent(.tip, dark: colorScheme == .dark)))
                    )
            } else {
                let key = state.outcome == .unknown ? "button_mapping.save.unknown"
                    : state.outcome == .failed ? (holdOnly ? "button_mapping.save.hold_failed" : "button_mapping.save.failed")
                    : state.outcome == .saved ? "button_mapping.save.success" : "button_mapping.save.automatic"
                Text(localization.text(key))
                    .foregroundStyle(state.outcome == .saved ? Color.white : state.outcome == nil ? Color.secondary : Color.red)
                    .padding(.horizontal, state.outcome == .saved ? 8 : 0)
                    .padding(.vertical, state.outcome == .saved ? 4 : 0)
                    .background {
                        if state.outcome == .saved {
                            Capsule().fill(Color(hex: NoticePalette.inlineAccent(.tip, dark: colorScheme == .dark)))
                        }
                    }
                    .help(localization.text(key))
                if let retry = state.retry {
                    Button(localization.text("button_mapping.save.retry")) {
                        guard state.target == (holdOnly ? holdTarget : actionTarget) else { return }
                        invalidateChangedMappingHoldRetry()
                        if case .hold = retry, mappingHoldSave.retry == nil { return }
                        state.performRetry(target: holdOnly ? holdTarget : actionTarget) { value in
                            if let trigger { saveMappingBinding(value, button: button, trigger: trigger) }
                        } writeHold: { mode in
                            setMappingHoldMode(mode, for: button)
                        }
                    }.buttonStyle(.link)
                }
            }
            if state.holdClearFailedByActionChange {
                Button(localization.text("button_mapping.save.retry")) {
                    if setMappingHoldMode(.once, for: button) == .saved {
                        mappingActionSave.record(.saved, retry: .action(nil), target: actionTarget)
                        mappingActionSave.holdClearedByActionChange = true
                    }
                }
                .buttonStyle(.link)
            }
        }
        .font(.system(size: 12))
        .lineLimit(1)
        .accessibilityElement(children: .contain)
        .task(id: state.receipt) {
            guard state.outcome == .saved else { return }
            try? await Task.sleep(nanoseconds: 2_400_000_000)
            guard !Task.isCancelled else { return }
            if holdOnly { mappingHoldSave.clearSuccess(state.receipt) }
            else { mappingActionSave.clearSuccess(state.receipt) }
        }
    }

    private func canWriteMappingHold(_ button: RemoteButton) -> Bool {
        guard !isMappingProfilePreviewOnly else { return false }
        if editingMappingProfileID != nil {
            // A hold choice in a profile is stored alongside the profile's actions. Every
            // trigger of this button must be rewritable, otherwise the choice would apply
            // to a mix of inherited and overridden actions. Clearing back to the unset
            // marker is still allowed (`canClearMappingHold`).
            return ButtonTrigger.allCases.allSatisfy { canWriteMappingBinding(button: button, trigger: $0) }
        }
        return true
    }

    /// Clearing a hold is a safe write even when one of the stored actions cannot be
    /// rewritten (for example an unknown host payload). It must not leave the whole
    /// panel permanently locked.
    private func canClearMappingHold(_ button: RemoteButton) -> Bool {
        !isMappingProfilePreviewOnly
    }

    /// 定位圈开关属于鼠标分类的全局视觉设置，不随当前按键的可写状态变灰。
    @ViewBuilder
    private func mouseCursorIndicatorSetting(
        for button: RemoteButton,
        trigger: ButtonTrigger
    ) -> some View {
        if mappingActionFilter == .mouse ||
            (mappingActionFilter == .all && mappingConfiguration(for: button, trigger: trigger).action.isMouseMove) {
            mouseToggleRow(
                labelKey: "button_mapping.mouse_cursor_indicator.label",
                hintKey: "button_mapping.mouse_cursor_indicator.hint",
                isOn: Binding(
                    get: { settings.mouseCursorIndicatorEnabled },
                    set: { model.setMouseCursorIndicatorEnabled($0) }
                )
            )
        }
    }

    /// 鼠标分类的全局辅助开关不随当前按键的可写状态变灰；
    /// 它影响所有鼠标移动，不能混在某个动作的禁用状态里。
    @ViewBuilder
    private func mouseClickOnOKSetting(for button: RemoteButton, trigger: ButtonTrigger) -> some View {
        if mappingActionFilter == .mouse ||
            (mappingActionFilter == .all && mappingConfiguration(for: button, trigger: trigger).action.isMouseMove) {
            mouseToggleRow(
                labelKey: "button_mapping.mouse_click_on_ok.label",
                hintKey: "button_mapping.mouse_click_on_ok.hint",
                isOn: Binding(
                    get: { settings.mouseClickOnOKEnabled },
                    set: { settings.mouseClickOnOKEnabled = $0 }
                )
            )
        }
    }

    /// 开关紧跟标签，不让一行说明把控件推到面板最右侧。
    private func mouseToggleRow(
        labelKey: String,
        hintKey: String,
        isOn: Binding<Bool>
    ) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Toggle(isOn: isOn) {
                Text(localization.text(labelKey))
                    .font(.system(size: 13))
            }
            .toggleStyle(.switch)
            .accessibilityHint(localization.text(hintKey))
            .help(localization.text(hintKey))
            Text(localization.text(hintKey))
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func mappingEditorPanel(_ target: ShortcutEditingTarget) -> some View {
        GlassPanel {
            VStack(alignment: .leading, spacing: 14) {
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    // 与按键页卡片同一套图标：同一颗键在画布和编辑面板上长得一样。
                    // 图标和按键名先按视觉居中成组：不同 SF Symbol 的字形高度不同，
                    // 直接用基线偏移对齐会让菜单键、上下键看起来忽高忽低。
                    HStack(spacing: 6) {
                        Image(systemName: target.button.systemImage)
                            .font(.system(size: 16, weight: .semibold))
                            .foregroundStyle(Color.accentColor)
                        Text(target.button.displayName(using: localization))
                            .font(.system(size: 18, weight: .semibold))
                    }
                    Text(target.trigger.displayName(using: localization))
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(Color.accentColor)
                        .padding(.horizontal, 9)
                        .padding(.vertical, 4)
                        .background(Color.accentColor.opacity(0.12), in: Capsule())
                    Spacer()
                    mappingSaveStatus(button: target.button, trigger: target.trigger)
                    Toggle(isOn: Binding(
                            get: {
                                if case let .explicit(value) = mappingDisplayConfiguration(for: target.button, trigger: target.trigger) {
                                    return value.configured?.action == .disabled
                                }
                                return false
                            },
                            set: { disabled in
                                var value = mappingConfiguration(for: target.button, trigger: target.trigger)
                                value.action = disabled ? .disabled : .escape
                                saveMappingBinding(!disabled && editingMappingProfileID != nil ? nil : value,
                                    button: target.button, trigger: target.trigger)
                                shortcutCaptureTarget = nil
                                applicationShortcutCaptureProfileID = nil
                            }
                        )
                    ) {
                        Text(localization.text("button_mapping.action.disable_switch"))
                    }
                    .font(.system(size: 15, weight: .semibold))
                    .toggleStyle(.switch)
                    .controlSize(.large)
                    .tint(.red)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .background(Color.red.opacity(0.09), in: RoundedRectangle(cornerRadius: 10))
                    .disabled(
                        !canWriteMappingBinding(button: target.button, trigger: target.trigger) ||
                            (target.button == .power &&
                                target.trigger == .singleClick &&
                                settings.experimentalContinuousRecordingEnabled)
                    )
                }

                // 只读预览下只禁用会写入的部分；编辑区由下一次按键或手势选择替换。
                mappingProfileBindingControl(button: target.button, trigger: target.trigger)
                VStack(alignment: .leading, spacing: 10) {
                    mouseCursorIndicatorSetting(for: target.button, trigger: target.trigger)
                    mouseClickOnOKSetting(for: target.button, trigger: target.trigger)
                }
                mappingTriggerEditor(target.button, trigger: target.trigger)
                    .disabled(!canWriteMappingBinding(button: target.button, trigger: target.trigger))
            }
        }
    }

    /// 触摸面设置从语音键面板移到独立的「触摸」分类。
    private var mappingTouchSettingsPanel: some View {
        GlassPanel {
            VStack(alignment: .leading, spacing: 12) {
                Text(localization.text("button_mapping.action_filter.touch"))
                    .font(.system(size: 13, weight: .semibold))
                Divider()
                #if SAYALL_SIRI_TOUCH_ENABLED
                siriRemoteTouchEnabledControl
                Divider()
                #endif
                HStack(alignment: .top, spacing: 28) {
                    siriRemoteScrollArrowControl
                    siriRemoteCursorFeedbackControl
                }
                .disabled(siriRemoteTouchSubcontrolsDisabled)
                .opacity(siriRemoteTouchSubcontrolsDisabled ? 0.42 : 1)
            }
        }
    }

    private var siriRemoteTouchSubcontrolsDisabled: Bool {
        #if SAYALL_SIRI_TOUCH_ENABLED
        !settings.siriRemoteTouchEnabled
        #else
        false
        #endif
    }

    #if SAYALL_SIRI_TOUCH_ENABLED
    private var siriRemoteTouchEnabledControl: some View {
        siriRemoteTouchToggle(
            icon: "hand.tap",
            titleKey: "siri_remote.touch.enabled.title",
            detailKey: "siri_remote.touch.enabled.detail",
            helpKey: "siri_remote.touch.enabled.help",
            isOn: Binding(
                get: { settings.siriRemoteTouchEnabled },
                set: { model.setSiriRemoteTouchEnabled($0) }
            )
        )
    }
    #endif

    private var siriRemoteScrollArrowControl: some View {
        siriRemoteTouchToggle(
            icon: "arrow.up.arrow.down",
            titleKey: "siri_remote.scroll_arrow.reverse.title",
            detailKey: "siri_remote.scroll_arrow.reverse.detail",
            helpKey: "siri_remote.scroll_arrow.reverse.help",
            isOn: $settings.siriRemoteScrollArrowReversed
        )
    }

    private var siriRemoteCursorFeedbackControl: some View {
        siriRemoteTouchToggle(
            icon: "computermouse",
            titleKey: "siri_remote.cursor_feedback.visible.title",
            detailKey: "siri_remote.cursor_feedback.visible.detail",
            helpKey: "siri_remote.cursor_feedback.visible.help",
            isOn: Binding(
                get: { settings.siriRemoteCursorFeedbackVisible },
                set: { model.setSiriRemoteCursorFeedbackVisible($0) }
            )
        )
    }

    private func siriRemoteTouchToggle(
        icon: String,
        titleKey: String,
        detailKey: String,
        helpKey: String,
        isOn: Binding<Bool>
    ) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Toggle(isOn: isOn) {
                Label {
                    Text(localization.text(titleKey))
                        .font(.system(size: 13, weight: .medium))
                } icon: {
                    Image(systemName: icon)
                        .frame(width: 18, height: 18)
                        .foregroundStyle(Color.accentColor)
                }
            }
            .toggleStyle(.switch)
            .frame(maxWidth: .infinity, alignment: .leading)
            .help(localization.text(helpKey))
            Text(localization.text(detailKey))
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder
    private func remoteDeviceSelector(vertical: Bool = false) -> some View {
        let visibleProfiles = RemoteDeviceNamePolicy.cardsWithoutRepeatedSerial(
            RemoteDeviceNamePolicy.sortedForCards(
                settings.remoteDeviceProfiles.filter { profile in
                    // 私有遥控器离线时仍保留在按键页选择器中：画布不依赖蓝牙连接，
                    // 用户从连接页选中 Chromecast 后必须能在顶部继续看到并切换回它。
                    model.isRemoteConnected(profile.id)
                        || (!vertical && profile.model.usesPrivateAdapter)
                },
                modelName: remoteModelName,
                systemName: { model.systemDeviceName(for: $0) }
            ),
            selectedProfileID: settings.selectedRemoteProfileID,
            isConnected: { model.isRemoteConnected($0.id) },
            systemName: { model.systemDeviceName(for: $0) }
        )
        if visibleProfiles.isEmpty {
            remoteDeviceEmptyState(vertical: vertical)
        } else if vertical {
            VStack(spacing: 8) {
                ForEach(visibleProfiles) { profile in
                    remoteDeviceCard(profile)
                }
            }
        } else {
            let cards = HStack(spacing: 8) {
                ForEach(visibleProfiles) { profile in
                    remoteDeviceCard(profile)
                        .id(profile.id)
                }
            }
            ViewThatFits(in: .horizontal) {
                cards.fixedSize(horizontal: true, vertical: false)
                ScrollViewReader { proxy in
                    ScrollView(.horizontal, showsIndicators: false) {
                        cards
                            .padding(.horizontal, 2)
                    }
                    // 三款遥控器同时在线时卡片行放不下：选中的那张可能在视口之外（Chromecast
                    // 排最后，最容易被完全挡住），用户看到的画布就和顶部高亮对不上。卡片行
                    // 必须自己把当前选中的那张滚进视野。
                    .onAppear { revealSelectedRemoteCard(using: proxy) }
                    .onChange(of: settings.selectedRemoteProfileID) { _ in
                        revealSelectedRemoteCard(using: proxy, animated: true)
                    }
                    .onChange(of: visibleProfiles.map(\.id)) { _ in
                        revealSelectedRemoteCard(using: proxy)
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .trailing)
        }
    }

    /// 把当前选中的遥控器卡片滚进设备选择器的可见范围。
    private func revealSelectedRemoteCard(
        using proxy: ScrollViewProxy,
        animated: Bool = false
    ) {
        guard let selectedProfileID = settings.selectedRemoteProfileID,
              settings.remoteDeviceProfiles.contains(where: { $0.id == selectedProfileID })
        else { return }
        // 首帧的布局还没完成，立刻 scrollTo 会被丢弃；等一次主队列再滚。
        DispatchQueue.main.async {
            if animated {
                withAnimation(.easeInOut(duration: 0.18)) {
                    proxy.scrollTo(selectedProfileID, anchor: .center)
                }
            } else {
                proxy.scrollTo(selectedProfileID, anchor: .center)
            }
        }
    }

    /// 按键页的空状态必须和已连接设备卡保持同一宽高。
    ///
    /// 页头 HStack 按最高子视图底边对齐：纵向空状态比设备卡高约 16pt，遥控器连上后
    /// 它会塌成卡片高度，把分隔线和整页内容一起往上顶。横向空状态因此使用和三行设备卡
    /// 相同的固定尺寸并靠右排列；连接页的纵向说明没有这条页头对齐约束，继续保留原布局。
    private func remoteDeviceEmptyState(vertical: Bool) -> some View {
        Group {
            if vertical {
                VStack(alignment: .leading, spacing: 8) {
                    Image(systemName: "appletvremote.gen4.fill")
                        .font(.system(size: 24, weight: .semibold))
                        .foregroundStyle(.secondary)

                    Text(model.connectionStatusText(using: localization))
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.leading)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 10)
                .padding(.vertical, 10)
                .background(
                    Color.primary.opacity(0.045),
                    in: RoundedRectangle(cornerRadius: 10, style: .continuous)
                )
                .overlay {
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .stroke(Color.secondary.opacity(0.18))
                }
            } else {
                VStack(alignment: .leading, spacing: 4) {
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        Image(systemName: "appletvremote.gen4.fill")
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundStyle(.secondary)

                        Text(model.connectionStatusText(using: localization))
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(.secondary)
                            .lineLimit(2)
                            .fixedSize(horizontal: false, vertical: true)
                            .layoutPriority(1)
                    }

                    Spacer(minLength: 0)

                    Button(localization.text("connection.action.reconnect")) {
                        model.reconnect()
                    }
                    .compatibilityButtonStyle(.standard)
                    .controlSize(.regular)
                    .font(.system(size: 12))
                    .fixedSize()
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 8)
                .frame(
                    width: SettingsPageBehavior.mappingRemoteCardWidth,
                    height: SettingsPageBehavior.mappingRemoteCardHeight,
                    alignment: .leading
                )
                .background(
                    Color.primary.opacity(0.045),
                    in: RoundedRectangle(cornerRadius: 10, style: .continuous)
                )
                .overlay {
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .stroke(Color.secondary.opacity(0.18))
                }
            }
        }
    }

    private func remoteDeviceCard(
        _ profile: RemoteDeviceProfile,
        history: Bool = false
    ) -> some View {
        let connected = model.isRemoteConnected(profile.id)
        let (status, appleNeedsEnable, canRecoverVoice, hint) = remoteCardPresentation(profile, history: history)
        let outputHint = status == .voiceFailed ? hint : nil
        let recovering = status == .connecting
        let level = connected ? model.batteryLevel(for: profile.id) : nil
        let power = connected ? model.powerState(for: profile.id) : nil
        return RemoteDeviceCard(
            modelName: remoteModelName(profile), systemName: remoteSystemName(profile),
            status: status,
            statusDetail: localization.text(outputHint?.helpKey ?? "remote.card.detail.\(status.rawValue)"),
            outputHint: outputHint,
            statusDisplayOverride: model.remoteCardStatusDisplayOverride(for: profile.id),
            settlesTransientStatus: !history && !SettingsVisualRenderingPolicy.isScreenshotHarness,
            selected: !history && settings.selectedRemoteProfileID == profile.id,
            batteryLevel: level, powerState: power,
            showsBattery: connected && (level != nil || power == .charging || power == .externalPower)
                && RemoteBatteryPresentationPolicy.shouldShowBattery(model: profile.model, level: level, powerState: power),
            enableTitle: appleNeedsEnable ? localization.text("siri_remote.activation.enable") : nil,
            membershipTitle: requiresSiriRemoteMembership(for: profile) ? localization.text("remote.card.open_membership") : nil,
            voiceRecoveryTitle: canRecoverVoice ? localization.text("remote.card.recover_voice") : nil,
            voiceRecoveryHelp: canRecoverVoice ? localization.text("remote.card.recover_voice.help") : nil,
            connectionTitle: history ? localization.text(recovering ? "connection.history.cancel" : "connection.history.connect") : nil,
            actionsDisabled: model.isStreaming || model.activePhysicalVoiceControlSource == .siriRemote,
            voiceRecoveryDisabled: model.isStreaming
                || model.activePhysicalVoiceControlSource == .siriRemote
                || model.isRemoteVoiceRecoveryInFlight,
            connectionDisabled: !recovering && !model.canConnectRemoteProfile(profile.id),
            onSelect: {
                model.noteManualRemoteProfileSelection()
                model.selectRemoteProfile(profile.id)
            },
            onEnable: { model.activateSiriRemoteFromCard() },
            onMembership: {
                selectedSection = .membership
            },
            onRecoverVoice: { model.recoverRemoteVoiceAudio() },
            onConnect: {
                if recovering { model.cancelRemoteConnection(profile.id) }
                else { model.connectRemoteProfile(profile.id) }
            }
        )
    }

    private func remoteCardPresentation(
        _ profile: RemoteDeviceProfile,
        history: Bool = false
    ) -> (status: RemoteDeviceCardStatus, appleNeedsEnable: Bool, canRecoverVoice: Bool, hint: VoiceOutputHint?) {
        let status = model.remoteCardStatus(for: profile, history: history)
        let appleNeedsEnable = profile.model.isAppleSiriRemote && model.siriRemoteActivationNeeded
        let canRecoverVoice = !appleNeedsEnable && model.remoteCardCanRecoverAudio(
            for: profile,
            status: status,
            history: history
        )
        let hint = VoiceOutputHint(
            selectionEmpty: settings.selectedAudioDeviceUID.isEmpty,
            statusKey: model.audioStatus.key,
            showsRecovery: canRecoverVoice
        )
        return (status, appleNeedsEnable, canRecoverVoice, hint)
    }

    private func requiresSiriRemoteMembership(for profile: RemoteDeviceProfile) -> Bool {
        profile.model.isAppleSiriRemote && !membershipFeature.canUseSiriRemoteVoice
    }

    private func remoteModelName(_ profile: RemoteDeviceProfile) -> String {
        localization.text(profile.displayNameFallbackKey)
    }

    private func remoteSystemName(_ profile: RemoteDeviceProfile) -> String {
        model.systemDeviceName(for: profile)
            ?? localization.text("remote.device.system_name_unknown")
    }

    @ViewBuilder
    private func mappingProfileBindingControl(button: RemoteButton, trigger: ButtonTrigger) -> some View {
        if editingMappingProfileID != nil, macroFeature.supportsProfileButton(button.rawValue) {
            switch mappingDisplayConfiguration(for: button, trigger: trigger) {
            case .inherited:
                HStack(spacing: 5) {
                    Image(systemName: "link")
                    Text(localization.text("button_mapping.binding.inherited") + "：" +
                        baseMappingActionSummary(for: button, trigger: trigger))
                }
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
            case let .explicit(value):
                HStack(spacing: 8) {
                    Text(explicitProfileBindingLabel(value))
                    if !isMappingProfilePreviewOnly {
                        Button(localization.text("button_mapping.binding.clear_override")) {
                            clearMappingOverride(button: button, trigger: trigger)
                        }
                        .buttonStyle(.link)
                    }
                }
                .font(.system(size: 12))
            case .unavailable:
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .foregroundStyle(.orange)
                    Text(String(
                        format: localization.text("button_mapping.binding.unavailable_detail"),
                        baseMappingActionSummary(for: button, trigger: trigger)
                    ))
                    .foregroundStyle(.orange)
                    .fixedSize(horizontal: false, vertical: true)
                    if !isMappingProfilePreviewOnly {
                        Button(localization.text("button_mapping.binding.clear_override")) {
                            clearMappingOverride(button: button, trigger: trigger)
                        }
                        .buttonStyle(.link)
                    }
                }
                .font(.system(size: 12))
            }
        }
    }

    private func explicitProfileBindingLabel(_ value: MappingBindingDisplay) -> String {
        if value.configured?.action == .disabled {
            // 方案里的 disabled 表示“本方案不设置动作”，不是禁用按键。
            return localization.text("button_mapping.action.profile_not_set")
        }
        guard value.isEditable, let configured = value.configured else {
            return localization.text("button_mapping.save.read_only")
        }
        return String(
            format: localization.text("button_mapping.source.profile"),
            profileActionSummary(configured)
        )
    }

    private func clearMappingOverride(button: RemoteButton, trigger: ButtonTrigger) {
        guard let profile = editingMappingProfileID, !isMappingProfilePreviewOnly else { return }
        let previousAction = mappingConfiguration(for: button, trigger: trigger)
        let previousHold = mappingHoldMode(for: button)
        let operationID = UUID().uuidString
        AppLogger.shared.write("BUTTON CONFIGURATION operation_id=\(operationID) scope=profile button=\(button.rawValue) trigger=\(trigger.rawValue) action=clear_override phase=requested result=requested")
        let outcome = ButtonMappingWriteRecovery.perform {
            macroFeature.writeProfileBinding(nil, profile: profile, button: button, trigger: trigger,
                displayName: nil)
        } reload: {
            macroFeature.reloadMappingProfiles()
        } matches: {
            macroFeature.profileBindingMatches(nil, profile: profile, button: button, trigger: trigger)
        }
        if outcome == .saved {
            clearMappingSaveFeedback()
            mappingActionSave.record(.saved, retry: .action(previousAction),
                target: .init(profileID: profile, deviceID: settings.selectedRemoteProfileID,
                    button: button, trigger: trigger))
            reconcileHoldAfterActionChange(
                button: button,
                trigger: trigger,
                previousAction: previousAction,
                previousHold: previousHold,
                operationID: operationID
            )
        } else {
            let title = localization.text(outcome == .unknown
                ? "button_mapping.save.unknown" : "button_mapping.save.failed")
            NoticeCenter.shared.show(Notice(tier: .error, title: title))
        }
        AppLogger.shared.write("BUTTON CONFIGURATION operation_id=\(operationID) action=clear_override phase=completed result=\(String(describing: outcome)) reason=\(outcome == .saved ? "storage_confirmed" : outcome == .unknown ? "reload_failed" : "storage_failed")")
    }

    /// 一次清除当前方案里所有引用失效的覆盖。单键失败不回滚已成功项，页面按剩余数量继续提示。
    private func clearUnavailableProfileBindings(
        _ bindings: [(button: RemoteButton, trigger: ButtonTrigger)]
    ) {
        guard let profile = editingMappingProfileID, !isMappingProfilePreviewOnly else { return }
        let operationID = UUID().uuidString
        AppLogger.shared.write(
            "BUTTON PROFILE REPAIR operation_id=\(operationID) scope=profile " +
                "action=clear_unavailable phase=requested result=requested count=\(bindings.count)"
        )
        var cleared = 0
        for item in bindings {
            if macroFeature.writeProfileBinding(
                nil,
                profile: profile,
                button: item.button,
                trigger: item.trigger,
                displayName: nil
            ) {
                cleared += 1
            }
        }
        let reloaded = macroFeature.reloadMappingProfiles()
        guard reloaded else {
            NoticeCenter.shared.show(Notice(
                tier: .error,
                title: String(
                    format: localization.text("button_mapping.profile_unavailable.reload_failed"),
                    cleared
                )
            ))
            AppLogger.shared.write(
                "BUTTON PROFILE REPAIR operation_id=\(operationID) scope=profile " +
                    "action=clear_unavailable phase=completed result=unknown " +
                    "reason=reload_failed cleared=\(cleared)"
            )
            return
        }
        let remaining = unavailableProfileBindings.count
        let titleKey = remaining == 0
            ? "button_mapping.profile_unavailable.cleared"
            : "button_mapping.profile_unavailable.clear_failed"
        NoticeCenter.shared.show(Notice(
            tier: remaining == 0 ? .tip : .error,
            title: String(format: localization.text(titleKey), cleared)
        ))
        AppLogger.shared.write(
            "BUTTON PROFILE REPAIR operation_id=\(operationID) scope=profile " +
                "action=clear_unavailable phase=completed result=" +
                "\(remaining == 0 ? "cleared" : "partial") cleared=\(cleared) remaining=\(remaining)"
        )
    }

    private func mappingTriggerEditor(
        _ button: RemoteButton,
        trigger: ButtonTrigger
    ) -> some View {
        let configured = mappingConfiguration(for: button, trigger: trigger)
        let installedBundleIdentifiers = PresetApplication.installedBundleIdentifiers
        let actions = ButtonAction.pickerActions(
            installedBundleIdentifiers: installedBundleIdentifiers,
            current: configured.action,
            experimentalContinuousRecordingEnabled: settings.experimentalContinuousRecordingEnabled,
            includeRemoteModes: membershipFeature.supportsRemoteModes
        ).filter { $0 != .disabled && $0 != .combinationAction }
        let isManagedPowerAction = button == .power &&
            trigger == .singleClick &&
            settings.experimentalContinuousRecordingEnabled
        return VStack(alignment: .leading, spacing: 16) {

            ForEach(ButtonActionCategory.allCases.filter(mappingActionFilter.includes)) { category in
                if category == .combinations {
                    // 组合动作的候选来自宏库，不走动作网格；它按自己的分类位置渲染，
                    // 「全部」视图里同样排在常用语之前，不再寄居在自定义动作分组下面。
                    if macroFeature.isFeatureVisible {
                        mappingMacroChoices(button: button, trigger: trigger, configured: configured)
                    }
                } else {
                    let groupedActions = actions.filter { $0.category == category }
                    if !groupedActions.isEmpty {
                        mappingActionGroup(
                            category: category,
                            actions: groupedActions,
                            selectedAction: configured.action,
                            installedBundleIdentifiers: installedBundleIdentifiers,
                            isManagedPowerAction: isManagedPowerAction,
                            onSelect: { action in
                                applicationShortcutCaptureProfileID = nil
                                guard action != .customShortcut else {
                                    // Choosing the action starts recording; an unrecorded shortcut
                                    // must never become a saved binding.
                                    shortcutCaptureTarget = ShortcutEditingTarget(
                                        button: button,
                                        trigger: trigger
                                    )
                                    return
                                }
                                setMappingAction(action, for: button, trigger: trigger)
                                if action == .toggleDarkMode {
                                    // 用户正在 Mac 前时提前触发「自动化」授权；
                                    // 若此前已拒绝/关闭开关，直接打开系统设置并提示恢复。
                                    requestAutomationPermission()
                                }
                                if action.isMouseMove {
                                    requestMouseHoldGuidanceScroll()
                                }
                                shortcutCaptureTarget = nil
                            }
                        )
                    }
                    // 独立筛选直接展开编辑区；「全部」只展开当前已配置或正在录入的快捷键。
                    if category == .customShortcuts,
                       (mappingActionFilter == .customShortcuts ||
                           configured.action == .customShortcut ||
                           shortcutCaptureTarget == ShortcutEditingTarget(
                               button: button, trigger: trigger)) {
                        inlineShortcutEditor(
                            button: button,
                            trigger: trigger,
                            configured: configured
                        )
                        .disabled(isManagedPowerAction)
                    }
                }
            }

            // 鼠标移动的每次距离属于当前绑定，放在动作网格下方就地编辑。
            if configured.action.isMouseMove,
               mappingActionFilter == .all || mappingActionFilter == .mouse {
                MouseMoveDistanceEditor(
                    distance: configured.resolvedMouseMoveDistance,
                    onSave: { distance in
                        var updated = configured
                        updated.mouseMoveDistance = distance
                        saveMappingBinding(updated, button: button, trigger: trigger)
                    }
                )
                if let suggestedHoldMode = mouseHoldGuidanceMode(
                    for: button, trigger: trigger, configured: configured
                ) {
                    MouseHoldGuidance(
                        onSet: {
                            applyMouseHoldGuidance(suggestedHoldMode, for: button)
                        },
                        onKeep: {
                            dismissedMouseHoldGuidance.insert(
                                mouseHoldGuidanceKey(button: button, trigger: trigger)
                            )
                        }
                    )
                    .id("mapping-mouse-hold-guidance")
                }
            }

            // 「目标 APP」属于「打开 App」分类：切到其他胶囊时必须一起隐藏，
            // 不能只凭当前动作是「打开自定义 APP」就常驻在页面上。
            if configured.action == .openCustomApplication,
               mappingActionFilter.includes(.applications) {
                customApplicationTargetPicker(
                    button: button,
                    trigger: trigger,
                    configured: configured
                )
            }

            if button == .power && trigger == .singleClick && settings.experimentalContinuousRecordingEnabled {
                Text(verbatim: localization.text("button_mapping.continuous_recording_experiment.power_managed"))
                    .font(.system(size: 12))
                    .foregroundStyle(Color.accentColor)
            } else if trigger == .doubleClick && configured.action != .disabled {
                Text(verbatim: localization.text("button_mapping.double_click.effect"))
                    .font(.system(size: 12))
                    .foregroundStyle(Color.accentColor)
            } else if trigger == .longPress && configured.action != .disabled {
                Text(verbatim: localization.text("button_mapping.long_press.effect"))
                    .font(.system(size: 12))
                    .foregroundStyle(Color.accentColor)
            } else if trigger == .singleClick,
                      configured.action == .disabled || configured.action.allowsRepeat {
                Text(verbatim: localization.text("button_mapping.single_click.help"))
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
            }
        }
    }

    /// Apple Remote 的触摸面用「触摸」分类代替「鼠标」动作分类。
    private var showsTouchSurfaceTab: Bool {
        #if SAYALL_SIRI_REMOTE_ENABLED && canImport(SayAllSiriRemote)
        guard settings.selectedRemoteProfile?.model.isAppleSiriRemote == true else { return false }
        return TouchSurfaceControlApplicability.isApplicable(
            capabilities: model.selectedRemoteVoiceCapabilities,
            pageRequestsControl: true
        )
        #else
        return false
        #endif
    }

    /// 胶囊筛选行：始终单行，放不下时左右滚动。
    private var mappingActionFilterControl: some View {
        let filters = MappingActionFilter.visibleCases(
            macroFeatureVisible: macroFeature.isFeatureVisible,
            touchSurfaceVisible: showsTouchSurfaceTab
        )
        return ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                ForEach(filters) { filter in
                    mappingFilterButton(filter)
                }
            }
            .padding(.horizontal, 2)
            .padding(.vertical, 1)
        }
        .frame(height: 32)
    }

    private func mappingFilterButton(_ filter: MappingActionFilter) -> some View {
        let isSelected = mappingActionFilter == filter
        return Button {
            guard mappingActionFilter != filter else { return }
            mappingActionFilter = filter
            // 点完胶囊把内容区顶到视口顶部，让下面的分组完整露出来。
            mappingFilterScrollRequest &+= 1
        } label: {
            Text(localization.text(filter.localizationKey))
                .font(.system(size: 13, weight: isSelected ? .semibold : .medium))
                .lineLimit(1)
                .padding(.horizontal, 11)
                .frame(minHeight: 28)
                .foregroundStyle(
                    isSelected
                        ? Color(nsColor: .alternateSelectedControlTextColor)
                        : Color.secondary
                )
                .background(
                    isSelected ? Color.accentColor : Color.clear,
                    in: Capsule()
                )
                .overlay {
                    Capsule()
                        .stroke(
                            isSelected ? Color.clear : Color.secondary.opacity(0.22),
                            lineWidth: 1
                        )
                }
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    /// 鼠标动作默认只执行一次；用户选择后，在同一张卡片里给出按住连续移动的
    /// 可操作提示。只在建议模式可写、无冲突且用户没有选择“保持单次”时显示。
    private func mouseHoldGuidanceMode(
        for button: RemoteButton,
        trigger: ButtonTrigger,
        configured: ConfiguredButtonAction
    ) -> RemoteButtonHoldMode? {
        guard configured.action.isMouseMove else { return nil }
        guard trigger == .singleClick || trigger == .longPress else { return nil }
        guard editingMappingProfileID == nil || macroFeature.supportsProfileHoldModes else { return nil }
        guard canWriteMappingHold(button) else { return nil }
        let suggested: RemoteButtonHoldMode = trigger == .longPress ? .repeatLong : .repeatSingle
        guard mappingHoldMode(for: button) != suggested else { return nil }
        guard !dismissedMouseHoldGuidance.contains(
            mouseHoldGuidanceKey(button: button, trigger: trigger)
        ) else { return nil }
        guard mappingHoldSnapshot(for: button).blockers(for: suggested).isEmpty else { return nil }
        return suggested
    }

    private func mouseHoldGuidanceKey(button: RemoteButton, trigger: ButtonTrigger) -> String {
        let profile = editingMappingProfileID?.uuidString ?? "base"
        let device = settings.selectedRemoteProfileID?.uuidString ?? "none"
        return "\(profile):\(device):\(button.rawValue):\(trigger.rawValue)"
    }

    private func applyMouseHoldGuidance(
        _ mode: RemoteButtonHoldMode,
        for button: RemoteButton
    ) {
        _ = setMappingHoldMode(mode, for: button)
        // 即使写入失败也把用户带到按住面板，让冲突原因和可恢复选项可见。
        mappingActionFilter = .hold
        mappingHoldScrollRequest &+= 1
    }

    private func mappingHoldMode(for button: RemoteButton) -> RemoteButtonHoldMode {
        if let profile = editingMappingProfileID, macroFeature.supportsProfileButton(button.rawValue) {
            switch macroFeature.displayProfileHoldMode(profile: profile, button: button) {
            case let .explicit(mode): return mode
            case .unavailable, .inherited: break
            }
        }
        return settings.interactionSettings.mode(for: button) ?? .once
    }

    private func mappingHoldSummary(for button: RemoteButton) -> String {
        mappingHoldSummary(for: button, profileID: editingMappingProfileID)
    }

    /// 方案页与按键页共用的唯一实现：按住只说一次，避免两边各拼一套文案。
    private func mappingHoldSummary(for button: RemoteButton, profileID: UUID?) -> String {
        let mode: RemoteButtonHoldMode?
        if let profileID, macroFeature.supportsProfileButton(button.rawValue) {
            switch macroFeature.displayProfileHoldMode(profile: profileID, button: button) {
            case let .explicit(value): mode = value
            case .unavailable, .inherited: mode = settings.interactionSettings.mode(for: button)
            }
        } else { mode = settings.interactionSettings.mode(for: button) }
        guard let mode, mode != .once else {
            return localization.text("button_mapping.hold.entry")
        }
        let trigger: ButtonTrigger = (mode == .repeatLong || mode == .longHold)
            ? .longPress
            : .singleClick
        let prefixKey: String = switch mode {
        case .singleHold: "button_mapping.hold.single_hold.prefix"
        case .longHold: "button_mapping.hold.long_hold.prefix"
        case .repeatLong: "button_mapping.hold.repeat_long.prefix"
        case .repeatSingle, .once: "button_mapping.hold.repeat_prefix"
        }
        return localization.text(prefixKey) +
            mappingHoldActionSummary(for: button, trigger: trigger, profileID: profileID)
    }

    /// 方案页正在查看的方案可能与按键页正在编辑的方案不同。
    /// 按住标签的模式和动作都必须按传入的方案解析。
    private func profileHoldPresentation(
        for button: RemoteButton,
        profileID: UUID
    ) -> ProfileHoldPresentation? {
        ProfileHoldPresentationResolver.resolve(
            button: button,
            profileID: profileID,
            profileMode: { profile, button in
                macroFeature.displayProfileHoldMode(profile: profile, button: button)
            },
            baseMode: { button in
                settings.interactionSettings.mode(for: button)
            },
            profileAction: { profile, button, trigger in
                mappingConfiguration(for: button, trigger: trigger, profileID: profile)
            },
            baseAction: { button, trigger in
                settings.configuredBaseAction(for: button, trigger: trigger).normalizedForExecution
            }
        )
    }

    private func profileHoldSummary(for button: RemoteButton, profileID: UUID) -> String {
        guard let presentation = profileHoldPresentation(for: button, profileID: profileID) else {
            return ""
        }
        return presentation.summary(
            actionSummary: { configured in
                if configured.action == .disabled {
                    return localization.text("button_mapping.action.profile_not_set")
                }
                return holdActionSummary(configured)
            },
            text: { localization.text($0) }
        )
    }

    private func profileHoldMode(for button: RemoteButton, profileID: UUID) -> String? {
        profileHoldPresentation(for: button, profileID: profileID)?.rawMode
    }

    /// 按住提示里的动作摘要：方向类动作统一用符号，不再随宽度在「方向左 / ←」之间摇摆。
    private func mappingHoldActionSummary(for button: RemoteButton, trigger: ButtonTrigger) -> String {
        mappingHoldActionSummary(
            for: button,
            trigger: trigger,
            profileID: editingMappingProfileID
        )
    }

    private func mappingHoldActionSummary(
        for button: RemoteButton,
        trigger: ButtonTrigger,
        profileID: UUID?
    ) -> String {
        holdActionSummary(mappingConfiguration(for: button, trigger: trigger, profileID: profileID))
    }

    private func holdActionSummary(_ configured: ConfiguredButtonAction) -> String {
        switch configured.action {
        case .arrowUp: return "↑"
        case .arrowDown: return "↓"
        case .arrowLeft: return "←"
        case .arrowRight: return "→"
        default: return actionSummary(configured)
        }
    }

    @discardableResult
    private func setMappingHoldMode(_ mode: RemoteButtonHoldMode, for button: RemoteButton, parentOperationID: String? = nil) -> ButtonMappingWriteRecovery.Outcome {
        guard !mode.isHoldDown || button.allowsKeyHold else { return .failed }
        guard canWriteMappingHold(button) || (mode == .once && canClearMappingHold(button)) else {
            return .failed
        }
        let profile = editingMappingProfileID
        let device = settings.selectedRemoteProfileID
        mappingHoldSave = .init()
        let operationID = UUID().uuidString
        AppLogger.shared.write("BUTTON CONFIGURATION operation_id=\(operationID) parent_operation_id=\(parentOperationID ?? "none") scope=\(profile == nil ? "base" : "profile") button=\(button.rawValue) trigger=none action=hold mode=\(mode.rawValue) phase=requested result=requested")
        let outcome = ButtonMappingWriteRecovery.perform {
            if let profile {
                settings.onInteractionModeChanged?(device)
                return macroFeature.writeProfileHoldMode(mode, profile: profile, button: button)
            }
            return settings.writeHoldMode(mode, for: button, profileID: device)
        } reload: {
            profile == nil ? settings.reloadBaseHoldModes() : macroFeature.reloadMappingProfiles()
        } matches: {
            if let profile { return macroFeature.profileHoldModeMatches(mode, profile: profile, button: button) }
            return settings.interactionSettings.modes[button.rawValue] == mode.rawValue
        }
        mappingHoldSave.record(outcome, retry: .hold(mode), target: .init(profileID: profile, deviceID: device, button: button, trigger: nil))
        mappingHoldSave.holdActions = ButtonTrigger.allCases.map { mappingConfiguration(for: button, trigger: $0) }
        mappingHoldSave.holdMode = mappingHoldMode(for: button)
        AppLogger.shared.write("BUTTON CONFIGURATION operation_id=\(operationID) scope=\(profile == nil ? "base" : "profile") button=\(button.rawValue) action=hold mode=\(mode.rawValue) phase=completed result=\(String(describing: outcome)) reason=\(outcome == .saved ? "storage_confirmed" : outcome == .unknown ? "reload_failed" : "storage_failed")")
        return outcome
    }

    private func clearMappingHoldFeedbackForChangedButton() {
        let button = mappingEditingTarget?.button ?? mappingHoldEditingButton
        if mappingHoldSave.target?.button != button { mappingHoldSave = .init() }
    }

    private func invalidateChangedMappingHoldRetry() {
        guard mappingHoldSave.retry != nil, let target = mappingHoldSave.target else { return }
        guard target.profileID == editingMappingProfileID, target.deviceID == settings.selectedRemoteProfileID,
              mappingHoldSave.holdActions == ButtonTrigger.allCases.map({ mappingConfiguration(for: target.button, trigger: $0) }),
              mappingHoldSave.holdMode == mappingHoldMode(for: target.button)
        else { mappingHoldSave = .init(); return }
    }

    /// When a single or long action changes, the hold behavior that used that action must not
    /// survive as an invisible stale setting. Clear the dependent hold even when the new action
    /// would still be technically compatible; an absent hold gets the existing first-edit
    /// default behavior.
    private func reconcileHoldAfterActionChange(
        button: RemoteButton,
        trigger: ButtonTrigger,
        previousAction: ConfiguredButtonAction,
        previousHold: RemoteButtonHoldMode,
        operationID: String
    ) {
        guard trigger == .singleClick || trigger == .longPress else { return }
        guard mappingConfiguration(for: button, trigger: trigger) != previousAction else { return }

        let snapshot = mappingHoldSnapshot(for: button)
        if snapshot.shouldClearHold(afterChanging: trigger, previousHold: previousHold) {
            let outcome = setMappingHoldMode(.once, for: button, parentOperationID: operationID)
            mappingActionSave.holdClearedByActionChange = outcome == .saved
            mappingActionSave.holdClearFailedByActionChange = outcome != .saved
            AppLogger.shared.write("BUTTON CONFIGURATION operation_id=\(operationID) action=hold_reconcile trigger=\(trigger.rawValue) previous=\(previousHold.rawValue) phase=completed result=\(String(describing: outcome))")
            return
        }

        // No explicit hold was set. Preserve the existing first-edit default behavior, but
        // never resurrect a hold that the user previously cleared.
        if previousHold == .once {
            reconcileMappingHoldMode(afterChanging: button, operationID: operationID)
        }
    }

    private func reconcileMappingHoldMode(afterChanging button: RemoteButton, operationID: String) {
        let baseMode = settings.interactionSettings.modes[button.rawValue]
            .flatMap(RemoteButtonHoldMode.init(rawValue:))
        // "Inherited from the base buttons" is already a stored choice. Treating it as
        // absent would let the first-edit default resurrect a hold the user cleared.
        let storedMode: RemoteButtonHoldMode?
        if let profile = editingMappingProfileID {
            switch macroFeature.displayProfileHoldMode(profile: profile, button: button) {
            case let .explicit(mode): storedMode = mode
            case .inherited: storedMode = baseMode
            case .unavailable: return
            }
        } else {
            storedMode = baseMode
        }
        let snapshot = mappingHoldSnapshot(for: button)
        // The action just changed. If the saved hold choice can no longer run, drop it back to
        // "unset" so the button always has a truthful state and the user can choose again.
        if let storedMode, !snapshot.blockers(for: storedMode).isEmpty {
            _ = setMappingHoldMode(.once, for: button, parentOperationID: operationID)
            return
        }
        guard let mode = RemoteButtonHoldModeDefault.storedMode(explicit: storedMode, snapshot: snapshot)
        else { return }
        _ = setMappingHoldMode(mode, for: button, parentOperationID: operationID)
    }

    private func mappingHoldSnapshot(for button: RemoteButton) -> RemoteButtonInteractionSnapshot {
        let currentInteractionSettings = settings.buttonInteractionSettings()
        var snapshot = RemoteButtonInteractionSnapshot(settings: currentInteractionSettings,
            mode: mappingHoldMode(for: button),
            single: mappingConfiguration(for: button, trigger: .singleClick),
            double: mappingConfiguration(for: button, trigger: .doubleClick),
            long: mappingConfiguration(for: button, trigger: .longPress))
        snapshot.allowsKeyHold = button.allowsKeyHold
        snapshot.holdableSingle = snapshot.single
        snapshot.holdableLong = snapshot.long
        return snapshot
    }

    private func holdBlockerText(_ blocker: RemoteButtonHoldBlocker) -> String {
        switch blocker {
        case .timingInvalid:
            return localization.text("button_mapping.hold.blocker.timing_invalid")
        case .profileOwned:
            return localization.text("button_mapping.hold.blocker.profile_owned")
        case .buttonNotHoldable:
            return localization.text("button_mapping.hold_button_unavailable")
        case .actionUnset:
            return localization.text("button_mapping.hold.blocker.action_unset")
        case let .actionNotRepeatable(configured):
            return String(
                format: localization.text("button_mapping.hold.blocker.action_not_repeatable"),
                actionSummary(configured)
            )
        case let .actionNotHoldable(configured):
            return String(
                format: localization.text("button_mapping.hold.blocker.action_not_holdable"),
                actionSummary(configured)
            )
        case let .longPressConfigured(configured):
            return String(
                format: localization.text("button_mapping.hold.blocker.long_configured"),
                actionSummary(configured)
            )
        case .longPressOwnedByProfile:
            return localization.text("button_mapping.hold.blocker.long_owned_by_profile")
        }
    }

    private func mappingHoldEditorPanel(_ button: RemoteButton) -> some View {
        let snapshot = mappingHoldSnapshot(for: button)
        let profileUnsupported = editingMappingProfileID != nil && !macroFeature.supportsProfileHoldModes
        return GlassPanel {
            VStack(alignment: .leading, spacing: 8) {
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    HStack(spacing: 6) {
                        Image(systemName: button.systemImage)
                            .font(.system(size: 16, weight: .semibold))
                            .foregroundStyle(Color.accentColor)
                        Text(button.displayName(using: localization))
                            .font(.system(size: 18, weight: .semibold))
                    }
                    Text(verbatim: localization.text("button_mapping.hold.entry"))
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(Color.accentColor)
                        .padding(.horizontal, 9)
                        .padding(.vertical, 4)
                        .background(Color.accentColor.opacity(0.12), in: Capsule())
                    Spacer()
                    mappingSaveStatus(button: button, trigger: nil, holdOnly: true)
                    Button(localization.text("button_mapping.hold.clear")) {
                        setMappingHoldMode(.once, for: button)
                    }
                    .compatibilityButtonStyle(.standard)
                    .disabled(profileUnsupported || snapshot.mode == .once || !canClearMappingHold(button))
                    .help(localization.text("button_mapping.hold.clear.help"))
                }

                Text(verbatim: localization.text("button_mapping.hold.target"))
                    .font(.system(size: 13, weight: .semibold))

                LazyVGrid(
                    columns: [GridItem(.flexible(), spacing: 8), GridItem(.flexible(), spacing: 8)],
                    alignment: .leading,
                    spacing: 8
                ) {
                    ForEach(availableHoldModes(snapshot: snapshot)) { mode in
                        mappingHoldOptionColumn(mode, button: button, snapshot: snapshot,
                                                profileUnsupported: profileUnsupported)
                    }
                }

                if profileUnsupported {
                    Text(verbatim: localization.text("button_mapping.hold_profile_unavailable"))
                        .foregroundStyle(Color.accentColor)
                        .font(.system(size: 12))
                        .fixedSize(horizontal: false, vertical: true)
                }
                if editingMappingProfileID != nil, macroFeature.supportsProfileHoldModes,
                   !macroFeature.supportsDirectionalProfileHoldModes {
                    Text(verbatim: localization.text("button_mapping.hold.profile_repeat_only"))
                        .foregroundStyle(.secondary)
                        .font(.system(size: 12))
                        .fixedSize(horizontal: false, vertical: true)
                }
                if let mode = snapshot.mode {
                    let blockers = snapshot.blockers(for: mode)
                    if !blockers.isEmpty {
                        Text(blockers.map(holdBlockerText).joined(separator: " "))
                            .foregroundStyle(Color.accentColor)
                            .font(.system(size: 12))
                            .fixedSize(horizontal: false, vertical: true)
                    } else if let reason = snapshot.unavailableReason {
                        Text(localization.text(reason))
                            .foregroundStyle(Color.accentColor)
                            .font(.system(size: 12))
                            .fixedSize(horizontal: false, vertical: true)
                    }
                } else if let reason = snapshot.unavailableReason {
                    Text(localization.text(reason))
                        .foregroundStyle(Color.accentColor)
                        .font(.system(size: 12))
                        .fixedSize(horizontal: false, vertical: true)
                }

                if snapshot.single.action != .disabled, !snapshot.single.action.allowsRepeat {
                    Divider().padding(.top, 2)
                    mappingRapidPressControl(button: button)
                        .disabled(!canWriteMappingHold(button))
                } else if snapshot.single.action != .disabled {
                    Divider().padding(.top, 2)
                    Text(verbatim: localization.text("button_mapping.single_click.help"))
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                }
            }
        }
    }

    /// 左右物理键显示四项；动作不可用时由卡片说明原因并禁用。
    /// 方案组件只持久化重复模式，方向键按住仍属于基础映射，不能在这里伪装成可选。
    private func availableHoldModes(
        snapshot: RemoteButtonInteractionSnapshot
    ) -> [RemoteButtonHoldMode] {
        let modes = editingMappingProfileID == nil
            ? RemoteButtonHoldMode.selectableCases
            : macroFeature.supportedProfileHoldModes
        return modes.filter { $0 != .once && (!$0.isHoldDown || snapshot.allowsKeyHold) }
    }

    private func mappingHoldOptionTitle(_ mode: RemoteButtonHoldMode, button: RemoteButton) -> String {
        let trigger: ButtonTrigger = mode == .repeatLong || mode == .longHold ? .longPress : .singleClick
        return localization.text(mode.localizationKey) + " " +
            mappingHoldActionSummary(for: button, trigger: trigger)
    }

    private func mappingHoldOptionDescription(_ mode: RemoteButtonHoldMode, button: RemoteButton) -> String {
        switch mode {
        case .repeatSingle:
            if mappingConfiguration(for: button, trigger: .singleClick).isMouseMove {
                return localization.text("button_mapping.hold.repeat_single.mouse_move_description")
            }
            return localization.text("button_mapping.hold.repeat_single.description")
        case .repeatLong:
            if mappingConfiguration(for: button, trigger: .longPress).isMouseMove {
                return localization.text("button_mapping.hold.repeat_long.mouse_move_description")
            }
            return localization.text("button_mapping.hold.repeat_long.description")
        case .singleHold:
            return String(
                format: localization.text("button_mapping.hold.single_hold.description"),
                mappingHoldActionSummary(for: button, trigger: .singleClick)
            )
        case .longHold:
            let action = mappingHoldActionSummary(for: button, trigger: .longPress)
            return String(
                format: localization.text("button_mapping.hold.long_hold.description"),
                action, action
            )
        case .once:
            return ""
        }
    }

    private func mappingHoldOptionColumn(
        _ mode: RemoteButtonHoldMode,
        button: RemoteButton,
        snapshot: RemoteButtonInteractionSnapshot,
        profileUnsupported: Bool
    ) -> some View {
        let blockers = snapshot.blockers(for: mode)
        let selected = snapshot.mode == mode
        let canClearLongAction = mode == .repeatSingle && blockers == [.longPressConfigured(snapshot.long)]
        return ZStack(alignment: .bottomLeading) {
            Button {
                setMappingHoldMode(mode, for: button)
            } label: {
                VStack(alignment: .leading, spacing: 5) {
                    HStack(alignment: .top, spacing: 6) {
                        Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                            .foregroundStyle(selected ? Color.accentColor : Color.secondary)
                        Text(mappingHoldOptionTitle(mode, button: button))
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .font(.system(size: 13))
                    Text(mappingHoldOptionDescription(mode, button: button))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    if mode.isHoldDown {
                        Text(localization.text(mode == .singleHold
                             ? "button_mapping.hold.single_action"
                             : "button_mapping.hold.long_action"))
                            .foregroundStyle(.secondary)
                    }
                    if mode == .repeatLong || mode == .longHold {
                        Text(verbatim: localization.text("button_mapping.hold.timing_help"))
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    if mode == .singleHold, snapshot.recognizesDouble {
                        Text(verbatim: localization.text("button_mapping.hold.wait_double"))
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    ForEach(Array(blockers.enumerated()), id: \.offset) { _, blocker in
                        Text(holdBlockerText(blocker))
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .font(.system(size: 12))
                .padding(10)
                .padding(.bottom, canClearLongAction ? 22 : 0)
                .frame(maxWidth: .infinity, minHeight: 108, maxHeight: .infinity, alignment: .topLeading)
                .background(selected ? Color.accentColor.opacity(0.12) : Color.primary.opacity(0.04),
                            in: RoundedRectangle(cornerRadius: 8))
                .overlay {
                    RoundedRectangle(cornerRadius: 8)
                        .stroke(selected ? Color.accentColor.opacity(0.55) : Color.clear)
                }
            }
            .buttonStyle(.plain)
            .disabled(profileUnsupported || !canWriteMappingHold(button) || !blockers.isEmpty)
            .accessibilityAddTraits(selected ? .isSelected : [])

            if canClearLongAction {
                Button(localization.text("button_mapping.hold.clear_long_to_enable")) {
                    setMappingAction(.disabled, for: button, trigger: .longPress)
                }
                .buttonStyle(.plain)
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(Color.accentColor)
                .disabled(profileUnsupported)
                .padding(10)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private var mappingGestureTimingSection: some View {
        let selectedModel = settings.selectedRemoteProfile?.model
        let selectedProfileID = settings.selectedRemoteProfileID
        let learningStatus = model.buttonGestureLearningStatus
        let learningMatchesModel = learningStatus.model == selectedModel
        let availability = RemoteButtonGestureLearningAvailability(
            model: selectedModel,
            isConnected: selectedProfileID.map(model.isRemoteConnected) ?? false
        )
        let persistedTiming = selectedModel.map { settings.buttonGestureTiming(for: $0) }
            ?? RemoteButtonGestureTiming()
        return GlassPanel {
            VStack(alignment: .leading, spacing: 12) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(verbatim: localization.text("button_mapping.gesture.title"))
                        .font(.system(size: 20, weight: .bold))
                    Text(verbatim: localization.text("button_mapping.gesture.subtitle"))
                        .font(.system(size: 13))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }

                VStack(alignment: .leading, spacing: 12) {
                    Text(verbatim: localization.text("button_mapping.timing_title"))
                        .font(.system(size: 16, weight: .semibold))
                    HStack(alignment: .top, spacing: 18) {
                        gestureTimingSlider(
                            titleKey: "button_mapping.timing_double",
                            value: Binding(
                                get: { gestureTimingDraft.doubleClickMilliseconds },
                                set: {
                                    gestureTimingDraft.doubleClickMilliseconds = $0
                                    gestureTimingSaveConfirmed = false
                                }
                            ),
                            range: 50...500
                        )
                        .frame(maxWidth: .infinity, alignment: .leading)
                        gestureTimingSlider(
                            titleKey: "button_mapping.timing_long",
                            value: Binding(
                                get: { gestureTimingDraft.longPressMilliseconds },
                                set: {
                                    gestureTimingDraft.longPressMilliseconds = $0
                                    gestureTimingSaveConfirmed = false
                                }
                            ),
                            range: 300...1000
                        )
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    HStack(spacing: 12) {
                        Text(gestureTimingSaveConfirmed
                            ? localization.text("button_mapping.timing_saved")
                            : localization.text("button_mapping.timing_save_hint"))
                            .font(.system(size: 12))
                            .foregroundStyle(gestureTimingSaveConfirmed ? Color.green : Color.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                        Spacer()
                        Button(localization.text("common.action.save")) {
                            guard let selectedModel, selectedModel != .unknown else { return }
                            settings.setButtonGestureTiming(gestureTimingDraft, for: selectedModel)
                            gestureTimingSaveConfirmed = true
                        }
                        .buttonStyle(.borderedProminent)
                        .disabled(!availability.canSaveTiming || !gestureTimingDraft.isValid ||
                            (gestureTimingDraft == persistedTiming &&
                                (model.buttonGestureLearningResult == nil || gestureTimingSaveConfirmed)))
                    }
                    .padding(10)
                    .background(Color.primary.opacity(0.035), in: RoundedRectangle(cornerRadius: 9))
                }

                // 不用 Divider 分隔：下面那块自带描边和底色的卡片已经说明了边界，
                // 中间再横一条线就是「灰条 / 线 / 灰卡片」三道边挤在 12pt 里。
                VStack(alignment: .leading, spacing: 10) {
                    HStack(alignment: .firstTextBaseline) {
                        Text(verbatim: localization.text("button_mapping.learning.title"))
                            .font(.system(size: 16, weight: .semibold))
                        Spacer()
                        Text(learningStatusText(
                            status: learningStatus,
                            matchesModel: learningMatchesModel
                        ))
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(Color.accentColor)
                    }
                    Text(verbatim: localization.text("button_mapping.learning.subtitle"))
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)

                    HStack(alignment: .top, spacing: 8) {
                        learningMeasurementCard(
                            number: 1,
                            total: 3,
                            titleKey: "button_mapping.learning.single",
                            detailKey: "button_mapping.learning.single_hint",
                            value: learningMatchesModel ? learningStatus.singleClickMilliseconds : nil,
                            isCurrent: learningMatchesModel && learningStatus.step == .singleClick
                        )
                        learningMeasurementCard(
                            number: 2,
                            total: 3,
                            titleKey: "button_mapping.learning.double",
                            detailKey: "button_mapping.learning.double_hint",
                            value: learningMatchesModel ? learningStatus.doubleClickMilliseconds : nil,
                            isCurrent: learningMatchesModel && learningStatus.step == .doubleClick
                        )
                        learningMeasurementCard(
                            number: 3,
                            total: 3,
                            titleKey: "button_mapping.learning.long",
                            detailKey: "button_mapping.learning.long_hint",
                            value: learningMatchesModel ? learningStatus.longPressMilliseconds : nil,
                            isCurrent: learningMatchesModel && learningStatus.step == .longPress
                        )
                    }

                    if !availability.canLearn {
                        Text(localization.text(availability.canSaveTiming
                            ? "button_mapping.learning.disconnected"
                            : "button_mapping.learning.unavailable"))
                            .font(.system(size: 12))
                            .foregroundStyle(Color.accentColor)
                    }

                    HStack(spacing: 8) {
                        Spacer()
                        Button(localization.text("button_mapping.learning.restart")) {
                            gestureTimingSaveConfirmed = false
                            _ = model.startButtonGestureLearning()
                        }
                        .buttonStyle(.bordered)
                        .disabled(!availability.canLearn ||
                            (!learningMatchesModel || learningStatus.step == .idle))
                        Button(localization.text("button_mapping.learning.start")) {
                            gestureTimingSaveConfirmed = false
                            _ = model.startButtonGestureLearning()
                        }
                        .buttonStyle(.borderedProminent)
                        .disabled(!availability.canLearn ||
                            (learningMatchesModel && learningStatus.isActive))
                    }
                }
                .padding(12)
                .background(Color.primary.opacity(0.035), in: RoundedRectangle(cornerRadius: 12))
                .overlay {
                    RoundedRectangle(cornerRadius: 12)
                        .stroke(Color.secondary.opacity(0.16), lineWidth: 1)
                }
            }
        }
        .id("mapping-gesture-timing")
    }

    private func gestureTimingSlider(
        titleKey: String,
        value: Binding<Int>,
        range: ClosedRange<Int>
    ) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline) {
                Text(localization.text(titleKey))
                    .font(.system(size: 14, weight: .semibold))
                Spacer()
                Text(verbatim: "\(value.wrappedValue) ms")
                    .font(.system(size: 14, design: .monospaced))
            }
            HStack(spacing: 10) {
                Text(verbatim: "\(range.lowerBound)")
                    .font(.system(size: 12, design: .monospaced))
                    .foregroundStyle(.secondary)
                Slider(
                    value: Binding(
                        get: { Double(value.wrappedValue) },
                        set: { value.wrappedValue = Int($0.rounded()) }
                    ),
                    in: Double(range.lowerBound)...Double(range.upperBound),
                    step: 50
                )
                Text(verbatim: "\(range.upperBound)")
                    .font(.system(size: 12, design: .monospaced))
                    .foregroundStyle(.secondary)
            }
        }
    }

    private func learningMeasurementCard(
        number: Int,
        total: Int,
        titleKey: String,
        detailKey: String,
        value: Int?,
        isCurrent: Bool
    ) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(verbatim: String(
                format: localization.text("button_mapping.learning.step_of"),
                number,
                total
            ) + " · " + localization.text(titleKey))
                .font(.system(size: 13, weight: .semibold))
            Text(localization.text(detailKey))
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
            Spacer(minLength: 2)
            Text(value.map { "\($0) ms" } ?? localization.text("button_mapping.learning.waiting"))
                .font(.system(size: 12, design: .monospaced))
                .foregroundStyle(value == nil ? Color.secondary : Color.primary)
        }
        .padding(10)
        .frame(maxWidth: .infinity, minHeight: 76, alignment: .topLeading)
        .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 10))
        .overlay {
            RoundedRectangle(cornerRadius: 10)
                .stroke(isCurrent ? Color.accentColor : Color.secondary.opacity(0.18), lineWidth: isCurrent ? 2 : 1)
        }
    }

    private func learningStatusText(
        status: RemoteButtonGestureLearningStatus,
        matchesModel: Bool
    ) -> String {
        guard matchesModel else { return localization.text("button_mapping.learning.not_started") }
        switch status.step {
        case .idle: return localization.text("button_mapping.learning.not_started")
        case .complete: return localization.text("button_mapping.learning.complete")
        case .singleClick, .doubleClick, .longPress:
            let step: Int = switch status.step {
            case .doubleClick: 2
            case .longPress: 3
            default: 1
            }
            return String(
                format: localization.text("button_mapping.learning.progress"),
                step,
                3
            )
        }
    }

    private func loadGestureTimingDraft() {
        guard let selectedModel = settings.selectedRemoteProfile?.model else {
            gestureTimingDraftModel = nil
            gestureTimingDraft = RemoteButtonGestureTiming()
            gestureTimingSaveConfirmed = false
            return
        }
        gestureTimingDraftModel = selectedModel
        gestureTimingDraft = settings.buttonGestureTiming(for: selectedModel)
        gestureTimingSaveConfirmed = false
        // 重开 App 或换机型回到这里时，用上次学习结果把「学习完成」补回来。
        if let stored = settings.buttonGestureLearning(for: selectedModel) {
            model.restoreButtonGestureLearning(stored, model: selectedModel)
        }
    }

    private func mappingRapidPressControl(button: RemoteButton) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 10) {
                Text(verbatim: localization.text("button_mapping.rapid_press"))
                    .font(.system(size: 13, weight: .semibold))
                Spacer()
                Toggle("" as String, isOn: Binding(
                    get: { settings.allowsRapidPress(for: button) },
                    set: { settings.setAllowsRapidPress($0, for: button) }
                ))
                .labelsHidden()
                .toggleStyle(.switch)
            }
            Text(verbatim: localization.text("button_mapping.hold.rapid_press_description"))
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .help(localization.text("button_mapping.rapid_press_help"))
    }

    @ViewBuilder
    private func mappingActionGroup(
        category: ButtonActionCategory,
        actions: [ButtonAction],
        selectedAction: ButtonAction,
        installedBundleIdentifiers: Set<String>,
        isManagedPowerAction: Bool,
        onSelect: @escaping (ButtonAction) -> Void
    ) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(localization.text(category.localizationKey))
                    .font(.system(size: 14, weight: .semibold))
                if category == .basicKeys {
                    Spacer(minLength: 8)
                    Button(localization.text("button_mapping.action_filter.custom_shortcuts")) {
                        applicationShortcutCaptureProfileID = nil
                        shortcutCaptureTarget = nil
                        shortcutEditorNavigationID = UUID()
                        mappingActionFilter = .customShortcuts
                        mappingFilterScrollRequest &+= 1
                        AppLogger.shared.write(
                            "BUTTON MAPPING operation_id=\(shortcutEditorNavigationID.uuidString) " +
                                "phase=requested action=open_custom_shortcuts source=basic_keys_header"
                        )
                    }
                    .compatibilityButtonStyle(.standard)
                    .font(.system(size: 12))
                    .disabled(isManagedPowerAction)
                }
            }

            mappingActionGrid(
                actions: actions,
                selectedAction: selectedAction,
                installedBundleIdentifiers: installedBundleIdentifiers,
                isManagedPowerAction: isManagedPowerAction,
                onSelect: onSelect
            )
        }
    }

    /// 动作选项：标题用语义名（切换 App），悬停补完整按键文字（切换 App · Command + Tab）。
    /// 语义动作没有固定按键时，悬停只给名称，避免出现「增大音量 · 增大音量」。
    private func actionChoiceHelp(_ action: ButtonAction) -> String {
        let name = action.displayName(using: localization)
        switch action {
        case .escape:
            // Esc 的详细名是「Escape（退出）」，和名字重复，只保留名称。
            return name
        case .arrowUp:
            return name + " · " + localization.text("action.arrow_up_detail")
        case .arrowDown:
            return name + " · " + localization.text("action.arrow_down_detail")
        case .arrowLeft:
            return name + " · " + localization.text("action.arrow_left_detail")
        case .arrowRight:
            return name + " · " + localization.text("action.arrow_right_detail")
        default:
            break
        }
        let keys = action.detailedDisplayName(using: localization)
        return keys == name ? name : name + " · " + keys
    }

    private func mappingActionGrid(
        actions: [ButtonAction],
        selectedAction: ButtonAction,
        installedBundleIdentifiers: Set<String>,
        isManagedPowerAction: Bool,
        onSelect: @escaping (ButtonAction) -> Void
    ) -> some View {
        let gridActions = actions.filter {
            $0 != .openCommonPhrases && $0 != .openFunctionPanel && $0 != .focusInput
                && $0 != .clickMode
        }
        return VStack(alignment: .leading, spacing: 8) {
            if !gridActions.isEmpty {
                LazyVGrid(
                    columns: [GridItem(.adaptive(minimum: 148), spacing: 8)],
                    alignment: .leading,
                    spacing: 8
                ) {
                    ForEach(gridActions) { action in
                        let unavailableApplication = action.presetApplication.map {
                            !installedBundleIdentifiers.contains($0.bundleIdentifier)
                        } ?? false
                        let unavailableExperiment = action == .toggleLongRecording &&
                            !settings.experimentalContinuousRecordingEnabled
                        Button {
                            onSelect(action)
                        } label: {
                            mappingActionLabel(
                                title: action.displayName(using: localization) +
                                    (unavailableApplication
                                        ? localization.text("common.suffix.not_installed")
                                        : unavailableExperiment
                                            ? localization.text("common.suffix.experimental_disabled")
                                            : ""),
                                isSelected: selectedAction == action,
                                systemImage: selectedAction == action ? "checkmark.circle.fill" : "circle",
                                shortcutHint: action.mappingShortcutHint(using: localization)
                            )
                        }
                        .buttonStyle(.plain)
                        .help(actionChoiceHelp(action))
                        .accessibilityLabel(Text(actionChoiceHelp(action)))
                        .disabled(isManagedPowerAction || unavailableApplication || unavailableExperiment)
                    }
                }
            }
            if actions.contains(.openCommonPhrases) {
                commonPhrasesActionControls(
                    selectedAction: selectedAction,
                    isManagedPowerAction: isManagedPowerAction,
                    onSelect: onSelect
                )
            }
            if actions.contains(.openFunctionPanel) {
                functionPanelActionControls(
                    selectedAction: selectedAction,
                    isManagedPowerAction: isManagedPowerAction,
                    onSelect: onSelect
                )
            }
            if actions.contains(.focusInput) {
                inputFocusActionControls(
                    selectedAction: selectedAction,
                    isManagedPowerAction: isManagedPowerAction,
                    onSelect: onSelect
                )
            }
            if actions.contains(.clickMode) {
                clickModeActionControls(
                    selectedAction: selectedAction,
                    isManagedPowerAction: isManagedPowerAction,
                    onSelect: onSelect
                )
            }
        }
    }

    /// 「双键点击」单独成行：动作需要 Plus；教程对所有人开放；通用会员按钮仅在非 Plus 时显示。
    private func clickModeActionControls(
        selectedAction: ButtonAction,
        isManagedPowerAction: Bool,
        onSelect: @escaping (ButtonAction) -> Void
    ) -> some View {
        HStack(alignment: .center, spacing: 8) {
            Button {
                guard membershipFeature.canUseClickMode else { return }
                onSelect(.clickMode)
            } label: {
                mappingActionLabel(
                    title: localization.text("action.click_mode"),
                    isSelected: selectedAction == .clickMode,
                    systemImage: selectedAction == .clickMode
                        ? "checkmark.circle.fill"
                        : "circle",
                    badge: localization.text("membership.plus_badge"),
                    fillsWidth: false
                )
            }
            .buttonStyle(.plain)
            .disabled(isManagedPowerAction || !membershipFeature.canUseClickMode)
            .accessibilityIdentifier("click-mode-open")

            Button {
                model.presentTwoKeyClickTutorial()
            } label: {
                mappingSecondaryButtonLabel(
                    title: localization.text("button_mapping.click_mode.tutorial"),
                    systemImage: "book"
                )
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("click-mode-tutorial")

            if !membershipFeature.canUseClickMode {
                membershipFeature.membershipRequiredView(remoteAuthorizationDenied: true) {
                    selectedSection = .membership
                }
                .frame(minWidth: 170)
                .accessibilityIdentifier("click-mode-membership")
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// 「输入框」分类只有一个动作：提示语放在它右侧，指向真正配置学习入口的「聚焦与翻页」页面。
    private func inputFocusActionControls(
        selectedAction: ButtonAction,
        isManagedPowerAction: Bool,
        onSelect: @escaping (ButtonAction) -> Void
    ) -> some View {
        HStack(alignment: .center, spacing: 10) {
            Button {
                onSelect(.focusInput)
            } label: {
                mappingActionLabel(
                    title: localization.text("action.focus_input"),
                    isSelected: selectedAction == .focusInput,
                    systemImage: selectedAction == .focusInput
                        ? "checkmark.circle.fill"
                        : "circle"
                )
            }
            .buttonStyle(.plain)
            .frame(width: 148)
            .disabled(isManagedPowerAction)
            .accessibilityIdentifier("focus-input-action")

            HStack(spacing: 4) {
                Text(localization.text("button_mapping.focus_input.app_adaptation_hint.prefix"))
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                Button(localization.text("button_mapping.focus_input.app_adaptation_hint.action")) {
                    selectedSection = .applications
                }
                .buttonStyle(.plain)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(Color.accentColor)
                .accessibilityIdentifier("focus-input-app-adaptation-link")
            }
        }
    }

    private func commonPhrasesActionControls(
        selectedAction: ButtonAction,
        isManagedPowerAction: Bool,
        onSelect: @escaping (ButtonAction) -> Void
    ) -> some View {
        HStack(spacing: 8) {
            Button {
                guard membershipFeature.canUseCommonPhrases else { return }
                onSelect(.openCommonPhrases)
            } label: {
                mappingActionLabel(
                    title: localization.text("action.open_common_phrases"),
                    isSelected: selectedAction == .openCommonPhrases,
                    systemImage: selectedAction == .openCommonPhrases
                        ? "checkmark.circle.fill"
                        : "circle",
                    badge: localization.text("membership.plus_badge"),
                    fillsWidth: false
                )
            }
            .buttonStyle(.plain)
            .disabled(isManagedPowerAction || !membershipFeature.canUseCommonPhrases)
            .accessibilityIdentifier("common-phrases-open")

            if !membershipFeature.canUseCommonPhrases {
                membershipFeature.membershipRequiredView {
                    selectedSection = .membership
                }
                .frame(minWidth: 170)
                .accessibilityIdentifier("common-phrases-membership")
            }

            Button {
                if membershipFeature.canUseCommonPhrases {
                    selectedSection = .commonPhrases
                } else {
                    selectedSection = .membership
                }
            } label: {
                mappingActionLabel(
                    title: localization.text("common_phrases.adjust"),
                    isSelected: false,
                    systemImage: "slider.horizontal.3",
                    fillsWidth: false
                )
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("common-phrases-adjust")

            Button {
                _ = membershipFeature.canUseCommonPhrases
                    ? membershipFeature.openCommonPhrases(source: "settings_example")
                    : membershipFeature.openCommonPhrasesPreview(source: "settings_preview")
            } label: {
                mappingActionLabel(
                    title: localization.text("common_phrases.example"),
                    isSelected: false,
                    systemImage: "text.quote",
                    fillsWidth: false
                )
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("common-phrases-example")
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// 功能面板只有一个入口；收藏管理入口暂时移除，收藏数据和弹层代码保留以便后续恢复。
    private func functionPanelActionControls(
        selectedAction: ButtonAction,
        isManagedPowerAction: Bool,
        onSelect: @escaping (ButtonAction) -> Void
    ) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .center, spacing: 8) {
                Button {
                    onSelect(.openFunctionPanel)
                } label: {
                    mappingActionLabel(
                        title: localization.text("action.open_function_panel"),
                        isSelected: selectedAction == .openFunctionPanel,
                        systemImage: selectedAction == .openFunctionPanel
                            ? "checkmark.circle.fill"
                            : "circle",
                        fillsWidth: false
                    )
                }
                .buttonStyle(.plain)
                .disabled(isManagedPowerAction)
                .accessibilityIdentifier("function-panel-open")
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            Text("function_panel.mapping_help")
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func mappingActionLabel(
        title: String,
        isSelected: Bool,
        systemImage: String,
        badge: String? = nil,
        shortcutHint: String? = nil,
        fillsWidth: Bool = true
    ) -> some View {
        HStack(spacing: 6) {
            Image(systemName: systemImage)
                .font(.system(size: 14, weight: .medium))
                .foregroundStyle(isSelected ? Color.accentColor : Color.secondary)
            Text(title).lineLimit(1).truncationMode(.tail)
            if let badge {
                HStack(spacing: 3) {
                    Image(systemName: "crown.fill")
                        .font(.system(size: 9, weight: .semibold))
                        .accessibilityHidden(true)
                    Text(badge)
                        .font(.system(size: 11, weight: .semibold))
                        .lineLimit(1)
                }
                .foregroundStyle(Color.white)
                .padding(.horizontal, 6)
                .frame(height: 18)
                .background(Color.accentColor, in: Capsule())
                .fixedSize(horizontal: true, vertical: false)
            }
            if let shortcutHint {
                Spacer(minLength: 6)
                Text(shortcutHint)
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(isSelected ? Color.accentColor : Color.secondary)
                    .lineLimit(1)
                    .fixedSize(horizontal: true, vertical: false)
                    .accessibilityHidden(true)
            } else {
                Spacer(minLength: 0)
            }
        }
        .font(.system(size: 13, weight: isSelected ? .semibold : .regular))
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .frame(maxWidth: fillsWidth ? .infinity : nil, minHeight: 34, alignment: .leading)
        .fixedSize(horizontal: !fillsWidth, vertical: false)
        .background(
            isSelected ? Color.accentColor.opacity(0.13) : Color.primary.opacity(0.045),
            in: RoundedRectangle(cornerRadius: 8, style: .continuous)
        )
        .overlay {
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .stroke(isSelected ? Color.accentColor.opacity(0.55) : Color.secondary.opacity(0.16))
        }
        .contentShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
    }

    /// 次级按钮与动作按钮共用 34pt 高度和水平内边距；用于「教程」等同行辅助操作。
    private func mappingSecondaryButtonLabel(
        title: String,
        systemImage: String
    ) -> some View {
        HStack(spacing: 6) {
            Image(systemName: systemImage)
                .font(.system(size: 14, weight: .medium))
            Text(title)
                .font(.system(size: 13, weight: .medium))
                .lineLimit(1)
        }
        .foregroundStyle(.primary)
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .frame(minHeight: 34)
        .background(
            Color(nsColor: .controlBackgroundColor),
            in: RoundedRectangle(cornerRadius: 8, style: .continuous)
        )
        .overlay {
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .stroke(Color.secondary.opacity(0.16))
        }
        .contentShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
    }

    @ViewBuilder
    private func inlineShortcutEditor(
        button: RemoteButton,
        trigger: ButtonTrigger,
        configured: ConfiguredButtonAction
    ) -> some View {
        let target = ShortcutEditingTarget(button: button, trigger: trigger)
        let contextID = target.id
        VStack(alignment: .leading, spacing: 10) {
            Text(verbatim: localization.text("shortcut.editor.click_first_help"))
                .font(.system(size: 12))
                .foregroundStyle(.secondary)

            if shortcutCaptureTarget == target {
                HStack(spacing: 10) {
                    Label(localization.text("shortcut.editor.recording_prompt"), systemImage: "keyboard.fill")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(Color.accentColor)
                        .fixedSize(horizontal: false, vertical: true)

                    Spacer(minLength: 10)

                    Button(localization.text("common.action.cancel")) {
                        shortcutCaptureTarget = nil
                    }
                    .compatibilityButtonStyle(.standard)
                }
                .padding(12)
                .background(Color.accentColor.opacity(0.10), in: RoundedRectangle(cornerRadius: 9))

                ShortcutCaptureView(
                    onCapture: { shortcut in
                        setMappingShortcut(shortcut, for: button, trigger: trigger)
                        AppLogger.shared.write("SHORTCUT CAPTURE completed target=button")
                        shortcutCaptureFeedback = ShortcutCaptureFeedback(
                            contextID: contextID,
                            result: .succeeded
                        )
                        shortcutCaptureTarget = nil
                    },
                    onFailure: { failure in
                        AppLogger.shared.write("SHORTCUT CAPTURE failed reason=\(failure)")
                        shortcutCaptureFeedback = ShortcutCaptureFeedback(
                            contextID: contextID,
                            result: .failed(failure)
                        )
                        shortcutCaptureTarget = nil
                        if failure == .accessibilityPermissionRequired {
                            _ = KeyboardInjector.requestAccessibilityAccess()
                        }
                    }
                )
                .frame(height: 1)
            } else {
                VStack(alignment: .leading, spacing: 12) {
                        HStack(spacing: 10) {
                            Label {
                                Text(
                                configured.shortcut?.visualDisplayName(using: localization) ??
                                    localization.text("shortcut.editor.not_recorded")
                                )
                        } icon: {
                            Image(systemName: configured.shortcut == nil ? "keyboard" : "keyboard.badge.checkmark")
                                .foregroundStyle(configured.shortcut == nil ? Color.secondary : Color.green)
                        }
                        .font(.system(size: 16, weight: .semibold, design: .rounded))
                        .foregroundStyle(configured.shortcut == nil ? Color.secondary : Color.primary)
                        .frame(maxWidth: .infinity, minHeight: 42, alignment: .leading)
                        .padding(.horizontal, 12)
                        .background(.quaternary, in: RoundedRectangle(cornerRadius: 9))
                        .help(configured.shortcut?.detailedDisplayName(using: localization) ?? "")

                        Button(configured.shortcut == nil ? "shortcut.action.record" : "shortcut.action.record_again") {
                            applicationShortcutCaptureProfileID = nil
                            shortcutCaptureFeedback = nil
                            shortcutCaptureTarget = target
                        }
                        .compatibilityButtonStyle(.standard)

                        Button(localization.text("common.action.clear")) {
                            setMappingShortcut(nil, for: button, trigger: trigger)
                            shortcutCaptureFeedback = nil
                        }
                        .compatibilityButtonStyle(.standard)
                        .disabled(configured.shortcut == nil)
                    }

                    shortcutCaptureFeedbackView(contextID: contextID)

                    KeyboardShortcutPicker(
                        shortcut: configured.shortcut,
                        showsStandardKeyboardInitially: initialShortcutPickerShowsKeyboard,
                        onSelect: { shortcut in
                            setMappingShortcut(shortcut, for: button, trigger: trigger)
                            shortcutCaptureFeedback = nil
                        }
                    )
                    .id("mapping-shortcut-editor-\(contextID)")
                }
            }
        }
        .padding(12)
        .background(Color.primary.opacity(0.035), in: RoundedRectangle(cornerRadius: 10))
        .task(id: shortcutEditorNavigationID) {
            AppLogger.shared.write(
                "BUTTON MAPPING operation_id=\(shortcutEditorNavigationID.uuidString) " +
                    "phase=completed action=open_custom_shortcuts result=editor_presented"
            )
        }
    }

    /// 「打开 App」动作组里只负责挑目标 App；输入框聚焦与滚动区域不是打开 App 的一部分，
    /// 它们按 App 生效、App 在前台就能用，统一放在平级的「App 输入框和滚动」里配置。
    @ViewBuilder
    private func customApplicationTargetPicker(
        button: RemoteButton,
        trigger: ButtonTrigger,
        configured: ConfiguredButtonAction
    ) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(verbatim: localization.text("custom_application.target"))
                .font(.system(size: 14, weight: .semibold))

            LazyVGrid(
                columns: [GridItem(.adaptive(minimum: 150), spacing: 8)],
                alignment: .leading,
                spacing: 8
            ) {
                ForEach(settings.customApplicationProfiles) { profile in
                    profileSelectionButton(
                        profile,
                        selected: configured.applicationProfileID == profile.id
                    ) {
                        setMappingApplicationProfileID(profile.id, for: button, trigger: trigger)
                    }
                }

                Button {
                    guard let id = pickCustomApplicationProfile() else { return }
                    setMappingApplicationProfileID(id, for: button, trigger: trigger)
                } label: {
                    Label(localization.text("custom_application.add"), systemImage: "plus")
                        .font(.system(size: 13, weight: .semibold))
                        .frame(maxWidth: .infinity, minHeight: 36)
                }
                .compatibilityButtonStyle(.standard)
            }

            if let profile = settings.customApplicationProfile(id: configured.applicationProfileID) {
                // 聚焦与翻页属于 APP 档案，这里只报状态并给出跳转，不复制可写控件。
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(applicationStatusSummary(profile))
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 8)
                    Button(localization.text("custom_application.go_configure")) {
                        applicationDetailProfileID = profile.id
                        selectedSection = .applications
                    }
                    .buttonStyle(.plain)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(Color.accentColor)
                }
            } else {
                Text(verbatim: localization.text("custom_application.not_configured"))
                    .font(.system(size: 12))
                    .foregroundStyle(Color.accentColor)
            }
        }
        .padding(12)
        .background(Color.primary.opacity(0.035), in: RoundedRectangle(cornerRadius: 10))
    }

    private var applicationsPage: some View {
        settingsPage {
            VStack(alignment: .leading, spacing: 6) {
                PageHeader(title: localization.text("settings.section.applications"))
                Text(verbatim: localization.text("custom_application.page.subtitle"))
                    .font(.system(size: 13))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        } content: {
            if settings.customApplicationProfiles.isEmpty {
                applicationEmptyPanel
            } else {
                HStack(alignment: .top, spacing: 14) {
                    applicationListPanel
                        .frame(width: 246)
                    applicationDetailPanel
                        .frame(maxWidth: .infinity, alignment: .topLeading)
                }
            }
        }
    }

    private var resolvedApplicationProfileID: UUID? {
        applicationDetailProfileID ?? settings.customApplicationProfiles.first?.id
    }

    private var applicationListPanel: some View {
        GlassPanel {
            VStack(alignment: .leading, spacing: 10) {
                Text(verbatim: localization.text("custom_application.list.title"))
                    .font(.system(size: 20, weight: .bold))

                VStack(spacing: 6) {
                    ForEach(settings.customApplicationProfiles) { profile in
                        applicationListRow(profile)
                    }
                }

                Button {
                    guard let id = pickCustomApplicationProfile() else { return }
                    applicationDetailProfileID = id
                    applicationShortcutCaptureProfileID = nil
                } label: {
                    Label(localization.text("custom_application.add"), systemImage: "plus")
                        .font(.system(size: 12, weight: .semibold))
                }
                .compatibilityButtonStyle(.standard)
            }
        }
    }

    /// 左侧列表的一行：图标、名称、聚焦与翻页状态，选中项用任务里既有的强调底色。
    private func applicationListRow(_ profile: CustomApplicationProfile) -> some View {
        let isSelected = resolvedApplicationProfileID == profile.id
        return Button {
            applicationDetailProfileID = profile.id
            applicationShortcutCaptureProfileID = nil
        } label: {
            HStack(spacing: 9) {
                Image(nsImage: applicationIcon(for: profile))
                    .resizable()
                    .frame(width: 22, height: 22)
                VStack(alignment: .leading, spacing: 2) {
                    Text(profile.displayName)
                        .font(.system(size: 12, weight: .semibold))
                        .lineLimit(1)
                        .truncationMode(.middle)
                    Text(applicationCompactStatus(profile))
                        .font(.system(size: 10))
                        .foregroundStyle(isSelected ? Color.accentColor.opacity(0.75) : .secondary)
                        .lineLimit(1)
                        .truncationMode(.tail)
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 9)
            .padding(.vertical, 7)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                isSelected ? Color.accentColor.opacity(0.12) : Color.primary.opacity(0.04),
                in: RoundedRectangle(cornerRadius: 8)
            )
            .overlay {
                RoundedRectangle(cornerRadius: 8)
                    .stroke(isSelected ? Color.accentColor.opacity(0.5) : Color.clear)
            }
        }
        .buttonStyle(.plain)
    }

    /// 导入的档案可能没有 applicationPath，旧路径也可能在当前 Mac 上不存在。
    /// 此时按 bundle identifier 找本机安装的 App，再取它的图标。
    private func applicationIcon(for profile: CustomApplicationProfile) -> NSImage {
        let path = ApplicationIconResolver.iconPath(
            for: profile,
            fileExists: { FileManager.default.fileExists(atPath: $0) },
            resolveBundle: { NSWorkspace.shared.urlForApplication(withBundleIdentifier: $0) }
        )
        return NSWorkspace.shared.icon(forFile: path)
    }

    private var applicationEmptyPanel: some View {
        GlassPanel {
            VStack(alignment: .leading, spacing: 12) {
                Text(verbatim: localization.text("custom_application.empty_title"))
                    .font(.system(size: 20, weight: .bold))
                Text(verbatim: localization.text("custom_application.empty_hint"))
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                Button {
                    guard let id = pickCustomApplicationProfile() else { return }
                    applicationDetailProfileID = id
                    applicationShortcutCaptureProfileID = nil
                } label: {
                    Label(localization.text("custom_application.add"), systemImage: "plus")
                        .font(.system(size: 13, weight: .semibold))
                }
                .compatibilityButtonStyle(.prominent)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    @ViewBuilder
    private var applicationDetailPanel: some View {
        if let profile = settings.customApplicationProfile(id: resolvedApplicationProfileID) {
            GlassPanel {
                VStack(alignment: .leading, spacing: 14) {
                    HStack(alignment: .firstTextBaseline, spacing: 10) {
                        Text(profile.displayName)
                            .font(.system(size: 18, weight: .semibold))
                        Text(profile.applicationPath)
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                        Spacer(minLength: 0)
                    }

                    Text(verbatim: localization.text("custom_application.focus.scope_note"))
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)

                    applicationSectionCard {
                        Text(verbatim: localization.text("custom_application.focus_strategy"))
                            .font(.system(size: 14, weight: .semibold))

                        // 顺序固定：① 只打开 APP ② 打开后自动聚焦；快捷键是兜底，不再并列。
                        HStack(spacing: 8) {
                            applicationFocusOption(profile, .none, key: "custom_application.focus.none")
                            applicationFocusOption(
                                profile,
                                .recordedAccessibility,
                                key: "custom_application.focus.recorded"
                            )
                        }

                        if profile.focusStrategy == .recordedAccessibility {
                            accessibilityLearningEditor(profile)
                            if profile.accessibilityTarget == nil {
                                Text(verbatim: localization.text("custom_application.focus.learn_hint"))
                                    .font(.system(size: 12))
                                    .foregroundStyle(.secondary)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                        }

                        if profile.focusStrategy == .keyboardShortcut {
                            inlineApplicationShortcutEditor(profile)
                            HStack(spacing: 8) {
                                Spacer()
                                Button(localization.text("custom_application.focus.shortcut_back")) {
                                    var updated = profile
                                    updated.focusStrategy = .recordedAccessibility
                                    settings.updateCustomApplicationProfile(updated)
                                    applicationShortcutCaptureProfileID = nil
                                }
                                .compatibilityButtonStyle(.standard)
                            }
                        } else {
                            VStack(alignment: .leading, spacing: 8) {
                                Text(verbatim: localization.text("custom_application.focus.shortcut_hint"))
                                    .font(.system(size: 12))
                                    .foregroundStyle(.secondary)
                                    .fixedSize(horizontal: false, vertical: true)
                                Button(localization.text("custom_application.focus.shortcut_use")) {
                                    var updated = profile
                                    updated.focusStrategy = .keyboardShortcut
                                    settings.updateCustomApplicationProfile(updated)
                                }
                                .compatibilityButtonStyle(.standard)
                            }
                            .padding(.top, 2)
                        }

                        HStack {
                            Spacer()
                            Button(localization.text("custom_application.test")) {
                                _ = KeyboardInjector.send(
                                    .openCustomApplication,
                                    applicationProfile: profile
                                )
                            }
                            .compatibilityButtonStyle(.prominent)
                        }
                    }

                    applicationSectionCard { scrollRegionEditor(profile) }

                    applicationSectionCard { applicationBindingSection(profile) }
                }
            }
        } else {
            GlassPanel {
                Text(verbatim: localization.text("custom_application.not_configured"))
                    .font(.system(size: 12))
                    .foregroundStyle(Color.accentColor)
            }
        }
    }

    /// 详情里的三个分区用同一张内嵌卡片，避免只有一条细分隔线导致下面被发现不了。
    private func applicationSectionCard<Content: View>(
        @ViewBuilder _ content: () -> Content
    ) -> some View {
        // 必须先收进一个 VStack：直接把修饰符挂在多子视图的 @ViewBuilder 上会被摊到每个子视图，
        // 结果是每个控件各自一张卡片，而不是整块一张。
        VStack(alignment: .leading, spacing: 10) {
            content()
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 12))
        .overlay {
            RoundedRectangle(cornerRadius: 12)
                .stroke(Color.secondary.opacity(0.14))
        }
    }

    private func applicationFocusOption(
        _ profile: CustomApplicationProfile,
        _ strategy: CustomApplicationFocusStrategy,
        key: String
    ) -> some View {
        let isSelected = profile.focusStrategy == strategy
        return Button {
            var updated = profile
            updated.focusStrategy = strategy
            settings.updateCustomApplicationProfile(updated)
            applicationShortcutCaptureProfileID = nil
        } label: {
            HStack(spacing: 6) {
                Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                Text(verbatim: localization.text(key))
                    .lineLimit(1)
            }
            .font(.system(size: 13, weight: isSelected ? .semibold : .regular))
            .frame(maxWidth: .infinity, minHeight: 36)
            .contentShape(RoundedRectangle(cornerRadius: 8))
        }
        .buttonStyle(.plain)
        .foregroundStyle(isSelected ? Color.accentColor : Color.primary)
        .background(
            isSelected ? Color.accentColor.opacity(0.12) : Color.primary.opacity(0.04),
            in: RoundedRectangle(cornerRadius: 8)
        )
        .overlay {
            RoundedRectangle(cornerRadius: 8)
                .stroke(isSelected ? Color.accentColor.opacity(0.5) : Color.secondary.opacity(0.16))
        }
    }

    private func applicationStatusSummary(_ profile: CustomApplicationProfile) -> String {
        String(
            format: localization.text("custom_application.status.line"),
            profile.focusStrategy.displayName(using: localization),
            applicationScrollStatusText(profile)
        )
    }

    /// 列表一行的状态很短，用短标签；详情与按键页仍用全名。
    private func applicationCompactStatus(_ profile: CustomApplicationProfile) -> String {
        let focusKey: String
        switch profile.focusStrategy {
        case .none: focusKey = "custom_application.focus.short.none"
        case .keyboardShortcut: focusKey = "custom_application.focus.short.shortcut"
        case .recordedAccessibility: focusKey = "custom_application.focus.short.recorded"
        }
        return String(
            format: localization.text("custom_application.status.compact"),
            localization.text(focusKey),
            applicationScrollStatusText(profile)
        )
    }

    private func applicationScrollStatusText(_ profile: CustomApplicationProfile) -> String {
        if profile.scrollRegionTarget != nil {
            return localization.text("scroll_region.status_learned")
        }
        if ScrollRegionPreset.rule(for: profile.bundleIdentifier) != nil {
            return localization.text("scroll_region.status_preset")
        }
        return localization.text("scroll_region.status_needs_calibration")
    }

    private struct ApplicationBindingRef: Identifiable {
        let button: RemoteButton
        let trigger: ButtonTrigger
        /// 来自哪个键位方案；nil 表示当前按键配置。
        let profile: ButtonMappingProfile?
        var id: String {
            "\(profile?.id.uuidString ?? "base")-\(button.rawValue)-\(trigger.rawValue)"
        }
    }

    /// 反查范围限定当前遥控器与当前键位方案生效后的绑定，不混入其它遥控器。
    private func applicationBindings(for profile: CustomApplicationProfile) -> [ApplicationBindingRef] {
        var result: [ApplicationBindingRef] = []
        for button in RemoteButton.allCases {
            for trigger in ButtonTrigger.allCases {
                let configured = mappingConfiguration(for: button, trigger: trigger)
                guard configured.action == .openCustomApplication,
                      configured.applicationProfileID == profile.id
                else { continue }
                result.append(ApplicationBindingRef(button: button, trigger: trigger, profile: nil))
            }
        }
        // 键位方案里的绑定同样要出现在这里，否则「他到底被谁用着」只能看到一半。
        let device = settings.selectedRemoteProfileID
        for mappingProfile in macroFeature.mappingProfiles(device: device) {
            for button in RemoteButton.allCases {
                for trigger in ButtonTrigger.allCases {
                    guard let bound = macroFeature.profileBinding(
                        device: device,
                        profile: mappingProfile.id,
                        button: button,
                        trigger: trigger
                    ) else { continue }
                    let configured = bound.normalizedForExecution
                    guard configured.action == .openCustomApplication,
                          configured.applicationProfileID == profile.id
                    else { continue }
                    result.append(ApplicationBindingRef(
                        button: button,
                        trigger: trigger,
                        profile: mappingProfile
                    ))
                }
            }
        }
        return result
    }

    @ViewBuilder
    private func applicationBindingSection(_ profile: CustomApplicationProfile) -> some View {
        let bindings = applicationBindings(for: profile)
        VStack(alignment: .leading, spacing: 8) {
            Text(verbatim: localization.text("custom_application.bindings.title"))
                .font(.system(size: 14, weight: .semibold))

            if bindings.isEmpty {
                Text(verbatim: localization.text("custom_application.bindings.empty"))
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                ForEach(bindings) { binding in
                    Button {
                        preservesMappingContextOnNavigation = true
                        mappingHoldEditingButton = nil
                        mappingActionFilter = .all
                        if let mappingProfile = binding.profile {
                            selectMappingProfile(mappingProfile.id)
                        } else {
                            selectMappingProfile(nil)
                        }
                        mappingEditingTarget = ShortcutEditingTarget(
                            button: binding.button,
                            trigger: binding.trigger
                        )
                        selectedSection = .mapping
                    } label: {
                        HStack(spacing: 8) {
                            if let mappingProfile = binding.profile {
                                Text(mappingProfile.name)
                                    .font(.system(size: 11, weight: .semibold))
                                    .lineLimit(1)
                                    .padding(.horizontal, 6)
                                    .padding(.vertical, 2)
                                    .foregroundStyle(Color.accentColor)
                                    .background(
                                        Color.accentColor.opacity(0.12),
                                        in: RoundedRectangle(cornerRadius: 5)
                                    )
                            }
                            Text(verbatim: "\(binding.button.displayName(using: localization)) · " +
                                 binding.trigger.displayName(using: localization))
                                .font(.system(size: 12, weight: .semibold))
                            Text(verbatim: localization.text("action.open_custom_application"))
                                .font(.system(size: 12))
                                .foregroundStyle(.secondary)
                            Spacer(minLength: 8)
                            Text(verbatim: localization.text("custom_application.bindings.go_mapping"))
                                .font(.system(size: 12, weight: .semibold))
                                .foregroundStyle(Color.accentColor)
                        }
                        .frame(maxWidth: .infinity, minHeight: 34, alignment: .leading)
                        .padding(.horizontal, 10)
                        .background(
                            Color.primary.opacity(0.045),
                            in: RoundedRectangle(cornerRadius: 8)
                        )
                    }
                    .buttonStyle(.plain)
                }
            }

            Divider()
                .padding(.top, 2)

            if bindings.isEmpty {
                Button(role: .destructive) {
                    applicationPendingRemoval = profile
                } label: {
                    Text(verbatim: localization.text("custom_application.remove"))
                        .font(.system(size: 12, weight: .semibold))
                }
                .buttonStyle(.plain)
                .foregroundStyle(Color.red)
            } else {
                Text(String(
                    format: localization.text("custom_application.remove_blocked"),
                    bindings.count
                ))
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            }
        }
        .confirmationDialog(
            String(
                format: localization.text("custom_application.remove_confirm_title"),
                profile.displayName
            ),
            isPresented: Binding(
                get: { applicationPendingRemoval?.id == profile.id },
                set: { if !$0 { applicationPendingRemoval = nil } }
            ),
            titleVisibility: .visible
        ) {
            Button(localization.text("custom_application.remove_confirm_action"), role: .destructive) {
                removeApplicationProfile(profile)
            }
            Button(localization.text("common.action.cancel"), role: .cancel) {
                applicationPendingRemoval = nil
            }
        } message: {
            Text(verbatim: localization.text("custom_application.remove_confirm_message"))
        }
    }

    private func removeApplicationProfile(_ profile: CustomApplicationProfile) {
        settings.removeCustomApplicationProfile(id: profile.id)
        if applicationDetailProfileID == profile.id {
            applicationDetailProfileID = nil
        }
        applicationPendingRemoval = nil
        applicationShortcutCaptureProfileID = nil
    }

    private func profileSelectionButton(
        _ profile: CustomApplicationProfile,
        selected: Bool,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            HStack(spacing: 7) {
                Image(systemName: selected ? "checkmark.circle.fill" : "app")
                    .foregroundStyle(selected ? Color.accentColor : Color.secondary)
                Text(profile.displayName)
                    .lineLimit(1)
                    .truncationMode(.tail)
                Spacer(minLength: 0)
            }
            .font(.system(size: 13, weight: selected ? .semibold : .regular))
            .padding(.horizontal, 10)
            .frame(maxWidth: .infinity, minHeight: 36, alignment: .leading)
            .background(
                selected ? Color.accentColor.opacity(0.12) : Color.primary.opacity(0.04),
                in: RoundedRectangle(cornerRadius: 8)
            )
            .overlay {
                RoundedRectangle(cornerRadius: 8)
                    .stroke(selected ? Color.accentColor.opacity(0.5) : Color.secondary.opacity(0.16))
            }
        }
        .buttonStyle(.plain)
    }

    @ViewBuilder
    private func inlineApplicationShortcutEditor(_ profile: CustomApplicationProfile) -> some View {
        let contextID = "application-\(profile.id.uuidString)"
        VStack(alignment: .leading, spacing: 10) {
            Text(verbatim: localization.text("custom_application.shortcut.editor_instructions"))
                .font(.system(size: 12))
                .foregroundStyle(.secondary)

            if applicationShortcutCaptureProfileID == profile.id {
                HStack(spacing: 10) {
                    Label(localization.text("shortcut.editor.recording_prompt"), systemImage: "keyboard.fill")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(Color.accentColor)
                        .fixedSize(horizontal: false, vertical: true)

                    Spacer(minLength: 10)

                    Button(localization.text("common.action.cancel")) {
                        applicationShortcutCaptureProfileID = nil
                    }
                    .compatibilityButtonStyle(.standard)
                }
                .padding(12)
                .background(Color.accentColor.opacity(0.10), in: RoundedRectangle(cornerRadius: 9))

                ShortcutCaptureView(
                    onCapture: { shortcut in
                        guard var updated = settings.customApplicationProfile(id: profile.id) else { return }
                        updated.focusShortcut = shortcut
                        settings.updateCustomApplicationProfile(updated)
                        AppLogger.shared.write("SHORTCUT CAPTURE completed target=application_focus")
                        shortcutCaptureFeedback = ShortcutCaptureFeedback(
                            contextID: contextID,
                            result: .succeeded
                        )
                        applicationShortcutCaptureProfileID = nil
                    },
                    onFailure: { failure in
                        AppLogger.shared.write("SHORTCUT CAPTURE failed reason=\(failure)")
                        shortcutCaptureFeedback = ShortcutCaptureFeedback(
                            contextID: contextID,
                            result: .failed(failure)
                        )
                        applicationShortcutCaptureProfileID = nil
                        if failure == .accessibilityPermissionRequired {
                            _ = KeyboardInjector.requestAccessibilityAccess()
                        }
                    }
                )
                .frame(height: 1)
            } else {
                HStack(spacing: 10) {
                    Label {
                        Text(
                            profile.focusShortcut?.displayName(using: localization) ??
                                localization.text("shortcut.editor.not_recorded")
                        )
                    } icon: {
                        Image(systemName: profile.focusShortcut == nil ? "keyboard" : "keyboard.badge.checkmark")
                            .foregroundStyle(profile.focusShortcut == nil ? Color.secondary : Color.green)
                    }
                    .font(.system(size: 16, weight: .semibold, design: .rounded))
                    .foregroundStyle(profile.focusShortcut == nil ? Color.secondary : Color.primary)
                    .frame(maxWidth: .infinity, minHeight: 42, alignment: .leading)
                    .padding(.horizontal, 12)
                    .background(.quaternary, in: RoundedRectangle(cornerRadius: 9))

                    Button(profile.focusShortcut == nil ? "shortcut.action.record" : "shortcut.action.record_again") {
                        shortcutCaptureTarget = nil
                        shortcutCaptureFeedback = nil
                        applicationShortcutCaptureProfileID = profile.id
                    }
                    .compatibilityButtonStyle(.prominent)

                    Button(localization.text("common.action.clear")) {
                        var updated = profile
                        updated.focusShortcut = nil
                        settings.updateCustomApplicationProfile(updated)
                        shortcutCaptureFeedback = nil
                    }
                    .compatibilityButtonStyle(.standard)
                    .disabled(profile.focusShortcut == nil)
                }

                shortcutCaptureFeedbackView(contextID: contextID)
            }
        }
    }

    @ViewBuilder
    private func shortcutCaptureFeedbackView(contextID: String) -> some View {
        if shortcutCaptureFeedback?.contextID == contextID,
           let result = shortcutCaptureFeedback?.result {
            switch result {
            case .succeeded:
                Label(localization.text("shortcut.editor.success"), systemImage: "checkmark.circle.fill")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(.green)
            case .failed(.accessibilityPermissionRequired):
                Label(
                    localization.text("shortcut.editor.permission_required"),
                    systemImage: "lock.trianglebadge.exclamationmark"
                )
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(.orange)
                    .fixedSize(horizontal: false, vertical: true)
            case .failed(.eventTapUnavailable):
                Label(
                    localization.text("shortcut.editor.capture_unavailable"),
                    systemImage: "exclamationmark.triangle.fill"
                )
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(.red)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    @ViewBuilder
    private func accessibilityLearningEditor(_ profile: CustomApplicationProfile) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(verbatim: localization.text("custom_application.accessibility.learn_help"))
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            HStack(spacing: 10) {
                Button(localization.text("custom_application.accessibility.learn")) {
                    recordCustomApplicationInput(profileID: profile.id)
                }
                .compatibilityButtonStyle(.prominent)
                .disabled(customApplicationLearningStates[profile.id] == .recording)

                Button(localization.text("custom_application.accessibility.test")) {
                    KeyboardInjector.testCustomApplicationInput(profile) { success in
                        DispatchQueue.main.async {
                            if success { settings.markPortableApplicationVerified(profile.id) }
                            customApplicationLearningStates[profile.id] = success ? .succeeded : .failed
                        }
                    }
                }
                .compatibilityButtonStyle(.standard)
                .disabled(profile.accessibilityTarget == nil)
                Text(
                    settings.portablePendingApplications.contains(profile.id.uuidString)
                        ? localization.text("custom_application.accessibility.needs_verification")
                        : profile.accessibilityTarget == nil
                        ? localization.text("custom_application.accessibility.not_recorded")
                        : localization.text("custom_application.accessibility.recorded")
                )
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(profile.accessibilityTarget == nil ? Color.orange : Color.green)
            }

            if let learningState = customApplicationLearningStates[profile.id] {
                Label(
                    localization.text(learningState.messageKey),
                    systemImage: learningState.systemImage
                )
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(learningState.tint)
                .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    @ViewBuilder
    private func scrollRegionEditor(_ profile: CustomApplicationProfile) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Text(verbatim: localization.text("scroll_region.title"))
                    .font(.system(size: 14, weight: .semibold))
                Text(verbatim: localization.text(scrollRegionStatusKey(profile)))
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(scrollRegionStatusTint(profile))
                Spacer()
            }

            Text(verbatim: localization.text("scroll_region.help"))
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            HStack(spacing: 10) {
                Button(localization.text("scroll_region.learn")) {
                    learnScrollRegion(profile)
                }
                .compatibilityButtonStyle(.prominent)
                .disabled(scrollRegionCountdowns[profile.id] != nil)

                if let remaining = scrollRegionCountdowns[profile.id] {
                    Text(String(format: localization.text("scroll_region.countdown"), remaining))
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(.secondary)
                }

                Spacer()

                Button(localization.text("scroll_region.test_up")) {
                    testScrollRegion(profile, direction: .up)
                }
                .compatibilityButtonStyle(.standard)

                Button(localization.text("scroll_region.test_down")) {
                    testScrollRegion(profile, direction: .down)
                }
                .compatibilityButtonStyle(.standard)

                if profile.scrollRegionTarget != nil {
                    // 没有内置预设的 APP 里，「恢复预置」等于直接清空，文案必须说清楚。
                    let hasPreset = ScrollRegionPreset.rule(for: profile.bundleIdentifier) != nil
                    Button(hasPreset ? "scroll_region.reset" : "scroll_region.clear") {
                        resetScrollRegion(profile)
                    }
                    .compatibilityButtonStyle(.standard)
                }
            }

            // 到边缘是绝对位置语义，和翻页不是一回事，单独一行避免挤压上面的测试按钮。
            HStack(spacing: 10) {
                Text(verbatim: localization.text("scroll_region.edge_title"))
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                Button(localization.text("scroll_region.edge_top")) {
                    testScrollEdge(profile, edge: .top)
                }
                .compatibilityButtonStyle(.standard)
                Button(localization.text("scroll_region.edge_bottom")) {
                    testScrollEdge(profile, edge: .bottom)
                }
                .compatibilityButtonStyle(.standard)
                Spacer()
            }

            if let messageKey = scrollRegionMessages[profile.id] {
                Text(verbatim: localization.text(messageKey))
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(
                        messageKey.hasSuffix("failed") ||
                            messageKey.hasSuffix("unconfirmed") ||
                            messageKey.hasSuffix("needs_calibration")
                            ? Color.orange : Color.green
                    )
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func scrollRegionStatusKey(_ profile: CustomApplicationProfile) -> String {
        if profile.scrollRegionTarget != nil { return "scroll_region.status_learned" }
        if ScrollRegionPreset.rule(for: profile.bundleIdentifier) != nil {
            return "scroll_region.status_preset"
        }
        return "scroll_region.status_needs_calibration"
    }

    private func scrollRegionStatusTint(_ profile: CustomApplicationProfile) -> Color {
        profile.scrollRegionTarget != nil ||
            ScrollRegionPreset.rule(for: profile.bundleIdentifier) != nil ? .green : .orange
    }

    private func learnScrollRegion(_ profile: CustomApplicationProfile) {
        guard KeyboardInjector.isAccessibilityTrusted else {
            model.requestAccessibilityPermission()
            return
        }
        let savedURL = URL(fileURLWithPath: profile.applicationPath)
        let applicationURL = Bundle(url: savedURL)?.bundleIdentifier == profile.bundleIdentifier
            ? savedURL
            : NSWorkspace.shared.urlForApplication(withBundleIdentifier: profile.bundleIdentifier)
        guard let applicationURL else {
            scrollRegionMessages[profile.id] = "scroll_region.learn_failed"
            return
        }

        scrollRegionMessages[profile.id] = nil
        let session = ScrollRegionLearningSession()
        session.monitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown]) { _ in
            if session.point == nil { session.point = CGEvent(source: nil)?.location }
        }

        let configuration = NSWorkspace.OpenConfiguration()
        configuration.activates = true
        configuration.createsNewApplicationInstance = false
        NSWorkspace.shared.openApplication(at: applicationURL, configuration: configuration) { _, error in
            DispatchQueue.main.async {
                guard error == nil else {
                    ScrollRegionLearningSession.finish(session)
                    scrollRegionCountdowns[profile.id] = nil
                    scrollRegionMessages[profile.id] = "scroll_region.learn_failed"
                    return
                }
                startScrollRegionCountdown(profile: profile, session: session)
            }
        }
    }

    private func startScrollRegionCountdown(
        profile: CustomApplicationProfile,
        session: ScrollRegionLearningSession
    ) {
        Task { @MainActor in
            for remaining in stride(from: 3, through: 1, by: -1) {
                scrollRegionCountdowns[profile.id] = remaining
                try? await Task.sleep(nanoseconds: 1_000_000_000)
                if session.point != nil { break }
            }
            ScrollRegionLearningSession.finish(session)
            scrollRegionCountdowns[profile.id] = nil

            let point = session.point ?? CGEvent(source: nil)?.location
            guard let point,
                  let target = ScrollRegionInjector.captureTarget(
                      bundleIdentifier: profile.bundleIdentifier,
                      point: point
                  ),
                  var updated = settings.customApplicationProfile(id: profile.id)
            else {
                scrollRegionMessages[profile.id] = "scroll_region.learn_failed"
                NSApp.activate(ignoringOtherApps: true)
                return
            }
            updated.scrollRegionTarget = target
            settings.updateCustomApplicationProfile(updated)
            scrollRegionMessages[profile.id] = "scroll_region.learn_succeeded"
            NSApp.activate(ignoringOtherApps: true)
        }
    }

    private func testScrollRegion(_ profile: CustomApplicationProfile, direction: ScrollPageDirection) {
        guard let applicationURL = NSWorkspace.shared.urlForApplication(
            withBundleIdentifier: profile.bundleIdentifier
        ) else {
            scrollRegionMessages[profile.id] = "scroll_region.test_failed"
            return
        }
        let learned = profile.scrollRegionTarget
        scrollRegionMessages[profile.id] = nil

        let configuration = NSWorkspace.OpenConfiguration()
        configuration.activates = true
        configuration.createsNewApplicationInstance = false
        NSWorkspace.shared.openApplication(at: applicationURL, configuration: configuration) { _, error in
            guard error == nil else {
                DispatchQueue.main.async {
                    scrollRegionMessages[profile.id] = "scroll_region.test_failed"
                }
                return
            }
            DispatchQueue.global(qos: .userInitiated).asyncAfter(deadline: .now() + 0.6) {
                let result = ScrollRegionInjector.scrollPage(
                    direction: direction,
                    learnedTarget: learned,
                    verifyMovement: true
                )
                DispatchQueue.main.async {
                    scrollRegionMessages[profile.id] = scrollRegionTestMessage(for: result)
                    NSApp.activate(ignoringOtherApps: true)
                }
            }
        }
    }

    private func testScrollEdge(_ profile: CustomApplicationProfile, edge: ScrollEdge) {
        guard let applicationURL = NSWorkspace.shared.urlForApplication(
            withBundleIdentifier: profile.bundleIdentifier
        ) else {
            scrollRegionMessages[profile.id] = "scroll_region.edge_failed"
            return
        }
        let learned = profile.scrollRegionTarget
        scrollRegionMessages[profile.id] = nil

        let configuration = NSWorkspace.OpenConfiguration()
        configuration.activates = true
        configuration.createsNewApplicationInstance = false
        NSWorkspace.shared.openApplication(at: applicationURL, configuration: configuration) { _, error in
            guard error == nil else {
                DispatchQueue.main.async {
                    scrollRegionMessages[profile.id] = "scroll_region.edge_failed"
                }
                return
            }
            DispatchQueue.global(qos: .userInitiated).asyncAfter(deadline: .now() + 0.6) {
                let result = ScrollRegionInjector.scrollToEdge(edge, learnedTarget: learned)
                DispatchQueue.main.async {
                    if result.outcome == .scrolledToEdge {
                        scrollRegionMessages[profile.id] =
                            edge == .top ? "scroll_region.edge_top_done" : "scroll_region.edge_bottom_done"
                    } else {
                        scrollRegionMessages[profile.id] = "scroll_region.edge_failed"
                    }
                    NSApp.activate(ignoringOtherApps: true)
                }
            }
        }
    }

    private func scrollRegionTestMessage(for result: ScrollPageResult) -> String {
        switch result.outcome {
        case .scrolledByPageAction, .scrolledByPixelWheel:
            switch result.verifiedMovement {
            case true: return "scroll_region.test_moved"
            case false: return "scroll_region.test_unconfirmed"
            case nil: return "scroll_region.test_sent"
            }
        case .queued:
            return "scroll_region.test_sent"
        case .needsCalibration:
            return "scroll_region.test_needs_calibration"
        default:
            return "scroll_region.test_failed"
        }
    }

    private func resetScrollRegion(_ profile: CustomApplicationProfile) {
        guard var updated = settings.customApplicationProfile(id: profile.id) else { return }
        updated.scrollRegionTarget = nil
        settings.updateCustomApplicationProfile(updated)
        scrollRegionMessages[profile.id] = nil
    }

    /// 让用户挑一个 `.app`，返回（或复用）它的配置 ID；是否把它写进按键绑定由调用方决定——
    /// 「打开 App」组里写绑定，「App 输入框和滚动」里只切换正在配置的 App。
    private func pickCustomApplicationProfile() -> UUID? {
        let panel = NSOpenPanel()
        panel.title = localization.text("custom_application.picker.title")
        panel.prompt = localization.text("common.action.choose")
        panel.allowedContentTypes = [.application]
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        panel.resolvesAliases = true
        guard panel.runModal() == .OK, let url = panel.url,
              let bundle = Bundle(url: url),
              let bundleIdentifier = bundle.bundleIdentifier,
              !bundleIdentifier.isEmpty
        else { return nil }

        let existing = settings.customApplicationProfiles.first {
            $0.bundleIdentifier == bundleIdentifier
        }
        let profileID: UUID
        if let existing {
            var updated = existing
            updated.applicationPath = url.path
            settings.updateCustomApplicationProfile(updated)
            profileID = existing.id
        } else {
            let displayName = (bundle.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String)
                ?? (bundle.object(forInfoDictionaryKey: "CFBundleName") as? String)
                ?? url.deletingPathExtension().lastPathComponent
            profileID = settings.addCustomApplicationProfile(
                CustomApplicationProfile(
                    displayName: displayName,
                    bundleIdentifier: bundleIdentifier,
                    applicationPath: url.path
                )
            )
        }
        return profileID
    }

    /// 键位方案页「添加 App…」：只回传 bundle id，关联关系由私有组件落盘。
    private func chooseApplicationForProfile(_ completion: @escaping (String) -> Void) {
        let panel = NSOpenPanel()
        panel.title = localization.text("custom_application.picker.title")
        panel.prompt = localization.text("common.action.choose")
        panel.allowedContentTypes = [.application]
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        panel.resolvesAliases = true
        guard panel.runModal() == .OK,
              let url = panel.url,
              let bundle = Bundle(url: url),
              let bundleIdentifier = bundle.bundleIdentifier,
              !bundleIdentifier.isEmpty
        else { return }

        if !settings.customApplicationProfiles.contains(where: { $0.bundleIdentifier == bundleIdentifier }) {
            let displayName = (bundle.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String)
                ?? (bundle.object(forInfoDictionaryKey: "CFBundleName") as? String)
                ?? url.deletingPathExtension().lastPathComponent
            _ = settings.addCustomApplicationProfile(CustomApplicationProfile(
                displayName: displayName,
                bundleIdentifier: bundleIdentifier,
                applicationPath: url.path
            ))
        }
        completion(bundleIdentifier)
    }

    private func chooseCustomApplicationForButtonProfile(
        _ completion: @escaping (String, String, Data) -> Void
    ) {
        let panel = NSOpenPanel()
        panel.title = localization.text("custom_application.picker.title")
        panel.prompt = localization.text("common.action.choose")
        panel.allowedContentTypes = [.application]
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        panel.resolvesAliases = true
        guard panel.runModal() == .OK,
              let url = panel.url,
              let bundle = Bundle(url: url),
              let bundleIdentifier = bundle.bundleIdentifier,
              !bundleIdentifier.isEmpty
        else { return }

        let existing = settings.customApplicationProfiles.first {
            $0.bundleIdentifier == bundleIdentifier
        }
        let profileID: UUID
        let displayName: String
        if let existing {
            var updated = existing
            updated.applicationPath = url.path
            settings.updateCustomApplicationProfile(updated)
            profileID = existing.id
            displayName = existing.displayName
        } else {
            displayName = (bundle.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String)
                ?? (bundle.object(forInfoDictionaryKey: "CFBundleName") as? String)
                ?? url.deletingPathExtension().lastPathComponent
            profileID = settings.addCustomApplicationProfile(
                CustomApplicationProfile(
                    displayName: displayName,
                    bundleIdentifier: bundleIdentifier,
                    applicationPath: url.path
                )
            )
        }

        guard let payload = try? JSONEncoder().encode(
            ConfiguredButtonAction(
                action: .openCustomApplication,
                shortcut: nil,
                applicationProfileID: profileID
            )
        ) else { return }

        completion(
            "host.customApplication.\(profileID.uuidString.lowercased())",
            displayName,
            payload
        )
    }

    private func recordCustomApplicationInput(profileID: UUID) {
        guard KeyboardInjector.isAccessibilityTrusted else {
            model.requestAccessibilityPermission()
            return
        }
        guard let profile = settings.customApplicationProfile(id: profileID) else { return }
        customApplicationLearningStates[profileID] = .recording
        let savedURL = URL(fileURLWithPath: profile.applicationPath)
        let applicationURL = Bundle(url: savedURL)?.bundleIdentifier == profile.bundleIdentifier
            ? savedURL
            : NSWorkspace.shared.urlForApplication(withBundleIdentifier: profile.bundleIdentifier)
        guard let applicationURL else {
            customApplicationLearningStates[profileID] = .applicationMissing
            return
        }

        let configuration = NSWorkspace.OpenConfiguration()
        configuration.activates = true
        configuration.createsNewApplicationInstance = false
        NSWorkspace.shared.openApplication(at: applicationURL, configuration: configuration) { _, error in
            guard error == nil else {
                DispatchQueue.main.async {
                    customApplicationLearningStates[profileID] = .openFailed
                }
                return
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 3) {
                let target = KeyboardInjector.captureFocusedAccessibilityTarget(
                    bundleIdentifier: profile.bundleIdentifier
                )
                if let target, var updated = settings.customApplicationProfile(id: profileID) {
                    updated.accessibilityTarget = target
                    updated.focusStrategy = .recordedAccessibility
                    settings.updateCustomApplicationProfile(updated)
                    settings.markPortableApplicationVerified(updated.id)
                }
                customApplicationLearningStates[profileID] = target == nil ? .failed : .succeeded
                NSApp.activate(ignoringOtherApps: true)
            }
        }
    }

    private func mappingActionSummary(for button: RemoteButton, trigger: ButtonTrigger,
                                      configuredAction: ConfiguredButtonAction? = nil) -> String {
        if configuredAction == nil, editingMappingProfileID != nil {
            switch mappingDisplayConfiguration(for: button, trigger: trigger) {
            case let .explicit(value):
                if let configured = value.configured {
                    if configured.action == .disabled {
                        // 方案里的 disabled 是“未设置动作”，不是禁用按键。
                        return localization.text("button_mapping.action.profile_not_set")
                    }
                    // 卡片宽度固定：显式动作只显示动作名，来源在编辑区头部
                    // 用「本方案 · <动作>」完整呈现，避免长动作名被前缀挤掉。
                    return profileActionSummary(configured)
                }
                return value.compact
            case .unavailable:
                // 失效引用在执行路径回退基础映射；卡片显示实际会执行的动作，
                // 由右上角警告图标和悬停详情说明来源，而不是让整格看起来不可用。
                return baseMappingActionSummary(for: button, trigger: trigger)
            case .inherited:
                // 窄卡片不拼接「默认 ·」文字前缀：英文会把动作名挤成
                // 「Default · No…」。来源由卡片上的链接图标和悬停帮助表达。
                return baseMappingActionSummary(for: button, trigger: trigger)
            }
        }
        let configured = configuredAction ?? mappingConfiguration(for: button, trigger: trigger)
        if configured.action == .disabled {
            let explicit = settings.hasExplicitBaseBinding(for: button, trigger: trigger,
                profileID: settings.selectedRemoteProfileID)
            return localization.text(explicit ? "button_mapping.action.no_action" : "button_mapping.action.not_set")
        }
        return actionSummary(configured)
    }

    private func profileActionSummary(_ configured: ConfiguredButtonAction) -> String {
        if configured.action == .combinationAction {
            return profileCombinationActionTitle(configured: configured)
        }
        return actionSummary(configured)
    }

    private func baseMappingActionSummary(for button: RemoteButton, trigger: ButtonTrigger) -> String {
        let configured = settings.configuredBaseAction(for: button, trigger: trigger,
            profileID: settings.selectedRemoteProfileID)
        if configured.action == .disabled {
            let explicit = settings.hasExplicitBaseBinding(for: button, trigger: trigger,
                profileID: settings.selectedRemoteProfileID)
            return localization.text(explicit ? "button_mapping.action.no_action" : "button_mapping.action.not_set")
        }
        return actionSummary(configured)
    }

    /// 方案作用域的组合动作名，取自宏库当前内容而不是方案组件自己的快照。
    private func profileCombinationActionTitle(configured: ConfiguredButtonAction) -> String {
        ProfileMacroTitle.resolve(
            macroID: configured.macroID,
            library: macroFeature.libraryActions,
            unavailable: localization.text("button_mapping.macro_unavailable")
        )
    }

    /// 失效引用显示的虽然是可执行的基础动作，但来源仍是警告态，不能和显式配置同样使用主题色。
    private func mappingActionIsConfigured(for button: RemoteButton, trigger: ButtonTrigger) -> Bool {
        if case .unavailable = mappingDisplayConfiguration(for: button, trigger: trigger) {
            return false
        }
        return mappingConfiguration(for: button, trigger: trigger).action != .disabled
    }

    /// 悬停用的完整形态，和 `mappingActionSummary` 同一来源。
    private func mappingActionSource(for button: RemoteButton,
                                     trigger: ButtonTrigger) -> RemoteMappingActionSource {
        guard editingMappingProfileID != nil else { return .base }
        switch mappingDisplayConfiguration(for: button, trigger: trigger) {
        case .inherited:
            return .inherited
        case .unavailable:
            return .unavailable
        case let .explicit(value):
            return value.configured == nil ? .base : .explicit
        }
    }

    private func mappingActionDetail(for button: RemoteButton, trigger: ButtonTrigger) -> String {
        let display = mappingDisplayConfiguration(for: button, trigger: trigger)
        if editingMappingProfileID != nil {
            switch display {
            case .inherited:
                return localization.text("button_mapping.binding.inherited") + "：" +
                    baseMappingActionSummary(for: button, trigger: trigger)
            case let .explicit(value):
                guard let configured = value.configured else { return value.detailed }
                if configured.action == .disabled {
                    return localization.text("button_mapping.action.profile_not_set")
                }
                let summary = profileActionSummary(configured)
                let source = String(
                    format: localization.text("button_mapping.source.profile"),
                    summary
                )
                return value.detailed.isEmpty || value.detailed == summary
                    ? source : source + " · " + value.detailed
            case .unavailable:
                return String(
                    format: localization.text("button_mapping.binding.unavailable_detail"),
                    baseMappingActionSummary(for: button, trigger: trigger)
                )
            }
        }
        if case let .explicit(value) = display {
            if let configured = value.configured, configured.action == .combinationAction {
                return profileCombinationActionTitle(configured: configured)
            }
            return value.detailed
        }
        return ""
    }

    /// The user-visible name of one configured action. An unrecorded custom shortcut must not
    /// read as if it already performed something.
    private func actionSummary(_ configured: ConfiguredButtonAction) -> String {
        guard configured.action != .disabled else {
            return localization.text("button_mapping.action.no_action")
        }
        if configured.action == .combinationAction {
            return macroFeature.libraryActions.first { $0.id == configured.macroID }?.name
                ?? localization.text("button_mapping.macro_unavailable")
        }
        if configured.action == .customShortcut {
            guard let shortcut = configured.shortcut else {
                return localization.text("button_mapping.action.not_set")
            }
            return shortcut.visualDisplayName(using: localization)
        }
        if configured.action == .openCustomApplication {
            return settings.customApplicationProfile(id: configured.applicationProfileID)?.displayName
                ?? localization.text("custom_application.not_configured")
        }
        // 按键页 chip 与方案页、手机端共用同一套动作语义名：
        // 方向键不再单独显示符号，音量不再用 Vol+ 短标签。
        return configured.action.displayName(using: localization)
    }

    private var supportsProfileMouseActions: Bool {
        #if SAYALL_BUTTON_PROFILE_MOUSE_DISTANCE
        true
        #else
        false
        #endif
    }

    private var buttonProfileHostActionSections: [ButtonProfileHostActionSection] {
        let availableActions = ButtonAction.pickerActions(
            installedBundleIdentifiers: PresetApplication.installedBundleIdentifiers,
            current: .disabled,
            experimentalContinuousRecordingEnabled: settings.experimentalContinuousRecordingEnabled,
            includeRemoteModes: membershipFeature.supportsRemoteModes
        ).filter {
            $0 != .disabled && $0 != .customShortcut && $0 != .openCustomApplication &&
                $0 != .combinationAction && (!$0.isMouseMove || supportsProfileMouseActions)
        }
        return ButtonActionCategory.allCases.compactMap { category in
            let actions: [ButtonProfileHostAction] = availableActions
                .filter { $0.category == category }
                .compactMap { action in
                let configured = ConfiguredButtonAction(
                    action: action,
                    shortcut: nil,
                    mouseMoveDistance: action.isMouseMove ? ConfiguredButtonAction.defaultMouseMoveDistance : nil
                )
                guard let payload = try? JSONEncoder().encode(configured) else { return nil }
                return ButtonProfileHostAction(
                    id: "host.action.\(action.rawValue)",
                    title: action.displayName(using: localization),
                    detail: nil,
                    systemImage: buttonProfileSystemImage(for: action),
                    payload: payload,
                    isAvailable: true,
                    mouseMoveDistance: configured.mouseMoveDistance
                )
                }
            guard !actions.isEmpty else { return nil }
            return ButtonProfileHostActionSection(
                id: "host.section.\(category.rawValue)",
                title: localization.text(category.localizationKey),
                actions: actions
            )
        }
    }

    private func buttonProfileSystemImage(for action: ButtonAction) -> String {
        if action.presetApplication != nil { return "app" }
        switch action {
        case .openCommonPhrases: return "text.quote"
        case .openFunctionPanel: return "rectangle.3.group"
        case .focusInput: return "scope"
        case .showDesktop: return "macwindow"
        case .appSwitcher: return "command"
        case .volumeUp, .volumeDown, .volumeMute: return "speaker.wave.2"
        case .playPause, .previousCommandLeft, .nextCommandRight: return "play.circle"
        case .toggleLongRecording: return "record.circle"
        case .toggleDarkMode: return "circle.lefthalf.filled"
        default: return "keyboard"
        }
    }

    // Legacy entry point retained for callers that still ask for the old route.
    // The visible navigation now renders permissions and diagnostics inline in Settings.
    private var permissionsPage: some View {
        aboutPage
    }

    private var statisticsPage: some View {
        UsageStatisticsRefreshView(notifier: settings.usageStatisticsNotifier) {
            settingsPage {
                PageHeader(title: localization.text("statistics.page.title"))
            } content: {
                VStack(spacing: 14) {
                    sharePanel(for: .statistics)
                    statisticsSummaryGrid
                    StatisticsColumnsLayout {
                        statisticsRankingPanel
                        VStack(spacing: 14) {
                            statisticsCalendarPanel
                            statisticsVoiceSessionRankingPanel
                        }
                    }
                }
            }
        }
    }

    private var statisticsSummaryGrid: some View {
        // Keep the approved layout as one row at the default width; only the narrowest windows wrap.
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 12) {
                ForEach(statisticsMetrics) { metric in
                    ProfileMetricCard(metric: metric)
                        .frame(minWidth: 170, maxWidth: .infinity)
                }
            }
            LazyVGrid(
                columns: [GridItem(.flexible()), GridItem(.flexible())],
                spacing: 12
            ) {
                ForEach(statisticsMetrics) { metric in
                    ProfileMetricCard(metric: metric)
                }
            }
        }
    }

    private var statisticsMetrics: [ProfileMetric] {
        [
            ProfileMetric(
                id: "total-buttons",
                systemImage: "keyboard",
                title: localization.text("statistics.metric.total_button_count"),
                value: localizedNumber(settings.usageStatistics(for: .total).buttonPressCount),
                unit: countUnit
            ),
            ProfileMetric(
                id: "total-voice",
                systemImage: "waveform",
                title: localization.text("statistics.metric.total_voice_duration"),
                value: voiceDurationText(for: .total),
                unit: nil
            ),
            ProfileMetric(
                id: "week-buttons",
                systemImage: "chart.line.uptrend.xyaxis",
                title: localization.text("statistics.metric.week_button_count"),
                value: localizedNumber(settings.usageStatistics(for: .thisWeek).buttonPressCount),
                unit: countUnit
            ),
            ProfileMetric(
                id: "longest-voice",
                systemImage: "clock",
                title: localization.text("statistics.metric.longest_voice"),
                value: chartDurationText(
                    seconds: UsageStatisticsPresentation.wholeSeconds(
                        settings.usageMetadata(for: .total).longestVoiceSessionDuration
                    )
                ),
                unit: nil
            ),
        ]
    }

    /// Counter word such as “次”. English reads counts without one, so the key may be empty
    /// and the surrounding rows skip the label entirely.
    private var countUnit: String? {
        let unit = localization.text("statistics.metric.count_unit")
        return unit.isEmpty ? nil : unit
    }

    private var statisticsRankingPanel: some View {
        ProfilePanel {
            VStack(alignment: .leading, spacing: 12) {
                Text(verbatim: localization.text("statistics.ranking.title"))
                    .font(.title3.weight(.semibold))

                statisticsRankingSection(
                    title: localization.text("statistics.ranking.actions"),
                    systemImage: "keyboard",
                    entries: statisticsActionRanking
                ) { entry in
                    HStack(spacing: 8) {
                        Text(entry.title).lineLimit(1)
                        Spacer(minLength: 4)
                        Text(localizedNumber(entry.count))
                            .foregroundStyle(.secondary)
                            .monospacedDigit()
                        if let countUnit {
                            Text(countUnit)
                                .foregroundStyle(.secondary)
                        }
                    }
                }

                statisticsRankingSection(
                    title: localization.text("statistics.ranking.buttons"),
                    systemImage: "rectangle.grid.1x2",
                    entries: statisticsButtonRanking
                ) { entry in
                    HStack(spacing: 8) {
                        Text(entry.title)
                        Spacer(minLength: 4)
                        Text(localizedNumber(entry.count))
                            .foregroundStyle(.secondary)
                            .monospacedDigit()
                        if let countUnit {
                            Text(countUnit)
                                .foregroundStyle(.secondary)
                        }
                    }
                }

            }
        }
    }

    private func statisticsRankingSection<Row: View>(
        title: String,
        systemImage: String,
        entries: [StatisticsRankingEntry],
        @ViewBuilder row: @escaping (StatisticsRankingEntry) -> Row
    ) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            Label(title, systemImage: systemImage)
                .font(.subheadline.weight(.semibold))
            if entries.isEmpty {
                Text(verbatim: localization.text("statistics.ranking.empty"))
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
            } else {
                ForEach(Array(entries.prefix(10).enumerated()), id: \.element.id) { index, entry in
                    HStack(spacing: 7) {
                        Text(verbatim: "\(index + 1)")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(index < 3 ? Color.accentColor : Color.secondary)
                            .frame(width: 18, alignment: .leading)
                        row(entry)
                    }
                    .padding(.vertical, 3)
                    if index < min(entries.count, 10) - 1 { Divider() }
                }
            }
        }
    }

    private var statisticsCalendarPanel: some View {
        ProfilePanel {
            VStack(alignment: .leading, spacing: 12) {
                HStack(alignment: .firstTextBaseline) {
                    Text(verbatim: localization.text("statistics.calendar.title"))
                        .font(.title3.weight(.semibold))
                    Spacer(minLength: 8)
                    Text(verbatim: localization.text("statistics.calendar.hint"))
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.trailing)
                        .lineLimit(2)
                        .frame(maxWidth: 160, alignment: .trailing)
                }

                TimelineView(.everyMinute) { context in
                    StatisticsHeatmap(
                        days: statisticsCalendarDays(endingAt: context.date),
                        selectedDate: $selectedStatisticsDate,
                        localization: localization
                    )
                }

                if let selectedStatisticsDate {
                    HStack {
                        Spacer()
                        VStack(alignment: .trailing, spacing: 7) {
                            Text(calendarDateText(selectedStatisticsDate))
                                .font(.subheadline.weight(.semibold))
                            Button {
                                selectedSection = .transcripts
                            } label: {
                                Label(
                                    localization.text("statistics.calendar.open_reflections"),
                                    systemImage: "arrow.up.right"
                                )
                            }
                            .buttonStyle(.plain)
                            .foregroundStyle(Color.accentColor)
                        }
                        .padding(10)
                        .background(
                            Color(nsColor: .controlBackgroundColor),
                            in: RoundedRectangle(cornerRadius: 12, style: .continuous)
                        )
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .top)
        }
        .onAppear {
            model.refreshTranscriptRecords()
            model.refreshRecordingAssets()
        }
    }

    private var statisticsVoiceSessionRankingPanel: some View {
        ProfilePanel {
            VStack(alignment: .leading, spacing: 7) {
                Label(
                    localization.text("statistics.ranking.voice_sessions"),
                    systemImage: "waveform"
                )
                .font(.title3.weight(.semibold))
                .foregroundStyle(Color.accentColor)

                if settings.voiceSessionRanking.isEmpty {
                    Text(verbatim: localization.text("statistics.voice_ranking.empty"))
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(Array(settings.voiceSessionRanking.prefix(10).enumerated()), id: \.element.id) {
                        index, record in
                        Button {
                            selectedSection = .transcripts
                        } label: {
                            HStack(spacing: 7) {
                                Text(verbatim: "\(index + 1)")
                                    .foregroundStyle(Color.accentColor)
                                    .frame(width: 18, alignment: .leading)
                                Text(chartDurationText(
                                    seconds: UsageStatisticsPresentation.wholeSeconds(record.duration)
                                ))
                                .monospacedDigit()
                                Text(verbatim: "·").foregroundStyle(.secondary)
                                Text(record.applicationName ?? localization.text(
                                    "statistics.ranking.unknown_app"
                                )).lineLimit(1)
                                Spacer(minLength: 3)
                                Text(voiceSessionDateText(record.endedAt))
                                    .font(.system(size: 12))
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                                Image(systemName: "chevron.right")
                                    .font(.caption2.weight(.semibold))
                                    .foregroundStyle(.secondary)
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .padding(.vertical, 5)
                        if index < min(settings.voiceSessionRanking.count, 10) - 1 {
                            Divider()
                        }
                    }
                }

                Button {
                    selectedSection = .transcripts
                } label: {
                    HStack(spacing: 4) {
                        Spacer()
                        Text(verbatim: localization.text("statistics.ranking.view_all"))
                        Image(systemName: "chevron.right")
                    }
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(Color.accentColor)
                }
                .buttonStyle(.plain)
                .padding(.top, 2)
            }
        }
    }

    private var transcriptHistoryPage: some View {
        settingsPage {
            HStack(alignment: .center, spacing: 14) {
                PageHeader(title: localization.text("statistics.transcripts.title"))
                    .fixedSize(horizontal: true, vertical: false)
                    .layoutPriority(2)
                Text(localization.text("statistics.transcripts.privacy"))
                    .font(.system(size: 13))
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
                    .layoutPriority(1)
                Spacer(minLength: 16)
                Toggle(
                    localization.text("statistics.transcripts.enable"),
                    isOn: $settings.localTranscriptHistoryEnabled
                )
                .toggleStyle(.switch)
                .font(.system(size: 13, weight: .medium))
                .fixedSize()
                Toggle(
                    localization.text("statistics.transcripts.recording_enable"),
                    isOn: $settings.localOriginalAudioRecordingEnabled
                )
                .toggleStyle(.switch)
                .font(.system(size: 13, weight: .medium))
                .fixedSize()
                .disabled(!settings.localTranscriptHistoryEnabled)
                .opacity(settings.localTranscriptHistoryEnabled ? 1 : 0.55)
            }
        } content: {
            CompatibilityGlassContainer(spacing: 14) {
                TranscriptHistorySection(model: model, settings: settings)
            }
        }
    }

    // Kept as a source boundary for existing regression checks; the ranking now lives inline above.
    private var voiceSessionRankingCard: some View {
        EmptyView()
    }

    private var inlinePermissionsSection: some View {
        let bluetoothAction = SettingsPageBehavior.permissionAction(
            for: .bluetooth,
            isGranted: bluetoothPermissionState == .granted
        )
        let inputMonitoringAction = SettingsPageBehavior.permissionAction(
            for: .inputMonitoring,
            isGranted: inputMonitoringGranted
        )
        let accessibilityAction = SettingsPageBehavior.permissionAction(
            for: .accessibility,
            isGranted: accessibilityGranted
        )
        let automationAction = SettingsPageBehavior.permissionAction(
            for: .automation,
            isGranted: automationPermission == .granted
        )

        return VStack(alignment: .leading, spacing: 0) {
            Text(verbatim: localization.text("settings.permissions.title"))
                .font(.title3.weight(.semibold))

            permissionRow(
                symbol: "antenna.radiowaves.left.and.right",
                title: localization.text("permission.bluetooth.title"),
                detail: localization.text("permission.bluetooth.description"),
                state: bluetoothPermissionState,
                actionTitle: localization.text("permission.bluetooth.open_connection"),
                secondaryActionTitle: localization.text("permission.bluetooth.open_privacy"),
                secondaryAction: {
                    performPermissionAction(SettingsPageBehavior.bluetoothPrivacyAction) {}
                }
            ) {
                performPermissionAction(bluetoothAction) {}
            }

            Divider().padding(.leading, 48)

            permissionRow(
                symbol: "keyboard",
                title: localization.text("permission.input_monitoring.title"),
                detail: localization.text("permission.input_monitoring.description"),
                state: inputMonitoringGranted ? .granted : .pending,
                actionTitle: localization.text(inputMonitoringAction.titleKey)
            ) {
                performPermissionAction(inputMonitoringAction) {
                    model.requestInputMonitoringPermission()
                }
            }

            Divider().padding(.leading, 48)

            permissionRow(
                symbol: "accessibility",
                title: localization.text("permission.accessibility.title"),
                detail: localization.text("permission.accessibility.description"),
                state: accessibilityGranted ? .granted : .pending,
                actionTitle: localization.text(accessibilityAction.titleKey)
            ) {
                performPermissionAction(accessibilityAction) {
                    model.requestAccessibilityPermission()
                }
            }

            Divider().padding(.leading, 48)

            permissionRow(
                symbol: "gearshape.2",
                title: localization.text("permission.automation.title"),
                detail: localization.text("permission.automation.description"),
                state: automationPermission == .granted ? .granted : .pending,
                actionTitle: localization.text(automationAction.titleKey)
            ) {
                performPermissionAction(automationAction) {
                    requestAutomationPermission()
                }
            }

            if settings.isOnboardingComplete,
               !inputMonitoringGranted || !accessibilityGranted {
                Divider().padding(.leading, 48)
                Text(verbatim: localization.text("permissions.upgrade_identity_help"))
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.vertical, 9)
            }
        }
        .padding(.vertical, 12)
        .overlay(alignment: .bottom) { Divider() }
    }

    private var inlineDiagnosticsSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(verbatim: localization.text("settings.diagnostics.title"))
                .font(.title3.weight(.semibold))
            Text(verbatim: localization.text("diagnostics.logs.privacy"))
                .font(.system(size: 12))
                .foregroundStyle(.secondary)

            HStack(spacing: 12) {
                SettingsRowHeader(systemName: "doc.text", spacing: 12, title: {
                    Text(verbatim: localization.text("diagnostics.logs.title"))
                        .font(.subheadline.weight(.semibold))
                }, detail: {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(verbatim: localization.text("diagnostics.logs.last_entry"))
                            .font(.system(size: 12))
                            .foregroundStyle(.secondary)
                        Text(model.diagnosticUploadStatus.text(using: localization))
                            .font(.system(size: 12))
                            .foregroundStyle(.secondary)
                    }
                })
                Spacer()
                VStack(alignment: .trailing, spacing: 8) {
                    Button(localization.text("diagnostics.logs.send")) { model.sendDiagnosticLogs() }
                        .compatibilityButtonStyle(.prominent)
                        .disabled(model.isSendingDiagnosticLogs)
                    Button(localization.text("diagnostics.logs.show_in_finder")) { model.openLogFolder() }
                        .compatibilityButtonStyle(.standard)
                    Button(localization.text("diagnostics.logs.copy_summary")) { copySettingsDiagnosticSummary() }
                        .compatibilityButtonStyle(.standard)
                }
            }
        }
        .padding(.vertical, 12)
        .overlay(alignment: .bottom) { Divider() }
    }

    private var appIconPreferenceRow: some View {
        let selectedIdentifier = appIconCatalog.resolvedIdentifier(
            for: settings.appIconIdentifier
        )

        return HStack(alignment: .center, spacing: 14) {
            SettingsRowHeader(systemName: "app.badge", title: {
                Text(verbatim: localization.text("about.preferences.app_icon"))
                    .font(.subheadline.weight(.semibold))
            }, detail: {
                Text(verbatim: localization.text("about.preferences.app_icon_help"))
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            })
            Spacer(minLength: 16)
            HStack(spacing: 8) {
                ForEach(appIconCatalog.options) { option in
                    Button {
                        settings.appIconIdentifier = option.id
                    } label: {
                        ZStack(alignment: .bottomTrailing) {
                            Image(nsImage: option.image)
                                .resizable()
                                .frame(width: 38, height: 38)
                            if selectedIdentifier == option.id {
                                Image(systemName: "checkmark.circle.fill")
                                    .font(.system(size: 13, weight: .semibold))
                                    .symbolRenderingMode(.palette)
                                    .foregroundStyle(.white, Color.accentColor)
                                    .background(Circle().fill(.background))
                            }
                        }
                        .padding(7)
                        .background(
                            selectedIdentifier == option.id
                                ? Color.accentColor.opacity(0.10)
                                : Color.clear,
                            in: RoundedRectangle(cornerRadius: 10, style: .continuous)
                        )
                        .overlay {
                            RoundedRectangle(cornerRadius: 10, style: .continuous)
                                .stroke(
                                    selectedIdentifier == option.id
                                        ? Color.accentColor.opacity(0.55)
                                        : Color.secondary.opacity(0.18),
                                    lineWidth: 1
                                )
                        }
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(Text(verbatim: localization.text(option.titleKey)))
                    .accessibilityAddTraits(
                        selectedIdentifier == option.id ? .isSelected : []
                    )
                }
            }
        }
        .padding(.vertical, 8)
    }

    private var aboutPage: some View {
        settingsPage(contentPadding: 28) {
            PageHeader(title: localization.text("settings.page.title"))
        } content: {
            CompatibilityGlassContainer(spacing: 0) {
                VStack(spacing: 0) {
                    Group {
                        HStack(alignment: .top, spacing: 28) {
                            VStack(alignment: .leading, spacing: 8) {
                                Image(nsImage: appIconCatalog.image(
                                    for: settings.appIconIdentifier
                                ))
                                    .resizable()
                                    .frame(width: 72, height: 72)
                                    .shadow(color: .black.opacity(0.12), radius: 6, y: 3)
                                Text(verbatim: localization.text("app.name"))
                                    .font(BrandFont.font)
                                Text(verbatim: localization.text("settings.application.tagline"))
                                    .font(.system(size: 12))
                                    .foregroundStyle(.secondary)
                                    .lineLimit(2)
                            }
                            .frame(minWidth: 190, maxWidth: 230, alignment: .leading)

                            Divider()

                            VStack(alignment: .leading, spacing: 12) {
                                HStack(spacing: 8) {
                                    Text(verbatim: localization.text("about.version.current"))
                                        .font(.system(size: 12))
                                        .foregroundStyle(.secondary)
                                    Button(action: revealPrivateEnrollmentIfNeeded) {
                                        Text(currentVersionWithBuild)
                                            .font(.system(size: 13, weight: .medium))
                                            .monospacedDigit()
                                    }
                                    .buttonStyle(.plain)
                                    .contentShape(Rectangle())
                                    if case .available = updateInformation.state {
                                        StatusPill(
                                            text: localization.text("about.version.available"),
                                            tint: .green
                                        )
                                    }
                                    Spacer(minLength: 8)
                                }

                                HStack(spacing: 12) {
                                    Button(action: checkForUpdates) {
                                        Label(
                                            localization.text("menu.check_for_updates"),
                                            systemImage: "arrow.triangle.2.circlepath"
                                        )
                                    }
                                    .compatibilityButtonStyle(.standard)
                                    .fixedSize(horizontal: true, vertical: false)

                                    Spacer(minLength: 12)

                                    Toggle(
                                        localization.text("about.version.check_prerelease"),
                                        isOn: $settings.checksForPreReleaseUpdates
                                    )
                                    .toggleStyle(.switch)
                                    .font(.system(size: 12))
                                }

                                Divider()

                                updateInformationContent
                                if case let .available(update) = updateInformation.state {
                                    HStack {
                                        Spacer()
                                        Button(action: checkForUpdates) {
                                            Text(String(
                                                format: localization.text("about.version.update_to"),
                                                locale: localization.locale,
                                                arguments: [update.displayVersion]
                                            ))
                                        }
                                        .compatibilityButtonStyle(.prominent)
                                    }
                                }
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                        }
                        .padding(.top, 4)
                        .padding(.bottom, 16)
                        .overlay(alignment: .bottom) { Divider() }
                    }

                    hardwareAnnouncementPanel

                    inlinePermissionsSection

                    VStack(alignment: .leading, spacing: 8) {
                        Text(verbatim: localization.text("settings.general.title"))
                            .font(.title3.weight(.semibold))
                            .frame(maxWidth: .infinity, alignment: .leading)

                        if membershipFeature.isEnvironmentSettingsVisible {
                            membershipFeature.serviceEnvironmentSettingsView()
                                .padding(.vertical, 8)
                        }

                        Group {
                            VStack(spacing: 0) {
                            HStack(spacing: 14) {
                                SettingsRowHeader(systemName: "arrow.up.arrow.down", title: {
                                    Text(verbatim: localization.text("about.configuration.title"))
                                        .font(.subheadline.weight(.semibold))
                                }, detail: {
                                    Text(verbatim: localization.text(macroFeature.isFeatureVisible
                                        ? "about.configuration.backup_description"
                                        : "about.configuration.export_description"))
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                })
                                Spacer(minLength: 16)
                                Button(localization.text("about.configuration.export"), action: exportConfiguration)
                                    .compatibilityButtonStyle(.standard)
                                    .frame(width: 92)
                                Button(localization.text("about.configuration.import"), action: importConfiguration)
                                    .compatibilityButtonStyle(.standard)
                                    .frame(width: 92)
                            }
                            .padding(.vertical, 8)
                            if macroFeature.isFeatureVisible {
                                macroFeature.configurationTransferView(profileID: settings.selectedRemoteProfileID,
                                    model: settings.selectedRemoteProfile?.model)
                            }

                            if let configurationStatus {
                                Divider()
                                NoticeInline(
                                    tier: configurationStatus.tier,
                                    title: configurationStatus.message.text(using: localization)
                                )
                                .padding(.vertical, 8)
                            }

                            Divider()

                            appIconPreferenceRow

                            Divider()

                            HStack(spacing: 24) {
                                HStack(spacing: 10) {
                                    SettingsRowHeader(systemName: "menubar.rectangle", spacing: 10, title: {
                                        Text(verbatim: localization.text("about.preferences.show_status_bar_icon"))
                                            .font(.subheadline.weight(.semibold))
                                    }, detail: {
                                        Text(verbatim: localization.text("about.preferences.show_status_bar_icon_help"))
                                            .font(.system(size: 12))
                                            .foregroundStyle(.secondary)
                                            .fixedSize(horizontal: false, vertical: true)
                                    })
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    Toggle("" as String, isOn: Binding(
                                        get: { settings.showStatusBarIcon },
                                        set: { setStatusBarIconVisible($0) }
                                    ))
                                    .labelsHidden()
                                    .toggleStyle(.switch)
                                }
                                .frame(maxWidth: .infinity)
                                HStack(spacing: 10) {
                                    SettingsRowHeader(systemName: "dock.rectangle", spacing: 10, title: {
                                        Text(verbatim: localization.text("about.preferences.show_dock_icon"))
                                            .font(.subheadline.weight(.semibold))
                                    }, detail: {
                                        Text(verbatim: localization.text("about.preferences.show_dock_icon_help"))
                                            .font(.system(size: 12))
                                            .foregroundStyle(.secondary)
                                            .fixedSize(horizontal: false, vertical: true)
                                    })
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    Toggle(localization.text("about.preferences.show_dock_icon"), isOn: Binding(
                                        get: { settings.showDockIcon },
                                        set: { setDockIconVisible($0) }
                                    ))
                                    .labelsHidden()
                                    .toggleStyle(.switch)
                                }
                                .frame(maxWidth: .infinity)
                            }
                            .padding(.vertical, 8)

                            Divider()

                            HStack(spacing: 14) {
                                SettingsRowHeader(systemName: "power", detailSpacing: 3, title: {
                                    Text(verbatim: localization.text("settings.general.launch_behavior"))
                                        .font(.subheadline.weight(.semibold))
                                }, detail: {
                                    Text(verbatim: localization.text("settings.general.launch_behavior_help"))
                                        .font(.system(size: 12))
                                        .foregroundStyle(.secondary)
                                        .fixedSize(horizontal: false, vertical: true)
                                })
                                Spacer(minLength: 12)
                                HStack(spacing: 10) {
                                    VStack(alignment: .trailing, spacing: 4) {
                                        Text(verbatim: localization.text("about.preferences.launch_at_login"))
                                            .font(.system(size: 12, weight: .medium))
                                        Toggle("" as String, isOn: Binding(
                                            get: { loginItemService.isEnabled },
                                            set: { loginItemService.setEnabled($0) }
                                        ))
                                        .labelsHidden()
                                        .toggleStyle(.switch)
                                    }

                                    Divider()
                                        .frame(height: 34)

                                    VStack(alignment: .trailing, spacing: 4) {
                                        Text(verbatim: localization.text("about.preferences.open_main_window_at_launch"))
                                            .font(.system(size: 12, weight: .medium))
                                        Toggle("" as String, isOn: $settings.openMainWindowAtLaunch)
                                            .labelsHidden()
                                            .toggleStyle(.switch)
                                    }
                                }
                            }
                            .padding(.vertical, 8)

                            if loginItemService.requiresApproval {
                                Text(verbatim: localization.text("about.preferences.launch_at_login_requires_approval"))
                                    .font(.system(size: 12))
                                    .foregroundStyle(.orange)
                                    .fixedSize(horizontal: false, vertical: true)
                                    .frame(maxWidth: .infinity, alignment: .trailing)
                                    .padding(.bottom, 8)
                                Button(
                                    localization.text("about.preferences.launch_at_login_open_system_settings"),
                                    action: loginItemService.openLoginItemsSettings
                                )
                                .compatibilityButtonStyle(.standard)
                                .frame(maxWidth: .infinity, alignment: .trailing)
                            } else if loginItemService.didFailToUpdate {
                                Text(verbatim: localization.text("about.preferences.launch_at_login_update_failed"))
                                    .font(.system(size: 12))
                                    .foregroundStyle(.red)
                                    .fixedSize(horizontal: false, vertical: true)
                                    .frame(maxWidth: .infinity, alignment: .trailing)
                                    .padding(.bottom, 8)
                            }

                            if !supplementalGeneralSettingsRows.isEmpty {
                                Divider()
                                ForEach(supplementalGeneralSettingsRows) { row in
                                    if let rowView = supplementalSettings.generalSettingsView(
                                        rowID: row.id,
                                        localeIdentifier: localization.locale.identifier
                                    ) {
                                        rowView
                                    }
                                }
                            }

                            Divider()

                            HStack(spacing: 14) {
                                SettingsRowHeader(systemName: "bell", title: {
                                    Text(localization.text(
                                        "settings.general.action_feedback.title"
                                    ))
                                    .font(.subheadline.weight(.semibold))
                                }, detail: {
                                    Text(localization.text(
                                        "settings.general.action_feedback.help"
                                    ))
                                    .font(.system(size: 12))
                                    .foregroundStyle(.secondary)
                                    .fixedSize(horizontal: false, vertical: true)
                                })
                                Spacer(minLength: 12)
                                Toggle(isOn: hideAllActionFeedback) {
                                    Text(localization.text(
                                        "settings.general.hide_all_action_feedback"
                                    ))
                                    .font(.system(size: 12))
                                }
                                .toggleStyle(.switch)
                                Toggle(isOn: hideActionSuccessFeedback) {
                                    Text(localization.text(
                                        "settings.general.hide_action_success_feedback"
                                    ))
                                    .font(.system(size: 12))
                                }
                                .toggleStyle(.switch)
                                .disabled(!settings.showActionFeedback)
                            }
                            .padding(.vertical, 8)

                            Divider()

                            HStack(spacing: 14) {
                                SettingsRowHeader(systemName: "globe", title: {
                                    Text(verbatim: localization.text("about.preferences.language"))
                                        .font(.subheadline.weight(.semibold))
                                }, detail: {
                                    Text(verbatim: localization.text("about.preferences.language_description"))
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                })
                                Spacer(minLength: 20)
                                Picker(localization.text("about.preferences.language"), selection: Binding(
                                    get: { localization.language },
                                    set: { localization.select($0) }
                                )) {
                                    ForEach(AppLanguage.allCases) { language in
                                        Text(languageTitle(language)).tag(language)
                                    }
                                }
                                .labelsHidden()
                                .pickerStyle(.segmented)
                                .frame(width: 300)
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.vertical, 8)

                            Divider()

                            HStack(spacing: 14) {
                                SettingsRowHeader(systemName: "arrow.counterclockwise.circle", title: {
                                    Text(verbatim: localization.text("about.preferences.restart_onboarding"))
                                        .font(.subheadline.weight(.semibold))
                                }, detail: {
                                    Text(verbatim: localization.text("about.preferences.restart_onboarding_help"))
                                        .font(.system(size: 12))
                                        .foregroundStyle(.secondary)
                                        .fixedSize(horizontal: false, vertical: true)
                                })
                                Spacer(minLength: 20)
                                Button(localization.text("about.preferences.restart_onboarding_action")) {
                                    settings.restartOnboarding(returnDestination: .settings)
                                }
                                .compatibilityButtonStyle(.standard)
                            }
                            .padding(.vertical, 8)

                            Button {
                                CommunityHelpLog.write("requested", source: .settings)
                                isCommunityHelpPresented = true
                            } label: {
                                SettingsRowHeader(
                                    systemName: "qrcode",
                                    detailSpacing: 0,
                                    title: {
                                        Text(verbatim: localization.text("community.help.entry"))
                                            .font(.system(size: 12))
                                            .foregroundStyle(.secondary)
                                            .multilineTextAlignment(.leading)
                                            .fixedSize(horizontal: false, vertical: true)
                                    },
                                    detail: {
                                        EmptyView()
                                    }
                                )
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .focusable(false)
                            .padding(.vertical, 6)
                            .accessibilityIdentifier("settings.community_help")
                            }
                        }
                    }
                    .padding(.vertical, 12)
                    .overlay(alignment: .bottom) { Divider() }

                    if privateFeature.shouldShowEnrollment {
                        privateFeature.enrollmentView()
                    }

                    if macroFeature.shouldShowEnrollment {
                        macroFeature.enrollmentView()
                    }

                    inlineDiagnosticsSection

                    settingsSupportSection
                }
            }
        }
        .onAppear {
            hardwareAnnouncements.refresh()
            guard !SettingsVisualRenderingPolicy.isScreenshotHarness else { return }
            guard UpdateCheckPolicy(
                checksForPreReleaseUpdates: settings.checksForPreReleaseUpdates
            ).refreshesAboutInformationOnAppear else { return }
            refreshUpdateInformation()
        }
    }

    private var settingsSupportSection: some View {
        VStack(spacing: 0) {
            ForEach(supplementalFeedbackSettingsRows) { row in
                if let rowView = supplementalSettings.feedbackSettingsView(
                    rowID: row.id,
                    localeIdentifier: localization.locale.identifier
                ) {
                    rowView
                    Divider()
                }
            }
            feedbackRow
        }
        .overlay(alignment: .bottom) { Divider() }
    }

    private var feedbackRow: some View {
        HStack(spacing: 12) {
            SettingsRowHeader(systemName: "bubble.left.and.bubble.right", spacing: 12, title: {
                Text(verbatim: localization.text("about.support.feedback"))
                    .font(.subheadline.weight(.semibold))
            }, detail: {
                Text(verbatim: localization.text("about.support.feedback_description"))
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
            })
            Spacer(minLength: 16)
            Link(destination: localization.localizedWebsiteURL) {
                Label(localization.text("about.support.website"), systemImage: "globe")
            }
            .compatibilityButtonStyle(.standard)
            Link(destination: AppLinks.githubRepository) {
                Label(localization.text("about.support.github"), systemImage: "link")
            }
            .compatibilityButtonStyle(.standard)
            Link(destination: AppLinks.feedback) {
                Label(localization.text("about.support.feedback_action"), systemImage: "arrow.up.right")
            }
            .compatibilityButtonStyle(.standard)
        }
        .padding(.vertical, 12)
    }

    @ViewBuilder
    private var hardwareAnnouncementPanel: some View {
        ForEach(hardwareAnnouncements.announcements) { announcement in
            GlassPanel {
                HStack(alignment: .top, spacing: 14) {
                    SettingsRowHeader(systemName: "sparkles", detailSpacing: 5, title: {
                        Text(announcement.title(for: localization.locale))
                            .font(.subheadline.weight(.semibold))
                    }, detail: {
                        Text(announcement.message(for: localization.locale))
                            .font(.system(size: 12))
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    })
                    Spacer(minLength: 12)
                    Link(destination: announcement.downloadURL) {
                        Label(localization.text("about.hardware.download"), systemImage: "arrow.down.circle")
                    }
                    .compatibilityButtonStyle(.prominent)
                }
            }
        }
    }

    private func sharePanel(for section: SettingsSection) -> some View {
        let isExpanded = expandedShareSection == section
        let shareURL = AppShareLink.url(for: localization.locale)

        return ProfilePanel {
            VStack(alignment: .leading, spacing: 14) {
                HStack(spacing: 14) {
                    SettingsRowHeader(systemName: "square.and.arrow.up", detailSpacing: 3, title: {
                        Text(verbatim: localization.text("share.title"))
                            .font(.subheadline.weight(.semibold))
                    }, detail: {
                        Text(verbatim: localization.text("share.description"))
                            .font(.system(size: 12))
                            .foregroundStyle(.secondary)
                    })
                    Spacer(minLength: 20)
                    Button {
                        expandedShareSection = isExpanded ? nil : section
                    } label: {
                        Label(
                            localization.text(isExpanded ? "share.hide_action" : "share.show_action"),
                            systemImage: isExpanded ? "chevron.up" : "qrcode"
                        )
                    }
                    .buttonStyle(.bordered)
                }

                if isExpanded {
                    Divider()
                    ShareCard(url: shareURL)
                        .id(shareURL)
                }
            }
        }
    }

    private func sectionTitle(_ section: SettingsSection) -> String {
        switch section {
        case .privateFeature: privateFeature.sectionTitle
        case .macros: macroFeature.sectionTitle
        case .buttonProfiles: macroFeature.buttonProfilesSectionTitle
        case .membership: membershipFeature.sectionTitle
        default: supplementalPages.first { SettingsSection.supplemental($0.id) == section }?.title ?? ""
        }
    }

    private func sectionSystemImage(_ section: SettingsSection) -> String {
        switch section {
        case .privateFeature: privateFeature.sectionSystemImage
        case .macros: macroFeature.sectionSystemImage
        case .buttonProfiles: macroFeature.buttonProfilesSectionSystemImage
        case .membership: membershipFeature.sectionSystemImage
        default: supplementalPages.first { SettingsSection.supplemental($0.id) == section }?.systemImage ?? section.systemImage
        }
    }

    @ViewBuilder
    private var updateInformationContent: some View {
        switch updateInformation.state {
        case .idle:
            Text(verbatim: localization.text("about.version.information_title"))
                .font(.headline)
            Text(verbatim: localization.text("about.version.information_idle"))
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
        case .checking:
            Text(verbatim: localization.text("about.version.information_title"))
                .font(.headline)
            HStack(spacing: 10) {
                ProgressView()
                    .controlSize(.small)
                Text(verbatim: localization.text("about.version.checking"))
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
            }
        case .upToDate:
            Label(localization.text("about.version.up_to_date"), systemImage: "checkmark.circle.fill")
                .font(.headline)
                .foregroundStyle(.green)
            Text(verbatim: localization.text("about.version.up_to_date_description"))
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
        case .unavailable:
            Label(localization.text("about.version.information_unavailable"), systemImage: "wifi.exclamationmark")
                .font(.headline)
                .foregroundStyle(.orange)
            Text(verbatim: localization.text("about.version.information_unavailable_description"))
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
        case let .available(update):
            Text(String(
                format: localization.text("about.version.release_notes_title"),
                locale: localization.locale,
                arguments: [update.displayVersion]
            ))
            .font(.headline)

            if update.releaseNotes.isEmpty {
                Text(verbatim: localization.text("about.version.release_notes_unavailable"))
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
            } else {
                ForEach(Array(update.releaseNotes.enumerated()), id: \.offset) { index, note in
                    HStack(alignment: .top, spacing: 6) {
                        Text(verbatim: "\(index + 1)")
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(.secondary)
                            .frame(width: 18, alignment: .trailing)
                        Text(note)
                            .font(.system(size: 12))
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
        }
    }

    private var currentVersion: String {
        Bundle.main.object(
            forInfoDictionaryKey: "CFBundleShortVersionString"
        ) as? String ?? localization.text("common.value.unknown")
    }

    private var currentVersionWithBuild: String {
        guard let build = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String,
              !build.isEmpty else {
            return currentVersion
        }
        return String(
            format: localization.text("about.version.current_with_build"),
            locale: localization.locale,
            arguments: [currentVersion, build]
        )
    }

    private func revealPrivateEnrollmentIfNeeded() {
        guard versionTapRevealCounter.registerTap() else { return }
        privateFeature.revealEnrollment()
        macroFeature.revealEnrollment()
    }

    private func languageTitle(_ language: AppLanguage) -> String {
        language == .system ? localization.text("language.system") : language.nativeDisplayName
    }

    private func buttonPressCountText(for period: UsageStatisticsPeriod) -> String {
        localizedNumber(settings.usageStatistics(for: period).buttonPressCount)
    }

    private func voiceDurationText(for period: UsageStatisticsPeriod) -> String {
        let statistics = settings.usageStatistics(for: period)
        let totalSeconds = max(
            0,
            Int(min(statistics.voiceDuration.rounded(), Double(Int.max)))
        )
        let hours = totalSeconds / 3_600
        let minutes = totalSeconds % 3_600 / 60
        let seconds = totalSeconds % 60
        // The four KPI cards share one row, so hour-scale totals must use the compact
        // wording to stay complete inside the narrowest card.
        if hours > 0 {
            return String(
                format: localization.text("usage.duration.compact_hours_minutes"),
                locale: localization.locale,
                arguments: [localizedNumber(UInt64(hours)), localizedNumber(UInt64(minutes))]
            )
        }
        if minutes > 0 {
            return String(
                format: localization.text("usage.duration.compact_minutes_seconds"),
                locale: localization.locale,
                arguments: [localizedNumber(UInt64(minutes)), localizedNumber(UInt64(seconds))]
            )
        }
        return String(
            format: localization.text("usage.duration.seconds"),
            locale: localization.locale,
            arguments: [localizedNumber(UInt64(seconds))]
        )
    }

    private var dailyUsageChartPoints: [UsageChartPoint] {
        usageChartPoints(
            from: settings.dailyUsageStatistics(days: 7),
            dateFormatTemplate: "EEE"
        )
    }

    private var weeklyUsageChartPoints: [UsageChartPoint] {
        let series = settings.weeklyUsageStatisticsSeries(recentWeeks: 7)
        let hasEarlierStatistics = series.earlierStatistics.buttonPressCount > 0 ||
            series.earlierStatistics.voiceDuration > 0
        let statistics = (hasEarlierStatistics ? [series.earlierStatistics] : []) +
            series.weeklyBuckets.map(\.statistics)
        let visibleVoiceDuration = statistics.reduce(0) { result, statistics in
            result + max(0, statistics.voiceDuration)
        }
        let displayedVoiceSeconds = UsageStatisticsPresentation.apportionedWholeSeconds(
            statistics.map(\.voiceDuration),
            totalDuration: visibleVoiceDuration
        )
        let locale = localization.locale
        let dates = (hasEarlierStatistics ? [Date.distantPast] : []) +
            series.weeklyBuckets.map(\.startDate)
        let earlierLabel = hasEarlierStatistics
            ? localization.text("statistics.chart.earlier")
            : nil
        let bucketLabels = FormatterCache.withDateFormatter(
            key: FormatterCache.dateContextKey("template:Md", locale: locale),
            configure: { formatter in
                formatter.locale = locale
                formatter.setLocalizedDateFormatFromTemplate("Md")
            }
        ) { formatter in
            series.weeklyBuckets.map { formatter.string(from: $0.startDate) }
        }
        let labels = (earlierLabel.map { [$0] } ?? []) + bucketLabels
        return statistics.indices.map { index in
            usageChartPoint(
                date: dates[index],
                label: labels[index],
                statistics: statistics[index],
                displayedVoiceSeconds: displayedVoiceSeconds[index]
            )
        }
    }

    private func usageChartPoint(
        date: Date,
        label: String,
        statistics: UsageStatistics,
        displayedVoiceSeconds: Int? = nil
    ) -> UsageChartPoint {
        UsageChartPoint(
            date: date,
            label: label,
            buttonPressCount: Double(statistics.buttonPressCount),
            buttonPressCountLabel: localizedNumber(statistics.buttonPressCount),
            voiceDuration: max(0, statistics.voiceDuration),
            voiceDurationLabel: chartDurationText(
                seconds: displayedVoiceSeconds ?? UsageStatisticsPresentation.wholeSeconds(
                    statistics.voiceDuration
                )
            )
        )
    }

    private func usageChartPoints(
        from buckets: [UsageStatisticsBucket],
        dateFormatTemplate: String
    ) -> [UsageChartPoint] {
        let locale = localization.locale
        return FormatterCache.withDateFormatter(
            key: FormatterCache.dateContextKey("template:\(dateFormatTemplate)", locale: locale),
            configure: { formatter in
                formatter.locale = locale
                formatter.setLocalizedDateFormatFromTemplate(dateFormatTemplate)
            }
        ) { formatter in
            buckets.map { bucket in
                usageChartPoint(
                    date: bucket.startDate,
                    label: formatter.string(from: bucket.startDate),
                    statistics: bucket.statistics
                )
            }
        }
    }

    private func chartDurationText(seconds totalSeconds: Int) -> String {
        let hours = totalSeconds / 3_600
        let minutes = totalSeconds % 3_600 / 60
        let seconds = totalSeconds % 60
        if hours > 0 {
            return String(
                format: "%d:%02d:%02d",
                locale: localization.locale,
                hours,
                minutes,
                seconds
            )
        }
        return String(
            format: "%d:%02d",
            locale: localization.locale,
            minutes,
            seconds
        )
    }

    private func voiceSessionDateText(_ date: Date) -> String {
        let locale = localization.locale
        return FormatterCache.dateString(
            from: date,
            key: FormatterCache.dateContextKey("style:medium.short", locale: locale),
            configure: { formatter in
                formatter.locale = locale
                formatter.dateStyle = .medium
                formatter.timeStyle = .short
            }
        )
    }

    private func calendarDateText(_ date: Date) -> String {
        let locale = localization.locale
        return FormatterCache.dateString(
            from: date,
            key: FormatterCache.dateContextKey("template:yMMMd", locale: locale),
            configure: { formatter in
                formatter.locale = locale
                formatter.setLocalizedDateFormatFromTemplate("yMMMd")
            }
        )
    }

    private var statisticsActionRanking: [StatisticsRankingEntry] {
        let metadata = settings.usageMetadata(for: .total)
        var counts: [String: UInt64] = [:]
        for button in RemoteButton.allCases {
            let count = metadata.buttonPressCountByControl["button.\(button.rawValue)"] ?? 0
            guard count > 0 else { continue }
            let action = settings.configuredAction(for: button, trigger: .singleClick)
            guard action.action != .disabled else { continue }
            let title = mappingActionSummary(for: button, trigger: .singleClick, configuredAction: action)
            counts[title, default: 0] += count
        }
        return counts.map { StatisticsRankingEntry(title: $0.key, count: $0.value) }
            .sorted { $0.count == $1.count ? $0.title < $1.title : $0.count > $1.count }
    }

    private var statisticsButtonRanking: [StatisticsRankingEntry] {
        let metadata = settings.usageMetadata(for: .total)
        return RemoteButton.allCases.compactMap { button in
            let count = metadata.buttonPressCountByControl["button.\(button.rawValue)"] ?? 0
            guard count > 0 else { return nil }
            return StatisticsRankingEntry(
                title: button.displayName(using: localization),
                count: count
            )
        }
        .sorted { $0.count == $1.count ? $0.title < $1.title : $0.count > $1.count }
    }

    private func statisticsCalendarDays(endingAt date: Date) -> [StatisticsCalendarDay] {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Asia/Shanghai") ?? .current
        calendar.locale = localization.locale
        let policy = settings.transcriptAccessPolicy
        let records = policy.isEnabled
            ? model.transcriptRecords.filter {
                policy.isAllowed(bundleIdentifier: $0.bundleIdentifier)
            }
            : []
        let assets = policy.isEnabled
            ? model.recordingAssets.filter { asset in
                guard let bundleIdentifier = asset.bundleIdentifier else { return false }
                return policy.isAllowed(bundleIdentifier: bundleIdentifier)
            }
            : []
        return StatisticsCalendarDay.recentDays(
            settings: settings, endingAt: date, calendar: calendar,
            records: records, assets: assets
        )
    }

    private func usagePeriodLocalizationKey(_ period: UsageStatisticsPeriod) -> String {
        switch period {
        case .today: return "statistics.period.today"
        case .thisWeek: return "statistics.period.this_week"
        case .total: return "statistics.period.total"
        }
    }

    private func localizedNumber(_ value: UInt64) -> String {
        let locale = localization.locale
        return FormatterCache.numberString(
            from: NSNumber(value: value),
            key: "decimal|\(locale.identifier)",
            configure: { formatter in
                formatter.locale = locale
                formatter.numberStyle = .decimal
            }
        ) ?? String(value)
    }

    private func exportConfiguration() {
        configurationStatus = nil
        configurationExportSequence += 1
        let operationID = configurationExportSequence
        var phase = "prepare"
        AppLogger.shared.write("CONFIGURATION EXPORT operation_id=\(operationID) phase=requested")
        do {
            let data = try macroFeature.exportedCompleteConfigurationData(settings: settings)
            phase = "file_panel"
            guard let url = ConfigurationFilePanel.exportURL(
                title: localization.text("configuration.export.panel_title"),
                prompt: localization.text("configuration.export.prompt"),
                includesPortableConfiguration: true
            ) else {
                AppLogger.shared.write("CONFIGURATION EXPORT operation_id=\(operationID) phase=cancelled result=no_write")
                return
            }
            phase = "write"
            try data.write(to: url, options: .atomic)
            AppLogger.shared.write("CONFIGURATION EXPORT operation_id=\(operationID) phase=completed result=file_saved")
            configurationStatus = ConfigurationStatus(
                message: LocalizedMessage("configuration.export.success"),
                tier: .tip
            )
        } catch {
            AppLogger.shared.write("CONFIGURATION EXPORT operation_id=\(operationID) phase=failed stage=\(phase) result=no_file_saved")
            configurationStatus = ConfigurationStatus(
                message: LocalizedMessage("configuration.export.write_failed"),
                tier: .error
            )
        }
    }

    private func handleConfigurationFileDrop(_ providers: [NSItemProvider]) -> Bool {
        isConfigurationDropTargeted = false
        guard !providers.isEmpty else {
            showConfigurationDropFailure(
                message: LocalizedMessage("configuration.import.drop_unsupported"),
                reason: "no_file"
            )
            return true
        }
        guard providers.count == 1, let provider = providers.first else {
            showConfigurationDropFailure(
                message: LocalizedMessage("configuration.import.drop_multiple"),
                reason: "multiple_files"
            )
            return true
        }
        Task { @MainActor in
            guard let url = await ConfigurationFileDropLoader.fileURL(from: provider) else {
                showConfigurationDropFailure(
                    message: LocalizedMessage("configuration.import.drop_unsupported"),
                    reason: "file_url_unavailable"
                )
                return
            }
            routeDroppedConfigurationFile(url)
        }
        return true
    }

    private func routeDroppedConfigurationFile(_ url: URL) {
        guard ConfigurationFileDropPolicy.accepts(url) else {
            showConfigurationDropFailure(
                message: LocalizedMessage("configuration.import.drop_unsupported"),
                reason: "unsupported_type"
            )
            return
        }
        let request = buttonProfileImportRequests.enqueue(url: url, source: "settings_drop")
        AppLogger.shared.write(
            "CONFIGURATION DROP phase=requested source=settings_drop result=queued " +
                "extension=\(url.pathExtension.lowercased()) " +
                "operation_id=button_profile_import_\(request.operationID)"
        )
    }

    private func showConfigurationDropFailure(message: LocalizedMessage, reason: String) {
        selectedSection = .about
        configurationStatus = ConfigurationStatus(message: message, tier: .error)
        AppLogger.shared.write(
            "CONFIGURATION DROP phase=failed source=settings_drop result=no_write reason=\(reason)"
        )
    }

    private func importConfiguration() {
        configurationStatus = nil
        guard let url = ConfigurationFilePanel.importURL(
            title: localization.text("configuration.import.panel_title"),
            prompt: localization.text("configuration.import.prompt"),
            includesPortableConfiguration: true
        ) else { return }
        importConfiguration(from: url, source: "settings_panel")
    }

    private func importConfiguration(from url: URL, source: String) {
        configurationImportSequence += 1
        let operationID = configurationImportSequence
        AppLogger.shared.write("CONFIGURATION IMPORT operation_id=\(operationID) phase=requested source=\(source)")
        do {
            let data = try MacConfigurationBackup.read(url)
            let object = try JSONSerialization.jsonObject(with: data) as? [String: Any]
            if object?["format"] as? String == MacConfigurationBackup.format {
                let backup = try MacConfigurationBackup.decode(data, version: currentVersion)
                _ = try settings.validatedCompleteConfigurationSnapshot(backup.host)
                try macroFeature.validateConfigurationArchive(backup.components)
                let alert = NSAlert()
                alert.messageText = localization.text("configuration.import.restore_title")
                alert.informativeText = localization.text("configuration.import.restore_detail")
                alert.addButton(withTitle: localization.text("configuration.import.prompt"))
                alert.addButton(withTitle: localization.text("configuration.import.cancel"))
                guard alert.runModal() == .alertFirstButtonReturn else {
                    AppLogger.shared.write("CONFIGURATION IMPORT operation_id=\(operationID) phase=cancelled result=no_write")
                    return
                }
                try model.restoreCompleteConfiguration(backup)
            } else if object?["format"] as? String == "sayall-transfer" {
                guard macroFeature.requestConfigurationImport(from: url) else { throw AppConfigurationError.unsupportedVersion }
                AppLogger.shared.write("CONFIGURATION IMPORT operation_id=\(operationID) phase=submitted result=awaiting_review")
                return
            } else {
                try model.importConfiguration(from: data)
            }
            AppLogger.shared.write("CONFIGURATION IMPORT operation_id=\(operationID) phase=completed result=stored")
            localization.select(settings.applicationLanguage)
            syncEntryPointVisibility()
            if settings.configurationImportNotice != nil {
                configurationStatus = ConfigurationStatus(
                    message: LocalizedMessage("configuration.import.partial"),
                    tier: .warning
                )
            } else {
                configurationStatus = ConfigurationStatus(
                    message: LocalizedMessage("configuration.import.success"),
                    tier: .tip
                )
            }
        } catch AppConfigurationError.unsupportedVersion {
            AppLogger.shared.write("CONFIGURATION IMPORT operation_id=\(operationID) phase=failed result=no_write reason=unsupported_format_or_platform")
            configurationStatus = ConfigurationStatus(
                message: LocalizedMessage("configuration.import.unsupported_version"),
                tier: .error
            )
        } catch AppConfigurationError.unsafeVoiceKeyChange {
            AppLogger.shared.write("CONFIGURATION IMPORT operation_id=\(operationID) phase=failed result=no_write reason=voice_busy")
            configurationStatus = ConfigurationStatus(
                message: LocalizedMessage("configuration.import.voice_key_busy"),
                tier: .error
            )
        } catch {
            AppLogger.shared.write("CONFIGURATION IMPORT operation_id=\(operationID) phase=failed result=not_completed reason=invalid_or_storage_failure")
            configurationStatus = ConfigurationStatus(
                message: LocalizedMessage("configuration.import.invalid_file"),
                tier: .error
            )
        }
    }

    private func routePendingButtonProfileImportIfNeeded() {
        guard let request = buttonProfileImportRequests.pendingRequest else { return }
        do {
            let destination = try ConfigurationImportDestination.detect(MacConfigurationBackup.read(request.url))
            let section: SettingsSection = destination == .buttonProfiles && macroFeature.isButtonProfilesVisible
                ? .buttonProfiles : .about
            let alreadyMounted = selectedSection == section
            selectedSection = section
            if alreadyMounted || !macroFeature.isFeatureVisible {
                consumePendingButtonProfileImportIfNeeded()
            }
        } catch {
            selectedSection = .about
            buttonProfileImportRequests.clear()
            configurationStatus = ConfigurationStatus(message: LocalizedMessage("configuration.import.invalid_file"),
                tier: .error)
            AppLogger.shared.write(
                "CONFIGURATION IMPORT phase=failed source=\(request.source) " +
                    "result=no_write reason=unreadable_or_unknown_type"
            )
        }
    }

    private func consumePendingButtonProfileImportIfNeeded() {
        guard let request = buttonProfileImportRequests.pendingRequest else { return }
        do {
            let destination = try ConfigurationImportDestination.detect(MacConfigurationBackup.read(request.url))
            buttonProfileImportRequests.clear()
            if destination == .settings {
                importConfiguration(from: request.url, source: request.source)
            } else if macroFeature.requestButtonProfileImport(from: request.url) {
                AppLogger.shared.write(
                    "BUTTON_PROFILE_IMPORT phase=started result=accepted " +
                        "source=\(request.source) " +
                        "operation_id=button_profile_import_\(request.operationID)"
                )
            } else {
                configurationStatus = ConfigurationStatus(message: LocalizedMessage("configuration.import.feature_unavailable"),
                    tier: .error)
                AppLogger.shared.write(
                    "BUTTON_PROFILE_IMPORT phase=completed result=rejected " +
                        "source=\(request.source) reason=feature_unavailable " +
                        "operation_id=button_profile_import_\(request.operationID)"
                )
            }
        } catch {
            buttonProfileImportRequests.clear()
            configurationStatus = ConfigurationStatus(message: LocalizedMessage("configuration.import.invalid_file"),
                tier: .error)
            AppLogger.shared.write(
                "CONFIGURATION IMPORT phase=failed source=\(request.source) " +
                    "result=no_write reason=unreadable_or_unknown_type"
            )
        }
    }

    private func permissionRow(
        symbol: String,
        title: String,
        detail: String,
        state: PermissionVisualState,
        actionTitle: String,
        secondaryActionTitle: String? = nil,
        secondaryAction: (() -> Void)? = nil,
        action: @escaping () -> Void
    ) -> some View {
        HStack(spacing: 12) {
            SettingsRowHeader(systemName: symbol, spacing: 12, detailSpacing: 3, title: {
                Text(title)
                    .font(.subheadline.weight(.semibold))
            }, detail: {
                Text(detail)
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            })

            Spacer(minLength: 16)
            HStack(spacing: 7) {
                Circle()
                    .fill(state.tint)
                    .frame(width: 8, height: 8)
                Text(state.title(using: localization))
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(.secondary)
            }
            .frame(width: 78, alignment: .leading)
            HStack(spacing: 7) {
                Button(actionTitle, action: action)
                    .compatibilityButtonStyle(.standard)
                    .frame(minWidth: 126)
                if let secondaryActionTitle, let secondaryAction {
                    Button(secondaryActionTitle, action: secondaryAction)
                        .compatibilityButtonStyle(.standard)
                        .frame(minWidth: 126)
                }
            }
        }
        .padding(.vertical, 8)
    }

    private func openSettingsURL(_ string: String) {
        guard let url = URL(string: string) else { return }
        NSWorkspace.shared.open(url)
    }

    private func performPermissionAction(
        _ action: SettingsPermissionAction,
        requestPermission: () -> Void
    ) {
        SettingsPageBehavior.perform(
            action,
            requestPermission: requestPermission,
            openSystemSettings: openSettingsURL
        )
    }

    private func copySettingsDiagnosticSummary() {
        let snapshot = SettingsDiagnosticSnapshot(
            appVersion: currentVersion,
            bluetoothGranted: bluetoothPermissionState == .granted,
            inputMonitoringGranted: inputMonitoringGranted,
            accessibilityGranted: accessibilityGranted,
            runtimeLogAvailable: FileManager.default.fileExists(atPath: AppLogger.shared.logURL.path),
            remoteSessionError: model.lastRemoteSessionError
        )
        SettingsPageBehavior.copyDiagnosticSummary(
            snapshot,
            writeToPasteboard: { summary in
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(summary, forType: .string)
            },
            writeAuditLog: AppLogger.shared.write
        )
    }

    private var connectionBadge: String {
        localization.text(model.isConnected ? "common.status.connected" : "common.status.connecting")
    }

    private var webRemoteStatusText: String {
        switch model.webRemoteState {
        case .disabled:
            return localization.text("connection.web.disabled")
        case .unavailable:
            return localization.text("connection.web.unavailable")
        case .connecting:
            return localization.text("connection.web.connecting")
        case .waitingForPhone:
            return localization.text("connection.web.waiting_scan")
        case .membershipRequired:
            // 权益已经放开、只差建一次会话时，不要再写「此连接需要 Plus 会员」——
            // 刚开完会员的人会以为没生效，而且旁边的按钮已经变成「连接」。
            return localization.text(
                membershipFeature.canStartCompanionConnection
                    ? "connection.web.disabled"
                    : "connection.web.plus_required_title"
            )
        case .plusRequired:
            return localization.text("connection.web.plus_required_title")
        case .awaitingApproval:
            return localization.text("connection.web.waiting_approval")
        case .connected:
            return localization.text("connection.web.connected")
        case .failed:
            return localization.text("connection.web.failed")
        }
    }

    private var webRemoteStatusTint: Color {
        switch model.webRemoteState {
        case .connected:
            return .green
        case .failed, .unavailable, .plusRequired:
            return .orange
        case .membershipRequired:
            // 权益可用时这只是「还没建会话」，不是错误，别涂成橙色。
            return membershipFeature.canStartCompanionConnection ? .secondary : .orange
        default:
            return .secondary
        }
    }

    private func requestWebRemoteSession() {
        openWebRemoteSession()
    }

    private func openWebRemoteSession() {
        if !model.webRemoteState.isEnabled {
            model.enableWebRemoteConnection()
        }
        guard model.webRemoteState.isEnabled else { return }
        isWebRemoteSessionPresented = true
    }

    private var connectionTint: Color {
        model.isConnected ? .green : .orange
    }

    private var voiceTriggerBadge: String {
        localization.text(model.isVoiceTriggerEnabled ? "common.status.enabled" : "common.status.preparing")
    }

    private var bluetoothPermissionState: PermissionVisualState {
        bluetoothAuthorization == .allowedAlways ? .granted : .pending
    }

    private func refreshPermissionStates() {
        bluetoothAuthorization = CBManager.authorization
        inputMonitoringGranted = HIDRemoteMonitor.isInputMonitoringGranted
        accessibilityGranted = KeyboardInjector.isAccessibilityTrusted
        refreshAutomationPermission()
    }

    private func refreshAutomationPermission() {
        SystemAppearanceController.fetchAutomationStatus { status in
            automationPermission = status
            if status == .granted {
                clearAutomationDeniedNotice()
            }
        }
    }

    private func requestAutomationPermission() {
        model.requestSystemAppearanceAuthorization { outcome in
            switch SettingsPageBehavior.automationAuthorizationResult(for: outcome) {
            case .granted:
                automationPermission = .granted
                clearAutomationDeniedNotice()
            case .denied:
                automationPermission = .denied
                presentAutomationPermissionDenied()
            case .refresh:
                refreshAutomationPermission()
            }
        }
    }

    private func presentAutomationPermissionDenied() {
        openSettingsURL(SystemAppearanceController.automationSettingsURL)
        let notice = Notice(
            tier: .error,
            title: localization.text("action_feedback.failure.automation_permission_denied.context"),
            text: localization.text("permission.automation.denied_notice"),
            dismissal: .manual,
            position: .bottom
        )
        automationDeniedNoticeID = notice.id
        NoticeCenter.shared.show(notice)
    }

    private func clearAutomationDeniedNotice() {
        guard let noticeID = automationDeniedNoticeID else { return }
        NoticeCenter.shared.dismiss(noticeID)
        automationDeniedNoticeID = nil
    }

    private func setCustomMappingEnabled(_ enabled: Bool) {
        refreshPermissionStates()
        settings.customMappingEnabled = enabled
        guard MappingPermissionPolicy.requiresPrompt(
            enabled: enabled,
            inputMonitoringGranted: inputMonitoringGranted,
            accessibilityGranted: accessibilityGranted
        ) else {
            isWaitingForMappingPermissions = false
            model.applyHIDSettings()
            return
        }
        isMappingPermissionAlertPresented = true
    }

    private func resumeCustomMappingIfPermissionsGranted() {
        guard
            isWaitingForMappingPermissions,
            inputMonitoringGranted,
            accessibilityGranted
        else { return }
        isWaitingForMappingPermissions = false
        model.applyHIDSettings()
    }
}

enum UsageStatisticsPresentation {
    static func wholeSeconds(_ duration: TimeInterval) -> Int {
        guard !duration.isNaN, duration > 0 else { return 0 }
        guard duration.isFinite else { return .max }
        let roundedDuration = duration.rounded()
        guard roundedDuration < Double(Int.max) else { return .max }
        return Int(roundedDuration)
    }

    static func apportionedWholeSeconds(
        _ durations: [TimeInterval],
        totalDuration: TimeInterval
    ) -> [Int] {
        guard !durations.isEmpty else { return [] }
        let sanitizedDurations = durations.map { duration in
            duration.isFinite ? max(0, duration) : 0
        }
        var result = sanitizedDurations.map(flooredWholeSeconds)
        let targetTotal = wholeSeconds(totalDuration)
        let currentTotal = result.reduce(0) { partialResult, value in
            let (sum, overflow) = partialResult.addingReportingOverflow(value)
            return overflow ? .max : sum
        }
        let secondsToDistribute = min(
            result.count,
            max(0, targetTotal - currentTotal)
        )
        let indicesByRemainder = sanitizedDurations.indices.sorted { lhs, rhs in
            let lhsRemainder = sanitizedDurations[lhs] - sanitizedDurations[lhs].rounded(.down)
            let rhsRemainder = sanitizedDurations[rhs] - sanitizedDurations[rhs].rounded(.down)
            if lhsRemainder == rhsRemainder { return lhs < rhs }
            return lhsRemainder > rhsRemainder
        }
        for index in indicesByRemainder.prefix(secondsToDistribute) {
            result[index] += 1
        }
        return result
    }

    private static func flooredWholeSeconds(_ duration: TimeInterval) -> Int {
        guard duration > 0 else { return 0 }
        let roundedDuration = duration.rounded(.down)
        guard roundedDuration < Double(Int.max) else { return .max }
        return Int(roundedDuration)
    }
}

private final class WindowDragNSView: NSView {
    override func mouseDown(with event: NSEvent) {
        window?.performDrag(with: event)
    }
}

private struct WindowDragArea: NSViewRepresentable {
    func makeNSView(context: Context) -> WindowDragNSView {
        WindowDragNSView()
    }

    func updateNSView(_ nsView: WindowDragNSView, context: Context) {}
}

struct ShortcutCaptureView: NSViewRepresentable {
    let allowsModifierChord: Bool
    let onCapture: (CustomKeyboardShortcut) -> Void
    let onFailure: (ShortcutCaptureStartFailure) -> Void

    init(
        allowsModifierChord: Bool = false,
        onCapture: @escaping (CustomKeyboardShortcut) -> Void,
        onFailure: @escaping (ShortcutCaptureStartFailure) -> Void
    ) {
        self.allowsModifierChord = allowsModifierChord
        self.onCapture = onCapture
        self.onFailure = onFailure
    }

    func makeCoordinator() -> Coordinator {
        Coordinator(
            allowsModifierChord: allowsModifierChord,
            onCapture: onCapture,
            onFailure: onFailure
        )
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
        let allowsModifierChord: Bool
        var onCapture: (CustomKeyboardShortcut) -> Void
        var onFailure: (ShortcutCaptureStartFailure) -> Void
        private var monitor: ShortcutCaptureMonitor?

        init(
            allowsModifierChord: Bool,
            onCapture: @escaping (CustomKeyboardShortcut) -> Void,
            onFailure: @escaping (ShortcutCaptureStartFailure) -> Void
        ) {
            self.allowsModifierChord = allowsModifierChord
            self.onCapture = onCapture
            self.onFailure = onFailure
        }

        func startMonitoring() {
            guard monitor == nil else { return }
            let capture = onCapture
            let monitor = ShortcutCaptureMonitor(
                onCapture: capture,
                allowsModifierChord: allowsModifierChord
            )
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

enum CompatibilityButtonStyle {
    case standard
    case prominent
}

private enum SettingsVisualRenderingPolicy {
    static let isScreenshotHarness = ProcessInfo.processInfo.environment[
        "REMOTE_MIC_SETTINGS_SCREENSHOT_DIR"
    ] != nil

    static var usesNativeGlass: Bool { !isScreenshotHarness }
}

private struct CompatibilityGlassContainer<Content: View>: View {
    let spacing: CGFloat
    private let content: Content

    init(spacing: CGFloat, @ViewBuilder content: () -> Content) {
        self.spacing = spacing
        self.content = content()
    }

    @ViewBuilder
    var body: some View {
        if #available(macOS 26.0, *), SettingsVisualRenderingPolicy.usesNativeGlass {
            GlassEffectContainer(spacing: spacing) {
                content
            }
        } else {
            content
        }
    }
}

struct CompatibilityButtonStyleModifier: ViewModifier {
    let style: CompatibilityButtonStyle

    @ViewBuilder
    func body(content: Content) -> some View {
        if #available(macOS 26.0, *), SettingsVisualRenderingPolicy.usesNativeGlass {
            switch style {
            case .standard:
                content.buttonStyle(.glass)
            case .prominent:
                content.buttonStyle(.glassProminent)
            }
        } else {
            switch style {
            case .standard:
                content.buttonStyle(.bordered)
            case .prominent:
                content.buttonStyle(.borderedProminent)
            }
        }
    }
}

private struct CompatibilityScrollEdgeEffectModifier: ViewModifier {
    @ViewBuilder
    func body(content: Content) -> some View {
        if #available(macOS 26.0, *), SettingsVisualRenderingPolicy.usesNativeGlass {
            content.scrollEdgeEffectStyle(.soft, for: .top)
        } else {
            content
        }
    }
}

struct CompatibilityFocusEffectDisabledModifier: ViewModifier {
    @ViewBuilder
    func body(content: Content) -> some View {
        if #available(macOS 14.0, *) {
            content.focusEffectDisabled()
        } else {
            content
        }
    }
}

private struct CompatibilityRoundedButtonBorderShapeModifier: ViewModifier {
    let radius: CGFloat

    @ViewBuilder
    func body(content: Content) -> some View {
        if #available(macOS 14.0, *) {
            content.buttonBorderShape(.roundedRectangle(radius: radius))
        } else {
            content
        }
    }
}

private struct CompatibilityTintedGlassModifier<GlassShape: Shape>: ViewModifier {
    let tint: Color
    let shape: GlassShape
    let interactive: Bool

    @ViewBuilder
    func body(content: Content) -> some View {
        if #available(macOS 26.0, *), SettingsVisualRenderingPolicy.usesNativeGlass {
            if interactive {
                content.glassEffect(.clear.tint(tint).interactive(), in: shape)
            } else {
                content.glassEffect(.clear.tint(tint), in: shape)
            }
        } else {
            content
                .background(tint, in: shape)
                .overlay(
                    shape.stroke(
                        Color(nsColor: .separatorColor).opacity(0.45),
                        lineWidth: 1
                    )
                )
        }
    }
}

extension View {
    func compatibilityButtonStyle(_ style: CompatibilityButtonStyle) -> some View {
        modifier(CompatibilityButtonStyleModifier(style: style))
    }
}

private extension View {
    func compatibilityScrollEdgeEffect() -> some View {
        modifier(CompatibilityScrollEdgeEffectModifier())
    }

    func compatibilityFocusEffectDisabled() -> some View {
        modifier(CompatibilityFocusEffectDisabledModifier())
    }

    func compatibilityRoundedButtonBorderShape(radius: CGFloat) -> some View {
        modifier(CompatibilityRoundedButtonBorderShapeModifier(radius: radius))
    }

    func compatibilityTintedGlass<GlassShape: Shape>(
        tint: Color,
        in shape: GlassShape,
        interactive: Bool = false
    ) -> some View {
        modifier(
            CompatibilityTintedGlassModifier(
                tint: tint,
                shape: shape,
                interactive: interactive
            )
        )
    }
}

private struct PageHeader: View {
    let title: String

    var body: some View {
        Text(title)
            // 设置窗口页头标题的唯一字号，见产品界面规范「Mac 设置窗口页头」。
            .font(.system(size: 24, weight: .semibold))
    }
}

struct GlassPanel<Content: View>: View {
    private let content: Content

    init(@ViewBuilder content: () -> Content) {
        self.content = content()
    }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 20, style: .continuous)
        if #available(macOS 26.0, *), SettingsVisualRenderingPolicy.usesNativeGlass {
            content
                .padding(16)
                .glassEffect(.regular, in: shape)
        } else if SettingsVisualRenderingPolicy.isScreenshotHarness {
            content
                .padding(16)
                .background(Color(nsColor: .controlBackgroundColor), in: shape)
                .overlay(
                    shape.stroke(
                        Color(nsColor: .separatorColor).opacity(0.45),
                        lineWidth: 1
                    )
                )
        } else {
            content
                .padding(16)
                .background(.regularMaterial, in: shape)
                .overlay(
                    shape.stroke(
                        Color(nsColor: .separatorColor).opacity(0.45),
                        lineWidth: 1
                    )
                )
        }
    }
}

private struct ProfilePanel<Content: View>: View {
    @ViewBuilder let content: Content

    var body: some View {
        content
            .padding(16)
            .background(Color.primary.opacity(0.045), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .stroke(Color.secondary.opacity(0.18))
            }
    }
}

private struct ShareCard: View {
    @EnvironmentObject private var localization: LocalizationStore
    let url: URL
    @State private var copySucceeded: Bool?

    var body: some View {
        HStack(alignment: .center, spacing: 20) {
            QRCodeImageFrame(
                image: AppShareQRCode.image(for: url),
                size: 144,
                padding: 8,
                cornerRadius: 12,
                kind: .websiteShare
            )

            VStack(alignment: .leading, spacing: 10) {
                QRCodeBadge(kind: .websiteShare)
                Text(verbatim: localization.text("share.card.title"))
                    .font(.system(size: 15, weight: .semibold))
                Text(verbatim: localization.text("share.card.description"))
                    .font(.system(size: 13))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                Text(url.absoluteString)
                    .font(.system(size: 12, design: .monospaced))
                    .foregroundStyle(.secondary)
                    .textSelection(.enabled)
                    .lineLimit(2)
                Button {
                    copySucceeded = AppShareClipboard.copyToGeneralPasteboard(url)
                } label: {
                    Label(localization.text("share.copy_action"), systemImage: "doc.on.doc")
                }
                .buttonStyle(.borderedProminent)
                .accessibilityHint(Text(verbatim: localization.text("share.copy.accessibility_hint")))

                if let copySucceeded {
                    Label(
                        localization.text(copySucceeded ? "share.copy_succeeded" : "share.copy_failed"),
                        systemImage: copySucceeded
                            ? "checkmark.circle.fill"
                            : "exclamationmark.triangle.fill"
                    )
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(copySucceeded ? Color.green : Color.red)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

private struct StatisticsRankingEntry: Identifiable {
    let title: String
    let count: UInt64

    var id: String { "\(title)-\(count)" }
}

struct StatisticsCalendarDay: Identifiable {
    let date: Date?
    let buttonPressCount: UInt64
    let voiceDuration: TimeInterval
    let reflectionCount: Int

    static func recentDays(
        settings: AppSettings,
        endingAt date: Date = Date(),
        calendar: Calendar,
        records: [TranscriptRecord] = [],
        assets: [RecordingAssetManifest] = []
    ) -> [StatisticsCalendarDay] {
        // Use the same saved date keys and session deduplication as Reflections.
        let transcriptSessions = Set(records.map(\.sessionID))
        let entries = records.map(TranscriptHistoryEntry.transcript)
            + assets.filter { !transcriptSessions.contains($0.sessionID) }
                .map(TranscriptHistoryEntry.recording)
        let counts = Dictionary(grouping: entries, by: \.localDateKey).mapValues(\.count)
        // Keep the heatmap to the latest 26 weeks so each day remains readable.
        let buckets = settings.dailyUsageStatistics(endingAt: date, days: 26 * 7, calendar: calendar)
        return FormatterCache.withDateFormatter(
            key: "day-key|\(calendar.identifier)|\(calendar.timeZone.identifier)|\(calendar.locale?.identifier ?? "")",
            configure: { formatter in
                formatter.calendar = calendar
                formatter.timeZone = calendar.timeZone
                formatter.locale = Locale(identifier: "en_US_POSIX")
                formatter.dateFormat = "yyyy-MM-dd"
            }
        ) { formatter in
            buckets.map {
                StatisticsCalendarDay(
                    date: $0.startDate,
                    buttonPressCount: $0.statistics.buttonPressCount,
                    voiceDuration: $0.statistics.voiceDuration,
                    reflectionCount: counts[formatter.string(from: $0.startDate), default: 0]
                )
            }
        }
    }

    static func weekdaySymbols(firstDate: Date?, calendar: Calendar, locale: Locale) -> [String] {
        let symbols = FormatterCache.withDateFormatter(
            key: "weekday-symbols|\(locale.identifier)|\(calendar.identifier)|\(calendar.timeZone.identifier)",
            configure: { formatter in
                formatter.locale = locale
                formatter.calendar = calendar
                formatter.timeZone = calendar.timeZone
            }
        ) { formatter in
            formatter.shortWeekdaySymbols ?? []
        }
        guard let firstDate, symbols.count == 7 else { return symbols }
        let firstWeekday = calendar.component(.weekday, from: firstDate) - 1
        return (0..<7).map { symbols[(firstWeekday + $0) % 7] }
    }

    var id: String {
        date.map { String($0.timeIntervalSinceReferenceDate) } ?? UUID().uuidString
    }

    var intensity: Double {
        let buttonIntensity = min(Double(buttonPressCount) / 40, 1)
        let voiceIntensity = min(max(voiceDuration, 0) / 300, 1)
        return min(1, max(buttonIntensity, voiceIntensity))
    }
}

private struct ProfileMetricCard: View {
    let systemImage: String
    let title: String
    let value: String
    let unit: String?
    let tint: Color

    init(metric: ProfileMetric) {
        systemImage = metric.systemImage
        title = metric.title
        value = metric.value
        unit = metric.unit
        tint = .accentColor
    }

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: systemImage)
                .font(.system(size: 20, weight: .semibold))
                .foregroundStyle(tint)
                .frame(width: 42, height: 42)
                .background(tint.opacity(0.10), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            VStack(alignment: .leading, spacing: 4) {
                Text(title)
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                HStack(alignment: .firstTextBaseline, spacing: 5) {
                    Text(value)
                        .font(.system(size: 22, weight: .semibold, design: .rounded))
                        .monospacedDigit()
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                        .allowsTightening(true)
                    if let unit, !unit.isEmpty {
                        Text(unit)
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(tint)
                    }
                }
            }
            Spacer(minLength: 0)
        }
        .padding(12)
        .frame(maxWidth: .infinity, minHeight: 88, alignment: .leading)
        .background(Color.primary.opacity(0.045), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .stroke(Color.secondary.opacity(0.18))
        }
    }
}

private struct ProfileMetric: Identifiable {
    let id: String
    let systemImage: String
    let title: String
    let value: String
    let unit: String?
}

struct StatisticsHeatmapMetrics {
    static let spacing: CGFloat = 3
    static let weekdayLabelWidth: CGFloat = 30
    let cellSize: CGFloat
    let gridWidth: CGFloat
    let height: CGFloat

    init(width: CGFloat, columns: Int) {
        let columnCount = max(1, columns)
        let gaps = CGFloat(columnCount - 1) * Self.spacing
        let availableWidth = max(0, width - Self.weekdayLabelWidth - 8 - 6)
        cellSize = max(14, min(28, (availableWidth - gaps) / CGFloat(columnCount)))
        gridWidth = CGFloat(columnCount) * cellSize + gaps
        height = 18 + 8 + 7 * cellSize + 6 * Self.spacing
    }
}

private struct StatisticsHeatmapLayout: Layout {
    let columns: Int

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? 500
        return CGSize(width: width, height: StatisticsHeatmapMetrics(width: width, columns: columns).height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        subviews.first?.place(at: bounds.origin, anchor: .topLeading,
                             proposal: ProposedViewSize(bounds.size))
    }
}

private struct StatisticsHeatmap: View {
    let days: [StatisticsCalendarDay]
    @Binding var selectedDate: Date?
    @ObservedObject var localization: LocalizationStore

    private let cellSpacing = StatisticsHeatmapMetrics.spacing
    private let weekdayLabelWidth = StatisticsHeatmapMetrics.weekdayLabelWidth

    private var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Asia/Shanghai") ?? .current
        calendar.locale = localization.locale
        return calendar
    }

    private var monthMarkers: [(column: Int, label: String)] {
        let locale = localization.locale
        let calendar = calendar
        return FormatterCache.withDateFormatter(
            key: "template:MMM|\(locale.identifier)|\(calendar.identifier)|\(calendar.timeZone.identifier)",
            configure: { formatter in
                formatter.locale = locale
                formatter.calendar = calendar
                formatter.timeZone = calendar.timeZone
                formatter.setLocalizedDateFormatFromTemplate("MMM")
            }
        ) { formatter in
            var markers: [(column: Int, label: String)] = []
            var seen = Set<String>()
            var nextAvailableColumn = 0
            for column in 0..<max(1, days.count / 7) {
                let columnDays = days.dropFirst(column * 7).prefix(7)
                guard let date = columnDays.compactMap(\.date).first else { continue }
                let key = formatter.string(from: date)
                guard seen.insert(key).inserted else { continue }
                let displayColumn = max(column, nextAvailableColumn)
                markers.append((displayColumn, key))
                nextAvailableColumn = displayColumn + 2
            }
            return markers
        }
    }

    private var weekdayLabels: [String] {
        return StatisticsCalendarDay.weekdaySymbols(
            firstDate: days.first?.date, calendar: calendar, locale: localization.locale
        )
    }

    var body: some View {
        StatisticsHeatmapLayout(columns: max(1, days.count / 7)) {
            GeometryReader { proxy in
                let columnCount = max(1, days.count / 7)
                let metrics = StatisticsHeatmapMetrics(width: proxy.size.width, columns: columnCount)
                let cellSize = metrics.cellSize

                HStack(alignment: .top, spacing: 8) {
                    // Keep weekday labels visible when earlier columns scroll offscreen.
                    VStack(alignment: .leading, spacing: cellSpacing) {
                        ForEach(Array(weekdayLabels.enumerated()), id: \.offset) { _, label in
                            Text(label)
                                .font(.system(size: 12))
                                .foregroundStyle(.secondary)
                                .frame(width: weekdayLabelWidth, height: cellSize, alignment: .leading)
                        }
                    }
                    .padding(.top, 26)

                    ScrollViewReader { scrollProxy in
                        ScrollView(.horizontal, showsIndicators: false) {
                            VStack(alignment: .leading, spacing: 8) {
                                ZStack(alignment: .topLeading) {
                                    ForEach(Array(monthMarkers.enumerated()), id: \.offset) { _, marker in
                                        Text(marker.label)
                                            .font(.system(size: 12))
                                            .foregroundStyle(.secondary)
                                            .lineLimit(1)
                                            .fixedSize(horizontal: true, vertical: false)
                                            .frame(width: 36, alignment: .leading)
                                            .offset(x: min(
                                                CGFloat(marker.column) * (cellSize + cellSpacing),
                                                metrics.gridWidth - 36
                                            ))
                                    }
                                }
                                .frame(width: metrics.gridWidth, height: 18, alignment: .leading)

                                VStack(alignment: .leading, spacing: cellSpacing) {
                                    ForEach(0..<7, id: \.self) { row in
                                        HStack(spacing: cellSpacing) {
                                            ForEach(0..<columnCount, id: \.self) { column in
                                                let index = column * 7 + row
                                                let day = days[index]
                                                Button {
                                                    guard let date = day.date else { return }
                                                    selectedDate = date
                                                } label: {
                                                    RoundedRectangle(cornerRadius: 2, style: .continuous)
                                                        .fill(fillColor(for: day))
                                                        .overlay {
                                                            if let date = day.date,
                                                               calendar.isDateInToday(date) {
                                                                RoundedRectangle(cornerRadius: 2, style: .continuous)
                                                                    .stroke(Color.accentColor, lineWidth: 1)
                                                            }
                                                        }
                                                        .frame(width: cellSize, height: cellSize)
                                                }
                                                .buttonStyle(.plain)
                                                .help(summary(for: day))
                                                .accessibilityLabel(summary(for: day))
                                            }
                                        }
                                    }
                                }
                            }
                            .padding(.trailing, 6)
                            .id("calendar-trailing")
                        }
                        .onAppear {
                            scrollProxy.scrollTo("calendar-trailing", anchor: .trailing)
                        }
                        .onChange(of: proxy.size.width) { _ in
                            scrollProxy.scrollTo("calendar-trailing", anchor: .trailing)
                        }
                        .onChange(of: days.last?.id) { _ in
                            scrollProxy.scrollTo("calendar-trailing", anchor: .trailing)
                        }
                    }
                }
            }
        }
    }

    private func summary(for day: StatisticsCalendarDay) -> String {
        guard let date = day.date else { return "" }
        let seconds = UsageStatisticsPresentation.wholeSeconds(day.voiceDuration)
        let duration = String(format: "%d:%02d:%02d", seconds / 3600, (seconds / 60) % 60, seconds % 60)
        return String(
            format: localization.text("statistics.calendar.summary"),
            dateText(date), String(day.reflectionCount), String(day.buttonPressCount), duration
        )
    }

    private func fillColor(for day: StatisticsCalendarDay) -> Color {
        guard day.date != nil else { return .clear }
        if day.intensity == 0 { return Color(nsColor: .separatorColor).opacity(0.28) }
        return Color.accentColor.opacity(0.22 + day.intensity * 0.78)
    }

    private func dateText(_ date: Date) -> String {
        let locale = localization.locale
        let calendar = calendar
        return FormatterCache.dateString(
            from: date,
            key: "style:medium|\(locale.identifier)|\(calendar.identifier)|\(calendar.timeZone.identifier)",
            configure: { formatter in
                formatter.locale = locale
                formatter.calendar = calendar
                formatter.timeZone = calendar.timeZone
                formatter.dateStyle = .medium
            }
        )
    }
}

private struct UsageStatisticCard: View {
    let systemImage: String
    let title: String
    let value: String
    let tint: Color

    var body: some View {
        HStack(spacing: 13) {
            Image(systemName: systemImage)
                .font(.system(size: 22, weight: .semibold))
                .foregroundStyle(tint)
                .frame(width: 44, height: 44)
                .compatibilityTintedGlass(tint: tint.opacity(0.14), in: Circle())

            VStack(alignment: .leading, spacing: 3) {
                Text(title)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Text(value)
                    .font(.system(size: 21, weight: .semibold, design: .rounded))
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
            }

            Spacer(minLength: 8)
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .compatibilityTintedGlass(
            tint: tint.opacity(0.08),
            in: RoundedRectangle(cornerRadius: 16, style: .continuous)
        )
    }
}

private struct UsageChartPoint: Identifiable {
    let date: Date
    let label: String
    let buttonPressCount: Double
    let buttonPressCountLabel: String
    let voiceDuration: Double
    let voiceDurationLabel: String

    var id: Date { date }
}

private enum UsageChartMetric {
    case buttonPressCount
    case voiceDuration

    func value(for point: UsageChartPoint) -> Double {
        switch self {
        case .buttonPressCount: return point.buttonPressCount
        case .voiceDuration: return point.voiceDuration
        }
    }

    func label(for point: UsageChartPoint) -> String {
        switch self {
        case .buttonPressCount: return point.buttonPressCountLabel
        case .voiceDuration: return point.voiceDurationLabel
        }
    }
}

private struct UsageBarChart: View {
    let title: String
    let subtitle: String
    let systemImage: String
    let points: [UsageChartPoint]
    let metric: UsageChartMetric
    let tint: Color

    private var maximumValue: Double {
        max(1, points.map { metric.value(for: $0) }.max() ?? 0) * 1.25
    }

    var body: some View {
        GlassPanel {
            VStack(alignment: .leading, spacing: 16) {
                HStack(spacing: 10) {
                    Image(systemName: systemImage)
                        .font(.headline)
                        .foregroundStyle(tint)
                        .frame(width: 32, height: 32)
                        .compatibilityTintedGlass(tint: tint.opacity(0.14), in: Circle())
                    VStack(alignment: .leading, spacing: 2) {
                        Text(title)
                            .font(.headline)
                        Text(subtitle)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }

                Chart(points) { point in
                    BarMark(
                        x: .value(subtitle, point.label),
                        y: .value(title, metric.value(for: point))
                    )
                    .foregroundStyle(tint.gradient)
                    .cornerRadius(5)
                    .annotation(position: .top, spacing: 4) {
                        Text(metric.label(for: point))
                            .font(.caption2.weight(.medium))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                }
                .chartYScale(domain: 0...maximumValue)
                .chartYAxis(.hidden)
                .frame(height: 250)
            }
        }
        .frame(maxWidth: .infinity, alignment: .top)
    }
}

@MainActor
private enum ConfigurationFilePanel {
    static func exportURL(title: String, prompt: String, includesPortableConfiguration: Bool) -> URL? {
        let panel = NSSavePanel()
        panel.title = title
        panel.prompt = prompt
        if includesPortableConfiguration {
            panel.allowedFileTypes = ["sayall"]
            panel.nameFieldStringValue = "sayall-configurations.sayall"
        } else {
            panel.allowedContentTypes = [.json]
            panel.nameFieldStringValue = "Remote-Mic-Settings.json"
        }
        panel.canCreateDirectories = true
        return panel.runModal() == .OK ? panel.url : nil
    }

    static func importURL(title: String, prompt: String, includesPortableConfiguration: Bool) -> URL? {
        let panel = NSOpenPanel()
        panel.title = title
        panel.prompt = prompt
        panel.allowedFileTypes = ["sayall", "json"]
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        return panel.runModal() == .OK ? panel.url : nil
    }
}

private struct StatusPill: View {
    let text: String
    let tint: Color

    var body: some View {
        Text(text)
            .font(.system(size: 12, weight: .semibold))
            .foregroundStyle(tint)
            .padding(.horizontal, 9)
            .padding(.vertical, 5)
            .compatibilityTintedGlass(tint: tint.opacity(0.14), in: Capsule())
    }
}

private struct DeviceStatusStep: View {
    let symbol: String
    let title: String
    let detail: String
    let badge: String
    let tint: Color

    var body: some View {
        HStack(alignment: .top, spacing: 9) {
            Image(systemName: symbol)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(tint)
                .frame(width: 28, height: 28)
                .compatibilityTintedGlass(tint: tint.opacity(0.14), in: Circle())
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(title)
                        .font(.caption.weight(.semibold))
                    Spacer(minLength: 4)
                    StatusPill(text: badge, tint: tint)
                }
                Text(detail)
                    .font(.system(size: 10))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

/// 按型号目录给出的资源名加载真机图。资源名来自 `VoiceRemoteCatalog`，不在这里硬编码。
private struct RemoteCatalogPhoto: View {
    @EnvironmentObject private var localization: LocalizationStore
    let resourceName: String

    var body: some View {
        Group {
            if let photo = BundledImageCache.image(
                in: .main,
                resource: resourceName,
                withExtension: "png"
            ) {
                Image(nsImage: photo)
                    .resizable()
                    .aspectRatio(contentMode: .fill)
            } else {
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .fill(.quaternary)
                    .overlay {
                        Text(verbatim: localization.text("remote.photo.missing"))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
            }
        }
    }
}

/// 型号目录里没有这个型号时的占位。
///
/// 关键：这里**不显示任何真机图**。App 内置每款遥控器的真机图与按键页，给未识别设备套上
/// 别款的图，界面就等于声称一台从未验证过的设备「已连接、能用」。
private struct UnrecognizedRemotePhoto: View {
    @EnvironmentObject private var localization: LocalizationStore

    var body: some View {
        RoundedRectangle(cornerRadius: 14, style: .continuous)
            .fill(.quaternary)
            .overlay {
                VStack(spacing: 6) {
                    Image(systemName: "questionmark.circle")
                        .font(.title3)
                        .foregroundStyle(.secondary)
                    Text(verbatim: localization.text("remote.device.model.unrecognized"))
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                }
                .padding(8)
            }
    }
}

/// Turns the storage keys and application names in a `ConfigurationImportReport` into the
/// warning the button mapping page shows. Storage keys are an implementation detail, so they
/// are collapsed onto the settings a user recognizes; an unrecognized key still surfaces under
/// a generic item so a future importable key cannot be dropped silently — silence about dropped
/// entries is the exact defect this notice exists to close.
enum ConfigurationImportNoticeText {
    static let titleKey = "settings.import_notice.title"
    static let rejectedKey = "settings.import_notice.rejected"
    static let missingApplicationKey = "settings.import_notice.missing_app"
    static let nextStepKey = "settings.import_notice.next_step"
    static let separatorKey = "settings.import_notice.separator"
    static let buttonMappingItemKey = "settings.import_notice.item.button_mapping"
    static let customApplicationItemKey = "settings.import_notice.item.custom_application"
    static let audioDeviceItemKey = "settings.import_notice.item.audio_device"
    static let otherItemKey = "settings.import_notice.item.other"

    /// Fixed display order, so the sentence reads the same no matter which order the import
    /// happened to reject entries in.
    private static let itemKeyOrder = [
        buttonMappingItemKey,
        customApplicationItemKey,
        audioDeviceItemKey,
        otherItemKey,
    ]

    private static let itemKeysByStorageKey: [String: String] = [
        "buttonBindings": buttonMappingItemKey,
        "buttonShortcuts": buttonMappingItemKey,
        "buttonApplicationProfileIDs": buttonMappingItemKey,
        "secondaryButtonBindings": buttonMappingItemKey,
        "buttonRapidPressEnabled": buttonMappingItemKey,
        "continuousRecordingPowerBindingBackup": buttonMappingItemKey,
        "customApplicationProfiles": customApplicationItemKey,
        "selectedAudioDeviceUID": audioDeviceItemKey,
    ]

    /// Deduplicated, order-stable localization keys naming what was skipped.
    static func affectedItemKeys(for storageKeys: [String]) -> [String] {
        let matched = Set(storageKeys.map { itemKeysByStorageKey[$0] ?? otherItemKey })
        return itemKeyOrder.filter(matched.contains)
    }

    static func rejectedSummary(
        for storageKeys: [String],
        localize: (String) -> String
    ) -> String? {
        let itemKeys = affectedItemKeys(for: storageKeys)
        guard !itemKeys.isEmpty else { return nil }
        let list = itemKeys.map(localize).joined(separator: localize(separatorKey))
        return String(format: localize(rejectedKey), list)
    }

    /// Names come from the imported file, so they are only ever displayed, never resolved.
    static func missingApplicationSummary(
        for applicationNames: [String],
        localize: (String) -> String
    ) -> String? {
        guard !applicationNames.isEmpty else { return nil }
        return String(
            format: localize(missingApplicationKey),
            applicationNames.joined(separator: localize(separatorKey))
        )
    }
}

/// Turns the storage keys published by `AppSettings.corruptedSettingKeys` into the warning the
/// button mapping page shows. Storage keys are an implementation detail, so they are collapsed
/// onto the settings a user recognizes. An unrecognized key still surfaces under a generic item
/// so that adding a decoded key later cannot silently drop the warning again.
enum CorruptedSettingsNotice {
    static let titleKey = "settings.corrupted.title"
    static let summaryKey = "settings.corrupted.summary"
    static let recoveryKey = "settings.corrupted.recovery"
    static let nextStepKey = "settings.corrupted.next_step"
    static let separatorKey = "settings.corrupted.separator"
    static let buttonMappingItemKey = "settings.corrupted.item.button_mapping"
    static let customApplicationItemKey = "settings.corrupted.item.custom_application"
    static let remoteDeviceItemKey = "settings.corrupted.item.remote_device"
    static let statisticsItemKey = "settings.corrupted.item.statistics"
    static let otherItemKey = "settings.corrupted.item.other"

    private static let itemKeyOrder = [
        buttonMappingItemKey,
        customApplicationItemKey,
        remoteDeviceItemKey,
        statisticsItemKey,
        otherItemKey,
    ]

    private static let itemKeysByStorageKey: [String: String] = [
        "buttonBindings": buttonMappingItemKey,
        "buttonShortcuts": buttonMappingItemKey,
        "buttonApplicationProfileIDs": buttonMappingItemKey,
        "secondaryButtonBindings": buttonMappingItemKey,
        "buttonRapidPressEnabled": buttonMappingItemKey,
        "continuousRecordingPowerBindingBackup": buttonMappingItemKey,
        "customApplicationProfiles": customApplicationItemKey,
        "remoteDeviceProfiles": remoteDeviceItemKey,
        "usage.dailyStatistics": statisticsItemKey,
        "usage.voiceSessionRanking": statisticsItemKey,
    ]

    static func affectedItemKeys(for storageKeys: [String]) -> [String] {
        let matched = Set(storageKeys.map { itemKeysByStorageKey[$0] ?? otherItemKey })
        return itemKeyOrder.filter(matched.contains)
    }

    static func summary(
        for storageKeys: [String],
        localize: (String) -> String
    ) -> String? {
        let itemKeys = affectedItemKeys(for: storageKeys)
        guard !itemKeys.isEmpty else { return nil }
        let list = itemKeys.map(localize).joined(separator: localize(separatorKey))
        return String(format: localize(summaryKey), list)
    }
}

/// 收藏编辑器只改一份草稿，取消不会触碰面板运行时的收藏。
/// 分组顺序直接复用面板目录，保存后收藏顺序与列表顺序一致。
private struct FunctionPanelFavoritesView: View {
    @ObservedObject var model: BridgeAppModel
    @ObservedObject var localization: LocalizationStore
    @Environment(\.dismiss) private var dismiss
    @State private var selection: Set<String>
    @State private var searchText = ""

    init(
        model: BridgeAppModel,
        settings: AppSettings,
        localization: LocalizationStore
    ) {
        self.model = model
        self.localization = localization
        _selection = State(initialValue: Set(settings.functionPanelFavoriteIDs))
    }

    var body: some View {
        let sections = filteredSections(model.functionPanelFavoriteSections())
        VStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 5) {
                Text(localization.text("function_panel.favorites.title"))
                    .font(.system(size: 17, weight: .semibold))
                Text(localization.text("function_panel.favorites.subtitle"))
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                Text(String(
                    format: localization.text("function_panel.favorites.count"),
                    "\(selection.count)"
                ))
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 20)
            .padding(.top, 18)
            .padding(.bottom, 12)

            Divider()

            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass")
                    .foregroundStyle(.secondary)
                TextField(
                    localization.text("function_panel.favorites.search"),
                    text: $searchText
                )
                .textFieldStyle(.plain)
                .font(.system(size: 13))
                if !searchText.isEmpty {
                    Button {
                        searchText = ""
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(Text(localization.text("common.action.cancel")))
                }
            }
            .padding(.horizontal, 10)
            .frame(height: 30)
            .background(
                Color(nsColor: .textBackgroundColor),
                in: RoundedRectangle(cornerRadius: 7)
            )
            .padding(.horizontal, 20)
            .padding(.vertical, 12)

            ScrollView {
                LazyVStack(alignment: .leading, spacing: 18) {
                    ForEach(sections) { section in
                        VStack(alignment: .leading, spacing: 4) {
                            Text(section.title)
                                .font(.system(size: 12, weight: .semibold))
                                .foregroundStyle(.secondary)
                            ForEach(section.entries) { entry in
                                favoriteRow(entry)
                            }
                        }
                    }
                    if sections.isEmpty {
                        Text(localization.text("function_panel.favorites.empty"))
                            .font(.system(size: 13))
                            .foregroundStyle(.secondary)
                            .frame(maxWidth: .infinity, minHeight: 120)
                    }
                }
                .padding(.horizontal, 16)
                .padding(.bottom, 16)
            }

            Divider()

            HStack(spacing: 10) {
                Spacer(minLength: 8)
                Button(localization.text("common.action.cancel")) {
                    dismiss()
                }
                .keyboardShortcut(.cancelAction)
                Button(localization.text("common.action.save")) {
                    model.saveFunctionPanelFavoriteIDs(selection)
                    dismiss()
                }
                .keyboardShortcut(.defaultAction)
                .buttonStyle(.borderedProminent)
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 14)
        }
        .frame(width: 620, height: 560)
        .background(Color(nsColor: .windowBackgroundColor))
        .accessibilityIdentifier("function-panel-favorites-sheet")
    }

    private func favoriteRow(_ entry: FunctionPanelCatalogEntry) -> some View {
        let isSelected = selection.contains(entry.id)
        return Button {
            if isSelected {
                selection.remove(entry.id)
            } else {
                selection.insert(entry.id)
            }
        } label: {
            HStack(spacing: 10) {
                Image(systemName: entry.systemImage)
                    .font(.system(size: 14, weight: .medium))
                    .foregroundStyle(isSelected ? Color.accentColor : .secondary)
                    .frame(width: 20)
                VStack(alignment: .leading, spacing: 2) {
                    Text(entry.title)
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(.primary)
                    if let detail = entry.detail {
                        Text(detail)
                            .font(.system(size: 12))
                            .foregroundStyle(.secondary)
                    }
                }
                Spacer(minLength: 8)
                Image(systemName: isSelected ? "star.fill" : "star")
                    .font(.system(size: 13))
                    .foregroundStyle(isSelected ? Color.accentColor : .secondary)
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 6)
            .background(
                isSelected ? Color.accentColor.opacity(0.08) : Color.clear,
                in: RoundedRectangle(cornerRadius: 7)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(localization.text(
            isSelected ? "function_panel.favorites.remove" : "function_panel.favorites.add"
        ))
        .accessibilityLabel(Text(entry.title))
        .accessibilityValue(Text(localization.text(
            isSelected ? "function_panel.favorites.remove" : "function_panel.favorites.add"
        )))
    }

    private func filteredSections(
        _ sections: [FunctionPanelCatalogSection]
    ) -> [FunctionPanelCatalogSection] {
        let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { return sections }
        return sections.compactMap { section in
            let sectionMatches = section.title.localizedCaseInsensitiveContains(query)
            let entries = section.entries.filter {
                sectionMatches || $0.title.localizedCaseInsensitiveContains(query)
            }
            guard !entries.isEmpty else { return nil }
            return FunctionPanelCatalogSection(
                id: section.id,
                title: section.title,
                entries: entries
            )
        }
    }
}
