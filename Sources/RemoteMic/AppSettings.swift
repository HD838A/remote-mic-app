import Combine
import Foundation

/// What an import refused to adopt. An exported configuration file is the app's only trust
/// boundary: it travels between Macs through downloads and chat, and it carries application
/// paths, bundle identifiers and keyboard shortcuts that a remote button later launches or
/// synthesizes. Entries that cannot be trusted are dropped instead of installed, and this
/// report is what turns a silent drop into something the user is told about.
struct ConfigurationImportReport: Equatable {
    /// Storage keys of the settings that lost at least one entry.
    var rejectedEntryStorageKeys: [String] = []
    /// Custom applications that are structurally fine but absent from this Mac. They are kept
    /// so a configuration exported from a better-equipped Mac survives the trip.
    var applicationsMissingOnThisMac: [String] = []

    var isClean: Bool {
        rejectedEntryStorageKeys.isEmpty && applicationsMissingOnThisMac.isEmpty
    }
}

enum AppConfigurationError: Error {
    case unsupportedVersion
    case invalidValues
    case unsafeVoiceKeyChange
}

struct VoiceKeyConfigurationState: Equatable {
    let mode: VoiceKeyMode
    let fnTapModeEnabled: Bool
    var voiceTriggerShortcut: CustomKeyboardShortcut?
    var voiceInputTool: VoiceInputTool?
    var voiceInputMode: VoiceInputMode?
    var automaticInputSourceSwitchEnabled: Bool?
    var automaticInputSourceTargetID: String?
    var restorePreviousInputSourceEnabled: Bool?

    init(
        mode: VoiceKeyMode,
        fnTapModeEnabled: Bool,
        voiceTriggerShortcut: CustomKeyboardShortcut? = nil,
        voiceInputTool: VoiceInputTool? = nil,
        voiceInputMode: VoiceInputMode? = nil,
        automaticInputSourceSwitchEnabled: Bool? = nil,
        automaticInputSourceTargetID: String? = nil,
        restorePreviousInputSourceEnabled: Bool? = nil
    ) {
        self.mode = mode
        self.fnTapModeEnabled = fnTapModeEnabled
        self.voiceTriggerShortcut = voiceTriggerShortcut
        self.voiceInputTool = voiceInputTool
        self.voiceInputMode = voiceInputMode
        self.automaticInputSourceSwitchEnabled = automaticInputSourceSwitchEnabled
        self.automaticInputSourceTargetID = automaticInputSourceTargetID
        self.restorePreviousInputSourceEnabled = restorePreviousInputSourceEnabled
    }
}

private struct OnboardingVoiceConfigurationSnapshot: Codable {
    let voiceKeyMode: VoiceKeyMode
    let voiceFnTapModeEnabled: Bool
    let chromecastVoiceMode: ChromecastVoiceMode
}

private struct PersonalizedConfiguration: Codable {
    let formatVersion: Int
    /// 旧版以 dB 表示的增益，只用于读取历史配置；写出时由 `outputVolumePercent` 折算。
    let gainDB: Double
    let selectedAudioDeviceUID: String
    let macMicrophoneInputUID: String?
    let macMicrophoneShortcut: CustomKeyboardShortcut?
    let customMappingEnabled: Bool
    let buttonBindings: [String: ButtonAction]
    let buttonShortcuts: [String: CustomKeyboardShortcut]
    let unifiedBaseBindings: [UnifiedButtonBinding]?
    let buttonApplicationProfileIDs: [String: UUID]?
    let buttonMouseMoveDistances: [String: Int]?
    let secondaryButtonBindings: [String: [String: ConfiguredButtonAction]]
    let buttonRapidPressEnabled: [String: Bool]?
    let interactionSettings: RemoteButtonInteractionSettings?
    let buttonGestureTimingsByModel: [String: RemoteButtonGestureTiming]?
    let buttonGestureLearningsByModel: [String: StoredButtonGestureLearning]?
    let customApplicationProfiles: [CustomApplicationProfile]?
    let applicationLanguage: AppLanguage
    let appIconIdentifier: AppIconIdentifier?
    let showDockIcon: Bool
    let showStatusBarIcon: Bool?
    let showActionFeedback: Bool?
    let showActionSuccessFeedback: Bool?
    /// 鼠标移动后用 OK 单击。旧配置缺字段时按默认关闭处理，与 Windows 一致。
    let mouseClickOnOKEnabled: Bool?
    /// 遥控器移动光标时显示定位圈；旧配置缺字段时保持当前值。
    let mouseCursorIndicatorEnabled: Bool?
    let openMainWindowAtLaunch: Bool?
    let checksForPreReleaseUpdates: Bool?
    let experimentalContinuousRecordingEnabled: Bool?
    let voiceFnTapModeEnabled: Bool?
    var legacyGenericFnTap: Bool?
    let voiceKeyMode: VoiceKeyMode?
    let voiceTriggerShortcut: CustomKeyboardShortcut?
    let voiceInputTool: String?
    let voiceInputMode: String?
    let automaticInputSourceSwitchEnabled: Bool?
    let automaticInputSourceTargetID: String?
    let restorePreviousInputSourceEnabled: Bool?
    let continuousRecordingPowerBindingBackup: ConfiguredButtonAction?
    /// 唯一的用户音量（百分比）。早期配置没有这个字段，导入时回退到 `gainDB`。
    let outputVolumePercent: Double?

    func resolvedFnTap(for tool: VoiceInputTool, preferenceTool: String? = nil) -> Bool {
        guard voiceFnTapModeEnabled == true, (voiceKeyMode ?? .function) == .function else { return false }
        if tool.supportsSavedFnTap { return true }
        let legacy = voiceInputTool == nil && preferenceTool == nil
        let tagged = voiceInputTool == VoiceInputTool.other.rawValue && legacyGenericFnTap == true
        return tool == .other && voiceTriggerShortcut == nil && (legacy || tagged)
    }
}

enum UsageStatisticsPeriod: String, CaseIterable, Identifiable {
    case today
    case thisWeek
    case total

    var id: String { rawValue }
}

struct UsageStatistics: Equatable {
    let buttonPressCount: UInt64
    let voiceDuration: TimeInterval
}

struct UsageStatisticsBucket: Equatable, Identifiable {
    let startDate: Date
    let statistics: UsageStatistics

    var id: Date { startDate }
}

struct WeeklyUsageStatisticsSeries: Equatable {
    let earlierStatistics: UsageStatistics
    let weeklyBuckets: [UsageStatisticsBucket]
}

enum UsageEventSource: String, Codable, CaseIterable, Hashable {
    case bluetoothRemote = "bluetooth_remote"
    case nearbyPhone = "nearby_phone"
    case webRemote = "web_remote"
    case unknown

    init(from decoder: Decoder) throws {
        let value = try decoder.singleValueContainer().decode(String.self)
        // Historical Siri Remote records predate the shared Bluetooth source.
        self = value == "apple_siri_remote" ? .bluetoothRemote : Self(rawValue: value) ?? .unknown
    }
}

enum UsageControl {
    case remoteButton(RemoteButton)
    case voice

    var identifier: String {
        switch self {
        case let .remoteButton(button): return "button.\(button.rawValue)"
        case .voice: return "voice"
        }
    }
}

struct UsageStatisticsMetadata: Equatable {
    var firstActivityAt: Date?
    var lastActivityAt: Date?
    var buttonPressCountBySource: [UsageEventSource: UInt64] = [:]
    var buttonPressCountByControl: [String: UInt64] = [:]
    var buttonPressCountByHour: [Int: UInt64] = [:]
    var voiceSessionCount: UInt64 = 0
    var voiceSessionCountBySource: [UsageEventSource: UInt64] = [:]
    var voiceSessionCountByEndHour: [Int: UInt64] = [:]
    var voiceDurationBySource: [UsageEventSource: TimeInterval] = [:]
    var voiceDurationByEndHour: [Int: TimeInterval] = [:]
    var longestVoiceSessionDuration: TimeInterval = 0
    var longestVoiceSessionDurationBySource: [UsageEventSource: TimeInterval] = [:]
    var timeZoneIdentifiers: Set<String> = []
    var calendarIdentifiers: Set<String> = []
    var schemaVersions: Set<Int> = []
}

struct VoiceSessionUsageRecord: Codable, Equatable, Identifiable {
    let id: UUID
    let startedAt: Date?
    let endedAt: Date
    let duration: TimeInterval
    let source: UsageEventSource?
    let applicationName: String?

    init(
        id: UUID,
        startedAt: Date?,
        endedAt: Date,
        duration: TimeInterval,
        source: UsageEventSource?,
        applicationName: String? = nil
    ) {
        self.id = id
        self.startedAt = startedAt
        self.endedAt = endedAt
        self.duration = duration
        self.source = source
        self.applicationName = applicationName
    }

    private enum CodingKeys: String, CodingKey {
        case id
        case startedAt
        case endedAt
        case duration
        case source
        case applicationName
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(UUID.self, forKey: .id)
        startedAt = try container.decodeIfPresent(Date.self, forKey: .startedAt)
        endedAt = try container.decode(Date.self, forKey: .endedAt)
        duration = try container.decode(TimeInterval.self, forKey: .duration)
        source = try container.decodeIfPresent(UsageEventSource.self, forKey: .source)
        applicationName = try container.decodeIfPresent(String.self, forKey: .applicationName)
    }
}

private struct DailyUsageMetadata: Codable {
    var schemaVersion = 0
    var firstActivityAt: Date?
    var lastActivityAt: Date?
    var buttonPressCountBySource: [String: UInt64] = [:]
    var buttonPressCountByControl: [String: UInt64] = [:]
    var buttonPressCountByHour: [Int: UInt64] = [:]
    var voiceSessionCount: UInt64 = 0
    var voiceSessionCountBySource: [String: UInt64] = [:]
    var voiceSessionCountByEndHour: [Int: UInt64] = [:]
    var voiceDurationBySource: [String: TimeInterval] = [:]
    var voiceDurationByEndHour: [Int: TimeInterval] = [:]
    var longestVoiceSessionDuration: TimeInterval = 0
    var longestVoiceSessionDurationBySource: [String: TimeInterval] = [:]
    var timeZoneIdentifiers: Set<String> = []
    var calendarIdentifiers: Set<String> = []

    init() {}

    private enum CodingKeys: String, CodingKey {
        case schemaVersion
        case firstActivityAt
        case lastActivityAt
        case buttonPressCountBySource
        case buttonPressCountByControl
        case buttonPressCountByHour
        case voiceSessionCount
        case voiceSessionCountBySource
        case voiceSessionCountByEndHour
        case voiceDurationBySource
        case voiceDurationByEndHour
        case longestVoiceSessionDuration
        case longestVoiceSessionDurationBySource
        case timeZoneIdentifiers
        case calendarIdentifiers
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        schemaVersion = try container.decodeIfPresent(Int.self, forKey: .schemaVersion) ?? 1
        firstActivityAt = try container.decodeIfPresent(Date.self, forKey: .firstActivityAt)
        lastActivityAt = try container.decodeIfPresent(Date.self, forKey: .lastActivityAt)
        buttonPressCountBySource = try container.decodeIfPresent(
            [String: UInt64].self,
            forKey: .buttonPressCountBySource
        ) ?? [:]
        buttonPressCountByControl = try container.decodeIfPresent(
            [String: UInt64].self,
            forKey: .buttonPressCountByControl
        ) ?? [:]
        buttonPressCountByHour = try container.decodeIfPresent(
            [Int: UInt64].self,
            forKey: .buttonPressCountByHour
        ) ?? [:]
        voiceSessionCount = try container.decodeIfPresent(
            UInt64.self,
            forKey: .voiceSessionCount
        ) ?? 0
        voiceSessionCountBySource = try container.decodeIfPresent(
            [String: UInt64].self,
            forKey: .voiceSessionCountBySource
        ) ?? [:]
        voiceSessionCountByEndHour = try container.decodeIfPresent(
            [Int: UInt64].self,
            forKey: .voiceSessionCountByEndHour
        ) ?? [:]
        voiceDurationBySource = try container.decodeIfPresent(
            [String: TimeInterval].self,
            forKey: .voiceDurationBySource
        ) ?? [:]
        voiceDurationByEndHour = try container.decodeIfPresent(
            [Int: TimeInterval].self,
            forKey: .voiceDurationByEndHour
        ) ?? [:]
        longestVoiceSessionDuration = try container.decodeIfPresent(
            TimeInterval.self,
            forKey: .longestVoiceSessionDuration
        ) ?? 0
        longestVoiceSessionDurationBySource = try container.decodeIfPresent(
            [String: TimeInterval].self,
            forKey: .longestVoiceSessionDurationBySource
        ) ?? [:]
        timeZoneIdentifiers = try container.decodeIfPresent(
            Set<String>.self,
            forKey: .timeZoneIdentifiers
        ) ?? []
        calendarIdentifiers = try container.decodeIfPresent(
            Set<String>.self,
            forKey: .calendarIdentifiers
        ) ?? []
    }
}

private struct DailyUsageStatistics: Codable {
    var buttonPressCount: UInt64 = 0
    var voiceDuration: TimeInterval = 0
    var metadata = DailyUsageMetadata()

    init() {}

    private enum CodingKeys: String, CodingKey {
        case buttonPressCount
        case voiceDuration
        case metadata
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        buttonPressCount = try container.decodeIfPresent(
            UInt64.self,
            forKey: .buttonPressCount
        ) ?? 0
        voiceDuration = try container.decodeIfPresent(
            TimeInterval.self,
            forKey: .voiceDuration
        ) ?? 0
        metadata = try container.decodeIfPresent(
            DailyUsageMetadata.self,
            forKey: .metadata
        ) ?? DailyUsageMetadata()
    }
}

final class AppSettings: ObservableObject {
    static let continuousRecordingExperimentAvailable = false
    static let currentOnboardingVersion = 1
    static let currentAutomaticInputSourceSwitchMigrationVersion = 1

    private enum Keys {
        /// 历史键：只读取用于迁移，不再写入。
        static let gainDB = "gainDB"
        static let outputVolumePercent = "outputVolumePercent"
        static let selectedAudioDeviceUID = "selectedAudioDeviceUID"
        static let lastUserSelectedInputDeviceUID = "lastUserSelectedInputDeviceUID"
        static let lastKnownAudioDeviceUID = "lastKnownAudioDeviceUID"
        static let customMappingEnabled = "customMappingEnabled"
        static let legacyExclusiveHID = "exclusiveHID"
        static let buttonBindings = "buttonBindings"
        static let buttonShortcuts = "buttonShortcuts"
        static let buttonApplicationProfileIDs = "buttonApplicationProfileIDs"
        static let buttonMouseMoveDistances = "buttonMouseMoveDistances"
        static let secondaryButtonBindings = "secondaryButtonBindings"
        static let functionPanelFavoriteIDs = "functionPanel.favoriteIDs"
        static let buttonRapidPressEnabled = "buttonRapidPressEnabled"
        static let buttonGestureTimingsByModel = "buttonGestureTimingsByModel"
        static let buttonGestureLearningsByModel = "buttonGestureLearningsByModel"
        static let customApplicationProfiles = "customApplicationProfiles"
        static let peripheralIdentifier = "peripheralIdentifier"
        static let remoteDeviceProfiles = "remoteDeviceProfiles"
        static let selectedRemoteProfileID = "selectedRemoteProfileID"
        static let applicationLanguage = "applicationLanguage"
        static let appIconIdentifier = "appIconIdentifier"
        static let showDockIcon = "showDockIcon"
        static let showStatusBarIcon = "showStatusBarIcon"
        static let showActionFeedback = "showActionFeedback"
        static let showActionSuccessFeedback = "showActionSuccessFeedback"
        static let mouseClickOnOKEnabled = "mouseClickOnOKEnabled"
        static let mouseCursorIndicatorEnabled = "mouseCursorIndicatorEnabled"
        static let openMainWindowAtLaunch = "openMainWindowAtLaunch"
        static let checksForPreReleaseUpdates = "checksForPreReleaseUpdates"
        /// 开发诊断：主线程卡顿检测，只能从状态栏「开发」菜单切换，不随配置导出。
        static let mainThreadStallDiagnosticsEnabled = "mainThreadStallDiagnosticsEnabled"
        static let experimentalContinuousRecordingEnabled = "experimentalContinuousRecordingEnabled"
        static let voiceFnTapModeEnabled = "voiceFnTapModeEnabled"
        static let chromecastAllowSystemReservedKeys = "chromecast.allowSystemReservedKeys"
        static let chromecastSystemReservedExceptions = "chromecast.systemReservedExceptions"
        static let voiceKeyMode = "voiceKeyMode"
        static let voiceTriggerShortcut = "voiceTriggerShortcut"
        static let voiceInputTool = "voiceInputTool"
        static let voiceInputMode = "voiceInputMode"
        static let automaticInputSourceSwitchEnabled = "automaticInputSourceSwitchEnabled"
        static let automaticInputSourceTargetID = "automaticInputSourceTargetID"
        static let pendingUpgradeInputSource = "voiceInput.pendingUpgradeInputSource"
        static let automaticInputSourceSwitchMigrationVersion = "voiceInput.autoSwitchMigrationVersion"
        static let restorePreviousInputSourceEnabled = "restorePreviousInputSourceEnabled"
        static let siriRemoteScrollArrowReversed = "siriRemote.scrollArrowReversed"
        static let siriRemoteCursorFeedbackVisible = "siriRemote.cursorFeedbackVisible"
        static let siriRemoteTouchEnabled = "siriRemote.touchEnabled"
        static let siriRemoteEnabled = "siriRemote.enabled"
        static let siriRemoteNeedsUserAction = "siriRemote.needsUserAction"
        static let chromecastEnabled = "chromecast.enabled"
        static let chromecastVoiceMode = "chromecast.voiceMode"
        static let localTranscriptHistoryEnabled = "localTranscriptHistoryEnabled"
        static let localOriginalAudioRecordingEnabled = "localOriginalAudioRecordingEnabled"
        static let localTranscriptAllowedBundleIdentifiers = "localTranscript.allowedBundleIdentifiers"
        static let localTranscriptPolicyVersion = "localTranscript.policyVersion"
        static let continuousRecordingPowerBindingBackup = "continuousRecordingPowerBindingBackup"
        static let lastLaunchedBuild = "launch.lastLaunchedBuild"
        static let totalButtonPressCount = "usage.totalButtonPressCount"
        static let totalVoiceDuration = "usage.totalVoiceDuration"
        static let dailyStatistics = "usage.dailyStatistics"
        static let voiceSessionRanking = "usage.voiceSessionRanking"
        static let trustedPhoneIdentityFingerprints = "security.trustedPhoneIdentityFingerprints"
        static let onboardingCompletedVersion = "onboarding.completedVersion"
        static let onboardingStep = "onboarding.step"
        static let twoKeyClickOnboardingSeen = "onboarding.twoKeyClick.seen"
        static let twoKeyClickGuideSeen = "twoKeyClick.guideSeen"
        static let onboardingRemoteAvailability = "onboarding.remoteAvailability"
        static let onboardingControlMethod = "onboarding.controlMethod"
        static let onboardingControlSource = "onboarding.controlSource"
        static let onboardingXiaomiRemoteModel = "onboarding.xiaomiRemoteModel"
        static let onboardingAppleRemoteGeneration = "onboarding.appleRemoteGeneration"
        static let onboardingVoiceTool = "onboarding.voiceTool"
        static let onboardingVoiceBindingPreference = "onboarding.voiceBindingPreference"
        static let onboardingPreferredGesture = "onboarding.preferredGesture"
        static let onboardingVerifiedVoiceBinding = "onboarding.verifiedVoiceBinding"
        static let onboardingStagedVoiceBinding = "onboarding.stagedVoiceBinding"
        static let onboardingTrialSnapshot = "onboarding.trialSnapshot"
        static let onboardingRerunSnapshot = "onboarding.rerunSnapshot"
        static let onboardingSiriRemoteInitiallyEnabled = "onboarding.siriRemoteInitiallyEnabled"
        static let onboardingAgentConfigurationPending = "onboarding.agentConfigurationPending"
        static let onboardingMigrationVersion = "onboarding.migrationVersion"
        static let onboardingInstallStateMigrationVersion = "onboarding.installStateMigrationVersion"
        static let firstUseEvents = "onboarding.diagnostics.events"
        static let firstUseStepStartedAt = "onboarding.diagnostics.stepStartedAt"
        static let firstUseLastSignature = "onboarding.diagnostics.lastSignature"
    }

    static let agentConfigurationPendingKey = Keys.onboardingAgentConfigurationPending

    private let defaults: UserDefaults
    /// Suppresses persistence while stored settings are being decoded. A decode failure must
    /// never overwrite the raw profile array that a newer app version wrote.
    private var isLoadingStoredSettings = true
    /// Raw profile data that could not be decoded. It is copied to a recovery key before the
    /// first later save replaces the live value.
    private var unreadableStoredRemoteProfiles: Data?
    /// 当前构建无法解码的档案条目。保存时原样写回，绝不丢弃。
    private var preservedRawProfileEntries: [Any] = []
    /// 成功解码档案的原始 JSON。保存时用已知字段覆盖，保留当前构建不认识的字段。
    private var rawProfileObjects: [UUID: [String: Any]] = [:]
    /// 存储数据来自更高的 schema 版本。只读运行，不写回。
    private var remoteProfilesSchemaReadOnly = false
    private static let remoteDeviceProfilesPreviousBackupKey =
        "remoteDeviceProfilesPreviousBackup"
    static let remoteProfilesSchemaVersionKey = "remoteDeviceProfilesSchemaVersion"
    static let currentRemoteProfilesSchemaVersion = 1
    static let currentLocalTranscriptPolicyVersion = 1
    static let unreadableRemoteProfilesBackupKey = "remoteDeviceProfilesUnreadableBackup"
    static let customApplicationProfilesSchemaVersionKey = "customApplicationProfilesSchemaVersion"
    static let currentCustomApplicationProfilesSchemaVersion = 1
    private static let customApplicationProfilesPreviousBackupKey =
        "customApplicationProfilesPreviousBackup"
    private static let customApplicationProfilesUnreadableBackupKey =
        "customApplicationProfilesUnreadableBackup"
    private var customApplicationProfilesStorageIsReadOnly = false
    private var customApplicationProfileRawObjects: [String: [String: Any]] = [:]
    private var preservedRawApplicationProfiles: [Any] = []
    static let unifiedBaseBindingsSchemaVersionKey = "unifiedBaseBindingsSchemaVersion"
    static let currentUnifiedBaseBindingsSchemaVersion = 1
    private static let unifiedBaseBindingsPreviousBackupKey = "unifiedBaseBindingsPreviousBackup"
    private static let unifiedBaseBindingsUnreadableBackupKey = "unifiedBaseBindingsUnreadableBackup"
    private var unifiedBaseBindingsStorageIsReadOnly = false
    private var unifiedBaseBindingRawObjects: [String: [String: Any]] = [:]
    private var preservedRawUnifiedBaseBindings: [Any] = []
    static let buttonGestureTimingsSchemaVersionKey = "buttonGestureTimingsByModelSchemaVersion"
    static let currentButtonGestureTimingsSchemaVersion = 1
    static let buttonGestureLearningsSchemaVersionKey = "buttonGestureLearningsByModelSchemaVersion"
    static let currentButtonGestureLearningsSchemaVersion = 1
    private static let buttonGestureTimingsPreviousBackupKey =
        "buttonGestureTimingsByModelPreviousBackup"
    private static let buttonGestureTimingsUnreadableBackupKey =
        "buttonGestureTimingsByModelUnreadableBackup"
    private static let buttonGestureLearningsPreviousBackupKey =
        "buttonGestureLearningsByModelPreviousBackup"
    private static let buttonGestureLearningsUnreadableBackupKey =
        "buttonGestureLearningsByModelUnreadableBackup"
    private var gestureTimingsStorageIsReadOnly = false
    private var gestureTimingRawValues: [String: [String: Any]] = [:]
    private var preservedRawGestureTimings: [String: Any] = [:]
    private var gestureLearningsStorageIsReadOnly = false
    private var gestureLearningRawValues: [String: [String: Any]] = [:]
    private var preservedRawGestureLearnings: [String: Any] = [:]
    static let mergedRemoteProfilesBackupKey = "remoteDeviceProfilesMergeBackup"
    static let mergedRemoteProfileSelectionBackupKey = "remoteDeviceProfilesMergeSelectionBackup"
    static let mergedRemoteProfilesLatestBackupKey = "remoteDeviceProfilesLatestMergeBackup"
    static let mergedRemoteProfileLatestSelectionBackupKey = "remoteDeviceProfilesLatestMergeSelectionBackup"
    static let remappedScopedBindingConflictsKey = "unifiedBaseBindingsRecoveryConflicts"
    /// 记录已经检查过快捷键恢复的档案 ID。恢复只针对升级窗口，不能每次启动
    /// 都把用户后来主动重置的快捷键重新补回。
    static let shortcutRecoveryEvaluatedKey = "remoteProfileShortcutRecoveryEvaluated"
    /// 记录已经从快照补齐过按键映射的档案 ID。恢复只补缺失字段；补过一次就不再重复，
    /// 避免用户以后主动重置的按键又被旧快照补回来。
    static let mappingRecoveryEvaluatedKey = "remoteProfileMappingRecoveryEvaluated"
    /// 旧版本在解码失败或合并前留下的档案快照。只用于恢复仍然被
    /// `unifiedBaseBindings` 引用的档案，不能作为活动档案的来源。
    /// 顺序从较新到较旧；同一按键出现不同值时，先读到的较新值优先。
    private static let remoteProfileRecoverySnapshotKeys = [
        "remoteDeviceProfilesLatestMergeBackup",
        "remoteDeviceProfilesMergeBackup",
        "remoteDeviceProfiles.corrupt",
        "buttonInteractionMigrationBackup",
        "remoteDeviceProfilesUnreadableBackup",
        "unifiedRemoteProfilesMigrationBackup",
    ]
    let usageStatisticsNotifier = UsageStatisticsNotifier()

    private lazy var localUsageLedger = LocalUsageLedger(defaults: defaults,
        buttonCount: totalButtonPressCount, voiceDuration: totalVoiceDuration,
        longestVoice: voiceSessionRanking.map(\.duration).max() ?? 0)
    var configurationDefaults: UserDefaults { defaults }

    /// 用户唯一的音量：0% 静音，100% 原始音量，1000% 约等于 +20 dB。
    @Published var outputVolumePercent: Double {
        didSet {
            // 不能在 didSet 里回写自身：@Published 的 setter 会再次触发 didSet 并递归。
            defaults.set(
                VirtualAudioOutputLevelPolicy.clampedPercent(outputVolumePercent),
                forKey: Keys.outputVolumePercent
            )
        }
    }

    /// 旧版 dB 增益视图，只供 Onboarding 与配置导入导出使用；内部唯一真值是百分比。
    var gainDB: Double {
        get { VirtualAudioOutputLevelPolicy.decibels(percent: outputVolumePercent) }
        set {
            outputVolumePercent = VirtualAudioOutputLevelPolicy.clampedPercent(
                VirtualAudioOutputLevelPolicy.percent(decibels: newValue)
            )
        }
    }

    @Published var selectedAudioDeviceUID: String {
        didSet {
            defaults.set(selectedAudioDeviceUID, forKey: Keys.selectedAudioDeviceUID)
            if !selectedAudioDeviceUID.isEmpty {
                lastKnownAudioDeviceUID = selectedAudioDeviceUID
                defaults.set(selectedAudioDeviceUID, forKey: Keys.lastKnownAudioDeviceUID)
            }
        }
    }

    @Published var macMicrophoneInputUID: String {
        didSet { defaults.set(macMicrophoneInputUID, forKey: "macMicrophoneInputUID") }
    }

    @Published var macMicrophoneShortcut: CustomKeyboardShortcut? {
        didSet {
            persistPreference(
                macMicrophoneShortcut.flatMap { try? JSONEncoder().encode($0) },
                forKey: "macMicrophoneShortcut"
            )
        }
    }

    var lastUserSelectedInputDeviceUID: String? {
        get { defaults.string(forKey: Keys.lastUserSelectedInputDeviceUID) }
        set { defaults.set(newValue, forKey: Keys.lastUserSelectedInputDeviceUID) }
    }
    private(set) var lastKnownAudioDeviceUID: String

    @Published var customMappingEnabled: Bool {
        didSet { defaults.set(customMappingEnabled, forKey: Keys.customMappingEnabled) }
    }

    var configuredActionOverride: ((UUID?, RemoteButton, ButtonTrigger) -> ConfiguredButtonAction?)?
    @Published var unifiedBaseBindings: [UnifiedButtonBinding] = [] {
        didSet {
            guard !isLoadingStoredSettings else { return }
            onInteractionModeChanged?(selectedRemoteProfileID)
            saveUnifiedBaseBindings()
        }
    }

    func setBaseBinding(_ configured: ConfiguredButtonAction, for button: RemoteButton,
                        trigger: ButtonTrigger, profileID: UUID?) {
        let stored = normalizedBaseBinding(configured, button: button, profileID: profileID)
        unifiedBaseBindings.removeAll { $0.remoteProfileID == profileID && $0.button == button && $0.trigger == trigger }
        unifiedBaseBindings.append(UnifiedButtonBinding(remoteProfileID: profileID, button: button,
                                                        trigger: trigger, configured: stored))
        guard profileID == selectedRemoteProfileID else { return }
        if trigger == .singleClick {
            buttonBindings[button] = stored.action
            buttonShortcuts[button] = stored.shortcut
            buttonApplicationProfileIDs[button] = stored.applicationProfileID
            if stored.isMouseMove {
                buttonMouseMoveDistances[button] = stored.resolvedMouseMoveDistance
            }
        } else {
            var bindings = secondaryButtonBindings[button] ?? [:]
            bindings[trigger] = stored
            secondaryButtonBindings[button] = bindings
        }
        dropUnrunnableHoldMode(for: button)
        saveSelectedRemoteProfileMappings()
    }

    /// 鼠标距离是绑定级参数，而不是动作枚举的一部分。动作切走再切回时
    /// 保持上一次距离；旧配置缺字段时使用仓库默认值。
    private func normalizedBaseBinding(
        _ configured: ConfiguredButtonAction,
        button: RemoteButton,
        profileID: UUID?
    ) -> ConfiguredButtonAction {
        guard configured.isMouseMove, configured.mouseMoveDistance == nil else {
            return configured
        }
        var result = configured
        result.mouseMoveDistance = profileID == selectedRemoteProfileID
            ? buttonMouseMoveDistances[button] ?? ConfiguredButtonAction.defaultMouseMoveDistance
            : ConfiguredButtonAction.defaultMouseMoveDistance
        return result
    }

    @discardableResult
    func writeBaseBinding(_ configured: ConfiguredButtonAction, for button: RemoteButton,
                          trigger: ButtonTrigger, profileID: UUID?) -> Bool {
        setBaseBinding(configured, for: button, trigger: trigger, profileID: profileID)
        var rawObjects: [String: [String: Any]] = [:]
        var preserved: [Any] = []
        guard let data = defaults.data(forKey: "unifiedBaseBindings"),
              let stored = Self.decodeUnifiedBaseBindingsPreservingUnknown(
                  data,
                  rawObjects: &rawObjects,
                  preservedEntries: &preserved
              )
        else { return false }
        return stored.first { $0.remoteProfileID == profileID && $0.button == button && $0.trigger == trigger }?.configured
            == normalizedBaseBinding(configured, button: button, profileID: profileID)
    }

    func hasExplicitBaseBinding(for button: RemoteButton, trigger: ButtonTrigger,
                                profileID: UUID?) -> Bool {
        unifiedBaseBindings.contains {
            ($0.remoteProfileID == profileID || $0.remoteProfileID == nil) &&
                $0.button == button && $0.trigger == trigger
        }
    }

    /// Copy only explicit base values into a new profile. An unset action or hold mode
    /// stays inherited so later base changes still reach the profile.
    func mappingProfileSnapshot(deviceID: UUID?, supports: (String) -> Bool)
        -> (bindings: [UnifiedButtonBinding], holdModes: [String: String]) {
        var bindings: [UnifiedButtonBinding] = []
        var holdModes: [String: String] = [:]
        for button in RemoteButton.allCases where supports(button.rawValue) {
            for trigger in ButtonTrigger.allCases {
                let configured = configuredBaseAction(for: button, trigger: trigger, profileID: deviceID)
                guard configured.action != .disabled ||
                    hasExplicitBaseBinding(for: button, trigger: trigger, profileID: deviceID)
                else { continue }
                bindings.append(UnifiedButtonBinding(remoteProfileID: deviceID, button: button,
                    trigger: trigger, configured: configured))
            }
            if let mode = interactionSettings.modes[button.rawValue] {
                holdModes[button.rawValue] = mode
            }
        }
        return (bindings, holdModes)
    }

    func reloadBaseMapping() -> Bool {
        guard let data = defaults.data(forKey: "unifiedBaseBindings"),
              let stored = Self.decodeUnifiedBaseBindingsPreservingUnknown(
                  data,
                  rawObjects: &unifiedBaseBindingRawObjects,
                  preservedEntries: &preservedRawUnifiedBaseBindings
              )
        else { return false }
        unifiedBaseBindings = stored
        recoverRemoteProfileDataIfNeeded()
        return true
    }

    @discardableResult
    func writeHoldMode(_ mode: RemoteButtonHoldMode, for button: RemoteButton, profileID: UUID?) -> Bool {
        guard profileID == selectedRemoteProfileID else { return false }
        setHoldMode(mode, for: button)
        guard let data = defaults.data(forKey: "buttonInteractionSettings"),
              let stored = try? JSONDecoder().decode(RemoteButtonInteractionSettings.self, from: data)
        else { return false }
        return stored.modes[button.rawValue] == mode.rawValue
    }

    func reloadBaseHoldModes() -> Bool {
        guard let data = defaults.data(forKey: "buttonInteractionSettings"),
              let stored = try? JSONDecoder().decode(RemoteButtonInteractionSettings.self, from: data)
        else { return false }
        interactionSettings = stored
        return true
    }

    /// Remove every persisted reference to a deleted combination action.
    /// This covers the current unified store and the legacy per-device stores.
    func removeMacroReferences(to macroID: String) {
        unifiedBaseBindings.removeAll {
            $0.configured.action == .combinationAction && $0.configured.macroID == macroID
        }
        secondaryButtonBindings = secondaryButtonBindings.reduce(into: [:]) { result, entry in
            let filtered = entry.value.filter {
                !($0.value.action == .combinationAction && $0.value.macroID == macroID)
            }
            if !filtered.isEmpty { result[entry.key] = filtered }
        }
        if buttonBindings.values.contains(.combinationAction) {
            buttonBindings = buttonBindings.mapValues { $0 == .combinationAction ? .disabled : $0 }
        }
        remoteDeviceProfiles = remoteDeviceProfiles.map { profile in
            var updated = profile
            updated.mappings.buttonBindings = updated.mappings.buttonBindings.mapValues {
                $0 == .combinationAction ? .disabled : $0
            }
            updated.mappings.secondaryButtonBindings = updated.mappings.secondaryButtonBindings.reduce(into: [:]) {
                result, entry in
                let filtered = entry.value.filter {
                    !($0.value.action == .combinationAction && $0.value.macroID == macroID)
                }
                if !filtered.isEmpty { result[entry.key] = filtered }
            }
            return updated
        }
    }

    func migrateLegacyMacroBindings(_ bindings: [UnifiedButtonBinding]) throws {
        guard !defaults.bool(forKey: "unifiedBaseBindingsMigrated") else { return }
        guard !unifiedBaseBindingsStorageIsReadOnly else { throw AppConfigurationError.invalidValues }
        // Keep the exact pre-migration host data, including per-device mappings.
        let backup = try exportedConfigurationData()
        defaults.set(backup, forKey: "unifiedBaseBindingsMigrationBackup")
        if let profiles = defaults.data(forKey: "remoteDeviceProfiles") {
            defaults.set(profiles, forKey: "unifiedRemoteProfilesMigrationBackup")
        }
        for binding in bindings where !unifiedBaseBindings.contains(where: {
            $0.remoteProfileID == binding.remoteProfileID && $0.button == binding.button && $0.trigger == binding.trigger
        }) {
            unifiedBaseBindings.append(binding)
        }
        defaults.set(true, forKey: "unifiedBaseBindingsMigrated")
        AppLogger.shared.write("BUTTON CONFIGURATION phase=completed result=migrated bindings=\(bindings.count)")
    }

    @Published var buttonBindings: [RemoteButton: ButtonAction] {
        didSet {
            onInteractionModeChanged?(selectedRemoteProfileID)
            saveBindings()
            saveSelectedRemoteProfileMappings()
        }
    }

    @Published var buttonShortcuts: [RemoteButton: CustomKeyboardShortcut] {
        didSet {
            onInteractionModeChanged?(selectedRemoteProfileID)
            saveShortcuts()
            saveSelectedRemoteProfileMappings()
        }
    }

    @Published var buttonApplicationProfileIDs: [RemoteButton: UUID] {
        didSet {
            onInteractionModeChanged?(selectedRemoteProfileID)
            saveButtonApplicationProfileIDs()
            saveSelectedRemoteProfileMappings()
        }
    }

    @Published var buttonMouseMoveDistances: [RemoteButton: Int] {
        didSet {
            saveButtonMouseMoveDistances()
            saveSelectedRemoteProfileMappings()
        }
    }

    @Published var secondaryButtonBindings: [RemoteButton: [ButtonTrigger: ConfiguredButtonAction]] {
        didSet {
            onInteractionModeChanged?(selectedRemoteProfileID)
            saveSecondaryBindings()
            saveSelectedRemoteProfileMappings()
        }
    }

    /// 功能面板的全局收藏。只保存功能 ID，不保存名称、App 标识或用户内容。
    @Published var functionPanelFavoriteIDs: [String] = [] {
        didSet {
            defaults.set(functionPanelFavoriteIDs, forKey: Keys.functionPanelFavoriteIDs)
        }
    }

    /// Timing edits affect the next interaction. Mode edits cancel through the binding hook.
    @Published var interactionSettings = RemoteButtonInteractionSettings() {
        didSet {
            if oldValue.modes != interactionSettings.modes ||
                oldValue.migratedRepeatButtons != interactionSettings.migratedRepeatButtons {
                onInteractionModeChanged?(selectedRemoteProfileID)
            }
            if let data = try? JSONEncoder().encode(interactionSettings) {
                persistConfigData(data, forKey: "buttonInteractionSettings")
            }
            saveSelectedRemoteProfileMappings()
        }
    }
    var onInteractionModeChanged: ((UUID?) -> Void)?
    var interactionModeOverride: ((UUID?, RemoteButton) -> String?)?

    @Published private(set) var buttonGestureTimingsByModel: [String: RemoteButtonGestureTiming] = [:] {
        didSet { saveButtonGestureTimings() }
    }

    @Published private(set) var buttonGestureLearningsByModel:
        [String: StoredButtonGestureLearning] = [:] {
        didSet { saveButtonGestureLearnings() }
    }

    @Published var buttonRapidPressEnabled: [RemoteButton: Bool] {
        didSet {
            saveButtonRapidPressEnabled()
            saveSelectedRemoteProfileMappings()
        }
    }

    @Published private(set) var customApplicationProfiles: [CustomApplicationProfile] {
        didSet {
            saveCustomApplicationProfiles()
            ScrollRegionTargetStore.shared.replace(with: customApplicationProfiles)
        }
    }

    @Published private(set) var remoteDeviceProfiles: [RemoteDeviceProfile] {
        didSet { saveRemoteDeviceProfiles() }
    }

    @Published private(set) var selectedRemoteProfileID: UUID? {
        didSet {
            onInteractionModeChanged?(oldValue)
            guard persistsSelectedRemoteProfile, !selectedRemoteProfileIsTransient,
                  !remoteProfileStorageIsReadOnly
            else { return }
            defaults.set(selectedRemoteProfileID?.uuidString, forKey: Keys.selectedRemoteProfileID)
        }
    }

    @Published var applicationLanguage: AppLanguage {
        didSet {
            persistPreference(applicationLanguage.rawValue, forKey: Keys.applicationLanguage)
        }
    }

    @Published var appIconIdentifier: AppIconIdentifier {
        didSet {
            defaults.set(appIconIdentifier.rawValue, forKey: Keys.appIconIdentifier)
        }
    }

    @Published var showDockIcon: Bool {
        didSet { defaults.set(showDockIcon, forKey: Keys.showDockIcon) }
    }

    @Published var showStatusBarIcon: Bool {
        didSet { defaults.set(showStatusBarIcon, forKey: Keys.showStatusBarIcon) }
    }

    @Published var showActionFeedback: Bool {
        didSet {
            defaults.set(showActionFeedback, forKey: Keys.showActionFeedback)
        }
    }

    @Published var showActionSuccessFeedback: Bool {
        didSet {
            defaults.set(showActionSuccessFeedback, forKey: Keys.showActionSuccessFeedback)
        }
    }

    /// 鼠标移动后，OK 在最近有效移动窗口内改为左键单击。
    @Published var mouseClickOnOKEnabled: Bool {
        didSet {
            defaults.set(mouseClickOnOKEnabled, forKey: Keys.mouseClickOnOKEnabled)
        }
    }

    /// 遥控器鼠标移动成功时，在光标周围显示定位圈。
    @Published var mouseCursorIndicatorEnabled: Bool {
        didSet {
            defaults.set(mouseCursorIndicatorEnabled, forKey: Keys.mouseCursorIndicatorEnabled)
        }
    }

    @Published var openMainWindowAtLaunch: Bool {
        didSet { defaults.set(openMainWindowAtLaunch, forKey: Keys.openMainWindowAtLaunch) }
    }

    @Published var checksForPreReleaseUpdates: Bool {
        didSet {
            defaults.set(checksForPreReleaseUpdates, forKey: Keys.checksForPreReleaseUpdates)
        }
    }

    /// 开发诊断开关：默认关闭，入口只在状态栏菜单「开发 > 卡顿检测」。
    /// 属于本机诊断，不进入配置导出/导入。
    @Published var mainThreadStallDiagnosticsEnabled: Bool {
        didSet {
            defaults.set(
                mainThreadStallDiagnosticsEnabled,
                forKey: Keys.mainThreadStallDiagnosticsEnabled
            )
        }
    }

    @Published private(set) var experimentalContinuousRecordingEnabled: Bool {
        didSet {
            defaults.set(
                experimentalContinuousRecordingEnabled,
                forKey: Keys.experimentalContinuousRecordingEnabled
            )
        }
    }

    @Published var voiceFnTapModeEnabled: Bool {
        didSet {
            defaults.set(
                voiceFnTapModeEnabled,
                forKey: Keys.voiceFnTapModeEnabled
            )
        }
    }

    /// 历史系统占用键豁免。保留读取兼容；当前普通键不受此值限制。
    @Published var chromecastAllowSystemReservedKeys: Bool {
        didSet {
            defaults.set(
                chromecastAllowSystemReservedKeys,
                forKey: Keys.chromecastAllowSystemReservedKeys
            )
        }
    }

    /// 历史逐键豁免，保留旧配置的读取兼容。
    @Published var chromecastSystemReservedExceptions: Set<String> {
        didSet {
            defaults.set(
                chromecastSystemReservedExceptions.sorted().joined(separator: ","),
                forKey: Keys.chromecastSystemReservedExceptions
            )
        }
    }

    @Published var voiceKeyMode: VoiceKeyMode {
        didSet {
            persistPreference(voiceKeyMode.rawValue, forKey: Keys.voiceKeyMode)
        }
    }

    /// Optional tap trigger used by point-toggle tools such as Typeless. It is
    /// active only while the Fn tap mode is on and the voice key mode is Fn.
    @Published var voiceTriggerShortcut: CustomKeyboardShortcut? {
        didSet {
            guard let shortcut = voiceTriggerShortcut,
                  shortcut.isValidVoiceTriggerShortcut,
                  let data = try? JSONEncoder().encode(shortcut)
            else {
                defaults.removeObject(forKey: Keys.voiceTriggerShortcut)
                if voiceTriggerShortcut != nil { voiceTriggerShortcut = nil }
                return
            }
            defaults.set(data, forKey: Keys.voiceTriggerShortcut)
        }
    }

    @Published var voiceInputTool: VoiceInputTool {
        didSet { persistPreference(voiceInputTool.rawValue, forKey: Keys.voiceInputTool) }
    }

    @Published var voiceInputMode: VoiceInputMode {
        didSet { persistPreference(voiceInputMode.rawValue, forKey: Keys.voiceInputMode) }
    }

    @Published var automaticInputSourceSwitchEnabled: Bool {
        didSet {
            defaults.removeObject(forKey: Keys.pendingUpgradeInputSource)
            defaults.set(
                automaticInputSourceSwitchEnabled,
                forKey: Keys.automaticInputSourceSwitchEnabled
            )
        }
    }

    @Published var automaticInputSourceTargetID: String? {
        didSet {
            defaults.removeObject(forKey: Keys.pendingUpgradeInputSource)
            if let id = automaticInputSourceTargetID, !id.isEmpty {
                defaults.set(id, forKey: Keys.automaticInputSourceTargetID)
            } else {
                defaults.removeObject(forKey: Keys.automaticInputSourceTargetID)
                if automaticInputSourceTargetID != nil { automaticInputSourceTargetID = nil }
            }
        }
    }

    @Published var restorePreviousInputSourceEnabled: Bool {
        didSet {
            defaults.set(
                restorePreviousInputSourceEnabled,
                forKey: Keys.restorePreviousInputSourceEnabled
            )
        }
    }

    var usesRestoredFnTap: Bool {
        (voiceInputTool == .vokie || voiceInputTool == .other) &&
            voiceKeyMode == .function && voiceFnTapModeEnabled
    }

    var effectiveVoiceInputTriggerPlan: VoiceInputTriggerPlan {
        if usesRestoredFnTap {
            return .init(startShortcut: nil, stopsWithFunctionKey: true, requiresFunctionTap: true)
        }
        if voiceInputTool.requiresFunctionTap {
            guard voiceKeyMode == .function, voiceFnTapModeEnabled else { return .hold }
        }
        return voiceInputTool.triggerPlan(
            mode: voiceInputMode,
            customShortcut: voiceTriggerShortcut
        )
    }

    var effectiveVoiceTriggerShortcut: CustomKeyboardShortcut? {
        effectiveVoiceInputTriggerPlan.startShortcut
    }

    var effectiveVoiceTriggerStopsWithFunctionKey: Bool {
        effectiveVoiceInputTriggerPlan.stopsWithFunctionKey
    }

    @Published var siriRemoteScrollArrowReversed: Bool {
        didSet {
            defaults.set(
                siriRemoteScrollArrowReversed,
                forKey: Keys.siriRemoteScrollArrowReversed
            )
        }
    }

    /// 只控制触摸反馈是否显示在屏幕上；指针移动、滚动和点击本身不受影响。
    @Published var siriRemoteCursorFeedbackVisible: Bool {
        didSet {
            defaults.set(
                siriRemoteCursorFeedbackVisible,
                forKey: Keys.siriRemoteCursorFeedbackVisible
            )
        }
    }

    /// 只控制苹果遥控器触摸面的移动、滚动和点击；实体按键、语音与其他触控入口不受影响。
    @Published var siriRemoteTouchEnabled: Bool {
        didSet {
            defaults.set(
                siriRemoteTouchEnabled,
                forKey: Keys.siriRemoteTouchEnabled
            )
        }
    }

    /// Only an explicit user action enables Apple Remote runtime services.
    @Published var siriRemoteEnabled: Bool {
        didSet { defaults.set(siriRemoteEnabled, forKey: Keys.siriRemoteEnabled) }
    }

    @Published var siriRemoteNeedsUserAction: Bool {
        didSet { defaults.set(siriRemoteNeedsUserAction, forKey: Keys.siriRemoteNeedsUserAction) }
    }

    /// Chromecast 遥控器总开关。私有包缺失时该设置无副作用，设置页也不会展示。
    @Published var chromecastEnabled: Bool {
        didSet {
            defaults.set(chromecastEnabled, forKey: Keys.chromecastEnabled)
        }
    }

    /// Chromecast 语音手势模式。默认 `toggle`（按一下开始、再按一下结束）。
    @Published var chromecastVoiceMode: ChromecastVoiceMode {
        didSet {
            persistPreference(
                chromecastVoiceMode.rawValue,
                forKey: Keys.chromecastVoiceMode
            )
        }
    }

    /// One-session notice for an existing Command mode normalized to Fn by Onboarding.
    @Published private(set) var pendingOnboardingVoiceKeyMigration: VoiceKeyMode? = nil

    @Published var localTranscriptHistoryEnabled: Bool {
        didSet {
            defaults.set(
                localTranscriptHistoryEnabled,
                forKey: Keys.localTranscriptHistoryEnabled
            )
            if !localTranscriptHistoryEnabled, localOriginalAudioRecordingEnabled {
                localOriginalAudioRecordingEnabled = false
            }
        }
    }

    @Published var localOriginalAudioRecordingEnabled: Bool {
        didSet {
            defaults.set(
                localOriginalAudioRecordingEnabled,
                forKey: Keys.localOriginalAudioRecordingEnabled
            )
        }
    }

    /// Applications the user explicitly allowed. Empty means Reflections records nothing.
    @Published var localTranscriptAllowedBundleIdentifiers: [String] {
        didSet {
            defaults.set(
                localTranscriptAllowedBundleIdentifiers,
                forKey: Keys.localTranscriptAllowedBundleIdentifiers
            )
        }
    }

    var transcriptAccessPolicy: TranscriptAccessPolicy {
        TranscriptAccessPolicy(
            isEnabled: localTranscriptHistoryEnabled,
            isRecordingEnabled: localOriginalAudioRecordingEnabled,
            allowedBundleIdentifiers: Set(localTranscriptAllowedBundleIdentifiers)
        )
    }

    func addAllowedTranscriptApplications(_ bundleIdentifiers: [String]) {
        let merged = TranscriptAccessPolicy.sanitizedAllowedBundleIdentifiers(
            localTranscriptAllowedBundleIdentifiers + bundleIdentifiers
        )
        guard merged != localTranscriptAllowedBundleIdentifiers else { return }
        localTranscriptAllowedBundleIdentifiers = merged
    }

    func removeAllowedTranscriptApplication(_ bundleIdentifier: String) {
        let updated = localTranscriptAllowedBundleIdentifiers.filter { $0 != bundleIdentifier }
        guard updated != localTranscriptAllowedBundleIdentifiers else { return }
        localTranscriptAllowedBundleIdentifiers = updated
    }

    private var continuousRecordingPowerBindingBackup: ConfiguredButtonAction? {
        didSet { saveContinuousRecordingPowerBindingBackup() }
    }

    private var isLoadingRemoteProfile = false
    private var persistsSelectedRemoteProfile = true
    /// 同一进程内只保存一次恢复前快照，避免新增恢复路径覆盖原始证据。
    private var didPreserveRecoverySnapshot = false
    /// 自动回退只改变当前画布。后续去重/合并迁移这条临时选中项时，不得写回偏好。
    private var selectedRemoteProfileIsTransient = false

    /// 统计值由 `usageStatisticsNotifier` 单独发布，不经 `AppSettings` 的
    /// `objectWillChange`，避免每次按键触发整个设置页重算。
    private(set) var totalButtonPressCount: UInt64 {
        didSet {
            defaults.set(NSNumber(value: totalButtonPressCount), forKey: Keys.totalButtonPressCount)
        }
    }

    private(set) var totalVoiceDuration: TimeInterval {
        didSet { defaults.set(totalVoiceDuration, forKey: Keys.totalVoiceDuration) }
    }

    private var dailyStatistics: [String: DailyUsageStatistics] {
        didSet {
            if let data = try? JSONEncoder().encode(dailyStatistics) {
                defaults.set(data, forKey: Keys.dailyStatistics)
            }
        }
    }

    private(set) var voiceSessionRanking: [VoiceSessionUsageRecord] {
        didSet {
            if let data = try? JSONEncoder().encode(voiceSessionRanking) {
                defaults.set(data, forKey: Keys.voiceSessionRanking)
            }
        }
    }

    @Published private(set) var trustedPhoneIdentityFingerprints: Set<String> {
        didSet {
            defaults.set(
                trustedPhoneIdentityFingerprints.sorted(),
                forKey: Keys.trustedPhoneIdentityFingerprints
            )
        }
    }

    @Published private(set) var onboardingCompletedVersion: Int {
        didSet {
            defaults.set(onboardingCompletedVersion, forKey: Keys.onboardingCompletedVersion)
        }
    }

    @Published private(set) var onboardingStep: OnboardingStep {
        didSet { defaults.set(onboardingStep.rawValue, forKey: Keys.onboardingStep) }
    }

    /// 用户走过新版 Onboarding 的「双键点击」页面后记为已看过；老用户不强制重跑，保持 false。
    @Published private(set) var twoKeyClickOnboardingSeen: Bool {
        didSet {
            defaults.set(twoKeyClickOnboardingSeen, forKey: Keys.twoKeyClickOnboardingSeen)
        }
    }

    /// 用户完成或跳过 3 步引导后记为已看过；教程按钮和首次进入共用这个标记。
    @Published private(set) var twoKeyClickGuideSeen: Bool {
        didSet {
            defaults.set(twoKeyClickGuideSeen, forKey: Keys.twoKeyClickGuideSeen)
        }
    }

    /// 老用户未走过新版 Onboarding 页面，且还没看过引导时，首次真正进入前先显示 3 步引导。
    var shouldShowTwoKeyClickFirstRunGuide: Bool {
        !twoKeyClickOnboardingSeen && !twoKeyClickGuideSeen
    }

    @Published private(set) var onboardingRemoteAvailability: OnboardingRemoteAvailability {
        didSet {
            defaults.set(
                onboardingRemoteAvailability.rawValue,
                forKey: Keys.onboardingRemoteAvailability
            )
        }
    }

    @Published private(set) var onboardingControlMethod: OnboardingControlMethod {
        didSet {
            defaults.set(onboardingControlMethod.rawValue, forKey: Keys.onboardingControlMethod)
        }
    }

    @Published private(set) var onboardingControlSource: OnboardingControlSource {
        didSet {
            defaults.set(onboardingControlSource.rawValue, forKey: Keys.onboardingControlSource)
        }
    }

    @Published private(set) var onboardingXiaomiRemoteModel: OnboardingXiaomiRemoteModel? {
        didSet {
            defaults.set(
                onboardingXiaomiRemoteModel?.rawValue,
                forKey: Keys.onboardingXiaomiRemoteModel
            )
        }
    }

    @Published private(set) var onboardingAppleRemoteGeneration: OnboardingAppleRemoteGeneration? {
        didSet {
            defaults.set(
                onboardingAppleRemoteGeneration?.rawValue,
                forKey: Keys.onboardingAppleRemoteGeneration
            )
        }
    }

    @Published private(set) var onboardingVoiceTool: OnboardingVoiceTool {
        didSet { defaults.set(onboardingVoiceTool.rawValue, forKey: Keys.onboardingVoiceTool) }
    }

    @Published private(set) var onboardingVoiceBindingPreference: OnboardingVoiceBindingPreference {
        didSet {
            defaults.set(
                onboardingVoiceBindingPreference.rawValue,
                forKey: Keys.onboardingVoiceBindingPreference
            )
        }
    }

    @Published private(set) var onboardingPreferredGesture: VoiceGestureMode? {
        didSet {
            defaults.set(onboardingPreferredGesture?.rawValue, forKey: Keys.onboardingPreferredGesture)
        }
    }

    /// 已进入过主页面的用户重新运行 Onboarding 时保存的正式状态。
    /// 非空表示本次向导可以整体关闭并回到主页面；首次用户始终为 nil。
    @Published private(set) var onboardingRerunSnapshot: OnboardingRerunSnapshot? {
        didSet {
            if let onboardingRerunSnapshot,
               let data = try? JSONEncoder().encode(onboardingRerunSnapshot) {
                defaults.set(data, forKey: Keys.onboardingRerunSnapshot)
            } else {
                defaults.removeObject(forKey: Keys.onboardingRerunSnapshot)
            }
        }
    }

    /// 本次关闭重跑向导后设置页应回到的位置；只影响当前进程，不持久化。
    @Published private(set) var lastOnboardingExitDestination: OnboardingReturnDestination? = nil

    var canCancelOnboardingRerun: Bool {
        onboardingRerunSnapshot != nil
    }

    @Published private(set) var verifiedVoiceToolBinding: VoiceToolUserBinding? {
        didSet {
            if let verifiedVoiceToolBinding,
               let data = try? JSONEncoder().encode(verifiedVoiceToolBinding) {
                defaults.set(data, forKey: Keys.onboardingVerifiedVoiceBinding)
            } else {
                defaults.removeObject(forKey: Keys.onboardingVerifiedVoiceBinding)
            }
        }
    }

    @Published private(set) var stagedVoiceToolBinding: VoiceToolUserBinding?

    var isOnboardingComplete: Bool {
        onboardingCompletedVersion >= Self.currentOnboardingVersion
    }

    var hasHistoricalAudioConfiguration: Bool {
        isOnboardingComplete || firstUseEvents.contains {
            ($0.kind == .passed && $0.step == .audio) || $0.kind == .completed
        }
    }

    var peripheralIdentifier: UUID? {
        get {
            guard let raw = defaults.string(forKey: Keys.peripheralIdentifier) else { return nil }
            return UUID(uuidString: raw)
        }
        set {
            defaults.set(newValue?.uuidString, forKey: Keys.peripheralIdentifier)
        }
    }

    /// Keys whose stored data existed but could not be decoded on the last load. The raw
    /// bytes are preserved under "<key>.corrupt" so a reset is recoverable and visible
    /// instead of looking like a first run.
    @Published private(set) var corruptedSettingKeys: [String] = []

    /// Splits "never saved" from "saved but unreadable". Only the latter is a fault, and
    /// silently treating it as a first run is what let user configuration disappear.
    /// Static because callers run inside `init` before the instance is fully formed.
    private static func decodeSetting<T: Decodable>(
        _ type: T.Type,
        forKey key: String,
        from defaults: UserDefaults,
        corrupted: inout [String]
    ) -> T? {
        guard let data = defaults.data(forKey: key) else { return nil }
        do {
            return try JSONDecoder().decode(type, from: data)
        } catch {
            defaults.set(data, forKey: "\(key).corrupt")
            corrupted.append(key)
            AppLogger.shared.write(
                "SETTINGS decode_failed category=\(diagnosticSettingCategory(key)) " +
                "bytes=\(data.count) reason=\(diagnosticDecodeReason(error))"
            )
            if let event = PublicDiagnosticEvent(
                component: "settings", action: "load", phase: "failed", result: "defaults_applied",
                reason: "\(diagnosticSettingCategory(key))_\(diagnosticDecodeReason(error))", source: "app"
            ) { AppLogger.shared.record(event) }
            return nil
        }
    }

    static func diagnosticSettingCategory(_ key: String) -> String {
        switch key {
        case "remoteDeviceProfiles": "remote_profiles"
        case "buttonBindings", "buttonShortcuts", "buttonApplicationProfileIDs",
             "secondaryButtonBindings", "buttonRapidPressEnabled", "continuousRecordingPowerBindingBackup":
            "button_mapping"
        case "customApplicationProfiles": "custom_apps"
        case "usage.dailyStatistics", "usage.voiceSessionRanking": "usage"
        case "onboardingStagedVoiceBinding": "onboarding"
        default: "other"
        }
    }

    static func diagnosticDecodeReason(_ error: Error) -> String {
        switch error {
        case DecodingError.dataCorrupted: "data_corrupted"
        case DecodingError.keyNotFound: "key_missing"
        case DecodingError.typeMismatch: "type_mismatch"
        case DecodingError.valueNotFound: "value_missing"
        default: "unknown"
        }
    }

    init(defaults: UserDefaults = .standard) {
        var corruptedKeys: [String] = []
        self.defaults = defaults
        Self.restoreInterruptedOnboardingTrial(in: defaults)
        remoteDeviceProfiles = []
        selectedRemoteProfileID = nil
        outputVolumePercent = Self.initialOutputVolumePercent(defaults: defaults)
        let persistedAudioDeviceUID = defaults.string(forKey: Keys.selectedAudioDeviceUID) ?? ""
        macMicrophoneInputUID = defaults.string(forKey: "macMicrophoneInputUID") ?? ""
        macMicrophoneShortcut = Self.decodeSetting(CustomKeyboardShortcut.self,
            forKey: "macMicrophoneShortcut", from: defaults, corrupted: &corruptedKeys)
        selectedAudioDeviceUID = persistedAudioDeviceUID
        lastKnownAudioDeviceUID = defaults.string(forKey: Keys.lastKnownAudioDeviceUID) ?? persistedAudioDeviceUID
        if defaults.string(forKey: Keys.lastKnownAudioDeviceUID) == nil,
           !persistedAudioDeviceUID.isEmpty {
            defaults.set(persistedAudioDeviceUID, forKey: Keys.lastKnownAudioDeviceUID)
        }
        if defaults.object(forKey: Keys.customMappingEnabled) != nil {
            customMappingEnabled = defaults.bool(forKey: Keys.customMappingEnabled)
        } else {
            customMappingEnabled = defaults.bool(forKey: Keys.legacyExclusiveHID)
        }

        if let decoded = Self.decodeSetting(
            [String: ButtonAction].self,
            forKey: Keys.buttonBindings,
            from: defaults,
            corrupted: &corruptedKeys
        ) {
            buttonBindings = Self.defaultBindings.merging(
                Dictionary(uniqueKeysWithValues: decoded.compactMap { key, value in
                    RemoteButton(rawValue: key).map { ($0, value) }
                })
            ) { _, saved in saved }
        } else {
            buttonBindings = Self.defaultBindings
        }

        if let decoded = Self.decodeSetting(
            [String: CustomKeyboardShortcut].self,
            forKey: Keys.buttonShortcuts,
            from: defaults,
            corrupted: &corruptedKeys
        ) {
            buttonShortcuts = Dictionary(uniqueKeysWithValues: decoded.compactMap { key, value in
                RemoteButton(rawValue: key).map { ($0, value) }
            })
        } else {
            buttonShortcuts = [:]
        }

        if let decoded = Self.decodeSetting(
            [String: UUID].self,
            forKey: Keys.buttonApplicationProfileIDs,
            from: defaults,
            corrupted: &corruptedKeys
        ) {
            buttonApplicationProfileIDs = Dictionary(
                uniqueKeysWithValues: decoded.compactMap { key, value in
                    RemoteButton(rawValue: key).map { ($0, value) }
                }
            )
        } else {
            buttonApplicationProfileIDs = [:]
        }

        if let decoded = Self.decodeSetting(
            [String: Int].self,
            forKey: Keys.buttonMouseMoveDistances,
            from: defaults,
            corrupted: &corruptedKeys
        ) {
            buttonMouseMoveDistances = Dictionary(
                uniqueKeysWithValues: decoded.compactMap { key, value in
                    RemoteButton(rawValue: key).map { ($0, value) }
                }
            )
        } else {
            buttonMouseMoveDistances = [:]
        }

        if let decoded = Self.decodeSetting(
            [String: Bool].self,
            forKey: Keys.buttonRapidPressEnabled,
            from: defaults,
            corrupted: &corruptedKeys
        ) {
            buttonRapidPressEnabled = Dictionary(
                uniqueKeysWithValues: decoded.compactMap { key, value in
                    RemoteButton(rawValue: key).map { ($0, value) }
                }
            )
        } else {
            buttonRapidPressEnabled = [:]
        }

        functionPanelFavoriteIDs = defaults.stringArray(
            forKey: Keys.functionPanelFavoriteIDs
        ) ?? []

        if let decoded = Self.decodeSetting(
            [String: [String: ConfiguredButtonAction]].self,
            forKey: Keys.secondaryButtonBindings,
            from: defaults,
            corrupted: &corruptedKeys
        ) {
            secondaryButtonBindings = Dictionary(uniqueKeysWithValues: decoded.compactMap { buttonKey, bindings in
                guard let button = RemoteButton(rawValue: buttonKey) else { return nil }
                let parsed = Dictionary(uniqueKeysWithValues: bindings.compactMap { triggerKey, binding in
                    ButtonTrigger(rawValue: triggerKey).map { ($0, binding) }
                })
                return parsed.isEmpty ? nil : (button, parsed)
            })
        } else {
            secondaryButtonBindings = [:]
        }

        let appProfileVersion = defaults.integer(
            forKey: Self.customApplicationProfilesSchemaVersionKey
        )
        customApplicationProfilesStorageIsReadOnly =
            appProfileVersion > Self.currentCustomApplicationProfilesSchemaVersion
        var restoredApplicationProfiles: [CustomApplicationProfile] = []
        if customApplicationProfilesStorageIsReadOnly {
            if let data = defaults.data(forKey: Keys.customApplicationProfiles) {
                Self.preserveUnreadableStore(
                    data,
                    liveKey: Keys.customApplicationProfiles,
                    unreadableBackupKey: Self.customApplicationProfilesUnreadableBackupKey,
                    defaults: defaults
                )
            }
            corruptedKeys.append(Keys.customApplicationProfiles)
        } else if let data = Self.collectionDataRestoringBackupIfNeeded(
            forKey: Keys.customApplicationProfiles,
            previousBackupKey: Self.customApplicationProfilesPreviousBackupKey,
            unreadableBackupKey: Self.customApplicationProfilesUnreadableBackupKey,
            shape: .array,
            defaults: defaults
        ), let decoded = Self.decodeApplicationProfilesPreservingUnknown(
            data,
            rawObjects: &customApplicationProfileRawObjects,
            preservedEntries: &preservedRawApplicationProfiles
        ) {
            restoredApplicationProfiles = decoded
            if decoded.isEmpty && !preservedRawApplicationProfiles.isEmpty {
                // 所有条目都无法按当前 schema 解码：保留原字节，本次运行只读。
                Self.preserveUnreadableStore(
                    data,
                    liveKey: Keys.customApplicationProfiles,
                    unreadableBackupKey: Self.customApplicationProfilesUnreadableBackupKey,
                    defaults: defaults
                )
                customApplicationProfilesStorageIsReadOnly = true
                corruptedKeys.append(Keys.customApplicationProfiles)
                AppLogger.shared.write(
                    "SETTINGS CUSTOM_APPS phase=completed result=preserved_unreadable"
                )
            } else {
                Self.refreshPreviousBackup(
                    data,
                    previousBackupKey: Self.customApplicationProfilesPreviousBackupKey,
                    shape: .array,
                    defaults: defaults
                )
            }
        } else if let data = defaults.data(forKey: Keys.customApplicationProfiles) {
            Self.preserveUnreadableStore(
                data,
                liveKey: Keys.customApplicationProfiles,
                unreadableBackupKey: Self.customApplicationProfilesUnreadableBackupKey,
                defaults: defaults
            )
            customApplicationProfilesStorageIsReadOnly = true
            corruptedKeys.append(Keys.customApplicationProfiles)
        }
        customApplicationProfiles = restoredApplicationProfiles
        ScrollRegionTargetStore.shared.replace(with: restoredApplicationProfiles)

        applicationLanguage = Self.decodeEnumPreference(
            AppLanguage.self,
            forKey: Keys.applicationLanguage,
            from: defaults,
            corrupted: &corruptedKeys
        ) ?? .system
        appIconIdentifier = AppIconIdentifier(
            rawValue: defaults.string(forKey: Keys.appIconIdentifier)
                ?? AppIconIdentifier.facetedDuck.rawValue
        )
        showDockIcon = defaults.object(forKey: Keys.showDockIcon) == nil
            ? true
            : defaults.bool(forKey: Keys.showDockIcon)
        showStatusBarIcon = defaults.object(forKey: Keys.showStatusBarIcon) == nil
            ? true
            : defaults.bool(forKey: Keys.showStatusBarIcon)
        showActionFeedback = defaults.object(forKey: Keys.showActionFeedback) == nil
            ? false
            : defaults.bool(forKey: Keys.showActionFeedback)
        showActionSuccessFeedback = defaults.object(forKey: Keys.showActionSuccessFeedback) == nil
            ? true
            : defaults.bool(forKey: Keys.showActionSuccessFeedback)
        mouseClickOnOKEnabled = defaults.bool(forKey: Keys.mouseClickOnOKEnabled)
        mouseCursorIndicatorEnabled = defaults.object(
            forKey: Keys.mouseCursorIndicatorEnabled
        ) == nil ? true : defaults.bool(forKey: Keys.mouseCursorIndicatorEnabled)
        openMainWindowAtLaunch = defaults.object(forKey: Keys.openMainWindowAtLaunch) == nil
            ? true
            : defaults.bool(forKey: Keys.openMainWindowAtLaunch)
        checksForPreReleaseUpdates = defaults.bool(forKey: Keys.checksForPreReleaseUpdates)
        mainThreadStallDiagnosticsEnabled = defaults.bool(
            forKey: Keys.mainThreadStallDiagnosticsEnabled
        )
        experimentalContinuousRecordingEnabled = defaults.bool(
            forKey: Keys.experimentalContinuousRecordingEnabled
        )
        chromecastAllowSystemReservedKeys = defaults.bool(
            forKey: Keys.chromecastAllowSystemReservedKeys
        )
        chromecastSystemReservedExceptions = Set(
            (defaults.string(forKey: Keys.chromecastSystemReservedExceptions) ?? "")
                .split(separator: ",")
                .map(String.init)
        )
        let resolvedVoiceKeyMode = Self.decodeEnumPreference(
            VoiceKeyMode.self,
            forKey: Keys.voiceKeyMode,
            from: defaults,
            corrupted: &corruptedKeys
        ) ?? .function
        voiceKeyMode = resolvedVoiceKeyMode
        let storedOnboardingVoiceTool = defaults.string(forKey: Keys.onboardingVoiceTool)
        let onboarding = storedOnboardingVoiceTool
            .flatMap(OnboardingVoiceTool.init(rawValue:)) ?? .unselected
        let storedVoiceInputTool = defaults.string(forKey: Keys.voiceInputTool)
        let resolvedVoiceInputTool: VoiceInputTool
        if defaults.object(forKey: Keys.voiceInputTool) == nil {
            resolvedVoiceInputTool = .initial(for: onboarding)
        } else if let persisted = storedVoiceInputTool,
                  let tool = VoiceInputTool(rawValue: persisted) {
            resolvedVoiceInputTool = tool.settingsPageResolution
        } else {
            resolvedVoiceInputTool = .other
        }
        voiceInputTool = resolvedVoiceInputTool
        voiceInputMode = Self.decodeEnumPreference(
            VoiceInputMode.self,
            forKey: Keys.voiceInputMode,
            from: defaults,
            corrupted: &corruptedKeys
        ) ?? .dictation
        let storedAutoSwitchEnabled = defaults.object(
            forKey: Keys.automaticInputSourceSwitchEnabled
        ) != nil
        let storedInputSourceID = defaults.string(forKey: Keys.automaticInputSourceTargetID)
        var resolvedAutomaticInputSourceSwitchEnabled = defaults.bool(
            forKey: Keys.automaticInputSourceSwitchEnabled
        )
        var resolvedInputSourceTargetID = storedInputSourceID?.isEmpty == false
            ? storedInputSourceID
            : nil
        if !storedAutoSwitchEnabled,
           resolvedInputSourceTargetID == nil,
           let legacyInputSourceID = Self.legacyAutomaticInputSourceTargetID(
               storedVoiceInputTool: storedVoiceInputTool,
               storedOnboardingVoiceTool: storedOnboardingVoiceTool
           ) {
            resolvedAutomaticInputSourceSwitchEnabled = true
            resolvedInputSourceTargetID = legacyInputSourceID
            defaults.set(true, forKey: Keys.automaticInputSourceSwitchEnabled)
            defaults.set(legacyInputSourceID, forKey: Keys.automaticInputSourceTargetID)
            AppLogger.shared.write(
                "VOICE INPUT auto_switch_migration phase=completed " +
                    "result=enabled source=legacy_input_method"
            )
        }
        automaticInputSourceSwitchEnabled = resolvedAutomaticInputSourceSwitchEnabled
        automaticInputSourceTargetID = resolvedInputSourceTargetID
        restorePreviousInputSourceEnabled = defaults.object(
            forKey: Keys.restorePreviousInputSourceEnabled
        ) == nil || defaults.bool(forKey: Keys.restorePreviousInputSourceEnabled)
        let resolvedVoiceTriggerShortcut: CustomKeyboardShortcut?
        if let data = defaults.data(forKey: Keys.voiceTriggerShortcut),
           let shortcut = try? JSONDecoder().decode(CustomKeyboardShortcut.self, from: data),
           shortcut.isValidVoiceTriggerShortcut {
            resolvedVoiceTriggerShortcut = shortcut
        } else {
            defaults.removeObject(forKey: Keys.voiceTriggerShortcut)
            resolvedVoiceTriggerShortcut = nil
        }
        voiceTriggerShortcut = resolvedVoiceTriggerShortcut
        // Before the tool picker, Fn taps were an independent preference. A
        // modern explicit generic selection still means hold, even with stale keys.
        let legacyTap = defaults.object(forKey: Keys.voiceInputTool) == nil &&
            (storedOnboardingVoiceTool == nil || storedOnboardingVoiceTool == OnboardingVoiceTool.other.rawValue ||
             storedOnboardingVoiceTool == OnboardingVoiceTool.unselected.rawValue) &&
            resolvedVoiceTriggerShortcut == nil
        let savedTap = defaults.bool(forKey: Keys.voiceFnTapModeEnabled)
        let restoreTap = resolvedVoiceKeyMode == .function && savedTap &&
            (resolvedVoiceInputTool.supportsSavedFnTap || legacyTap)
        voiceFnTapModeEnabled = restoreTap
        if savedTap && resolvedVoiceKeyMode != .function {
            defaults.set(false, forKey: Keys.voiceFnTapModeEnabled)
        }
        if savedTap && resolvedVoiceInputTool != .typeless {
            AppLogger.shared.write(
                "VOICE INPUT fn_tap_restore phase=completed result=\(restoreTap ? "enabled" : "disabled") " +
                    "legacy=\(legacyTap)"
            )
        }
        siriRemoteScrollArrowReversed = defaults.bool(
            forKey: Keys.siriRemoteScrollArrowReversed
        )
        siriRemoteCursorFeedbackVisible = defaults.object(
            forKey: Keys.siriRemoteCursorFeedbackVisible
        ) == nil ? true : defaults.bool(forKey: Keys.siriRemoteCursorFeedbackVisible)
        siriRemoteTouchEnabled = defaults.object(
            forKey: Keys.siriRemoteTouchEnabled
        ) == nil ? true : defaults.bool(forKey: Keys.siriRemoteTouchEnabled)
        siriRemoteEnabled = defaults.bool(forKey: Keys.siriRemoteEnabled)
        siriRemoteNeedsUserAction = defaults.bool(forKey: Keys.siriRemoteNeedsUserAction)
        // 首次运行默认开启：私有包只会被编入有该硬件的构建，让用户先找开关再测试没有意义。
        chromecastEnabled = defaults.object(forKey: Keys.chromecastEnabled) == nil
            ? true
            : defaults.bool(forKey: Keys.chromecastEnabled)
        chromecastVoiceMode = Self.decodeEnumPreference(
            ChromecastVoiceMode.self,
            forKey: Keys.chromecastVoiceMode,
            from: defaults,
            corrupted: &corruptedKeys
        ) ?? .productDefault
        let storedTranscriptHistoryEnabled = defaults.bool(
            forKey: Keys.localTranscriptHistoryEnabled
        )
        localTranscriptHistoryEnabled = storedTranscriptHistoryEnabled
        localOriginalAudioRecordingEnabled = storedTranscriptHistoryEnabled && defaults.bool(
            forKey: Keys.localOriginalAudioRecordingEnabled
        )
        localTranscriptAllowedBundleIdentifiers =
            TranscriptAccessPolicy.sanitizedAllowedBundleIdentifiers(
                defaults.stringArray(forKey: Keys.localTranscriptAllowedBundleIdentifiers) ?? []
            )
        continuousRecordingPowerBindingBackup = Self.decodeSetting(
            ConfiguredButtonAction.self,
            forKey: Keys.continuousRecordingPowerBindingBackup,
            from: defaults,
            corrupted: &corruptedKeys
        )
        totalButtonPressCount = (
            defaults.object(forKey: Keys.totalButtonPressCount) as? NSNumber
        )?.uint64Value ?? 0
        totalVoiceDuration = defaults.object(forKey: Keys.totalVoiceDuration) == nil
            ? 0
            : max(0, defaults.double(forKey: Keys.totalVoiceDuration))
        dailyStatistics = Self.decodeSetting(
            [String: DailyUsageStatistics].self,
            forKey: Keys.dailyStatistics,
            from: defaults,
            corrupted: &corruptedKeys
        ) ?? [:]
        voiceSessionRanking = Self.normalizedVoiceSessionRanking(
            Self.decodeSetting(
                [VoiceSessionUsageRecord].self,
                forKey: Keys.voiceSessionRanking,
                from: defaults,
                corrupted: &corruptedKeys
            ) ?? []
        )
        trustedPhoneIdentityFingerprints = Set(
            defaults.stringArray(forKey: Keys.trustedPhoneIdentityFingerprints) ?? []
        )
        onboardingCompletedVersion = defaults.integer(forKey: Keys.onboardingCompletedVersion)
        twoKeyClickOnboardingSeen = defaults.bool(forKey: Keys.twoKeyClickOnboardingSeen)
        twoKeyClickGuideSeen = defaults.bool(forKey: Keys.twoKeyClickGuideSeen)
        let persistedOnboardingStep = defaults.string(forKey: Keys.onboardingStep)
            .flatMap(OnboardingStep.init(rawValue:))
            ?? .welcome
        // Older builds persisted a separate control-method page. The new flow owns
        // both physical and companion choices on the control-source page, so resume
        // those interrupted sessions there without discarding the selected source.
        onboardingStep = persistedOnboardingStep.normalized
        let persistedControlMethod = defaults.string(forKey: Keys.onboardingControlMethod)
            .flatMap(OnboardingControlMethod.init(rawValue:))
            ?? (persistedOnboardingStep == .welcome ||
                persistedOnboardingStep == .voiceTool ||
                persistedOnboardingStep == .remoteAvailability ||
                persistedOnboardingStep == .controlMethod
                ? .unselected
                : .physicalRemote)
        onboardingControlMethod = persistedControlMethod
        onboardingControlSource = defaults.string(forKey: Keys.onboardingControlSource)
            .flatMap(OnboardingControlSource.init(rawValue:))
            ?? OnboardingControlSource.migrated(from: persistedControlMethod)
        let persistedXiaomiRemoteModel = defaults.string(
            forKey: Keys.onboardingXiaomiRemoteModel
        )
        let decodedXiaomiRemoteModel = persistedXiaomiRemoteModel
            .flatMap(OnboardingXiaomiRemoteModel.init(rawValue:))
        onboardingXiaomiRemoteModel = decodedXiaomiRemoteModel
        if persistedXiaomiRemoteModel != nil, decodedXiaomiRemoteModel == nil {
            AppLogger.shared.write(
                "SETTINGS onboarding_xiaomi_model phase=discarded reason=invalid_value"
            )
        }
        onboardingAppleRemoteGeneration = defaults.string(
            forKey: Keys.onboardingAppleRemoteGeneration
        ).flatMap(OnboardingAppleRemoteGeneration.init(rawValue:))
        onboardingRemoteAvailability = defaults.string(
            forKey: Keys.onboardingRemoteAvailability
        )
            .flatMap(OnboardingRemoteAvailability.init(rawValue:))
            ?? {
                switch persistedControlMethod {
                case .physicalRemote:
                    return .hasRemote
                case .iPhoneApp, .webRemote:
                    return .noRemote
                case .unselected:
                    return .unselected
                }
            }()
        let persistedOnboardingVoiceTool = defaults.string(forKey: Keys.onboardingVoiceTool)
        if persistedOnboardingVoiceTool == "chatterfly" {
            defaults.set(OnboardingVoiceTool.other.rawValue, forKey: Keys.onboardingVoiceTool)
            AppLogger.shared.write("ONBOARDING VOICE_TOOL migrated_from=chatterfly to=other")
        }
        onboardingVoiceTool = persistedOnboardingVoiceTool
            .map { OnboardingVoiceTool(rawValue: $0) ?? .other }
            ?? .unselected
        onboardingVoiceBindingPreference = defaults.string(
            forKey: Keys.onboardingVoiceBindingPreference
        )
            .flatMap(OnboardingVoiceBindingPreference.init(rawValue:))
            ?? .documentedDefault
        onboardingPreferredGesture = defaults.string(forKey: Keys.onboardingPreferredGesture)
            .flatMap(VoiceGestureMode.init(rawValue:))
        onboardingRerunSnapshot = Self.decodeSetting(
            OnboardingRerunSnapshot.self,
            forKey: Keys.onboardingRerunSnapshot,
            from: defaults,
            corrupted: &corruptedKeys
        )
        verifiedVoiceToolBinding = Self.decodeSetting(
            VoiceToolUserBinding.self,
            forKey: Keys.onboardingVerifiedVoiceBinding,
            from: defaults,
            corrupted: &corruptedKeys
        )
        stagedVoiceToolBinding = Self.decodeSetting(
            VoiceToolUserBinding.self,
            forKey: Keys.onboardingStagedVoiceBinding,
            from: defaults,
            corrupted: &corruptedKeys
        )
        let savedInteractionSettings = defaults.data(forKey: "buttonInteractionSettings")
        if let savedInteractionSettings {
            if let decoded = try? JSONDecoder().decode(RemoteButtonInteractionSettings.self, from: savedInteractionSettings) {
                interactionSettings = decoded
            } else {
                defaults.set(savedInteractionSettings, forKey: "buttonInteractionSettings.corrupt")
                corruptedKeys.append("buttonInteractionSettings")
                interactionSettings = RemoteButtonInteractionSettings(doubleClickMilliseconds: 0)
            }
        }
        let legacyMappings = RemoteDeviceMappings(
            buttonBindings: buttonBindings,
            buttonShortcuts: buttonShortcuts,
            buttonApplicationProfileIDs: buttonApplicationProfileIDs,
            secondaryButtonBindings: secondaryButtonBindings,
            buttonRapidPressEnabled: buttonRapidPressEnabled,
            interactionSettings: interactionSettings
        )
        let unifiedVersion = defaults.integer(forKey: Self.unifiedBaseBindingsSchemaVersionKey)
        unifiedBaseBindingsStorageIsReadOnly =
            unifiedVersion > Self.currentUnifiedBaseBindingsSchemaVersion
        if unifiedBaseBindingsStorageIsReadOnly {
            if let data = defaults.data(forKey: "unifiedBaseBindings") {
                Self.preserveUnreadableStore(
                    data,
                    liveKey: "unifiedBaseBindings",
                    unreadableBackupKey: Self.unifiedBaseBindingsUnreadableBackupKey,
                    defaults: defaults
                )
            }
            corruptedKeys.append("unifiedBaseBindings")
            unifiedBaseBindings = []
        } else if let data = Self.collectionDataRestoringBackupIfNeeded(
            forKey: "unifiedBaseBindings",
            previousBackupKey: Self.unifiedBaseBindingsPreviousBackupKey,
            unreadableBackupKey: Self.unifiedBaseBindingsUnreadableBackupKey,
            shape: .array,
            defaults: defaults
        ), let decoded = Self.decodeUnifiedBaseBindingsPreservingUnknown(
            data,
            rawObjects: &unifiedBaseBindingRawObjects,
            preservedEntries: &preservedRawUnifiedBaseBindings
        ) {
            unifiedBaseBindings = decoded
            if decoded.isEmpty && !preservedRawUnifiedBaseBindings.isEmpty {
                Self.preserveUnreadableStore(
                    data,
                    liveKey: "unifiedBaseBindings",
                    unreadableBackupKey: Self.unifiedBaseBindingsUnreadableBackupKey,
                    defaults: defaults
                )
                unifiedBaseBindingsStorageIsReadOnly = true
                corruptedKeys.append("unifiedBaseBindings")
                AppLogger.shared.write(
                    "SETTINGS UNIFIED_BINDINGS phase=completed result=preserved_unreadable"
                )
            } else {
                Self.refreshPreviousBackup(
                    data,
                    previousBackupKey: Self.unifiedBaseBindingsPreviousBackupKey,
                    shape: .array,
                    defaults: defaults
                )
            }
        } else if let data = defaults.data(forKey: "unifiedBaseBindings") {
            Self.preserveUnreadableStore(
                data,
                liveKey: "unifiedBaseBindings",
                unreadableBackupKey: Self.unifiedBaseBindingsUnreadableBackupKey,
                defaults: defaults
            )
            unifiedBaseBindingsStorageIsReadOnly = true
            corruptedKeys.append("unifiedBaseBindings")
            unifiedBaseBindings = []
        } else {
            unifiedBaseBindings = []
        }
        let scopedBindingsReadable = !unifiedBaseBindingsStorageIsReadOnly
        var storedRemoteProfilesData = defaults.data(forKey: Keys.remoteDeviceProfiles)
        let storedRemoteProfilesVersion = defaults.integer(
            forKey: Self.remoteProfilesSchemaVersionKey
        )
        remoteProfilesSchemaReadOnly =
            storedRemoteProfilesVersion > Self.currentRemoteProfilesSchemaVersion
        if !remoteProfilesSchemaReadOnly {
            Self.restorePreviousRemoteProfilesIfNeeded(
                data: &storedRemoteProfilesData,
                defaults: defaults
            )
        }
        if remoteProfilesSchemaReadOnly, let storedRemoteProfilesData {
            unreadableStoredRemoteProfiles = storedRemoteProfilesData
            if defaults.data(forKey: Self.unreadableRemoteProfilesBackupKey) == nil {
                defaults.set(storedRemoteProfilesData, forKey: Self.unreadableRemoteProfilesBackupKey)
            }
            corruptedKeys.append(Keys.remoteDeviceProfiles)
            AppLogger.shared.write(
                "SETTINGS REMOTE_PROFILES phase=completed result=preserved_newer_schema " +
                    "stored=\(storedRemoteProfilesVersion) " +
                    "supported=\(Self.currentRemoteProfilesSchemaVersion)"
            )
        }
        let decodedProfiles: [RemoteDeviceProfile]? = {
            guard !remoteProfilesSchemaReadOnly else { return nil }
            guard let storedRemoteProfilesData else { return nil }
            if let decoded = Self.decodeProfilesPreservingUnknown(
                storedRemoteProfilesData,
                rawEntries: &preservedRawProfileEntries,
                rawObjects: &rawProfileObjects
            ) {
                if decoded.isEmpty, !storedRemoteProfilesData.isEmpty {
                    // 空数组按“没有可用档案”处理：保留原始字节，不在加载时覆盖。
                    unreadableStoredRemoteProfiles = storedRemoteProfilesData
                    AppLogger.shared.write(
                        "SETTINGS REMOTE_PROFILES phase=completed result=preserved_empty"
                    )
                }
                return decoded
            }
            unreadableStoredRemoteProfiles = storedRemoteProfilesData
            if defaults.data(forKey: "\(Keys.remoteDeviceProfiles).corrupt") == nil {
                defaults.set(storedRemoteProfilesData, forKey: "\(Keys.remoteDeviceProfiles).corrupt")
            }
            if defaults.data(forKey: Self.unreadableRemoteProfilesBackupKey) == nil {
                defaults.set(storedRemoteProfilesData, forKey: Self.unreadableRemoteProfilesBackupKey)
            }
            corruptedKeys.append(Keys.remoteDeviceProfiles)
            AppLogger.shared.write(
                "SETTINGS REMOTE_PROFILES phase=completed result=preserved_unreadable " +
                    "reason=stored_decode_failed"
            )
            return nil
        }()
        if let decodedProfiles, !decodedProfiles.isEmpty {
            let savedID = defaults.string(forKey: Keys.selectedRemoteProfileID).flatMap(UUID.init(uuidString:))
            let deduplicated = Self.deduplicateRemoteProfiles(
                decodedProfiles,
                selectedProfileID: savedID,
                protectedProfileIDs: protectedRemoteProfileIDs(
                    in: decodedProfiles, scopedBindingsReadable: scopedBindingsReadable
                )
            )
            if defaults.data(forKey: "buttonInteractionMigrationBackup") == nil,
               let original = defaults.data(forKey: Keys.remoteDeviceProfiles) {
                defaults.set(original, forKey: "buttonInteractionMigrationBackup")
            }
            if deduplicated.removedCount > 0 {
                Self.persistRemoteProfilesRecoverySnapshot(
                    decodedProfiles,
                    selectedProfileID: savedID,
                    defaults: defaults
                )
            }
            remoteDeviceProfiles = deduplicated.profiles.map(Self.migratingButtonInteraction)
            let survivingProfileIDs = Set(remoteDeviceProfiles.map(\.id))
            rawProfileObjects = rawProfileObjects.filter { survivingProfileIDs.contains($0.key) }
            if deduplicated.removedCount > 0 {
                AppLogger.shared.write(
                    "SETTINGS REMOTE_PROFILES phase=completed result=deduplicated " +
                        "removed=\(deduplicated.removedCount) remaining=\(deduplicated.profiles.count)"
                )
            }
            if let event = PublicDiagnosticEvent(
                component: "settings", action: "load", phase: "completed", result: "loaded",
                reason: "remote_profiles", source: "app"
            ) { AppLogger.shared.record(event) }
            if let savedID,
               Self.preservedProfileIDs(in: preservedRawProfileEntries).contains(savedID) {
                // 选中项属于当前构建读不出的条目：只临时显示可读档案，保留磁盘选择。
                selectedRemoteProfileIsTransient = true
            }
            selectedRemoteProfileID = deduplicated.profiles.contains {
                $0.id == deduplicated.selectedProfileID
            } ? deduplicated.selectedProfileID : deduplicated.profiles.first?.id
            if let selectedRemoteProfileID,
               let selected = remoteDeviceProfiles.first(where: { $0.id == selectedRemoteProfileID }) {
                buttonBindings = Self.defaultBindings.merging(selected.mappings.parsedButtonBindings) {
                    _, saved in saved
                }
                buttonShortcuts = selected.mappings.parsedButtonShortcuts
                buttonApplicationProfileIDs = selected.mappings.parsedButtonApplicationProfileIDs
                secondaryButtonBindings = selected.mappings.parsedSecondaryButtonBindings
                buttonRapidPressEnabled = selected.mappings.parsedButtonRapidPressEnabled
                interactionSettings = selected.mappings.interactionSettings ?? RemoteButtonInteractionSettings()
            }
        } else {
            var original = RemoteDeviceProfile(
                bluetoothIdentifier: defaults.string(forKey: Keys.peripheralIdentifier).flatMap(UUID.init(uuidString:)),
                mappings: legacyMappings
            )
            if savedInteractionSettings == nil {
                original.mappings.interactionSettings = nil
            }
            let migrated = Self.migratingButtonInteraction(original)
            interactionSettings = migrated.mappings.interactionSettings ?? RemoteButtonInteractionSettings()
            remoteDeviceProfiles = [migrated]
            selectedRemoteProfileID = migrated.id
        }
        let gestureTimingsVersion = defaults.integer(
            forKey: Self.buttonGestureTimingsSchemaVersionKey
        )
        gestureTimingsStorageIsReadOnly =
            gestureTimingsVersion > Self.currentButtonGestureTimingsSchemaVersion
        var storedGestureTimings: [String: RemoteButtonGestureTiming] = [:]
        if gestureTimingsStorageIsReadOnly {
            if let data = defaults.data(forKey: Keys.buttonGestureTimingsByModel) {
                Self.preserveUnreadableStore(
                    data,
                    liveKey: Keys.buttonGestureTimingsByModel,
                    unreadableBackupKey: Self.buttonGestureTimingsUnreadableBackupKey,
                    defaults: defaults
                )
            }
            corruptedKeys.append(Keys.buttonGestureTimingsByModel)
        } else if let data = Self.collectionDataRestoringBackupIfNeeded(
            forKey: Keys.buttonGestureTimingsByModel,
            previousBackupKey: Self.buttonGestureTimingsPreviousBackupKey,
            unreadableBackupKey: Self.buttonGestureTimingsUnreadableBackupKey,
            shape: .dictionary,
            defaults: defaults
        ), let decoded = Self.decodeGestureTimingsPreservingUnknown(
            data,
            rawValues: &gestureTimingRawValues,
            preservedValues: &preservedRawGestureTimings
        ) {
            storedGestureTimings = decoded
            Self.refreshPreviousBackup(
                data,
                previousBackupKey: Self.buttonGestureTimingsPreviousBackupKey,
                shape: .dictionary,
                defaults: defaults
            )
            if Self.containsKnownModelKey(preservedRawGestureTimings) {
                corruptedKeys.append(Keys.buttonGestureTimingsByModel)
            }
        } else if let data = defaults.data(forKey: Keys.buttonGestureTimingsByModel) {
            Self.preserveUnreadableStore(
                data,
                liveKey: Keys.buttonGestureTimingsByModel,
                unreadableBackupKey: Self.buttonGestureTimingsUnreadableBackupKey,
                defaults: defaults
            )
            gestureTimingsStorageIsReadOnly = true
            corruptedKeys.append(Keys.buttonGestureTimingsByModel)
        }
        buttonGestureTimingsByModel = Self.migratedGestureTimings(
            storedGestureTimings,
            profiles: remoteDeviceProfiles,
            selectedProfileID: selectedRemoteProfileID
        )

        let gestureLearningsVersion = defaults.integer(
            forKey: Self.buttonGestureLearningsSchemaVersionKey
        )
        gestureLearningsStorageIsReadOnly =
            gestureLearningsVersion > Self.currentButtonGestureLearningsSchemaVersion
        var storedGestureLearnings: [String: StoredButtonGestureLearning] = [:]
        if gestureLearningsStorageIsReadOnly {
            if let data = defaults.data(forKey: Keys.buttonGestureLearningsByModel) {
                Self.preserveUnreadableStore(
                    data,
                    liveKey: Keys.buttonGestureLearningsByModel,
                    unreadableBackupKey: Self.buttonGestureLearningsUnreadableBackupKey,
                    defaults: defaults
                )
            }
            corruptedKeys.append(Keys.buttonGestureLearningsByModel)
        } else if let data = Self.collectionDataRestoringBackupIfNeeded(
            forKey: Keys.buttonGestureLearningsByModel,
            previousBackupKey: Self.buttonGestureLearningsPreviousBackupKey,
            unreadableBackupKey: Self.buttonGestureLearningsUnreadableBackupKey,
            shape: .dictionary,
            defaults: defaults
        ), let decoded = Self.decodeGestureLearningsPreservingUnknown(
            data,
            rawValues: &gestureLearningRawValues,
            preservedValues: &preservedRawGestureLearnings
        ) {
            storedGestureLearnings = decoded
            Self.refreshPreviousBackup(
                data,
                previousBackupKey: Self.buttonGestureLearningsPreviousBackupKey,
                shape: .dictionary,
                defaults: defaults
            )
        } else if let data = defaults.data(forKey: Keys.buttonGestureLearningsByModel) {
            Self.preserveUnreadableStore(
                data,
                liveKey: Keys.buttonGestureLearningsByModel,
                unreadableBackupKey: Self.buttonGestureLearningsUnreadableBackupKey,
                defaults: defaults
            )
            gestureLearningsStorageIsReadOnly = true
            corruptedKeys.append(Keys.buttonGestureLearningsByModel)
        }
        buttonGestureLearningsByModel = storedGestureLearnings
        applyContinuousRecordingExperimentState(
            enabled: experimentalContinuousRecordingEnabled,
            backup: continuousRecordingPowerBindingBackup
        )
        corruptedSettingKeys = corruptedKeys
        isLoadingStoredSettings = false
        migrateTranscriptAccessPolicyIfNeeded()
        persistRemoteProfiles(updatePreviousBackup: false)
        if let data = try? JSONEncoder().encode(interactionSettings) {
            persistConfigData(data, forKey: "buttonInteractionSettings")
        }
        recoverRemoteProfileDataIfNeeded()
        _ = localUsageLedger
    }

    private func migrateTranscriptAccessPolicyIfNeeded() {
        let storedVersion = defaults.integer(forKey: Keys.localTranscriptPolicyVersion)
        guard storedVersion < Self.currentLocalTranscriptPolicyVersion else { return }
        // This policy version deliberately turns Reflections off for every existing user.
        // Existing archive files stay on disk; the page hides them until the user enables
        // the feature and explicitly allows applications.
        localTranscriptHistoryEnabled = false
        localOriginalAudioRecordingEnabled = false
        localTranscriptAllowedBundleIdentifiers = []
        defaults.set(
            Self.currentLocalTranscriptPolicyVersion,
            forKey: Keys.localTranscriptPolicyVersion
        )
        AppLogger.shared.write(
            "SETTINGS TRANSCRIPT_POLICY phase=migrated result=default_off"
        )
    }

    func setOnboardingStep(_ step: OnboardingStep) {
        let normalizedStep = step.normalized
        guard !isOnboardingComplete, onboardingStep != normalizedStep else { return }
        onboardingStep = normalizedStep
    }

    func recordFirstUseEvent(
        _ kind: FirstUseEventKind,
        step: OnboardingStep,
        failureReason: FirstUseFailureReason? = nil,
        voiceAttemptID: Int? = nil,
        voiceResult: FirstUseVoiceAttemptResult? = nil,
        at date: Date = Date()
    ) {
        let stepStartedAt = defaults.object(forKey: Keys.firstUseStepStartedAt) as? Date ?? date
        let event = FirstUseEvent(
            timestamp: date,
            kind: kind,
            step: step,
            elapsedMilliseconds: max(0, Int(date.timeIntervalSince(stepStartedAt) * 1_000)),
            failureReason: failureReason,
            voiceAttemptID: voiceAttemptID,
            voiceResult: voiceResult
        )
        if kind == .blocked,
           defaults.string(forKey: Keys.firstUseLastSignature) == event.deduplicationSignature {
            return
        }
        var events = firstUseEvents
        events.append(event)
        if events.count > 100 {
            events.removeFirst(events.count - 100)
        }
        if let data = try? JSONEncoder().encode(events) {
            defaults.set(data, forKey: Keys.firstUseEvents)
        }
        defaults.set(event.deduplicationSignature, forKey: Keys.firstUseLastSignature)
        if kind == .entered {
            defaults.set(date, forKey: Keys.firstUseStepStartedAt)
        }

        AppLogger.shared.write(event.runtimeLogMessage)
    }

    var firstUseEvents: [FirstUseEvent] {
        // Deliberately not reported through corruptedSettingKeys: a computed getter can run
        // many times and would append duplicates, and onboarding telemetry is not user
        // configuration that deserves a configuration-loss warning. It still logs and backs
        // up the unreadable bytes, so the loss stays recoverable.
        guard let data = defaults.data(forKey: Keys.firstUseEvents) else { return [] }
        do {
            return try JSONDecoder().decode([FirstUseEvent].self, from: data)
        } catch {
            defaults.set(data, forKey: "\(Keys.firstUseEvents).corrupt")
            AppLogger.shared.write(
                "SETTINGS decode_failed key=\(Keys.firstUseEvents) bytes=\(data.count) error=\(error)"
            )
            return []
        }
    }

    func setOnboardingVoiceTool(_ voiceTool: OnboardingVoiceTool) {
        guard onboardingVoiceTool != voiceTool else { return }
        discardOnboardingVoiceTrial()
        onboardingVoiceTool = voiceTool
        if voiceTool != .unselected {
            voiceInputTool = .initial(for: voiceTool)
            if voiceTool == .other, onboardingRerunSnapshot?.hasLegacyGenericFnTap == true {
                // An explicit generic tool would be interpreted as hold on relaunch.
                defaults.removeObject(forKey: Keys.voiceInputTool)
            }
        }
        onboardingVoiceBindingPreference = .documentedDefault
        onboardingPreferredGesture = nil
        stagedVoiceToolBinding = nil
    }

    /// 首次进入向导或重跑时，默认选中「语音输入工具」；已有 Vokie/Typeless 正式选择保持不变。
    func prepareOnboardingVoiceToolSelectionIfNeeded() {
        guard onboardingVoiceTool == .unselected else { return }
        let resolved = voiceInputTool.settingsPageResolution.onboardingTool ?? .other
        setOnboardingVoiceTool(resolved)
        AppLogger.shared.write("ONBOARDING VOICE_TOOL defaulted=\(resolved.rawValue)")
    }

    func setOnboardingVoiceBindingPreference(_ preference: OnboardingVoiceBindingPreference) {
        guard onboardingVoiceBindingPreference != preference else { return }
        discardOnboardingVoiceTrial()
        onboardingVoiceBindingPreference = preference
        stagedVoiceToolBinding = nil
    }

    func setOnboardingPreferredGesture(_ gesture: VoiceGestureMode?) {
        guard onboardingPreferredGesture != gesture else { return }
        discardOnboardingVoiceTrial()
        onboardingPreferredGesture = gesture
        stagedVoiceToolBinding = nil
    }

    func setOnboardingXiaomiRemoteModel(
        _ model: OnboardingXiaomiRemoteModel?,
        source: String = "user"
    ) {
        guard onboardingXiaomiRemoteModel != model else { return }
        onboardingXiaomiRemoteModel = model
        if let model {
            AppLogger.shared.write(
                "ONBOARDING XIAOMI_MODEL selected=\(model.rawValue) source=\(source)"
            )
        }
    }

    func setOnboardingControlSource(_ source: OnboardingControlSource) {
        guard onboardingControlSource != source else { return }
        onboardingControlSource = source
        onboardingControlMethod = source.legacyControlMethod
        switch source {
        case .xiaomiRemote, .siriRemote, .chromecastRemote:
            onboardingRemoteAvailability = .hasRemote
        case .appleCompanion, .webRemote:
            onboardingRemoteAvailability = .noRemote
        case .unselected:
            onboardingRemoteAvailability = .unselected
        }
        discardOnboardingVoiceTrial()
    }

    func setOnboardingAppleRemoteGeneration(_ generation: OnboardingAppleRemoteGeneration?) {
        onboardingAppleRemoteGeneration = generation
        if generation != nil, onboardingControlSource != .siriRemote {
            setOnboardingControlSource(.siriRemote)
        }
    }

    func beginOnboardingVoiceTrial(_ plan: OnboardingVoicePairingPlan) {
        if defaults.data(forKey: Keys.onboardingTrialSnapshot) == nil {
            let snapshot = OnboardingVoiceConfigurationSnapshot(
                voiceKeyMode: voiceKeyMode,
                voiceFnTapModeEnabled: voiceFnTapModeEnabled,
                chromecastVoiceMode: chromecastVoiceMode
            )
            if let data = try? JSONEncoder().encode(snapshot) {
                defaults.set(data, forKey: Keys.onboardingTrialSnapshot)
            }
        }
        stagedVoiceToolBinding = plan.binding
        if let data = try? JSONEncoder().encode(plan.binding) {
            defaults.set(data, forKey: Keys.onboardingStagedVoiceBinding)
        }
        voiceKeyMode = plan.binding.shortcut
        voiceFnTapModeEnabled = plan.fnTapModeEnabled && plan.binding.shortcut == .function
        if let chromecastVoiceMode = plan.chromecastVoiceMode {
            self.chromecastVoiceMode = chromecastVoiceMode
        }
        AppLogger.shared.write(
            "ONBOARDING BINDING staged tool=\(plan.binding.tool.rawValue) " +
                "control_source=\(plan.controlSource.rawValue) " +
                "gesture=\(plan.binding.gestureMode.rawValue) " +
                "shortcut=\(plan.binding.shortcut.rawValue) " +
                "fn_tap=\(plan.fnTapModeEnabled) " +
                "binding_source=\(plan.binding.source.rawValue)"
        )
    }

    func stageLearnedOnboardingBinding(
        shortcut: VoiceKeyMode,
        gesture: VoiceGestureMode
    ) -> OnboardingVoicePairingPlan? {
        let binding = VoiceToolUserBinding(
            tool: onboardingVoiceTool,
            shortcut: shortcut,
            gestureMode: gesture,
            source: .userLearned,
            validationState: .staged,
            verifiedToolVersion: nil,
            verifiedAt: nil
        )
        guard let plan = OnboardingVoicePairingPlan.resolve(
            tool: onboardingVoiceTool,
            controlSource: onboardingControlSource,
            preferredGesture: gesture,
            userBinding: binding
        ) else { return nil }
        beginOnboardingVoiceTrial(plan)
        return plan
    }

    func verifyOnboardingVoiceBinding(at date: Date = Date()) {
        guard let stagedVoiceToolBinding else { return }
        let verified = stagedVoiceToolBinding.verified(at: date)
        verifiedVoiceToolBinding = verified
        self.stagedVoiceToolBinding = nil
        defaults.removeObject(forKey: Keys.onboardingStagedVoiceBinding)
        defaults.removeObject(forKey: Keys.onboardingTrialSnapshot)
        defaults.removeObject(forKey: Keys.onboardingAgentConfigurationPending)
        AppLogger.shared.write(
            "ONBOARDING BINDING verified tool=\(verified.tool.rawValue) " +
                "gesture=\(verified.gestureMode.rawValue) " +
                "shortcut=\(verified.shortcut.rawValue) " +
                "binding_source=\(verified.source.rawValue)"
        )
    }

    func discardOnboardingVoiceTrial() {
        guard let data = defaults.data(forKey: Keys.onboardingTrialSnapshot),
              let snapshot = try? JSONDecoder().decode(
                OnboardingVoiceConfigurationSnapshot.self,
                from: data
              ) else {
            stagedVoiceToolBinding = nil
            defaults.removeObject(forKey: Keys.onboardingStagedVoiceBinding)
            defaults.removeObject(forKey: Keys.onboardingAgentConfigurationPending)
            defaults.removeObject(forKey: Keys.onboardingTrialSnapshot)
            return
        }
        voiceKeyMode = snapshot.voiceKeyMode
        voiceFnTapModeEnabled = snapshot.voiceFnTapModeEnabled && snapshot.voiceKeyMode == .function
        chromecastVoiceMode = snapshot.chromecastVoiceMode
        stagedVoiceToolBinding = nil
        defaults.removeObject(forKey: Keys.onboardingStagedVoiceBinding)
        defaults.removeObject(forKey: Keys.onboardingTrialSnapshot)
        defaults.removeObject(forKey: Keys.onboardingAgentConfigurationPending)
        AppLogger.shared.write("ONBOARDING BINDING discarded reason=trial_not_verified")
    }

    func setOnboardingControlMethod(_ controlMethod: OnboardingControlMethod) {
        if onboardingControlSource == .unselected ||
            onboardingControlSource.legacyControlMethod != controlMethod {
            onboardingControlSource = .migrated(from: controlMethod)
        }
        guard onboardingControlMethod != controlMethod else { return }
        onboardingControlMethod = controlMethod
    }

    func setOnboardingRemoteAvailability(_ availability: OnboardingRemoteAvailability) {
        guard onboardingRemoteAvailability != availability else { return }
        onboardingRemoteAvailability = availability
    }

    /// Keep the entry state across view recreation and interrupted onboarding runs.
    var onboardingSiriRemoteInitiallyEnabled: Bool? {
        defaults.object(forKey: Keys.onboardingSiriRemoteInitiallyEnabled) as? Bool
    }

    func beginOnboardingSiriRemoteTrial() {
        guard onboardingSiriRemoteInitiallyEnabled == nil else { return }
        defaults.set(siriRemoteEnabled, forKey: Keys.onboardingSiriRemoteInitiallyEnabled)
        AppLogger.shared.write(
            "ONBOARDING SIRI_REMOTE phase=started initially_enabled=\(siriRemoteEnabled)"
        )
    }

    func markTwoKeyClickOnboardingSeen() {
        guard !twoKeyClickOnboardingSeen else { return }
        twoKeyClickOnboardingSeen = true
        AppLogger.shared.write("TWO KEY CLICK ONBOARDING seen=true")
    }

    func markTwoKeyClickGuideSeen() {
        guard !twoKeyClickGuideSeen else { return }
        twoKeyClickGuideSeen = true
        AppLogger.shared.write("TWO KEY CLICK GUIDE seen=true")
    }

    func completeOnboarding() {
        recordFirstUseEvent(.completed, step: .complete)
        onboardingStep = .complete
        onboardingCompletedVersion = Self.currentOnboardingVersion
        onboardingRerunSnapshot = nil
        lastOnboardingExitDestination = nil
        pendingOnboardingVoiceKeyMigration = nil
        defaults.removeObject(forKey: Keys.onboardingSiriRemoteInitiallyEnabled)
    }

    func restartOnboarding(returnDestination: OnboardingReturnDestination = .settings) {
        let canReturnToMain = isOnboardingComplete
        // 先丢弃可能残留的试用快照，确保重跑快照记录的是进入前的正式配置。
        discardOnboardingVoiceTrial()
        if canReturnToMain {
            onboardingRerunSnapshot = OnboardingRerunSnapshot(
                completedVersion: onboardingCompletedVersion,
                step: onboardingStep,
                remoteAvailability: onboardingRemoteAvailability,
                controlMethod: onboardingControlMethod,
                controlSource: onboardingControlSource,
                xiaomiRemoteModel: onboardingXiaomiRemoteModel,
                appleRemoteGeneration: onboardingAppleRemoteGeneration,
                voiceTool: onboardingVoiceTool,
                voiceBindingPreference: onboardingVoiceBindingPreference,
                preferredGesture: onboardingPreferredGesture,
                verifiedVoiceBinding: verifiedVoiceToolBinding,
                voiceKeyMode: voiceKeyMode,
                voiceFnTapModeEnabled: voiceFnTapModeEnabled,
                chromecastVoiceMode: chromecastVoiceMode,
                selectedAudioDeviceUID: selectedAudioDeviceUID,
                outputVolumePercent: outputVolumePercent,
                customMappingEnabled: customMappingEnabled,
                returnDestination: returnDestination,
                voiceInputTool: isLegacyGenericTap ? nil : voiceInputTool,
                automaticInputSourceSwitchEnabled: automaticInputSourceSwitchEnabled,
                pendingUpgradeInputSource: defaults.bool(forKey: Keys.pendingUpgradeInputSource),
                automaticInputSourceTargetID: automaticInputSourceTargetID,
                restorePreviousInputSourceEnabled: restorePreviousInputSourceEnabled
            )
        }
        lastOnboardingExitDestination = nil
        onboardingVoiceTool = .unselected
        onboardingRemoteAvailability = .unselected
        onboardingControlMethod = .unselected
        onboardingControlSource = .unselected
        onboardingXiaomiRemoteModel = nil
        onboardingAppleRemoteGeneration = nil
        onboardingVoiceBindingPreference = .documentedDefault
        onboardingPreferredGesture = nil
        onboardingStep = .welcome
        onboardingCompletedVersion = 0
        defaults.removeObject(forKey: Keys.firstUseStepStartedAt)
        defaults.removeObject(forKey: Keys.firstUseLastSignature)
        AppLogger.shared.write(
            "ONBOARDING RERUN phase=started result=reset " +
                "return_destination=\(returnDestination.rawValue) can_exit=\(canReturnToMain)"
        )
    }

    /// 关闭已进入过主页面的用户重新运行的向导，并恢复进入前的正式向导状态。
    @discardableResult
    func cancelOnboardingRerun() -> Bool {
        guard let snapshot = onboardingRerunSnapshot else {
            AppLogger.shared.write(
                "ONBOARDING RERUN phase=ignored result=rejected reason=no_snapshot"
            )
            return false
        }
        discardOnboardingVoiceTrial()
        onboardingVoiceTool = snapshot.voiceTool
        onboardingRemoteAvailability = snapshot.remoteAvailability
        onboardingControlMethod = snapshot.controlMethod
        onboardingControlSource = snapshot.controlSource
        onboardingXiaomiRemoteModel = snapshot.xiaomiRemoteModel
        onboardingAppleRemoteGeneration = snapshot.appleRemoteGeneration
        onboardingVoiceBindingPreference = snapshot.voiceBindingPreference
        onboardingPreferredGesture = snapshot.preferredGesture
        verifiedVoiceToolBinding = snapshot.verifiedVoiceBinding
        voiceKeyMode = snapshot.voiceKeyMode
        voiceFnTapModeEnabled = snapshot.voiceFnTapModeEnabled && snapshot.voiceKeyMode == .function
        chromecastVoiceMode = snapshot.chromecastVoiceMode
        selectedAudioDeviceUID = snapshot.selectedAudioDeviceUID
        outputVolumePercent = snapshot.outputVolumePercent
        customMappingEnabled = snapshot.customMappingEnabled
        if let voiceInputTool = snapshot.voiceInputTool {
            self.voiceInputTool = voiceInputTool
        } else {
            voiceInputTool = .initial(for: snapshot.voiceTool)
            if voiceInputTool == .other && usesRestoredFnTap { defaults.removeObject(forKey: Keys.voiceInputTool) }
        }
        automaticInputSourceSwitchEnabled = snapshot.automaticInputSourceSwitchEnabled ?? false
        automaticInputSourceTargetID = snapshot.automaticInputSourceTargetID
        if snapshot.pendingUpgradeInputSource == true {
            defaults.set(true, forKey: Keys.pendingUpgradeInputSource)
        }
        restorePreviousInputSourceEnabled = snapshot.restorePreviousInputSourceEnabled ?? true
        lastOnboardingExitDestination = snapshot.returnDestination
        onboardingCompletedVersion = snapshot.completedVersion
        onboardingStep = snapshot.step
        onboardingRerunSnapshot = nil
        defaults.removeObject(forKey: Keys.onboardingSiriRemoteInitiallyEnabled)
        AppLogger.shared.write(
            "ONBOARDING RERUN phase=completed result=exited_to_main_surface " +
                "reason=user_close return_destination=\(snapshot.returnDestination.rawValue)"
        )
        return true
    }

    /// Re-enters the real verification page without clearing the user's saved device,
    /// mappings, audio choice, or other onboarding selections.
    func prepareOnboardingForAgentConfiguration() {
        discardOnboardingVoiceTrial()
        onboardingCompletedVersion = 0
        onboardingStep = .voiceTest
    }

    func consumePendingOnboardingVoiceKeyMigration() -> VoiceKeyMode? {
        let pending = pendingOnboardingVoiceKeyMigration
        pendingOnboardingVoiceKeyMigration = nil
        return pending
    }

    private static func restoreInterruptedOnboardingTrial(in defaults: UserDefaults) {
        guard !defaults.bool(forKey: Keys.onboardingAgentConfigurationPending) else { return }
        guard let data = defaults.data(forKey: Keys.onboardingTrialSnapshot),
              let snapshot = try? JSONDecoder().decode(
                OnboardingVoiceConfigurationSnapshot.self,
                from: data
              ) else {
            defaults.removeObject(forKey: Keys.onboardingStagedVoiceBinding)
            defaults.removeObject(forKey: Keys.onboardingTrialSnapshot)
            return
        }
        defaults.set(snapshot.voiceKeyMode.rawValue, forKey: Keys.voiceKeyMode)
        defaults.set(
            snapshot.voiceFnTapModeEnabled && snapshot.voiceKeyMode == .function,
            forKey: Keys.voiceFnTapModeEnabled
        )
        defaults.set(snapshot.chromecastVoiceMode.rawValue, forKey: Keys.chromecastVoiceMode)
        defaults.removeObject(forKey: Keys.onboardingStagedVoiceBinding)
        defaults.removeObject(forKey: Keys.onboardingTrialSnapshot)
        AppLogger.shared.write("ONBOARDING BINDING restored reason=interrupted_trial")
    }

    func action(for button: RemoteButton) -> ButtonAction {
        configuredAction(for: button, trigger: .singleClick).action
    }

    func action(for button: RemoteButton, profileID: UUID?) -> ButtonAction {
        configuredAction(for: button, trigger: .singleClick, profileID: profileID).action
    }

    func setAction(_ action: ButtonAction, for button: RemoteButton) {
        buttonBindings[button] = action
    }

    func shortcut(for button: RemoteButton) -> CustomKeyboardShortcut? {
        buttonShortcuts[button]
    }

    func shortcut(for button: RemoteButton, profileID: UUID?) -> CustomKeyboardShortcut? {
        guard let profileID, profileID != selectedRemoteProfileID,
              let profile = remoteDeviceProfiles.first(where: { $0.id == profileID })
        else { return shortcut(for: button) }
        return profile.mappings.parsedButtonShortcuts[button]
    }

    func setShortcut(_ shortcut: CustomKeyboardShortcut?, for button: RemoteButton) {
        buttonShortcuts[button] = shortcut
    }

    func applicationProfileID(for button: RemoteButton) -> UUID? {
        buttonApplicationProfileIDs[button]
    }

    func applicationProfileID(for button: RemoteButton, profileID: UUID?) -> UUID? {
        guard let profileID, profileID != selectedRemoteProfileID,
              let profile = remoteDeviceProfiles.first(where: { $0.id == profileID })
        else { return applicationProfileID(for: button) }
        return profile.mappings.parsedButtonApplicationProfileIDs[button]
    }

    func allowsRapidPress(for button: RemoteButton) -> Bool {
        buttonRapidPressEnabled[button] ?? false
    }

    func allowsRapidPress(for button: RemoteButton, profileID: UUID?) -> Bool {
        guard let profileID, profileID != selectedRemoteProfileID,
              let profile = remoteDeviceProfiles.first(where: { $0.id == profileID })
        else { return allowsRapidPress(for: button) }
        return profile.mappings.parsedButtonRapidPressEnabled[button] ?? false
    }

    func setAllowsRapidPress(_ enabled: Bool, for button: RemoteButton) {
        if enabled {
            buttonRapidPressEnabled[button] = true
        } else {
            buttonRapidPressEnabled.removeValue(forKey: button)
        }
    }

    func customApplicationProfile(id: UUID?) -> CustomApplicationProfile? {
        guard let id else { return nil }
        return customApplicationProfiles.first(where: { $0.id == id })
    }

    @discardableResult
    func addCustomApplicationProfile(_ profile: CustomApplicationProfile) -> UUID {
        customApplicationProfiles.append(profile)
        return profile.id
    }

    func updateCustomApplicationProfile(_ profile: CustomApplicationProfile) {
        guard let index = customApplicationProfiles.firstIndex(where: { $0.id == profile.id }) else {
            return
        }
        let previous = customApplicationProfiles[index]
        customApplicationProfiles[index] = profile
        if profile.accessibilityTarget != nil && profile.accessibilityTarget != previous.accessibilityTarget {
            markPortableApplicationVerified(profile.id)
        }
    }

    /// 移除一个 APP 档案。调用方必须先确认没有任何绑定指向它，
    /// 否则那些按键会静默变成「尚未选择 APP」。
    func removeCustomApplicationProfile(id: UUID) {
        guard customApplicationProfiles.contains(where: { $0.id == id }) else { return }
        customApplicationProfiles.removeAll { $0.id == id }
        if portablePendingApplications.contains(id.uuidString) {
            var pending = portablePendingApplications
            pending.remove(id.uuidString)
            defaults.set(pending.sorted(), forKey: "portableTransferPendingApplications")
        }
        objectWillChange.send()
    }

    func configuredBaseAction(
        for button: RemoteButton,
        trigger: ButtonTrigger
    ) -> ConfiguredButtonAction {
        if let binding = unifiedBaseBindings.first(where: {
            $0.remoteProfileID == selectedRemoteProfileID && $0.button == button && $0.trigger == trigger
        }) { return binding.configured }
        if let binding = unifiedBaseBindings.first(where: {
            $0.remoteProfileID == nil && $0.button == button && $0.trigger == trigger
        }) { return binding.configured }
        if trigger == .singleClick {
            return ConfiguredButtonAction(
                action: buttonBindings[button] ?? .disabled,
                shortcut: buttonShortcuts[button],
                applicationProfileID: applicationProfileID(for: button),
                mouseMoveDistance: buttonMouseMoveDistances[button]
            )
        }
        return secondaryButtonBindings[button]?[trigger] ?? .disabled
    }

    func configuredBaseAction(
        for button: RemoteButton,
        trigger: ButtonTrigger,
        profileID: UUID?
    ) -> ConfiguredButtonAction {
        if let binding = unifiedBaseBindings.first(where: {
            $0.remoteProfileID == profileID && $0.button == button && $0.trigger == trigger
        }) { return binding.configured }
        if let binding = unifiedBaseBindings.first(where: {
            $0.remoteProfileID == nil && $0.button == button && $0.trigger == trigger
        }) { return binding.configured }
        guard let profileID, profileID != selectedRemoteProfileID,
              let profile = remoteDeviceProfiles.first(where: { $0.id == profileID })
        else { return configuredBaseAction(for: button, trigger: trigger) }
        let bindings = profile.mappings.parsedButtonBindings
        let shortcuts = profile.mappings.parsedButtonShortcuts
        if trigger == .singleClick {
            return ConfiguredButtonAction(
                action: bindings[button] ?? Self.defaultBindings[button] ?? .disabled,
                shortcut: shortcuts[button],
                applicationProfileID: profile.mappings.parsedButtonApplicationProfileIDs[button],
                mouseMoveDistance: profile.mappings.parsedButtonMouseMoveDistances[button]
            )
        }
        return profile.mappings.parsedSecondaryButtonBindings[button]?[trigger] ?? .disabled
    }

    func configuredAction(for button: RemoteButton, trigger: ButtonTrigger) -> ConfiguredButtonAction {
        configuredAction(for: button, trigger: trigger, profileID: selectedRemoteProfileID)
    }

    func configuredAction(for button: RemoteButton, trigger: ButtonTrigger,
                          profileID: UUID?) -> ConfiguredButtonAction {
        (configuredActionOverride?(profileID, button, trigger)
            ?? configuredBaseAction(for: button, trigger: trigger, profileID: profileID))
            .normalizedForExecution
    }

    var selectedRemoteProfile: RemoteDeviceProfile? {
        guard let selectedRemoteProfileID else { return nil }
        return remoteDeviceProfiles.first(where: { $0.id == selectedRemoteProfileID })
    }

    func selectRemoteProfile(_ profileID: UUID, persistSelection: Bool = true) {
        guard let profile = remoteDeviceProfiles.first(where: { $0.id == profileID }) else { return }
        if persistSelection, profileID == selectedRemoteProfileID {
            guard selectedRemoteProfileIsTransient, !remoteProfileStorageIsReadOnly else { return }
            // 自动回退可能只改变当前显示；用户手动点选同一条档案时，必须把
            // 偏好重新落到磁盘，否则下次启动仍会回到旧档案。
            selectedRemoteProfileIsTransient = false
            defaults.set(profileID.uuidString, forKey: Keys.selectedRemoteProfileID)
            return
        }
        guard profileID != selectedRemoteProfileID else { return }
        persistsSelectedRemoteProfile = persistSelection
        selectedRemoteProfileIsTransient = !persistSelection
        selectedRemoteProfileID = profileID
        loadRemoteProfileMappings(profile)
        persistsSelectedRemoteProfile = true
        recoverMissingShortcutsFromHistoricalSnapshotsIfNeeded()
    }

    /// 把档案映射加载到当前编辑/执行内存态。合并后即使选中 ID 不变，档案内容也可能已补齐，
    /// 必须重新加载，否则下一次编辑会用旧内存覆盖刚合并的用户配置。
    private func loadRemoteProfileMappings(_ profile: RemoteDeviceProfile) {
        isLoadingRemoteProfile = true
        buttonBindings = Self.defaultBindings.merging(profile.mappings.parsedButtonBindings) {
            _, saved in saved
        }
        buttonShortcuts = profile.mappings.parsedButtonShortcuts
        buttonApplicationProfileIDs = profile.mappings.parsedButtonApplicationProfileIDs
        buttonMouseMoveDistances = profile.mappings.parsedButtonMouseMoveDistances
        secondaryButtonBindings = profile.mappings.parsedSecondaryButtonBindings
        buttonRapidPressEnabled = profile.mappings.parsedButtonRapidPressEnabled
        interactionSettings = profile.mappings.interactionSettings ?? RemoteButtonInteractionSettings()
        isLoadingRemoteProfile = false
    }

    /// 临时显示时，磁盘偏好可能指向另一条档案。合并替换表也要更新它，
    /// 否则重启后原 ID 已不存在，选中项会退回第一条。
    private func remapPersistedSelectedProfile(_ replacements: [UUID: UUID]) {
        guard let persisted = defaults.string(forKey: Keys.selectedRemoteProfileID)
            .flatMap(UUID.init(uuidString:)),
              let kept = replacements[persisted]
        else { return }
        defaults.set(kept.uuidString, forKey: Keys.selectedRemoteProfileID)
        AppLogger.shared.write(
            "SETTINGS REMOTE_PROFILES phase=completed result=selection_remapped"
        )
    }

    @discardableResult
    func registerBluetoothRemote(identifier: UUID) -> UUID {
        if let existing = remoteDeviceProfiles.first(where: { $0.bluetoothIdentifier == identifier }) {
            return existing.id
        }
        if let index = hidOnlyProfileIndex(matching: identifier) {
            preserveRemoteProfilesBeforeMerge()
            remoteDeviceProfiles[index].bluetoothIdentifier = identifier
            AppLogger.shared.write(
                "SETTINGS REMOTE_PROFILE_PAIR phase=completed result=linked " +
                    "reason=hid_fingerprint_match"
            )
            return remoteDeviceProfiles[index].id
        }
        // 只收养完全没有 HID 指纹的临时档案。已有 HID 指纹的档案可能属于另一只
        // 同型号遥控器，不能仅凭「型号未知」就把蓝牙标识写进去。
        if let index = remoteDeviceProfiles.firstIndex(where: {
            $0.bluetoothIdentifier == nil && $0.hidFingerprint == nil && $0.model == .unknown
        }) {
            remoteDeviceProfiles[index].bluetoothIdentifier = identifier
            return remoteDeviceProfiles[index].id
        }
        let profile = RemoteDeviceProfile(
            bluetoothIdentifier: identifier,
            mappings: Self.defaultRemoteMappings()
        )
        remoteDeviceProfiles.append(profile)
        return profile.id
    }

    private func hidOnlyProfileIndex(matching identifier: UUID) -> Int? {
        let fingerprints = RemoteIdentityFingerprint.candidates(for: identifier)
        let matches = remoteDeviceProfiles.indices.filter { index in
            remoteDeviceProfiles[index].hidFingerprint.map(fingerprints.contains) == true
        }
        guard matches.count == 1, let index = matches.first else { return nil }
        let profile = remoteDeviceProfiles[index]
        guard profile.bluetoothIdentifier == nil, !profile.model.usesPrivateAdapter else {
            return nil
        }
        return index
    }

    /// 将 HID-only 档案绑定到 HID 指纹已经证明是同一物理设备的 BLE identifier。
    ///
    /// 只用于档案还没有 BLE 字段的首次绑定；已有 identifier 的替换必须走
    /// `replaceBluetoothIdentifier`，避免两条路径对旧值和恢复预算产生不同语义。
    @discardableResult
    func linkBluetoothIdentifier(for profileID: UUID, with identifier: UUID) -> Bool {
        guard let index = remoteDeviceProfiles.firstIndex(where: { $0.id == profileID }) else {
            return false
        }
        guard remoteDeviceProfiles[index].bluetoothIdentifier == nil,
              let fingerprint = remoteDeviceProfiles[index].hidFingerprint,
              RemoteIdentityFingerprint.candidates(for: identifier).contains(fingerprint),
              remoteDeviceProfiles[index].model == .unknown ||
                  remoteDeviceProfiles[index].model == .rc001 ||
                  remoteDeviceProfiles[index].model == .rc003
        else { return false }
        guard !remoteDeviceProfiles.contains(where: {
            $0.id != profileID && $0.bluetoothIdentifier == identifier
        }) else { return false }
        preserveRemoteProfilesBeforeMerge()
        remoteDeviceProfiles[index].bluetoothIdentifier = identifier
        AppLogger.shared.write(
            "SETTINGS REMOTE_IDENTITY phase=completed result=linked reason=hid_fingerprint_match"
        )
        return true
    }

    /// 将同一物理设备的新 CoreBluetooth identifier 写回已有档案。
    ///
    /// 调用方必须已经用 HID 指纹证明当前 BLE 设备与档案是同一物理设备。这里再次拒绝
    /// 已被其他档案占用的 identifier，避免新设备或重复数据造成串台；映射和其他字段不动。
    @discardableResult
    func replaceBluetoothIdentifier(for profileID: UUID, with identifier: UUID) -> UUID? {
        guard let index = remoteDeviceProfiles.firstIndex(where: { $0.id == profileID }) else {
            return nil
        }
        let previousIdentifier = remoteDeviceProfiles[index].bluetoothIdentifier
        guard previousIdentifier != identifier else { return nil }
        guard !remoteDeviceProfiles.contains(where: {
            $0.id != profileID && $0.bluetoothIdentifier == identifier
        }) else { return nil }
        remoteDeviceProfiles[index].bluetoothIdentifier = identifier
        AppLogger.shared.write(
            "SETTINGS REMOTE_IDENTITY phase=completed result=replaced reason=hid_fingerprint_match"
        )
        return previousIdentifier
    }

    @discardableResult
    func registerHIDRemote(fingerprint: String) -> UUID {
        // Apple/Chromecast 档案使用私有链路，即使残留同一指纹也不能接管 HID 设备。
        if let existing = remoteDeviceProfiles.first(where: {
            $0.hidFingerprint == fingerprint && !$0.model.usesPrivateAdapter
        }) {
            return existing.id
        }
        let matches = remoteDeviceProfiles.indices.filter { index in
            let profile = remoteDeviceProfiles[index]
            guard !profile.model.usesPrivateAdapter, let identifier = profile.bluetoothIdentifier else {
                return false
            }
            return RemoteIdentityFingerprint.candidates(for: identifier).contains(fingerprint)
        }
        if matches.count == 1, let index = matches.first,
           remoteDeviceProfiles[index].hidFingerprint == nil {
            preserveRemoteProfilesBeforeMerge()
            remoteDeviceProfiles[index].hidFingerprint = fingerprint
            AppLogger.shared.write(
                "SETTINGS REMOTE_PROFILE_PAIR phase=completed result=linked " +
                    "reason=bluetooth_identifier_match"
            )
            return remoteDeviceProfiles[index].id
        }
        if let index = remoteDeviceProfiles.firstIndex(where: {
            !$0.model.usesPrivateAdapter && $0.hidFingerprint == nil && $0.bluetoothIdentifier == nil
        }) {
            remoteDeviceProfiles[index].hidFingerprint = fingerprint
            return remoteDeviceProfiles[index].id
        }
        let profile = RemoteDeviceProfile(
            hidFingerprint: fingerprint,
            mappings: Self.defaultRemoteMappings()
        )
        remoteDeviceProfiles.append(profile)
        return profile.id
    }

    @discardableResult
    func registerAppleSiriRemote(
        fingerprint: String,
        model: XiaomiRemoteModel = .appleSiriRemoteA2854
    ) -> UUID {
#if !SAYALL_SIRI_REMOTE_ENABLED
        // Community builds keep this compatibility entry point so old persisted
        // state can be decoded, but never create or expose a Siri Remote profile.
        return registerHIDRemote(fingerprint: fingerprint)
#else
        if let existing = remoteDeviceProfiles.first(where: { $0.hidFingerprint == fingerprint }) {
            return existing.id
        }
        if let index = remoteDeviceProfiles.firstIndex(where: {
            $0.bluetoothIdentifier == nil && $0.hidFingerprint == nil && $0.model == .unknown
        }) {
            remoteDeviceProfiles[index].hidFingerprint = fingerprint
            remoteDeviceProfiles[index].model = model
            ensureGestureTiming(for: model, profileID: remoteDeviceProfiles[index].id)
            return remoteDeviceProfiles[index].id
        }
        let profile = RemoteDeviceProfile(
            model: model,
            hidFingerprint: fingerprint,
            mappings: mappingsForNewRemote()
        )
        remoteDeviceProfiles.append(profile)
        ensureGestureTiming(for: model, profileID: profile.id)
        return profile.id
#endif
    }

    /// 注册 Chromecast 遥控器的设备档案。
    ///
    /// 按**型号**识别，不存任何设备标识：私有包给的 `instanceKey` 是进程内的，写进偏好会每次
    /// 启动都生成新档案，用户的映射就丢了。苹果遥控器用 HID fingerprint，本型号没有稳定的
    /// 宿主侧 HID 指纹，因此以型号为准（同时最多只有一台该型号遥控器）。
    @discardableResult
    func registerChromecastRemote() -> UUID {
        if let existing = remoteDeviceProfiles.first(where: { $0.model == .chromecastVoiceRemote }) {
            return existing.id
        }
        if let index = remoteDeviceProfiles.firstIndex(where: {
            $0.bluetoothIdentifier == nil && $0.hidFingerprint == nil && $0.model == .unknown
        }) {
            remoteDeviceProfiles[index].model = .chromecastVoiceRemote
            ensureGestureTiming(for: .chromecastVoiceRemote, profileID: remoteDeviceProfiles[index].id)
            return remoteDeviceProfiles[index].id
        }
        let profile = RemoteDeviceProfile(
            model: .chromecastVoiceRemote,
            mappings: mappingsForNewRemote()
        )
        remoteDeviceProfiles.append(profile)
        ensureGestureTiming(for: .chromecastVoiceRemote, profileID: profile.id)
        return profile.id
    }

    func profileID(forBluetoothIdentifier identifier: UUID) -> UUID? {
        // 冲突档案可能保留两条相同标识。优先当前选中项，避免用户选中第二张卡片后
        // 按键仍路由到第一条。
        let matches = remoteDeviceProfiles.filter { $0.bluetoothIdentifier == identifier }
        return matches.first(where: { $0.id == selectedRemoteProfileID })?.id
            ?? matches.first?.id
    }

    func profileID(forHIDFingerprint fingerprint: String) -> UUID? {
        let matches = remoteDeviceProfiles.filter { $0.hidFingerprint == fingerprint }
        return matches.first(where: { $0.id == selectedRemoteProfileID })?.id
            ?? matches.first?.id
    }

    /// Resolve the profile that owns a HID report. The reporting device wins over the
    /// monitor's previously assigned profile; a private-adapter profile can never be
    /// the source of a HID report.
    func hidRoutingProfileID(reportedProfileID: UUID?, fingerprint: String) -> UUID? {
        let matches = remoteDeviceProfiles.filter {
            $0.hidFingerprint == fingerprint && !$0.model.usesPrivateAdapter
        }
        if let matched = matches.first(where: { $0.id == selectedRemoteProfileID })?.id
            ?? matches.first?.id {
            return matched
        }
        guard let reportedProfileID,
              let profile = remoteDeviceProfiles.first(where: { $0.id == reportedProfileID }),
              !profile.model.usesPrivateAdapter,
              profile.hidFingerprint == nil || profile.hidFingerprint == fingerprint
        else { return nil }
        return reportedProfileID
    }

    func bindHIDFingerprint(_ fingerprint: String, to profileID: UUID) {
        guard let index = remoteDeviceProfiles.firstIndex(where: { $0.id == profileID }) else { return }
        for candidate in remoteDeviceProfiles.indices where remoteDeviceProfiles[candidate].hidFingerprint == fingerprint {
            remoteDeviceProfiles[candidate].hidFingerprint = nil
        }
        remoteDeviceProfiles[index].hidFingerprint = fingerprint
    }

    private static func defaultRemoteMappings() -> RemoteDeviceMappings {
        RemoteDeviceMappings(
            buttonBindings: defaultBindings,
            buttonShortcuts: [:],
            secondaryButtonBindings: [:]
        )
    }

    /// A new physical remote never inherits another remote's custom mappings.
    ///
    /// Only the first profile created before any profile exists may adopt the legacy
    /// in-memory bindings, because that is the user's existing single-device configuration.
    /// Once any profile exists, a new remote starts from defaults even when it has the same
    /// model. This keeps two same-model remotes independent.
    private func mappingsForNewRemote() -> RemoteDeviceMappings {
        guard selectedRemoteProfile == nil, remoteDeviceProfiles.isEmpty else {
            return Self.defaultRemoteMappings()
        }
        // No selected profile yet: the in-memory bindings are the only configuration
        // the user has, so the first physical remote keeps them.
        return RemoteDeviceMappings(
            buttonBindings: buttonBindings,
            buttonShortcuts: buttonShortcuts,
            buttonApplicationProfileIDs: buttonApplicationProfileIDs,
            buttonMouseMoveDistances: buttonMouseMoveDistances,
            secondaryButtonBindings: secondaryButtonBindings,
            buttonRapidPressEnabled: buttonRapidPressEnabled,
            interactionSettings: interactionSettings
        )
    }

    private struct RemoteProfileDeduplicationResult {
        let profiles: [RemoteDeviceProfile]
        let selectedProfileID: UUID?
        /// 被并掉的档案 → 保留下来的档案。宿主用它迁移自己的运行时映射。
        let replacements: [UUID: UUID]

        var removedCount: Int { replacements.count }
    }

    var privateRemoteProfileReferences: (() -> Set<UUID>?)?

    private func protectedRemoteProfileIDs(
        in profiles: [RemoteDeviceProfile], scopedBindingsReadable: Bool
    ) -> Set<UUID> {
        guard scopedBindingsReadable else { return Set(profiles.map(\.id)) }
        let local = Set(unifiedBaseBindings.compactMap(\.remoteProfileID))
        #if canImport(SayAllButtonProfiles) || canImport(SayAllMacroRemoteMic)
        // The production stores load after AppSettings. Preserve every possible
        // owner until the components can supply an authoritative reference list.
        if defaults === UserDefaults.standard {
            guard let references = privateRemoteProfileReferences?() else {
                return Set(profiles.map(\.id))
            }
            return local.union(references)
        }
        #endif
        return local
    }

    /// 把同一台遥控器的重复档案并成一条。
    ///
    /// 去重键是 `RemoteDeviceIdentity` 给的稳定身份，不再只看 `hidFingerprint`：
    /// 指纹会随接口、重新配对或指纹算法版本变化，同一台遥控器就会各留一条档案，
    /// 按键页顶部于是出现两张名字和序列号都一样的卡片。
    ///
    /// `preferredProfileIDs` 用来在运行期保护「当前正在用」的档案：刚连上的那条必须
    /// 留下来，其他同身份的旧档案并进去，否则连接状态和编辑目标会指向一条被删掉的档案。
    private static func deduplicateRemoteProfiles(
        _ profiles: [RemoteDeviceProfile],
        selectedProfileID: UUID?,
        preferredProfileIDs: Set<UUID> = [],
        protectedProfileIDs: Set<UUID> = []
    ) -> RemoteProfileDeduplicationResult {
        var result: [RemoteDeviceProfile] = []
        var indicesByIdentity: [String: Int] = [:]
        var conflictedIdentities: Set<String> = []
        var replacements: [UUID: UUID] = [:]
        var selected = selectedProfileID

        for profile in profiles {
            let identity = RemoteDeviceIdentity.key(for: profile)
            guard !conflictedIdentities.contains(identity) else {
                result.append(profile)
                continue
            }
            guard let existingIndex = indicesByIdentity[identity] else {
                indicesByIdentity[identity] = result.count
                result.append(profile)
                continue
            }

            let existing = result[existingIndex]
            if Self.remoteMappingsConflict(existing.mappings, profile.mappings) {
                conflictedIdentities.insert(identity)
                AppLogger.shared.write(
                    "SETTINGS REMOTE_PROFILES phase=completed result=merge_skipped " +
                        "reason=conflicting_mappings"
                )
                result.append(profile)
                continue
            }
            let existingProtected = protectedProfileIDs.contains(existing.id)
            let candidateProtected = protectedProfileIDs.contains(profile.id)
            let keepExisting = existingProtected != candidateProtected
                ? existingProtected
                : Self.shouldKeepRemoteProfile(
                    existing,
                    over: profile,
                    selectedProfileID: selectedProfileID,
                    preferredProfileIDs: preferredProfileIDs
                )
            let kept = keepExisting ? existing : profile
            let discarded = keepExisting ? profile : existing
            if protectedProfileIDs.contains(discarded.id) ||
                (preferredProfileIDs.contains(discarded.id) && protectedProfileIDs.contains(kept.id)) {
                conflictedIdentities.insert(identity)
                result.append(profile)
                AppLogger.shared.write(
                    "SETTINGS REMOTE_PROFILES phase=completed result=merge_skipped " +
                        "reason=scoped_bindings_preserved"
                )
                continue
            }
            result[existingIndex] = Self.mergingRemoteProfile(kept, with: discarded)
            replacements[discarded.id] = kept.id
            // 选中项可能落在被并掉的那条上，跟着搬到留下的那条。
            if selected == discarded.id { selected = kept.id }
        }

        return RemoteProfileDeduplicationResult(
            profiles: result,
            selectedProfileID: selected,
            replacements: replacements
        )
    }

    /// 合并两条同身份档案。留下的一条是主档，缺的字段从另一条补。
    private static func mergingRemoteProfile(
        _ kept: RemoteDeviceProfile,
        with discarded: RemoteDeviceProfile
    ) -> RemoteDeviceProfile {
        var merged = kept
        if merged.model == .unknown, discarded.model != .unknown {
            merged.model = discarded.model
        }
        if merged.lastKnownBluetoothName == nil {
            merged.lastKnownBluetoothName = discarded.lastKnownBluetoothName
        }
        if merged.hardwareIdentity == nil {
            merged.hardwareIdentity = discarded.hardwareIdentity
        }
        if merged.bluetoothIdentifier == nil {
            merged.bluetoothIdentifier = discarded.bluetoothIdentifier
        }
        if merged.hidFingerprint == nil {
            merged.hidFingerprint = discarded.hidFingerprint
        }
        // 旧档案把序列号存成了设备名。这种名字是身份，不是用户起的显示名，
        // 不能搬过来，否则卡片标题会变成一串序列号。
        if merged.customName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
           !discarded.customName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
           RemoteDeviceIdentity.legacyToken(storedName: discarded.customName) == nil {
            merged.customName = discarded.customName
        }
        // 动作载荷和交互设置分别补齐。不能因为主档已有自定义交互设置，就跳过
        // 被并档案的自定义动作；两类配置都属于用户数据。
        if !Self.hasCustomActionMappings(merged.mappings),
           Self.hasCustomActionMappings(discarded.mappings) {
            merged.mappings.buttonBindings = discarded.mappings.buttonBindings
            merged.mappings.buttonShortcuts = discarded.mappings.buttonShortcuts
            merged.mappings.buttonApplicationProfileIDs = discarded.mappings.buttonApplicationProfileIDs
            merged.mappings.buttonMouseMoveDistances = discarded.mappings.buttonMouseMoveDistances
            merged.mappings.secondaryButtonBindings = discarded.mappings.secondaryButtonBindings
            merged.mappings.buttonRapidPressEnabled = discarded.mappings.buttonRapidPressEnabled
        }
        // 交互设置按字段补齐。不能整体替换主档，否则会丢掉迁移生成的按住/连发模式。
        merged.mappings.interactionSettings = Self.mergingInteractionSettings(
            kept: merged.mappings.interactionSettings,
            discarded: discarded.mappings.interactionSettings
        )
        return merged
    }

    /// 主档已有的模式和时间优先；缺失项从旧档补齐。迁移生成的 `repeatSingle`
    /// 也是用户行为配置，不能因为 `hasCustomInteractionSettings` 为 false 就丢弃。
    private static func mergingInteractionSettings(
        kept: RemoteButtonInteractionSettings?,
        discarded: RemoteButtonInteractionSettings?
    ) -> RemoteButtonInteractionSettings? {
        guard let discarded else { return kept }
        var merged = kept ?? RemoteButtonInteractionSettings()
        let defaultTiming = RemoteButtonGestureTiming()
        if merged.doubleClickMilliseconds == defaultTiming.doubleClickMilliseconds,
           discarded.doubleClickMilliseconds != defaultTiming.doubleClickMilliseconds {
            merged.doubleClickMilliseconds = discarded.doubleClickMilliseconds
        }
        if merged.longPressMilliseconds == defaultTiming.longPressMilliseconds,
           discarded.longPressMilliseconds != defaultTiming.longPressMilliseconds {
            merged.longPressMilliseconds = discarded.longPressMilliseconds
        }
        let discardedMigrated = Set(discarded.migratedRepeatButtons ?? [])
        for (button, mode) in discarded.modes where merged.modes[button] == nil {
            merged.modes[button] = mode
            if discardedMigrated.contains(button),
               mode == RemoteButtonHoldMode.repeatSingle.rawValue {
                var migrated = merged.migratedRepeatButtons ?? []
                if !migrated.contains(button) {
                    migrated.append(button)
                }
                merged.migratedRepeatButtons = migrated
            } else {
                merged.migratedRepeatButtons?.removeAll { $0 == button }
            }
        }
        if kept == nil, merged == RemoteButtonInteractionSettings() { return nil }
        return merged
    }

    private static func shouldKeepRemoteProfile(
        _ existing: RemoteDeviceProfile,
        over candidate: RemoteDeviceProfile,
        selectedProfileID: UUID?,
        preferredProfileIDs: Set<UUID> = []
    ) -> Bool {
        // 正在使用的那条优先：它承载着本次连接的设备映射，换掉会让运行时引用悬空。
        if preferredProfileIDs.contains(existing.id) != preferredProfileIDs.contains(candidate.id) {
            return preferredProfileIDs.contains(existing.id)
        }
        if selectedProfileID == existing.id { return true }
        if selectedProfileID == candidate.id { return false }
        return remoteProfileScore(existing) >= remoteProfileScore(candidate)
    }

    private static func remoteProfileScore(_ profile: RemoteDeviceProfile) -> Int {
        (profile.model == .unknown ? 0 : 2) +
            (profile.customName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? 0 : 1) +
            (isDefaultRemoteMappings(profile.mappings) ? 0 : 2)
    }

    /// 旧档案可能只保存部分按键字典；缺失键在运行时继承默认值，比较时也必须先补齐。
    private static func effectiveButtonBindings(
        _ mappings: RemoteDeviceMappings
    ) -> [RemoteButton: ButtonAction] {
        defaultBindings.merging(mappings.parsedButtonBindings) { _, saved in saved }
    }

    private static func isDefaultRemoteMappings(_ mappings: RemoteDeviceMappings) -> Bool {
        effectiveButtonBindings(mappings) == defaultBindings &&
            mappings.parsedButtonShortcuts.isEmpty &&
            mappings.parsedButtonApplicationProfileIDs.isEmpty &&
            mappings.parsedSecondaryButtonBindings.isEmpty &&
            mappings.parsedButtonRapidPressEnabled.isEmpty &&
            (mappings.interactionSettings == nil || mappings.interactionSettings == RemoteButtonInteractionSettings())
    }

    /// Action payloads are the user-authored mapping. Interaction settings include fields
    /// synthesized by the one-time migration, so they are compared separately.
    private static func hasCustomActionMappings(_ mappings: RemoteDeviceMappings) -> Bool {
        effectiveButtonBindings(mappings) != defaultBindings ||
            !mappings.parsedButtonShortcuts.isEmpty ||
            !mappings.parsedButtonApplicationProfileIDs.isEmpty ||
            !mappings.parsedButtonMouseMoveDistances.isEmpty ||
            !mappings.parsedSecondaryButtonBindings.isEmpty ||
            !mappings.parsedButtonRapidPressEnabled.isEmpty
    }

    private static func actionMappingsEqual(
        _ lhs: RemoteDeviceMappings,
        _ rhs: RemoteDeviceMappings
    ) -> Bool {
        effectiveButtonBindings(lhs) == effectiveButtonBindings(rhs) &&
            lhs.parsedButtonShortcuts == rhs.parsedButtonShortcuts &&
            lhs.parsedButtonApplicationProfileIDs == rhs.parsedButtonApplicationProfileIDs &&
            lhs.parsedButtonMouseMoveDistances == rhs.parsedButtonMouseMoveDistances &&
            lhs.parsedSecondaryButtonBindings == rhs.parsedSecondaryButtonBindings &&
            lhs.parsedButtonRapidPressEnabled == rhs.parsedButtonRapidPressEnabled
    }

    /// A migrated profile may contain repeat modes synthesized from old bindings. Those
    /// settings are not a second user-authored configuration and must not block a safe merge.
    private static func hasCustomInteractionSettings(
        _ settings: RemoteButtonInteractionSettings?
    ) -> Bool {
        guard let settings else { return false }
        if settings == RemoteButtonInteractionSettings() { return false }
        guard let migrated = settings.migratedRepeatButtons else { return true }
        guard settings.doubleClickMilliseconds == RemoteButtonGestureTiming().doubleClickMilliseconds,
              settings.longPressMilliseconds == RemoteButtonGestureTiming().longPressMilliseconds
        else { return true }
        return settings.modes.contains { button, value in
            value != RemoteButtonHoldMode.repeatSingle.rawValue || !migrated.contains(button)
        }
    }

    /// Two different custom configurations cannot be merged without choosing one and losing
    /// the other. A single customized side is safe to carry over. Defaults may be filled from
    /// the other side, but two different custom sets must stay independent until resolved.
    private static func remoteMappingsConflict(
        _ lhs: RemoteDeviceMappings,
        _ rhs: RemoteDeviceMappings
    ) -> Bool {
        let lhsHasActions = hasCustomActionMappings(lhs)
        let rhsHasActions = hasCustomActionMappings(rhs)
        if lhsHasActions && rhsHasActions && !actionMappingsEqual(lhs, rhs) {
            return true
        }
        let lhsHasInteraction = hasCustomInteractionSettings(lhs.interactionSettings)
        let rhsHasInteraction = hasCustomInteractionSettings(rhs.interactionSettings)
        if lhsHasInteraction && rhsHasInteraction {
            var lhsSettings = lhs.interactionSettings
            var rhsSettings = rhs.interactionSettings
            lhsSettings?.migratedRepeatButtons = nil
            rhsSettings?.migratedRepeatButtons = nil
            return lhsSettings != rhsSettings
        }
        return false
    }

    func updateRemoteProfile(
        _ profileID: UUID,
        model: XiaomiRemoteModel,
        customName: String
    ) {
        guard let index = remoteDeviceProfiles.firstIndex(where: { $0.id == profileID }) else { return }
        remoteDeviceProfiles[index].model = model
        remoteDeviceProfiles[index].customName = customName.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// The system name is a display cache, never a device identity or a stored numbered label.
    @discardableResult
    func updateRemoteProfileSystemName(
        _ profileID: UUID,
        name: String?,
        serialNumber: String? = nil
    ) -> Bool {
        guard let index = remoteDeviceProfiles.firstIndex(where: { $0.id == profileID }),
              let customName = RemoteDeviceNamePolicy.customName(
                from: name, model: remoteDeviceProfiles[index].model, serialNumber: serialNumber
              ) else { return false }
        var changed = false
        if let observed = RemoteDeviceNamePolicy.observedSystemName(from: name),
           observed != serialNumber, !RemoteDeviceIdentity.looksLikeSerial(observed),
           remoteDeviceProfiles[index].lastKnownBluetoothName != observed {
            remoteDeviceProfiles[index].lastKnownBluetoothName = observed
            changed = true
        }
        if remoteDeviceProfiles[index].customName != customName {
            remoteDeviceProfiles[index].customName = customName
            changed = true
        }
        return changed
    }

    /// 记下序列号的单向摘要，作为这台遥控器的稳定身份。
    ///
    /// 只存摘要，序列号本身既不落盘也不写日志。返回 `true` 表示身份有变化，
    /// 调用方应随后调用 `collapseDuplicateRemoteProfiles` 把历史重复项并掉。
    @discardableResult
    func updateRemoteProfileHardwareIdentity(_ profileID: UUID, serialNumber: String?) -> Bool {
        guard let index = remoteDeviceProfiles.firstIndex(where: { $0.id == profileID }),
              let identity = serialNumber.flatMap(RemoteDeviceIdentity.token(serialNumber:)),
              remoteDeviceProfiles[index].hardwareIdentity != identity
        else { return false }
        remoteDeviceProfiles[index].hardwareIdentity = identity
        return true
    }

    /// 立即收敛重复档案，返回「被并掉的档案 ID → 保留下来的档案 ID」。
    ///
    /// 连接、改名、读到序列号之后都要调一次：只在启动时去重的话，运行期新生成的
    /// 重复档案要等下次启动才消失，用户就一直看到两张一样的卡片。
    @discardableResult
    func collapseDuplicateRemoteProfiles(
        preferring preferredProfileIDs: Set<UUID> = []
    ) -> [UUID: UUID] {
        let result = Self.deduplicateRemoteProfiles(
            remoteDeviceProfiles,
            selectedProfileID: selectedRemoteProfileID,
            preferredProfileIDs: preferredProfileIDs,
            protectedProfileIDs: protectedRemoteProfileIDs(
                in: remoteDeviceProfiles,
                scopedBindingsReadable: !unifiedBaseBindingsStorageIsReadOnly
            )
        )
        guard !result.replacements.isEmpty else { return [:] }
        preserveRemoteProfilesBeforeMerge()
        let previousSelectedID = selectedRemoteProfileID
        remoteDeviceProfiles = result.profiles
        if previousSelectedID != result.selectedProfileID {
            if let selectedID = result.selectedProfileID {
                selectRemoteProfile(
                    selectedID,
                    persistSelection: !selectedRemoteProfileIsTransient
                )
            }
        } else if let selected = selectedRemoteProfile {
            loadRemoteProfileMappings(selected)
        }
        remapScopedBindings(result.replacements)
        remapPersistedSelectedProfile(result.replacements)
        AppLogger.shared.write(
            "SETTINGS REMOTE_PROFILES phase=completed result=deduplicated " +
                "removed=\(result.removedCount) remaining=\(result.profiles.count)"
        )
        return result.replacements
    }

    /// Merge the two records one physical Xiaomi remote can leave behind.
    ///
    /// A BLE registration and an HID registration can create separate profiles for the
    /// same remote. The HID profile owns the button monitor and active mappings; the BLE
    /// profile owns the connection, battery and voice link. Without this reconciliation
    /// the connected card asks the BLE profile for HID readiness, gets no signal and
    /// stays at "状态确认中", while the HID profile's mappings are edited in a different
    /// record.
    ///
    /// Only an unambiguous pair is merged: exactly two profiles of one Xiaomi model, one
    /// HID-only and one BLE-only, with both sides currently live. The HID record is kept,
    /// so its monitor, mappings and selection remain the single source of truth.
    @discardableResult
    func reconcileComplementaryRemoteProfiles(
        connectedProfileIDs: Set<UUID> = [],
        activeHIDProfileIDs: Set<UUID> = []
    ) -> [UUID: UUID] {
        let protectedProfileIDs = protectedRemoteProfileIDs(
            in: remoteDeviceProfiles,
            scopedBindingsReadable: !unifiedBaseBindingsStorageIsReadOnly
        )
        var replacements: [UUID: UUID] = [:]
        for model in [XiaomiRemoteModel.rc001, .rc003] {
            var group = remoteDeviceProfiles.filter { $0.model == model }
            // HID reports do not identify a Xiaomi model. A connected BLE-only record can
            // supply it when the system identity uniquely matches the existing HID record.
            if group.count == 1, let ble = group.first,
               ble.hidFingerprint == nil, connectedProfileIDs.contains(ble.id),
               let identifier = ble.bluetoothIdentifier,
               let index = hidOnlyProfileIndex(matching: identifier),
               remoteDeviceProfiles[index].model == .unknown,
               activeHIDProfileIDs.contains(remoteDeviceProfiles[index].id) {
                group.append(remoteDeviceProfiles[index])
            }
            let hidOnly = group.filter {
                $0.hidFingerprint != nil && $0.bluetoothIdentifier == nil
            }
            let bleOnly = group.filter {
                $0.bluetoothIdentifier != nil && $0.hidFingerprint == nil
            }
            let both = group.filter {
                $0.hidFingerprint != nil && $0.bluetoothIdentifier != nil
            }
            let hidIDs = Set(hidOnly.map(\.id))
            let bleIDs = Set(bleOnly.map(\.id))
            let hidLive = hidIDs.contains { activeHIDProfileIDs.contains($0) }
                || selectedRemoteProfileID.map(hidIDs.contains) == true
            let bleConnected = bleIDs.contains { connectedProfileIDs.contains($0) }

            func logSkip(_ reason: String) {
                AppLogger.shared.write(
                    "SETTINGS REMOTE_PROFILE_PAIR phase=skipped result=not_merged " +
                        "model=\(model.rawValue) reason=\(reason) " +
                        "group_count=\(group.count) hid_only=\(hidOnly.count) " +
                        "ble_only=\(bleOnly.count) both=\(both.count) " +
                        "active_hid=\(hidLive) " +
                        "selected_hid=\(selectedRemoteProfileID.map(hidIDs.contains) == true) " +
                        "connected_ble=\(bleConnected)"
                )
            }

            guard group.count == 2 else {
                logSkip("group_count")
                continue
            }
            if hidOnly.isEmpty, both.count == 1, bleOnly.count == 1,
               let bothProfile = both.first, let bleProfile = bleOnly.first {
                // An older BLE registration can leave a default BLE-only record next to the
                // profile that already owns both transports. The connected BLE identifier must
                // hash to the both-profile HID fingerprint; only then is the split identity
                // proven. The default-field check only proves removal cannot lose user data.
                let bothLive = selectedRemoteProfileID == bothProfile.id
                    || activeHIDProfileIDs.contains(bothProfile.id)
                guard bothLive else {
                    logSkip("both_not_live_or_selected")
                    continue
                }
                guard !connectedProfileIDs.contains(bothProfile.id) else {
                    logSkip("both_ble_connected")
                    continue
                }
                guard connectedProfileIDs.contains(bleProfile.id) else {
                    logSkip("ble_not_connected")
                    continue
                }
                guard Self.bluetoothIdentifierMatchesHIDFingerprint(
                    bleProfile,
                    bothProfile
                ) else {
                    logSkip("identity_mismatch")
                    continue
                }
                guard !protectedProfileIDs.contains(bleProfile.id),
                      Self.defaultBLEOnlyDuplicateIsSafeToRemove(bleProfile)
                else {
                    logSkip("ble_duplicate_has_user_data")
                    continue
                }
                let merged = Self.mergingDefaultBLEDuplicate(into: bothProfile, from: bleProfile)
                guard let index = remoteDeviceProfiles.firstIndex(where: {
                    $0.id == bothProfile.id
                }) else {
                    continue
                }
                preserveRemoteProfilesBeforeMerge()
                let previousSelectedID = selectedRemoteProfileID
                remoteDeviceProfiles[index] = merged
                remoteDeviceProfiles.removeAll { $0.id == bleProfile.id }
                if previousSelectedID == bleProfile.id {
                    selectRemoteProfile(
                        bothProfile.id,
                        persistSelection: !selectedRemoteProfileIsTransient
                    )
                } else if previousSelectedID == bothProfile.id {
                    loadRemoteProfileMappings(merged)
                }
                replacements[bleProfile.id] = bothProfile.id
                AppLogger.shared.write(
                    "SETTINGS REMOTE_PROFILE_PAIR phase=completed result=merged " +
                        "model=\(model.rawValue) kept=both " +
                        "reason=default_ble_duplicate_identity_match"
                )
                continue
            }
            guard hidOnly.count == 1 else {
                logSkip("hid_only_count")
                continue
            }
            guard bleOnly.count == 1 else {
                logSkip("ble_only_count")
                continue
            }
            guard hidLive else {
                logSkip("hid_not_live_or_selected")
                continue
            }
            guard bleConnected else {
                logSkip("ble_not_connected")
                continue
            }
            guard let hid = hidOnly.first, let ble = bleOnly.first,
                  Self.complementaryProfilesMayDescribeTheSameRemote(
                      hid,
                      ble,
                      fingerprintMatches: ble.bluetoothIdentifier
                          .flatMap(hidOnlyProfileIndex(matching:))
                          .map { remoteDeviceProfiles[$0].id == hid.id } == true
                  )
            else {
                logSkip("identity_or_name_conflict")
                continue
            }
            guard !protectedProfileIDs.contains(ble.id),
                  !Self.remoteMappingsConflict(hid.mappings, ble.mappings)
            else {
                logSkip("conflicting_mappings")
                continue
            }

            let merged = Self.mergingRemoteProfile(hid, with: ble)
            guard let index = remoteDeviceProfiles.firstIndex(where: { $0.id == hid.id }) else {
                continue
            }
            preserveRemoteProfilesBeforeMerge()
            let previousSelectedID = selectedRemoteProfileID
            remoteDeviceProfiles[index] = merged
            remoteDeviceProfiles.removeAll { $0.id == ble.id }
            if previousSelectedID == ble.id {
                selectRemoteProfile(
                    hid.id,
                    persistSelection: !selectedRemoteProfileIsTransient
                )
            } else if previousSelectedID == hid.id {
                loadRemoteProfileMappings(merged)
            }
            replacements[ble.id] = hid.id
            AppLogger.shared.write(
                "SETTINGS REMOTE_PROFILE_PAIR phase=completed result=merged " +
                    "model=\(model.rawValue) kept=hid reason=complementary_identity"
            )
        }
        remapScopedBindings(replacements)
        remapPersistedSelectedProfile(replacements)
        return replacements
    }

    /// Two named profiles with different identities must not be paired just because
    /// their model and identifier shapes complement each other.
    private static func complementaryProfilesMayDescribeTheSameRemote(
        _ hid: RemoteDeviceProfile,
        _ ble: RemoteDeviceProfile,
        fingerprintMatches: Bool
    ) -> Bool {
        // 互补形状只能说明「可能是一台设备的两种传输」，不能证明是同一台物理设备。
        // 没有双方一致的稳定身份时保持两条档案，避免两只同型号遥控器共用映射。
        let hidIdentity = hid.hardwareIdentity
            ?? RemoteDeviceIdentity.legacyToken(storedName: hid.customName)
        let bleIdentity = ble.hardwareIdentity
            ?? RemoteDeviceIdentity.legacyToken(storedName: ble.customName)
        if let hidIdentity, let bleIdentity, hidIdentity != bleIdentity { return false }
        guard fingerprintMatches || (hidIdentity?.isEmpty == false && hidIdentity == bleIdentity) else {
            return false
        }
        let hidName = hid.lastKnownBluetoothName?
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let bleName = ble.lastKnownBluetoothName?
            .trimmingCharacters(in: .whitespacesAndNewlines)
        if let hidName, let bleName, !hidName.isEmpty, !bleName.isEmpty, hidName != bleName {
            return false
        }
        let hidCustomName = hid.customName.trimmingCharacters(in: .whitespacesAndNewlines)
        let bleCustomName = ble.customName.trimmingCharacters(in: .whitespacesAndNewlines)
        if !hidCustomName.isEmpty, !bleCustomName.isEmpty, hidCustomName != bleCustomName {
            return false
        }
        return true
    }

    /// The system BLE identifier and the HID `PhysicalDeviceUniqueID` can be the same UUID.
    /// HID profiles store its SHA-256; hashing the BLE identifier with the same rule proves the
    /// two records describe one physical remote before anything is removed.
    ///
    /// 用 `candidates` 而不是单个 `fingerprint`：HID 侧哈希的是系统属性的原始字面量，
    /// 大小写不保证；身份同步路径（`BridgeAppModel.reconcileStaleRemoteIdentity`）已经
    /// 同时接受两个变体，这里必须用同一套判定，否则同一个分裂档案会在一条路径上能修、
    /// 在另一条路径上静默不修。
    private static func bluetoothIdentifierMatchesHIDFingerprint(
        _ ble: RemoteDeviceProfile,
        _ both: RemoteDeviceProfile
    ) -> Bool {
        guard let identifier = ble.bluetoothIdentifier,
              let hidFingerprint = both.hidFingerprint
        else { return false }
        return RemoteIdentityFingerprint.candidates(for: identifier).contains(hidFingerprint)
    }

    /// Identity match proves which two records belong together; this guard proves removing the
    /// BLE-only record cannot discard user edits. The one allowed non-nil field is the migration
    /// marker that older builds wrote to every profile.
    private static func defaultBLEOnlyDuplicateIsSafeToRemove(
        _ ble: RemoteDeviceProfile
    ) -> Bool {
        guard ble.customName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        else { return false }
        let mappings = ble.mappings
        guard mappings.buttonBindings.count == defaultBindings.count,
              mappings.parsedButtonBindings == defaultBindings,
              mappings.buttonShortcuts.isEmpty,
              (mappings.buttonApplicationProfileIDs ?? [:]).isEmpty,
              (mappings.buttonMouseMoveDistances ?? [:]).isEmpty,
              mappings.secondaryButtonBindings.isEmpty,
              (mappings.buttonRapidPressEnabled ?? [:]).isEmpty,
              interactionSettingsAreMigrationOnly(mappings.interactionSettings)
        else { return false }
        return true
    }

    private static func interactionSettingsAreMigrationOnly(
        _ settings: RemoteButtonInteractionSettings?
    ) -> Bool {
        guard let settings else { return true }
        guard settings.isWellFormed,
              settings.doubleClickMilliseconds == 300,
              settings.longPressMilliseconds == 550
        else { return false }
        let migrated = Set(settings.migratedRepeatButtons ?? [])
        guard Set(settings.modes.keys) == migrated else { return false }
        return settings.modes.values.allSatisfy {
            $0 == RemoteButtonHoldMode.repeatSingle.rawValue
        }
    }

    private static func mergingDefaultBLEDuplicate(
        into both: RemoteDeviceProfile,
        from ble: RemoteDeviceProfile
    ) -> RemoteDeviceProfile {
        var merged = both
        merged.bluetoothIdentifier = ble.bluetoothIdentifier
        if merged.lastKnownBluetoothName?
            .trimmingCharacters(in: .whitespacesAndNewlines).isEmpty != false {
            merged.lastKnownBluetoothName = ble.lastKnownBluetoothName
        }
        return merged
    }

    func updateRemoteProfileModel(_ profileID: UUID, model: XiaomiRemoteModel) {
        guard model != .unknown,
              let index = remoteDeviceProfiles.firstIndex(where: { $0.id == profileID }),
              remoteDeviceProfiles[index].model != model
        else { return }
        remoteDeviceProfiles[index].model = model
        ensureGestureTiming(for: model, profileID: profileID)
    }

    func setAction(_ action: ButtonAction, for button: RemoteButton, trigger: ButtonTrigger) {
        guard trigger != .singleClick else {
            setAction(action, for: button)
            return
        }

        var bindings = secondaryButtonBindings[button] ?? [:]
        let shortcut = bindings[trigger]?.shortcut
        let applicationProfileID = bindings[trigger]?.applicationProfileID
        let mouseMoveDistance = bindings[trigger]?.mouseMoveDistance
        bindings[trigger] = ConfiguredButtonAction(
            action: action,
            shortcut: shortcut,
            applicationProfileID: applicationProfileID,
            mouseMoveDistance: mouseMoveDistance
        )
        secondaryButtonBindings[button] = bindings.isEmpty ? nil : bindings
    }

    func setApplicationProfileID(
        _ applicationProfileID: UUID?,
        for button: RemoteButton,
        trigger: ButtonTrigger
    ) {
        guard trigger != .singleClick else {
            buttonApplicationProfileIDs[button] = applicationProfileID
            return
        }
        guard var bindings = secondaryButtonBindings[button], var binding = bindings[trigger] else {
            return
        }
        binding.applicationProfileID = applicationProfileID
        bindings[trigger] = binding
        secondaryButtonBindings[button] = bindings
    }

    func setShortcut(
        _ shortcut: CustomKeyboardShortcut?,
        for button: RemoteButton,
        trigger: ButtonTrigger
    ) {
        guard trigger != .singleClick else {
            setShortcut(shortcut, for: button)
            return
        }
        guard var bindings = secondaryButtonBindings[button], var binding = bindings[trigger] else {
            return
        }
        binding.shortcut = shortcut
        bindings[trigger] = binding
        secondaryButtonBindings[button] = bindings
    }

    func hasSecondaryAction(for button: RemoteButton) -> Bool {
        [.doubleClick, .longPress].contains { trigger in
            configuredAction(for: button, trigger: trigger).action != .disabled
        }
    }

    func hasSecondaryAction(for button: RemoteButton, profileID: UUID?) -> Bool {
        [.doubleClick, .longPress].contains { trigger in
            configuredAction(for: button, trigger: trigger, profileID: profileID).action != .disabled
        }
    }

    func setExperimentalContinuousRecordingEnabled(_ enabled: Bool) {
        let backup = enabled
            ? continuousRecordingPowerBindingBackup ?? configuredAction(for: .power, trigger: .singleClick)
            : continuousRecordingPowerBindingBackup
        applyContinuousRecordingExperimentState(enabled: enabled, backup: backup)
    }

    func resetBindings() {
        if let selectedRemoteProfileID {
            markShortcutRecoveryEvaluated(selectedRemoteProfileID)
        }
        buttonBindings = Self.defaultBindings
        buttonShortcuts = [:]
        unifiedBaseBindings.removeAll { $0.remoteProfileID == selectedRemoteProfileID }
        // Legacy unscoped macros remain available on other devices after this reset.
        if let device = selectedRemoteProfileID {
            for inherited in unifiedBaseBindings.filter({ $0.remoteProfileID == nil }) {
                setBaseBinding(ConfiguredButtonAction(
                    action: inherited.trigger == .singleClick ? Self.defaultBindings[inherited.button] ?? .disabled : .disabled,
                    shortcut: nil), for: inherited.button, trigger: inherited.trigger, profileID: device)
            }
        }
        buttonApplicationProfileIDs = [:]
        secondaryButtonBindings = [:]
        buttonRapidPressEnabled = [:]
        if experimentalContinuousRecordingEnabled {
            continuousRecordingPowerBindingBackup = ConfiguredButtonAction(
                action: .escape,
                shortcut: nil
            )
            setAction(.toggleLongRecording, for: .power, trigger: .singleClick)
        }
    }

    func recordButtonPress(
        control: UsageControl? = nil,
        source: UsageEventSource = .unknown,
        at date: Date = Date(),
        calendar: Calendar = .current
    ) {
        localUsageLedger.recordButton(at: date)
        if totalButtonPressCount < .max {
            totalButtonPressCount += 1
        }

        let key = Self.dayKey(for: date, calendar: calendar)
        var statistics = dailyStatistics[key] ?? DailyUsageStatistics()
        if statistics.buttonPressCount < .max {
            statistics.buttonPressCount += 1
        }
        Self.recordActivityProvenance(
            in: &statistics.metadata,
            startingAt: date,
            endingAt: date,
            calendar: calendar
        )
        Self.addCount(1, for: source.rawValue, to: &statistics.metadata.buttonPressCountBySource)
        if let control {
            Self.addCount(
                1,
                for: control.identifier,
                to: &statistics.metadata.buttonPressCountByControl
            )
        }
        Self.addCount(
            1,
            for: calendar.component(.hour, from: date),
            to: &statistics.metadata.buttonPressCountByHour
        )
        dailyStatistics[key] = statistics
        usageStatisticsNotifier.notifyChange()
    }

    func beginLocalVoiceUsage(at date: Date) {
        localUsageLedger.beginVoice(at: date)
    }

    func recordLocalVoiceSamples(_ count: Int, endingAt date: Date = Date()) {
        localUsageLedger.recordSamples(count, endingAt: date)
    }

    func recordVoiceDuration(
        _ duration: TimeInterval,
        startedAt: Date? = nil,
        source: UsageEventSource = .unknown,
        applicationName: String? = nil,
        at date: Date = Date(),
        calendar: Calendar = .current
    ) {
        let duration = localUsageLedger.finishVoice(fallbackDuration: duration,
            startedAt: startedAt, endedAt: date)
        guard duration.isFinite, duration > 0 else { return }
        totalVoiceDuration = Self.addingDuration(duration, to: totalVoiceDuration)

        let key = Self.dayKey(for: date, calendar: calendar)
        var statistics = dailyStatistics[key] ?? DailyUsageStatistics()
        statistics.voiceDuration = Self.addingDuration(duration, to: statistics.voiceDuration)
        Self.recordActivityProvenance(
            in: &statistics.metadata,
            startingAt: startedAt ?? date,
            endingAt: date,
            calendar: calendar
        )
        statistics.metadata.voiceSessionCount = Self.addingCount(
            1,
            to: statistics.metadata.voiceSessionCount
        )
        Self.addCount(
            1,
            for: source.rawValue,
            to: &statistics.metadata.voiceSessionCountBySource
        )
        let endHour = calendar.component(.hour, from: date)
        Self.addCount(
            1,
            for: endHour,
            to: &statistics.metadata.voiceSessionCountByEndHour
        )
        Self.addDuration(
            duration,
            for: source.rawValue,
            to: &statistics.metadata.voiceDurationBySource
        )
        Self.addDuration(
            duration,
            for: endHour,
            to: &statistics.metadata.voiceDurationByEndHour
        )
        statistics.metadata.longestVoiceSessionDuration = max(
            statistics.metadata.longestVoiceSessionDuration,
            duration
        )
        statistics.metadata.longestVoiceSessionDurationBySource[source.rawValue] = max(
            statistics.metadata.longestVoiceSessionDurationBySource[source.rawValue] ?? 0,
            duration
        )
        dailyStatistics[key] = statistics

        voiceSessionRanking = Self.normalizedVoiceSessionRanking(
            voiceSessionRanking + [VoiceSessionUsageRecord(
                id: UUID(),
                startedAt: startedAt,
                endedAt: date,
                duration: duration,
                source: source,
                applicationName: applicationName
            )]
        )
        usageStatisticsNotifier.notifyChange()
    }

    func usageStatistics(
        for period: UsageStatisticsPeriod,
        at date: Date = Date(),
        calendar: Calendar = .current
    ) -> UsageStatistics {
        switch period {
        case .today:
            return Self.usageStatistics(
                from: dailyStatistics[Self.dayKey(for: date, calendar: calendar)]
            )
        case .thisWeek:
            guard let week = Self.weekInterval(containing: date, calendar: calendar) else {
                return UsageStatistics(buttonPressCount: 0, voiceDuration: 0)
            }
            return usageStatistics(in: week, calendar: calendar)
        case .total:
            return UsageStatistics(
                buttonPressCount: totalButtonPressCount,
                voiceDuration: totalVoiceDuration
            )
        }
    }

    func dailyUsageStatistics(
        endingAt date: Date = Date(),
        days: Int = 7,
        calendar: Calendar = .current
    ) -> [UsageStatisticsBucket] {
        guard days > 0 else { return [] }
        let today = calendar.startOfDay(for: date)
        return (0..<days).reversed().compactMap { offset in
            guard let day = calendar.date(byAdding: .day, value: -offset, to: today) else {
                return nil
            }
            return UsageStatisticsBucket(
                startDate: day,
                statistics: Self.usageStatistics(
                    from: dailyStatistics[Self.dayKey(for: day, calendar: calendar)]
                )
            )
        }
    }

    func weeklyUsageStatistics(
        endingAt date: Date = Date(),
        weeks: Int = 8,
        calendar: Calendar = .current
    ) -> [UsageStatisticsBucket] {
        guard
            weeks > 0,
            let currentWeek = Self.weekInterval(containing: date, calendar: calendar)
        else { return [] }

        return (0..<weeks).reversed().compactMap { offset in
            guard
                let start = calendar.date(
                    byAdding: .day,
                    value: -(offset * 7),
                    to: currentWeek.start
                ),
                let end = calendar.date(byAdding: .day, value: 7, to: start)
            else { return nil }
            return UsageStatisticsBucket(
                startDate: start,
                statistics: usageStatistics(
                    in: DateInterval(start: start, end: end),
                    calendar: calendar
                )
            )
        }
    }

    func weeklyUsageStatisticsSeries(
        endingAt date: Date = Date(),
        recentWeeks: Int = 7,
        calendar: Calendar = .current
    ) -> WeeklyUsageStatisticsSeries {
        let weeklyBuckets = weeklyUsageStatistics(
            endingAt: date,
            weeks: recentWeeks,
            calendar: calendar
        )
        let earlierStatistics = weeklyBuckets.first.map { firstBucket in
            usageStatistics(before: firstBucket.startDate, calendar: calendar)
        } ?? UsageStatistics(buttonPressCount: 0, voiceDuration: 0)
        return WeeklyUsageStatisticsSeries(
            earlierStatistics: earlierStatistics,
            weeklyBuckets: weeklyBuckets
        )
    }

    func usageMetadata(
        for period: UsageStatisticsPeriod,
        at date: Date = Date(),
        calendar: Calendar = .current
    ) -> UsageStatisticsMetadata {
        switch period {
        case .today:
            return Self.usageMetadata(
                from: dailyStatistics[Self.dayKey(for: date, calendar: calendar)]
            )
        case .thisWeek:
            guard let week = Self.weekInterval(containing: date, calendar: calendar) else {
                return UsageStatisticsMetadata()
            }
            return usageMetadata(in: week, calendar: calendar)
        case .total:
            return dailyStatistics.values.reduce(into: UsageStatisticsMetadata()) { result, statistics in
                Self.merge(Self.usageMetadata(from: statistics), into: &result)
            }
        }
    }

    func isPhoneIdentityTrusted(_ fingerprint: String) -> Bool {
        trustedPhoneIdentityFingerprints.contains(fingerprint)
    }

    func trustPhoneIdentity(_ fingerprint: String) {
        guard !fingerprint.isEmpty else { return }
        trustedPhoneIdentityFingerprints.insert(fingerprint)
    }

    func clearTrustedPhoneIdentities() {
        trustedPhoneIdentityFingerprints.removeAll()
    }

    func recordLaunchAndDetectCompletedUpdate(
        currentBuild: String,
        sparkleHadLaunchedBefore: Bool,
        currentSelectableInputSourceID: (() -> String?)? = nil
    ) -> Bool {
        let previousBuild = defaults.string(forKey: Keys.lastLaunchedBuild)
        let completedUpdate: Bool
        if
            let previousBuild,
            let previousBuildNumber = Int(previousBuild),
            let currentBuildNumber = Int(currentBuild)
        {
            completedUpdate = currentBuildNumber > previousBuildNumber
        } else {
            completedUpdate = previousBuild == nil && sparkleHadLaunchedBefore
        }
        if defaults.integer(forKey: Keys.onboardingMigrationVersion) < Self.currentOnboardingVersion {
            let hasPersistedOnboardingState =
                defaults.object(forKey: Keys.onboardingCompletedVersion) != nil ||
                defaults.object(forKey: Keys.onboardingStep) != nil ||
                defaults.object(forKey: Keys.onboardingRemoteAvailability) != nil ||
                defaults.object(forKey: Keys.onboardingControlMethod) != nil ||
                defaults.object(forKey: Keys.onboardingVoiceTool) != nil
            let isExistingInstall = previousBuild != nil ||
                sparkleHadLaunchedBefore ||
                hasPersistedAppConfiguration
            if !isOnboardingComplete, !hasPersistedOnboardingState, isExistingInstall {
                completeOnboarding()
            }
            defaults.set(Self.currentOnboardingVersion, forKey: Keys.onboardingMigrationVersion)
        }

        if defaults.integer(forKey: Keys.onboardingInstallStateMigrationVersion) < Self.currentOnboardingVersion {
            let hasPersistedOnboardingState =
                defaults.object(forKey: Keys.onboardingCompletedVersion) != nil ||
                defaults.object(forKey: Keys.onboardingStep) != nil ||
                defaults.object(forKey: Keys.onboardingRemoteAvailability) != nil ||
                defaults.object(forKey: Keys.onboardingControlMethod) != nil ||
                defaults.object(forKey: Keys.onboardingVoiceTool) != nil
            let isExistingInstall = previousBuild != nil ||
                sparkleHadLaunchedBefore ||
                hasPersistedAppConfiguration
            if !isOnboardingComplete, !hasPersistedOnboardingState, isExistingInstall {
                completeOnboarding()
            }
            defaults.set(Self.currentOnboardingVersion, forKey: Keys.onboardingInstallStateMigrationVersion)
        }

        if defaults.object(forKey: Keys.automaticInputSourceSwitchEnabled) == nil,
           (defaults.string(forKey: Keys.automaticInputSourceTargetID) ?? "").isEmpty {
            let currentID = (currentSelectableInputSourceID
                ?? SystemInputSourceCatalog.currentSelectableInputSourceID)()
            applyAutomaticInputSourceSwitchDefaultIfNeeded(
                currentSelectableInputSourceID: currentID
            )
            // An updater can be frontmost with ABC selected instead of the
            // input method in the user's editor. Recheck this default once.
            if completedUpdate,
               automaticInputSourceTargetID?.hasPrefix("com.apple.keylayout.") ?? true {
                defaults.set(true, forKey: Keys.pendingUpgradeInputSource)
            }
        }
        if defaults.integer(forKey: Keys.automaticInputSourceSwitchMigrationVersion)
            < Self.currentAutomaticInputSourceSwitchMigrationVersion {
            defaults.set(
                Self.currentAutomaticInputSourceSwitchMigrationVersion,
                forKey: Keys.automaticInputSourceSwitchMigrationVersion
            )
        }

        defaults.set(currentBuild, forKey: Keys.lastLaunchedBuild)
        return completedUpdate
    }

    /// 首次启动时确定音量：新装用户按 100%（原始音量），老用户按旧 dB 增益折算，
    /// 例如过去的 10 dB 会迁移成 316%，听感与升级前一致。
    private static func initialOutputVolumePercent(defaults: UserDefaults) -> Double {
        if defaults.object(forKey: Keys.outputVolumePercent) != nil {
            return VirtualAudioOutputLevelPolicy.clampedPercent(
                defaults.double(forKey: Keys.outputVolumePercent)
            )
        }
        guard defaults.object(forKey: Keys.gainDB) != nil else {
            return VirtualAudioOutputLevelPolicy.defaultPercent
        }
        return VirtualAudioOutputLevelPolicy.percent(decibels: defaults.double(forKey: Keys.gainDB))
    }

    private var hasPersistedAppConfiguration: Bool {
        [
            Keys.gainDB,
            Keys.outputVolumePercent,
            Keys.selectedAudioDeviceUID,
            Keys.lastKnownAudioDeviceUID,
            Keys.customMappingEnabled,
            Keys.legacyExclusiveHID,
            Keys.buttonBindings,
            Keys.buttonShortcuts,
            Keys.buttonApplicationProfileIDs,
            Keys.secondaryButtonBindings,
            Keys.customApplicationProfiles,
            Keys.peripheralIdentifier,
            Keys.applicationLanguage,
            Keys.appIconIdentifier,
            Keys.voiceFnTapModeEnabled,
            Keys.voiceKeyMode,
            Keys.voiceTriggerShortcut,
            Keys.voiceInputTool,
            Keys.voiceInputMode,
            Keys.totalButtonPressCount,
            Keys.totalVoiceDuration,
            Keys.dailyStatistics,
            Keys.voiceSessionRanking,
            Keys.trustedPhoneIdentityFingerprints,
        ].contains { defaults.object(forKey: $0) != nil }
    }

    func exportedConfigurationData() throws -> Data {
        let configuration = PersonalizedConfiguration(
            formatVersion: 2,
            gainDB: gainDB,
            selectedAudioDeviceUID: selectedAudioDeviceUID,
            macMicrophoneInputUID: macMicrophoneInputUID,
            macMicrophoneShortcut: macMicrophoneShortcut,
            customMappingEnabled: customMappingEnabled,
            buttonBindings: Dictionary(
                uniqueKeysWithValues: buttonBindings.map { ($0.key.rawValue, $0.value) }
            ),
            buttonShortcuts: Dictionary(
                uniqueKeysWithValues: buttonShortcuts.map { ($0.key.rawValue, $0.value) }
            ),
            unifiedBaseBindings: unifiedBaseBindings,
            buttonApplicationProfileIDs: Dictionary(
                uniqueKeysWithValues: buttonApplicationProfileIDs.map { ($0.key.rawValue, $0.value) }
            ),
            buttonMouseMoveDistances: buttonMouseMoveDistances.isEmpty
                ? nil
                : Dictionary(
                    uniqueKeysWithValues: buttonMouseMoveDistances.map { ($0.key.rawValue, $0.value) }
                ),
            secondaryButtonBindings: Dictionary(
                uniqueKeysWithValues: secondaryButtonBindings.map { button, bindings in
                    (
                        button.rawValue,
                        Dictionary(uniqueKeysWithValues: bindings.map { ($0.key.rawValue, $0.value) })
                    )
                }
            ),
            buttonRapidPressEnabled: buttonRapidPressEnabled.isEmpty
                ? nil
                : Dictionary(
                    uniqueKeysWithValues: buttonRapidPressEnabled.map { ($0.key.rawValue, $0.value) }
                ),
            interactionSettings: interactionSettings,
            buttonGestureTimingsByModel: buttonGestureTimingsByModel,
            buttonGestureLearningsByModel: buttonGestureLearningsByModel.isEmpty
                ? nil
                : buttonGestureLearningsByModel,
            customApplicationProfiles: customApplicationProfiles,
            applicationLanguage: applicationLanguage,
            appIconIdentifier: appIconIdentifier,
            showDockIcon: showDockIcon,
            showStatusBarIcon: showStatusBarIcon,
            showActionFeedback: showActionFeedback,
            showActionSuccessFeedback: showActionSuccessFeedback,
            mouseClickOnOKEnabled: mouseClickOnOKEnabled,
            mouseCursorIndicatorEnabled: mouseCursorIndicatorEnabled,
            openMainWindowAtLaunch: openMainWindowAtLaunch,
            checksForPreReleaseUpdates: checksForPreReleaseUpdates,
            experimentalContinuousRecordingEnabled: experimentalContinuousRecordingEnabled,
            voiceFnTapModeEnabled: voiceFnTapModeEnabled,
            legacyGenericFnTap: isLegacyGenericTap ? true : nil,
            voiceKeyMode: voiceKeyMode,
            voiceTriggerShortcut: voiceTriggerShortcut?.isValidVoiceTriggerShortcut == true
                ? voiceTriggerShortcut
                : nil,
            voiceInputTool: voiceInputTool.rawValue,
            voiceInputMode: voiceInputMode.rawValue,
            automaticInputSourceSwitchEnabled: automaticInputSourceSwitchEnabled,
            automaticInputSourceTargetID: automaticInputSourceTargetID,
            restorePreviousInputSourceEnabled: restorePreviousInputSourceEnabled,
            continuousRecordingPowerBindingBackup: continuousRecordingPowerBindingBackup,
            outputVolumePercent: outputVolumePercent
        )
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return try encoder.encode(configuration)
    }

    // Private modules own their configuration models. These callbacks never carry credentials.
    var configurationSupplementSnapshot: (() throws -> Data?)?
    var configurationSupplementValidate: ((Data) throws -> Void)?
    var configurationSupplementApply: ((Data) throws -> Void)?

    func completeConfigurationSnapshot() throws -> Data {
        var envelope = try JSONSerialization.jsonObject(with: portableLocalSnapshot()) as! [String: Any]
        envelope.removeValue(forKey: Keys.pendingUpgradeInputSource)
        var configuration = envelope["configuration"] as! [String: Any]
        var applications = configuration["customApplicationProfiles"] as? [[String: Any]] ?? []
        for index in applications.indices {
            applications[index]["applicationPath"] = ""
            applications[index].removeValue(forKey: "accessibilityTarget")
            applications[index].removeValue(forKey: "scrollRegionTarget")
        }
        configuration["customApplicationProfiles"] = applications
        // Physical device identities and learned third-party UI fingerprints are local only.
        envelope["configuration"] = configuration
        var preferences = completeConfigurationPreferences
        preferences.remoteDeviceProfiles = preferences.remoteDeviceProfiles.map {
            var profile = $0
            profile.bluetoothIdentifier = nil
            profile.hidFingerprint = nil
            return profile
        }
        envelope["preferences"] = try JSONSerialization.jsonObject(with: JSONEncoder().encode(preferences))
        envelope["pendingApplications"] = customApplicationProfiles
            .filter { $0.focusStrategy == .recordedAccessibility }.map { $0.id.uuidString }.sorted()
        if let supplement = envelope.removeValue(forKey: "supplement") as? String,
           let data = Data(base64Encoded: supplement) {
            envelope["commonPhrases"] = try JSONSerialization.jsonObject(with: data)
        }
        return try JSONSerialization.data(withJSONObject: envelope, options: [.sortedKeys])
    }

    /// Validate the external complete backup before any store is written.
    func validatedCompleteConfigurationSnapshot(_ data: Data) throws -> Data {
        guard data.count <= MacConfigurationBackup.maximumBytes,
              var envelope = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let raw = envelope["configuration"], let preferencesRaw = envelope["preferences"],
              let pending = envelope["pendingApplications"] as? [String]
        else { throw AppConfigurationError.invalidValues }
        // A backup from another Mac cannot make a chosen target provisional.
        envelope.removeValue(forKey: Keys.pendingUpgradeInputSource)
        let configuration = try Self.validatedConfiguration(from: JSONSerialization.data(withJSONObject: raw))
        var preferences = try JSONDecoder().decode(CompleteConfigurationPreferences.self,
            from: JSONSerialization.data(withJSONObject: preferencesRaw))
        let appIDs = (configuration.customApplicationProfiles ?? []).map(\.id)
        guard configuration.selectedAudioDeviceUID.count <= Self.maximumImportedIdentifierLength,
              (configuration.macMicrophoneInputUID?.count ?? 0) <= Self.maximumImportedIdentifierLength,
              Set(appIDs).count == appIDs.count,
              pending.allSatisfy({ UUID(uuidString: $0).map(Set(appIDs).contains) == true }),
              Set(preferences.remoteDeviceProfiles.map(\.id)).count == preferences.remoteDeviceProfiles.count,
              preferences.selectedRemoteProfileID == nil || preferences.remoteDeviceProfiles.contains(where: { $0.id == preferences.selectedRemoteProfileID }),
              preferences.remoteDeviceProfiles.count <= 256,
              preferences.chromecastSystemReservedExceptions.count <= 64
        else { throw AppConfigurationError.invalidValues }
        func validate(_ bindings: [String: ButtonAction], _ shortcuts: [String: CustomKeyboardShortcut],
                      _ apps: [String: UUID], _ secondary: [String: [String: ConfiguredButtonAction]]) throws {
            guard bindings.keys.allSatisfy({ RemoteButton(rawValue: $0) != nil }),
                  shortcuts.allSatisfy({ RemoteButton(rawValue: $0.key) != nil && Self.validatedShortcut($0.value) == $0.value }),
                  apps.allSatisfy({ RemoteButton(rawValue: $0.key) != nil && appIDs.contains($0.value) }),
                  secondary.allSatisfy({ RemoteButton(rawValue: $0.key) != nil && $0.value.allSatisfy {
                      ButtonTrigger(rawValue: $0.key) != nil && Self.validatedConfiguredAction($0.value) == $0.value
                  } }) else { throw AppConfigurationError.invalidValues }
        }
        try validate(configuration.buttonBindings, configuration.buttonShortcuts,
            configuration.buttonApplicationProfileIDs ?? [:], configuration.secondaryButtonBindings)
        for binding in configuration.unifiedBaseBindings ?? [] {
            guard Self.validatedConfiguredAction(binding.configured) == binding.configured,
                  binding.configured.applicationProfileID.map(appIDs.contains) ?? true
            else { throw AppConfigurationError.invalidValues }
        }
        for application in configuration.customApplicationProfiles ?? [] {
            switch Self.validatedApplicationProfile(application) {
            case .rejected: throw AppConfigurationError.invalidValues
            case .usable, .notInstalledOnThisMac: break
            }
            guard application.accessibilityTarget == nil, application.applicationPath.isEmpty,
                  application.focusShortcut.map({ Self.validatedShortcut($0) == $0 }) ?? true
            else { throw AppConfigurationError.invalidValues }
        }
        guard configuration.voiceTriggerShortcut.map({
            Self.validatedShortcut($0) == $0 && $0.isValidVoiceTriggerShortcut
        }) ?? true else { throw AppConfigurationError.invalidValues }
        guard configuration.voiceInputTool.map({ VoiceInputTool(rawValue: $0) != nil }) ?? true,
              configuration.voiceInputMode.map({ VoiceInputMode(rawValue: $0) != nil }) ?? true,
              preferences.voiceInputTool.map({ VoiceInputTool(rawValue: $0) != nil }) ?? true,
              preferences.voiceInputMode.map({ VoiceInputMode(rawValue: $0) != nil }) ?? true
        else { throw AppConfigurationError.invalidValues }
        guard configuration.interactionSettings?.isWellFormed ?? true else { throw AppConfigurationError.invalidValues }
        guard Self.gestureTimingsAreWellFormed(configuration.buttonGestureTimingsByModel ?? [:])
        else { throw AppConfigurationError.invalidValues }
        for profile in preferences.remoteDeviceProfiles {
            guard profile.mappings.interactionSettings?.isWellFormed ?? true else { throw AppConfigurationError.invalidValues }
            guard profile.bluetoothIdentifier == nil, profile.hidFingerprint == nil, profile.customName.count <= 256
            else { throw AppConfigurationError.invalidValues }
            let mappings = profile.mappings
            try validate(mappings.buttonBindings, mappings.buttonShortcuts,
                mappings.buttonApplicationProfileIDs ?? [:], mappings.secondaryButtonBindings)
            for (key, distance) in mappings.buttonMouseMoveDistances ?? [:] {
                guard RemoteButton(rawValue: key) != nil,
                      ConfiguredButtonAction.mouseMoveDistanceRange.contains(distance)
                else { throw AppConfigurationError.invalidValues }
            }
        }
        // Reuse local pairing only for an existing configuration ID. Never import pairing identities.
        preferences.remoteDeviceProfiles = preferences.remoteDeviceProfiles.map { value in
            var profile = value
            if let local = remoteDeviceProfiles.first(where: { $0.id == value.id && $0.model == value.model }) {
                profile.bluetoothIdentifier = local.bluetoothIdentifier
                profile.hidFingerprint = local.hidFingerprint
            }
            return profile
        }
        envelope["preferences"] = try JSONSerialization.jsonObject(with: JSONEncoder().encode(preferences))
        envelope["selectedRemoteProfileID"] = preferences.selectedRemoteProfileID?.uuidString ?? ""
        if let phrases = envelope.removeValue(forKey: "commonPhrases") {
            envelope["supplement"] = try JSONSerialization.data(withJSONObject: phrases, options: [.sortedKeys]).base64EncodedString()
        }
        if let supplement = envelope["supplement"] as? String {
            guard let bytes = Data(base64Encoded: supplement), let validate = configurationSupplementValidate
            else { throw AppConfigurationError.unsupportedVersion }
            try validate(bytes)
        } else if envelope["supplement"] != nil { throw AppConfigurationError.invalidValues }
        return try JSONSerialization.data(withJSONObject: envelope, options: [.sortedKeys])
    }

    private var completeConfigurationPreferences: CompleteConfigurationPreferences {
        .init(remoteDeviceProfiles: remoteDeviceProfiles, selectedRemoteProfileID: selectedRemoteProfileID,
            chromecastAllowSystemReservedKeys: chromecastAllowSystemReservedKeys,
            chromecastSystemReservedExceptions: chromecastSystemReservedExceptions.sorted(),
            chromecastEnabled: chromecastEnabled, chromecastVoiceMode: chromecastVoiceMode,
            siriRemoteScrollArrowReversed: siriRemoteScrollArrowReversed,
            siriRemoteCursorFeedbackVisible: siriRemoteCursorFeedbackVisible,
            siriRemoteTouchEnabled: siriRemoteTouchEnabled,
            mouseCursorIndicatorEnabled: mouseCursorIndicatorEnabled,
            siriRemoteEnabled: siriRemoteEnabled, siriRemoteNeedsUserAction: siriRemoteNeedsUserAction,
            localTranscriptHistoryEnabled: localTranscriptHistoryEnabled,
            localOriginalAudioRecordingEnabled: localOriginalAudioRecordingEnabled,
            localTranscriptAllowedBundleIdentifiers: localTranscriptAllowedBundleIdentifiers,
            voiceTool: onboardingVoiceTool,
            voiceInputTool: voiceInputTool.rawValue,
            voiceInputMode: voiceInputMode.rawValue)
    }

    static func validateConfigurationAction(_ data: Data) throws {
        let action = try JSONDecoder().decode(ConfiguredButtonAction.self, from: data)
        guard validatedConfiguredAction(action) == action else { throw AppConfigurationError.invalidValues }
    }

    // Internal recovery snapshots are never emitted as portable exchange files.
    func portableLocalSnapshot() throws -> Data {
        let configuration = try JSONSerialization.jsonObject(with: exportedConfigurationData())
        var envelope: [String: Any] = ["configuration": configuration,
            "selectedRemoteProfileID": selectedRemoteProfileID?.uuidString ?? "",
            "pendingApplications": portablePendingApplications.sorted(),
            "preferences": try JSONSerialization.jsonObject(with: JSONEncoder().encode(completeConfigurationPreferences))]
        // Rollback must restore the pending check even when the provisional target is empty.
        if defaults.bool(forKey: Keys.pendingUpgradeInputSource) {
            envelope[Keys.pendingUpgradeInputSource] = true
        }
        if let supplement = try configurationSupplementSnapshot?() { envelope["supplement"] = supplement.base64EncodedString() }
        return try JSONSerialization.data(withJSONObject: envelope, options: [.sortedKeys])
    }

    var portablePendingApplications: Set<String> {
        Set(defaults.stringArray(forKey: "portableTransferPendingApplications") ?? [])
    }

    func portableApplicationRequiresVerification(_ profile: CustomApplicationProfile) -> Bool {
        profile.focusStrategy == .recordedAccessibility
            && portablePendingApplications.contains(profile.id.uuidString)
    }

    func markPortableApplicationVerified(_ id: UUID) {
        var pending = portablePendingApplications
        pending.remove(id.uuidString)
        defaults.set(pending.sorted(), forKey: "portableTransferPendingApplications")
        objectWillChange.send()
    }

    func applyPortableLocalSnapshot(_ data: Data) throws {
        guard let envelope = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let configuration = envelope["configuration"],
              let pending = envelope["pendingApplications"] as? [String]
        else { throw AppConfigurationError.invalidValues }
        let preferences = try envelope["preferences"].map {
            try JSONDecoder().decode(CompleteConfigurationPreferences.self,
                from: JSONSerialization.data(withJSONObject: $0))
        }
        guard preferences != nil
            || envelope["selectedRemoteProfileID"] as? String == (selectedRemoteProfileID?.uuidString ?? "")
        else { throw AppConfigurationError.invalidValues }
        let supplement = (envelope["supplement"] as? String).flatMap { Data(base64Encoded: $0) }
        if let supplement {
            guard let validate = configurationSupplementValidate, configurationSupplementApply != nil
            else { throw AppConfigurationError.unsupportedVersion }
            try validate(supplement)
        }
        // This path accepts only our validated in-memory preparation or 0600 recovery journal.
        // Do not call the external legacy importer: it filters and replaces records.
        let c = try JSONDecoder().decode(PersonalizedConfiguration.self,
            from: JSONSerialization.data(withJSONObject: configuration))
        guard [1, 2].contains(c.formatVersion) else { throw AppConfigurationError.invalidValues }
        // Set the destination scope before applying mappings. Otherwise a regular
        // portable import can be overwritten by its pre-import device snapshot.
        if let preferences {
            isLoadingRemoteProfile = true
            remoteDeviceProfiles = preferences.remoteDeviceProfiles
            selectedRemoteProfileIsTransient = false
            selectedRemoteProfileID = preferences.selectedRemoteProfileID
            isLoadingRemoteProfile = false
        }
        let importedVolumePercent = VirtualAudioOutputLevelPolicy.clampedPercent(
            c.outputVolumePercent ?? VirtualAudioOutputLevelPolicy.percent(decibels: c.gainDB)
        )
        if outputVolumePercent != importedVolumePercent {
            outputVolumePercent = importedVolumePercent
        }
        if selectedAudioDeviceUID != c.selectedAudioDeviceUID { selectedAudioDeviceUID = c.selectedAudioDeviceUID }
        macMicrophoneInputUID = c.macMicrophoneInputUID ?? ""
        macMicrophoneShortcut = c.macMicrophoneShortcut.flatMap { $0.isMacMicrophoneCombination ? Self.validatedShortcut($0) : nil }
        if customMappingEnabled != c.customMappingEnabled { customMappingEnabled = c.customMappingEnabled }
        unifiedBaseBindings = c.unifiedBaseBindings ?? []
        buttonBindings = Dictionary(uniqueKeysWithValues: c.buttonBindings.compactMap { key,value in RemoteButton(rawValue: key).map { ($0,value) } })
        buttonShortcuts = Dictionary(uniqueKeysWithValues: c.buttonShortcuts.compactMap { key,value in RemoteButton(rawValue: key).map { ($0,value) } })
        buttonApplicationProfileIDs = Dictionary(uniqueKeysWithValues: (c.buttonApplicationProfileIDs ?? [:]).compactMap { key,value in RemoteButton(rawValue: key).map { ($0,value) } })
        buttonMouseMoveDistances = Dictionary(uniqueKeysWithValues: (c.buttonMouseMoveDistances ?? [:]).compactMap { key,value in RemoteButton(rawValue: key).map { ($0,value) } })
        secondaryButtonBindings = Dictionary(uniqueKeysWithValues: c.secondaryButtonBindings.compactMap { key,values in
            RemoteButton(rawValue: key).map { button in (button, Dictionary(uniqueKeysWithValues: values.compactMap { k,v in ButtonTrigger(rawValue: k).map { ($0,v) } })) }
        })
        buttonRapidPressEnabled = Dictionary(uniqueKeysWithValues: (c.buttonRapidPressEnabled ?? [:]).compactMap { key,value in RemoteButton(rawValue: key).map { ($0,value) } })
        interactionSettings = c.interactionSettings ?? RemoteButtonInteractionSettings()
        if let importedGestureTimings = c.buttonGestureTimingsByModel {
            buttonGestureTimingsByModel = importedGestureTimings
        } else if let model = settingsModel(for: selectedRemoteProfileID), model != .unknown,
                  let legacyTiming = c.interactionSettings?.timing, legacyTiming.isValid {
            buttonGestureTimingsByModel[model.rawValue] = legacyTiming
        }
        customApplicationProfiles = c.customApplicationProfiles ?? []
        applicationLanguage = c.applicationLanguage
        if let value = c.appIconIdentifier { appIconIdentifier = value }
        showDockIcon = c.showDockIcon
        if let value = c.showStatusBarIcon { showStatusBarIcon = value }
        if let value = c.showActionFeedback { showActionFeedback = value }
        if let value = c.showActionSuccessFeedback { showActionSuccessFeedback = value }
        if let value = c.mouseClickOnOKEnabled { mouseClickOnOKEnabled = value }
        if let value = c.mouseCursorIndicatorEnabled { mouseCursorIndicatorEnabled = value }
        if let value = c.openMainWindowAtLaunch { openMainWindowAtLaunch = value }
        if let value = c.checksForPreReleaseUpdates { checksForPreReleaseUpdates = value }
        voiceKeyMode = c.voiceKeyMode ?? .function
        voiceTriggerShortcut = c.voiceTriggerShortcut.flatMap {
            Self.validatedShortcut($0)
        }.flatMap {
            $0.isValidVoiceTriggerShortcut ? $0 : nil
        }
        if let raw = c.voiceInputTool, let tool = VoiceInputTool(rawValue: raw) {
            voiceInputTool = tool.settingsPageResolution
        }
        if let raw = c.voiceInputMode, let mode = VoiceInputMode(rawValue: raw) {
            voiceInputMode = mode
        }
        applyContinuousRecordingExperimentState(enabled: c.experimentalContinuousRecordingEnabled ?? false,
            backup: c.continuousRecordingPowerBindingBackup)
        if let preferences {
            chromecastAllowSystemReservedKeys = preferences.chromecastAllowSystemReservedKeys
            chromecastSystemReservedExceptions = Set(preferences.chromecastSystemReservedExceptions)
            chromecastEnabled = preferences.chromecastEnabled
            chromecastVoiceMode = preferences.chromecastVoiceMode
            siriRemoteScrollArrowReversed = preferences.siriRemoteScrollArrowReversed
            if let visible = preferences.siriRemoteCursorFeedbackVisible {
                siriRemoteCursorFeedbackVisible = visible
            }
            if let enabled = preferences.siriRemoteTouchEnabled {
                siriRemoteTouchEnabled = enabled
            }
            if let indicator = preferences.mouseCursorIndicatorEnabled {
                mouseCursorIndicatorEnabled = indicator
            }
            siriRemoteEnabled = preferences.siriRemoteEnabled
            siriRemoteNeedsUserAction = preferences.siriRemoteNeedsUserAction
            localTranscriptHistoryEnabled = preferences.localTranscriptHistoryEnabled
            localOriginalAudioRecordingEnabled =
                preferences.localTranscriptHistoryEnabled &&
                preferences.localOriginalAudioRecordingEnabled
            localTranscriptAllowedBundleIdentifiers =
                TranscriptAccessPolicy.sanitizedAllowedBundleIdentifiers(
                    preferences.localTranscriptAllowedBundleIdentifiers ?? []
                )
            if let voiceTool = preferences.voiceTool {
                onboardingVoiceTool = voiceTool
                if c.voiceInputTool == nil, preferences.voiceInputTool == nil {
                    voiceInputTool = .initial(for: voiceTool)
                }
            }
            if let raw = preferences.voiceInputTool, let tool = VoiceInputTool(rawValue: raw) {
                voiceInputTool = tool.settingsPageResolution
            }
            if let raw = preferences.voiceInputMode, let mode = VoiceInputMode(rawValue: raw) {
                voiceInputMode = mode
            }
        }
        automaticInputSourceSwitchEnabled = c.automaticInputSourceSwitchEnabled ?? false
        automaticInputSourceTargetID = Self.validatedInputSourceID(c.automaticInputSourceTargetID)
        if envelope[Keys.pendingUpgradeInputSource] as? Bool == true {
            defaults.set(true, forKey: Keys.pendingUpgradeInputSource)
        }
        restorePreviousInputSourceEnabled = c.restorePreviousInputSourceEnabled ?? true
        applyImportedFnTap(c.resolvedFnTap(for: voiceInputTool, preferenceTool: preferences?.voiceInputTool))
        if let supplement, try configurationSupplementSnapshot?() != supplement {
            try configurationSupplementApply?(supplement)
        }
        if let selectedRemoteProfileID {
            markShortcutRecoveryEvaluated(selectedRemoteProfileID)
        }
        defaults.set(pending, forKey: "portableTransferPendingApplications")
        configurationImportNotice = nil
    }

    // Older versions had an independent toggle. Tag just those transfers so
    // a modern explicit .other plus a stale true still means hold.
    private var isLegacyGenericTap: Bool {
        voiceInputTool == .other && usesRestoredFnTap && voiceTriggerShortcut == nil &&
            defaults.object(forKey: Keys.voiceInputTool) == nil
    }

    private func applyImportedFnTap(_ enabled: Bool) {
        voiceFnTapModeEnabled = enabled
        guard enabled, voiceInputTool == .other else { return }
        // Missing tool is how pre-picker preferences are identified on restart.
        if onboardingVoiceTool != .unselected { onboardingVoiceTool = .other }
        defaults.removeObject(forKey: Keys.voiceInputTool)
    }

    var voiceKeyConfigurationState: VoiceKeyConfigurationState {
        VoiceKeyConfigurationState(
            mode: voiceKeyMode,
            fnTapModeEnabled: voiceFnTapModeEnabled && voiceKeyMode == .function,
            voiceTriggerShortcut: voiceTriggerShortcut?.isValidVoiceTriggerShortcut == true
                ? voiceTriggerShortcut
                : nil,
            voiceInputTool: voiceInputTool,
            voiceInputMode: voiceInputMode,
            automaticInputSourceSwitchEnabled: automaticInputSourceSwitchEnabled,
            automaticInputSourceTargetID: automaticInputSourceTargetID,
            restorePreviousInputSourceEnabled: restorePreviousInputSourceEnabled
        )
    }

    func voiceKeyConfigurationState(in data: Data) throws -> VoiceKeyConfigurationState {
        let configuration = try Self.validatedConfiguration(from: data)
        let mode = configuration.voiceKeyMode ?? .function
        let tool = configuration.voiceInputTool.flatMap {
            VoiceInputTool(rawValue: $0)?.settingsPageResolution
        } ?? voiceInputTool
        let triggerShortcut = configuration.voiceTriggerShortcut.flatMap {
            Self.validatedShortcut($0)
        }.flatMap {
            $0.isValidVoiceTriggerShortcut ? $0 : nil
        }
        return VoiceKeyConfigurationState(
            mode: mode,
            fnTapModeEnabled: configuration.resolvedFnTap(for: tool),
            voiceTriggerShortcut: triggerShortcut,
            voiceInputTool: tool,
            voiceInputMode: configuration.voiceInputMode.flatMap(VoiceInputMode.init(rawValue:)) ?? voiceInputMode,
            automaticInputSourceSwitchEnabled: configuration.automaticInputSourceSwitchEnabled ?? false,
            automaticInputSourceTargetID: Self.validatedInputSourceID(configuration.automaticInputSourceTargetID),
            restorePreviousInputSourceEnabled: configuration.restorePreviousInputSourceEnabled ?? true
        )
    }

    /// What the last import in this session refused to adopt, or `nil` when it adopted
    /// everything. In memory only: it describes one user action, not stored state, and it must
    /// not outlive the session in which the user imported the file.
    @Published private(set) var configurationImportNotice: ConfigurationImportReport?

    /// Adopts a payload that arrived from outside this Mac. Document-level values still reject
    /// the whole file (an unknown format or an impossible gain means nothing in it can be
    /// trusted), but a single bad entry only loses that entry: throwing the file away would
    /// punish a user whose configuration is 99% fine. Everything dropped is published in
    /// `configurationImportNotice` so the user is told rather than silently downgraded.
    func importConfiguration(from data: Data) throws {
        let configuration = try Self.validatedConfiguration(from: data)
        var rejected: Set<String> = []
        var missingApplications: [String] = []
        let importedMode = configuration.voiceKeyMode ?? .function
        let importedVoiceTriggerShortcut: CustomKeyboardShortcut?
        if let provided = configuration.voiceTriggerShortcut {
            if let validated = Self.validatedShortcut(provided),
               validated.isValidVoiceTriggerShortcut {
                importedVoiceTriggerShortcut = validated
            } else {
                rejected.insert(Keys.voiceTriggerShortcut)
                importedVoiceTriggerShortcut = nil
            }
        } else {
            importedVoiceTriggerShortcut = nil
        }
        let importedVoiceInputTool: VoiceInputTool?
        if let raw = configuration.voiceInputTool {
            importedVoiceInputTool = VoiceInputTool(rawValue: raw)?.settingsPageResolution
            if importedVoiceInputTool == nil { rejected.insert(Keys.voiceInputTool) }
        } else {
            importedVoiceInputTool = nil
        }
        let importedVoiceInputMode: VoiceInputMode?
        if let raw = configuration.voiceInputMode {
            importedVoiceInputMode = VoiceInputMode(rawValue: raw)
            if importedVoiceInputMode == nil { rejected.insert(Keys.voiceInputMode) }
        } else {
            importedVoiceInputMode = nil
        }
        let importedVoiceKeyConfiguration = VoiceKeyConfigurationState(
            mode: importedMode,
            fnTapModeEnabled: configuration.resolvedFnTap(for: importedVoiceInputTool ?? voiceInputTool),
            voiceTriggerShortcut: importedVoiceTriggerShortcut,
            voiceInputTool: importedVoiceInputTool,
            voiceInputMode: importedVoiceInputMode,
            automaticInputSourceSwitchEnabled: configuration.automaticInputSourceSwitchEnabled ?? false,
            automaticInputSourceTargetID: Self.validatedInputSourceID(
                configuration.automaticInputSourceTargetID
            ),
            restorePreviousInputSourceEnabled: configuration.restorePreviousInputSourceEnabled ?? true
        )

        let importedBindings = Dictionary(
            uniqueKeysWithValues: configuration.buttonBindings
                .compactMap { key, value -> (RemoteButton, ButtonAction)? in
                    guard let button = RemoteButton(rawValue: key) else {
                        rejected.insert(Keys.buttonBindings)
                        return nil
                    }
                    return (button, value)
                }
        )
        let importedShortcuts = Dictionary(
            uniqueKeysWithValues: configuration.buttonShortcuts
                .compactMap { key, value -> (RemoteButton, CustomKeyboardShortcut)? in
                    guard let button = RemoteButton(rawValue: key),
                          let shortcut = Self.validatedShortcut(value)
                    else {
                        rejected.insert(Keys.buttonShortcuts)
                        return nil
                    }
                    return (button, shortcut)
                }
        )
        let importedApplicationProfileIDs = Dictionary(
            uniqueKeysWithValues: (configuration.buttonApplicationProfileIDs ?? [:])
                .compactMap { key, value -> (RemoteButton, UUID)? in
                    guard let button = RemoteButton(rawValue: key) else {
                        rejected.insert(Keys.buttonApplicationProfileIDs)
                        return nil
                    }
                    return (button, value)
                }
        )
        let importedRapidPressEnabled = Dictionary(
            uniqueKeysWithValues: (configuration.buttonRapidPressEnabled ?? [:])
                .compactMap { key, value -> (RemoteButton, Bool)? in
                    guard let button = RemoteButton(rawValue: key) else {
                        rejected.insert(Keys.buttonRapidPressEnabled)
                        return nil
                    }
                    return (button, value)
                }
        )
        let importedSecondaryBindings: [RemoteButton: [ButtonTrigger: ConfiguredButtonAction]] =
            Dictionary(
                uniqueKeysWithValues: configuration.secondaryButtonBindings.compactMap {
                    buttonKey, bindings -> (RemoteButton, [ButtonTrigger: ConfiguredButtonAction])? in
                    guard let button = RemoteButton(rawValue: buttonKey) else {
                        rejected.insert(Keys.secondaryButtonBindings)
                        return nil
                    }
                    let parsed = Dictionary(
                        uniqueKeysWithValues: bindings.compactMap {
                            triggerKey, binding -> (ButtonTrigger, ConfiguredButtonAction)? in
                            guard let trigger = ButtonTrigger(rawValue: triggerKey),
                                  let validated = Self.validatedConfiguredAction(binding)
                            else {
                                rejected.insert(Keys.secondaryButtonBindings)
                                return nil
                            }
                            return (trigger, validated)
                        }
                    )
                    return parsed.isEmpty ? nil : (button, parsed)
                }
            )

        let importedApplicationProfiles = (configuration.customApplicationProfiles ?? [])
            .compactMap { profile -> CustomApplicationProfile? in
                switch Self.validatedApplicationProfile(profile) {
                case let .usable(profile):
                    return profile
                case let .notInstalledOnThisMac(profile):
                    missingApplications.append(profile.displayName)
                    return profile
                case .rejected:
                    rejected.insert(Keys.customApplicationProfiles)
                    return nil
                }
            }
        let importedAudioDeviceUID: String
        if configuration.selectedAudioDeviceUID.count <= Self.maximumImportedIdentifierLength {
            importedAudioDeviceUID = configuration.selectedAudioDeviceUID
        } else {
            importedAudioDeviceUID = ""
            rejected.insert(Keys.selectedAudioDeviceUID)
        }
        let importedRecordingBackup: ConfiguredButtonAction?
        if let backup = configuration.continuousRecordingPowerBindingBackup {
            importedRecordingBackup = Self.validatedConfiguredAction(backup)
            if importedRecordingBackup == nil {
                rejected.insert(Keys.continuousRecordingPowerBindingBackup)
            }
        } else {
            importedRecordingBackup = nil
        }

        outputVolumePercent = VirtualAudioOutputLevelPolicy.clampedPercent(
            configuration.outputVolumePercent
                ?? VirtualAudioOutputLevelPolicy.percent(decibels: configuration.gainDB)
        )
        selectedAudioDeviceUID = importedAudioDeviceUID
        macMicrophoneInputUID = configuration.macMicrophoneInputUID.flatMap {
            $0.count <= Self.maximumImportedIdentifierLength ? $0 : nil
        } ?? ""
        macMicrophoneShortcut = configuration.macMicrophoneShortcut.flatMap {
            $0.isMacMicrophoneCombination ? Self.validatedShortcut($0) : nil
        }
        customMappingEnabled = configuration.customMappingEnabled
        buttonBindings = Self.defaultBindings.merging(importedBindings) { _, imported in imported }
        buttonShortcuts = importedShortcuts
        unifiedBaseBindings = (configuration.unifiedBaseBindings ?? []).map { binding in
            let configured = Self.validatedConfiguredAction(binding.configured)
            if configured == nil { rejected.insert("unifiedBaseBindings") }
            var result = binding
            // Invalid explicit entries must not expose an older binding underneath.
            result.configured = configured ?? .disabled
            return result
        }
        buttonApplicationProfileIDs = importedApplicationProfileIDs
        secondaryButtonBindings = importedSecondaryBindings
        buttonRapidPressEnabled = importedRapidPressEnabled
        interactionSettings = configuration.interactionSettings ?? Self.migratingButtonInteraction(
            RemoteDeviceProfile(model: selectedRemoteProfile?.model ?? .unknown, mappings: RemoteDeviceMappings(
                buttonBindings: buttonBindings, buttonShortcuts: buttonShortcuts,
                secondaryButtonBindings: secondaryButtonBindings))
        ).mappings.interactionSettings ?? RemoteButtonInteractionSettings()
        if !interactionSettings.isValid || interactionSettings.modes.contains(where: {
            RemoteButton(rawValue: $0.key) == nil || RemoteButtonHoldMode(rawValue: $0.value) == nil
        }) { rejected.insert("interactionSettings") }
        if let importedGestureTimings = configuration.buttonGestureTimingsByModel,
           Self.gestureTimingsAreWellFormed(importedGestureTimings) {
            buttonGestureTimingsByModel = importedGestureTimings
        } else if configuration.buttonGestureTimingsByModel != nil {
            rejected.insert(Keys.buttonGestureTimingsByModel)
        } else if let model = settingsModel(for: selectedRemoteProfileID), model != .unknown,
                  interactionSettings.timing.isValid {
            buttonGestureTimingsByModel[model.rawValue] = interactionSettings.timing
        }
        customApplicationProfiles = importedApplicationProfiles
        applicationLanguage = configuration.applicationLanguage
        if let appIconIdentifier = configuration.appIconIdentifier {
            self.appIconIdentifier = appIconIdentifier
        }
        showDockIcon = configuration.showDockIcon
        if let showStatusBarIcon = configuration.showStatusBarIcon {
            self.showStatusBarIcon = showStatusBarIcon
        }
        if let showActionFeedback = configuration.showActionFeedback {
            self.showActionFeedback = showActionFeedback
        }
        if let showActionSuccessFeedback = configuration.showActionSuccessFeedback {
            self.showActionSuccessFeedback = showActionSuccessFeedback
        }
        if let mouseClickOnOKEnabled = configuration.mouseClickOnOKEnabled {
            self.mouseClickOnOKEnabled = mouseClickOnOKEnabled
        }
        if let mouseCursorIndicatorEnabled = configuration.mouseCursorIndicatorEnabled {
            self.mouseCursorIndicatorEnabled = mouseCursorIndicatorEnabled
        }
        if let openMainWindowAtLaunch = configuration.openMainWindowAtLaunch {
            self.openMainWindowAtLaunch = openMainWindowAtLaunch
        }
        if let checksForPreReleaseUpdates = configuration.checksForPreReleaseUpdates {
            self.checksForPreReleaseUpdates = checksForPreReleaseUpdates
        }
        voiceKeyMode = importedVoiceKeyConfiguration.mode
        voiceTriggerShortcut = importedVoiceKeyConfiguration.voiceTriggerShortcut
        if let tool = importedVoiceKeyConfiguration.voiceInputTool { voiceInputTool = tool }
        if let mode = importedVoiceKeyConfiguration.voiceInputMode { voiceInputMode = mode }
        automaticInputSourceSwitchEnabled = importedVoiceKeyConfiguration.automaticInputSourceSwitchEnabled ?? false
        automaticInputSourceTargetID = Self.validatedInputSourceID(
            importedVoiceKeyConfiguration.automaticInputSourceTargetID
        )
        restorePreviousInputSourceEnabled = importedVoiceKeyConfiguration.restorePreviousInputSourceEnabled ?? true
        applyImportedFnTap(importedVoiceKeyConfiguration.fnTapModeEnabled)
        applyContinuousRecordingExperimentState(
            enabled: configuration.experimentalContinuousRecordingEnabled ?? false,
            backup: importedRecordingBackup
        )

        let report = ConfigurationImportReport(
            rejectedEntryStorageKeys: rejected.sorted(),
            applicationsMissingOnThisMac: missingApplications.sorted()
        )
        if !report.isClean {
            AppLogger.shared.write(
                "SETTINGS import_filtered rejected=\(report.rejectedEntryStorageKeys.joined(separator: ",")) " +
                    "missing_apps=\(report.applicationsMissingOnThisMac.count)"
            )
        }
        if let selectedRemoteProfileID {
            markShortcutRecoveryEvaluated(selectedRemoteProfileID)
        }
        configurationImportNotice = report.isClean ? nil : report
    }

    /// Bundle identifiers, audio device identifiers and display names are matched or displayed,
    /// never executed, so a length bound is the whole requirement for them.
    private static let maximumImportedIdentifierLength = 256
    private static let maximumImportedPathLength = 1_024
    private static let maximumImportedKeyLabelLength = 64
    /// macOS virtual key codes are 7-bit; this app's own label table stops at 126 and
    /// `RemoteButton.nativeEvent` never exceeds it. A larger code is not a key.
    private static let maximumImportedKeyCode: UInt16 = 127

    /// `nil` when the shortcut is outside what the app can record or inject. A shortcut that
    /// passes is rebuilt through the normal initializer, which applies exactly the mask a freshly
    /// recorded shortcut gets — only bits the app never records are discarded.
    private static func validatedShortcut(
        _ shortcut: CustomKeyboardShortcut
    ) -> CustomKeyboardShortcut? {
        guard shortcut.keyCode <= maximumImportedKeyCode,
              shortcut.keyLabel.count <= maximumImportedKeyLabelLength
        else { return nil }
        return CustomKeyboardShortcut(
            keyCode: shortcut.keyCode,
            modifierFlags: shortcut.modifierFlags,
            keyLabel: shortcut.keyLabel
        )
    }

    /// `nil` when the binding carries a shortcut the app cannot trust. The whole binding goes,
    /// because a `customShortcut` action without its shortcut is a button that does nothing.
    private static func validatedConfiguredAction(
        _ binding: ConfiguredButtonAction
    ) -> ConfiguredButtonAction? {
        if binding.isMouseMove,
           let distance = binding.mouseMoveDistance,
           !ConfiguredButtonAction.mouseMoveDistanceRange.contains(distance) {
            return nil
        }
        if binding.action == .combinationAction {
            guard let id = binding.macroID, id.range(of: "^[A-Za-z0-9][A-Za-z0-9._-]{7,127}$", options: .regularExpression) != nil else { return nil }
        }
        guard let shortcut = binding.shortcut else { return binding }
        guard let validated = validatedShortcut(shortcut) else { return nil }
        var result = binding
        result.shortcut = validated
        return result
    }

    private enum ImportedApplicationProfile {
        case usable(CustomApplicationProfile)
        case notInstalledOnThisMac(CustomApplicationProfile)
        case rejected
    }

    /// The dangerous half of an imported payload: this is what a remote button launches.
    ///
    /// Only a structurally malformed entry is dropped. An entry whose path resolves to nothing,
    /// or to a bundle whose identifier no longer matches the declared one, is kept and reported
    /// instead: `KeyboardInjector.resolveCustomApplicationURL` re-checks that match before
    /// opening anything, so dropping it here would destroy a binding without adding safety —
    /// and refusing it outright would break the entire point of moving a configuration to a Mac
    /// that has not installed everything yet.
    private static func validatedApplicationProfile(
        _ profile: CustomApplicationProfile
    ) -> ImportedApplicationProfile {
        guard profile.displayName.count <= maximumImportedIdentifierLength,
              isWellFormedBundleIdentifier(profile.bundleIdentifier),
              profile.applicationPath.isEmpty || isWellFormedApplicationBundlePath(profile.applicationPath)
        else { return .rejected }

        var sanitized = profile
        // Both focus paths are already nil-guarded at use, so clearing an untrusted detail
        // degrades focus rather than losing the application.
        sanitized.focusShortcut = profile.focusShortcut.flatMap(validatedShortcut)
        sanitized.accessibilityTarget = profile.accessibilityTarget
            .flatMap(validatedAccessibilityTarget)
        sanitized.scrollRegionTarget = profile.scrollRegionTarget
            .flatMap(validatedScrollRegionTarget)

        guard !sanitized.applicationPath.isEmpty else { return .notInstalledOnThisMac(sanitized) }
        let url = URL(fileURLWithPath: sanitized.applicationPath)
        guard FileManager.default.fileExists(atPath: url.path) else {
            return .notInstalledOnThisMac(sanitized)
        }
        guard Bundle(url: url)?.bundleIdentifier == sanitized.bundleIdentifier else {
            // The launch path re-checks this match and falls back to a bundle-identifier
            // lookup, so degrading beats deleting a binding the user still wants.
            return .notInstalledOnThisMac(sanitized)
        }
        return .usable(sanitized)
    }

    private static func isWellFormedBundleIdentifier(_ identifier: String) -> Bool {
        guard !identifier.isEmpty,
              identifier.count <= maximumImportedIdentifierLength,
              !identifier.hasPrefix("."),
              !identifier.hasSuffix("."),
              !identifier.contains("..")
        else { return false }
        // Deliberately not ASCII-only: Script Editor derives
        // com.apple.ScriptEditor.id.<app name> from the app's name verbatim, so a CJK-named
        // app has a non-ASCII identifier that the picker already accepts. What matters here
        // is that the identifier cannot smuggle path or separator characters.
        return identifier.allSatisfy { character in
            character.isLetter || character.isNumber || ".-_".contains(character)
        }
    }

    private static func isWellFormedApplicationBundlePath(_ path: String) -> Bool {
        guard path.hasPrefix("/"), path.count <= maximumImportedPathLength else { return false }
        guard !path.split(separator: "/").contains("..") else { return false }
        return URL(fileURLWithPath: path).pathExtension.lowercased() == "app"
    }

    private static func validatedAccessibilityTarget(
        _ target: AccessibilityFocusTarget
    ) -> AccessibilityFocusTarget? {
        let fields = [
            target.role, target.identifier, target.title, target.description,
            target.help, target.placeholder, target.context, target.windowTitle,
        ]
        guard fields.allSatisfy({ $0.count <= maximumImportedIdentifierLength }) else {
            return nil
        }
        if let frame = target.normalizedFrame {
            guard [frame.x, frame.y, frame.width, frame.height].allSatisfy(\.isFinite) else {
                return nil
            }
        }
        return target
    }

    private static func validatedScrollRegionTarget(
        _ target: ScrollRegionTarget
    ) -> ScrollRegionTarget? {
        let fields = [target.role, target.identifier, target.windowTitle, target.context]
        guard fields.allSatisfy({ $0.count <= maximumImportedIdentifierLength }) else {
            return nil
        }
        if let frame = target.normalizedFrame {
            guard ScrollRegionRule.isValid(normalizedFrame: frame) else { return nil }
        }
        return target
    }

    private static func validatedConfiguration(from data: Data) throws -> PersonalizedConfiguration {
        let configuration = try JSONDecoder().decode(PersonalizedConfiguration.self, from: data)
        guard [1, 2].contains(configuration.formatVersion) else {
            throw AppConfigurationError.unsupportedVersion
        }
        // 兼容旧字段：静音时 `gainDB` 会落到下限，因此下界放宽到 `floorDecibels`。
        guard configuration.gainDB.isFinite,
              (VirtualAudioOutputLevelPolicy.floorDecibels...24).contains(configuration.gainDB)
        else {
            throw AppConfigurationError.invalidValues
        }
        if let volumePercent = configuration.outputVolumePercent {
            guard volumePercent.isFinite,
                  VirtualAudioOutputLevelPolicy.percentRange.contains(volumePercent)
            else {
                throw AppConfigurationError.invalidValues
            }
        }
        let validDistance = ConfiguredButtonAction.mouseMoveDistanceRange
        for binding in configuration.unifiedBaseBindings ?? [] where binding.configured.isMouseMove {
            guard binding.configured.mouseMoveDistance.map(validDistance.contains) ?? true else {
                throw AppConfigurationError.invalidValues
            }
        }
        for bindings in configuration.secondaryButtonBindings.values {
            for binding in bindings.values where binding.isMouseMove {
                guard binding.mouseMoveDistance.map(validDistance.contains) ?? true else {
                    throw AppConfigurationError.invalidValues
                }
            }
        }
        if let backup = configuration.continuousRecordingPowerBindingBackup, backup.isMouseMove {
            guard backup.mouseMoveDistance.map(validDistance.contains) ?? true else {
                throw AppConfigurationError.invalidValues
            }
        }
        for distance in (configuration.buttonMouseMoveDistances ?? [:]).values {
            guard validDistance.contains(distance) else {
                throw AppConfigurationError.invalidValues
            }
        }
        return configuration
    }

    /// 枚举偏好遇到未知 raw 值时保留磁盘值，不用默认值覆盖。
    private static func decodeEnumPreference<T: RawRepresentable>(
        _ type: T.Type,
        forKey key: String,
        from defaults: UserDefaults,
        corrupted: inout [String]
    ) -> T? where T.RawValue == String {
        guard let raw = defaults.string(forKey: key) else { return nil }
        if let value = T(rawValue: raw) { return value }
        corrupted.append(key)
        AppLogger.shared.write(
            "SETTINGS decode_failed category=preference reason=unsupported_value"
        )
        return nil
    }

    private static func legacyAutomaticInputSourceTargetID(
        storedVoiceInputTool: String?,
        storedOnboardingVoiceTool: String?
    ) -> String? {
        if let storedVoiceInputTool {
            return VoiceInputTool(rawValue: storedVoiceInputTool)?.legacyInputSourceID
        }
        guard let storedOnboardingVoiceTool else { return nil }
        return VoiceInputTool(rawValue: storedOnboardingVoiceTool)?.legacyInputSourceID
    }

    var hasPendingUpgradeInputSource: Bool {
        defaults.bool(forKey: Keys.pendingUpgradeInputSource)
    }

    func resolveUpgradeInputSourceIfNeeded(
        currentSelectableInputSourceID: () -> String? = SystemInputSourceCatalog.currentSelectableInputSourceID
    ) {
        guard voiceInputTool == .other, automaticInputSourceSwitchEnabled,
              hasPendingUpgradeInputSource else { return }
        guard let current = Self.validatedInputSourceID(currentSelectableInputSourceID()) else {
            AppLogger.shared.write("VOICE INPUT upgrade_target phase=deferred reason=source_unavailable")
            return
        }
        let changed = automaticInputSourceTargetID != current
        automaticInputSourceTargetID = current
        AppLogger.shared.write(
            "VOICE INPUT upgrade_target phase=completed result=\(changed ? "updated" : "confirmed")"
        )
    }

    private static func validatedInputSourceID(_ value: String?) -> String? {
        guard let value, !value.isEmpty, value.count <= 256 else { return nil }
        return value
    }

    /// Applies the first-run automatic input-source switch default when the user
    /// has not saved an explicit switch value or target yet. Explicit off choices
    /// and legacy input-method migration results are preserved.
    @discardableResult
    func applyAutomaticInputSourceSwitchDefaultIfNeeded(
        currentSelectableInputSourceID: String?,
        availableInputSourceIDs: Set<String>? = nil
    ) -> Bool {
        guard defaults.object(forKey: Keys.automaticInputSourceSwitchEnabled) == nil,
              (defaults.string(forKey: Keys.automaticInputSourceTargetID) ?? "").isEmpty else {
            return false
        }
        var usableID = Self.validatedInputSourceID(currentSelectableInputSourceID)
        if let availableInputSourceIDs,
           let id = usableID,
           !availableInputSourceIDs.contains(id) {
            usableID = nil
        }
        automaticInputSourceSwitchEnabled = true
        if let usableID {
            automaticInputSourceTargetID = usableID
        }
        AppLogger.shared.write(
            "VOICE INPUT auto_switch_default phase=completed " +
                "result=enabled source=current_input_source " +
                "target_configured=\(usableID != nil)"
        )
        return true
    }

    private func persistPreference(_ value: String, forKey key: String) {
        guard !isLoadingStoredSettings, !corruptedSettingKeys.contains(key) else { return }
        defaults.set(value, forKey: key)
    }

    private func persistPreference(_ data: Data?, forKey key: String) {
        guard !isLoadingStoredSettings, !corruptedSettingKeys.contains(key) else { return }
        defaults.set(data, forKey: key)
    }

    /// 无法读取的配置在本次运行中只读：保留原字节，不用默认值覆盖。
    private func persistConfigData(_ data: Data, forKey key: String) {
        guard !isLoadingStoredSettings else { return }
        guard !corruptedSettingKeys.contains(key) else { return }
        defaults.set(data, forKey: key)
    }

    private func saveBindings() {
        let raw = Dictionary(uniqueKeysWithValues: buttonBindings.map { ($0.key.rawValue, $0.value) })
        if let data = try? JSONEncoder().encode(raw) {
            persistConfigData(data, forKey: Keys.buttonBindings)
        }
    }

    private func saveShortcuts() {
        let raw = Dictionary(uniqueKeysWithValues: buttonShortcuts.map { ($0.key.rawValue, $0.value) })
        if let data = try? JSONEncoder().encode(raw) {
            persistConfigData(data, forKey: Keys.buttonShortcuts)
        }
    }

    private func saveButtonApplicationProfileIDs() {
        let raw = Dictionary(
            uniqueKeysWithValues: buttonApplicationProfileIDs.map { ($0.key.rawValue, $0.value) }
        )
        if let data = try? JSONEncoder().encode(raw) {
            persistConfigData(data, forKey: Keys.buttonApplicationProfileIDs)
        }
    }

    private func saveButtonMouseMoveDistances() {
        let raw = Dictionary(
            uniqueKeysWithValues: buttonMouseMoveDistances.map { ($0.key.rawValue, $0.value) }
        )
        if let data = try? JSONEncoder().encode(raw) {
            persistConfigData(data, forKey: Keys.buttonMouseMoveDistances)
        }
    }

    private func saveButtonRapidPressEnabled() {
        let raw = Dictionary(
            uniqueKeysWithValues: buttonRapidPressEnabled.map { ($0.key.rawValue, $0.value) }
        )
        if let data = try? JSONEncoder().encode(raw) {
            persistConfigData(data, forKey: Keys.buttonRapidPressEnabled)
        }
    }

    private func saveSecondaryBindings() {
        let raw = Dictionary(uniqueKeysWithValues: secondaryButtonBindings.map { button, bindings in
            (
                button.rawValue,
                Dictionary(uniqueKeysWithValues: bindings.map { ($0.key.rawValue, $0.value) })
            )
        })
        if let data = try? JSONEncoder().encode(raw) {
            persistConfigData(data, forKey: Keys.secondaryButtonBindings)
        }
    }

    func buttonInteractionSettings(profileID: UUID? = nil) -> RemoteButtonInteractionSettings {
        var result: RemoteButtonInteractionSettings
        if let profileID, profileID != selectedRemoteProfileID {
            result = remoteDeviceProfiles.first { $0.id == profileID }?.mappings.interactionSettings
                ?? RemoteButtonInteractionSettings()
        } else {
            result = interactionSettings
        }
        if let model = settingsModel(for: profileID ?? selectedRemoteProfileID) {
            result.timing = buttonGestureTiming(for: model)
        }
        return result
    }

    func buttonGestureTiming(for model: XiaomiRemoteModel) -> RemoteButtonGestureTiming {
        guard model != .unknown else { return RemoteButtonGestureTiming() }
        return buttonGestureTimingsByModel[model.rawValue] ?? RemoteButtonGestureTiming()
    }

    func buttonGestureLearning(for model: XiaomiRemoteModel) -> StoredButtonGestureLearning? {
        guard model != .unknown else { return nil }
        return buttonGestureLearningsByModel[model.rawValue]
    }

    /// 学习结果按机型保存，重开 App 后靠它把「学习完成」补回来；它不改识别时间本身。
    func setButtonGestureLearning(_ learning: StoredButtonGestureLearning, for model: XiaomiRemoteModel) {
        guard model != .unknown else { return }
        buttonGestureLearningsByModel[model.rawValue] = learning
    }

    func setButtonGestureTiming(_ timing: RemoteButtonGestureTiming, for model: XiaomiRemoteModel) {
        guard model != .unknown, timing.isValid else { return }
        buttonGestureTimingsByModel[model.rawValue] = timing
        AppLogger.shared.write(
            "BUTTON GESTURE TIMING operation_id=\(UUID().uuidString) phase=completed result=saved " +
                "model=\(model.rawValue) double_ms=\(timing.doubleClickMilliseconds) " +
                "long_ms=\(timing.longPressMilliseconds) " +
                "repeat_start_ms=\(timing.repeatSingleStartMilliseconds.map(String.init) ?? "legacy")"
        )
    }

    func settingsModel(for profileID: UUID?) -> XiaomiRemoteModel? {
        guard let profileID else { return selectedRemoteProfile?.model }
        return remoteDeviceProfiles.first(where: { $0.id == profileID })?.model
    }

    func setHoldMode(_ mode: RemoteButtonHoldMode, for button: RemoteButton) {
        let savedMode = mode.isHoldDown && !button.allowsKeyHold ? .once : mode
        onInteractionModeChanged?(selectedRemoteProfileID)
        interactionSettings.migratedRepeatButtons?.removeAll { $0 == button.rawValue }
        interactionSettings.modes[button.rawValue] = savedMode.rawValue
        AppLogger.shared.write(
            "BUTTON HOLD CONFIG operation_id=\(UUID().uuidString) phase=completed result=saved " +
                "button=\(button.rawValue) requested_mode=\(mode.rawValue) mode=\(savedMode.rawValue)"
        )
    }

    /// An action change can make the saved hold choice unrunnable. Drop it to "unset" so the
    /// button never keeps a choice it cannot honour.
    private func dropUnrunnableHoldMode(for button: RemoteButton) {
        guard let mode = interactionSettings.modes[button.rawValue]
                .flatMap(RemoteButtonHoldMode.init(rawValue:)),
              !interactionSnapshot(for: button).blockers(for: mode).isEmpty
        else { return }
        setHoldMode(.once, for: button)
    }

    func interactionSnapshot(for button: RemoteButton, profileID: UUID? = nil,
                             opaque: (ButtonTrigger) -> Bool = { _ in false }) -> RemoteButtonInteractionSnapshot {
        let timing = buttonInteractionSettings(profileID: profileID)
        var snapshot = RemoteButtonInteractionSnapshot(settings: timing, mode: interactionModeOverride?(profileID ?? selectedRemoteProfileID, button).map(RemoteButtonHoldMode.init(rawValue:)) ?? timing.mode(for: button),
            single: configuredAction(for: button, trigger: .singleClick, profileID: profileID),
            double: configuredAction(for: button, trigger: .doubleClick, profileID: profileID),
            long: configuredAction(for: button, trigger: .longPress, profileID: profileID),
            hasOpaqueBinding: ButtonTrigger.allCases.contains(where: opaque),
            repeatInterval: HIDRemoteTiming.repeatIntervalMilliseconds(for: button) ?? 100,
            opaqueDouble: opaque(.doubleClick), opaqueLong: opaque(.longPress))
        if let model = settingsModel(for: profileID) {
            snapshot.repeatSingleStartMilliseconds = buttonGestureTiming(for: model)
                .repeatSingleStartMilliseconds
        }
        // 默认取基础层的动作；方案生效时由监听层按活动方案覆盖。
        snapshot.allowsKeyHold = button.allowsKeyHold
        snapshot.holdableSingle = snapshot.single
        snapshot.holdableLong = snapshot.long
        // 旧迁移把隐式重复当作一次性配置；如果之后增加了双击，键盘动作要退回单击。
        // 鼠标移动不同：交互控制器会在双击窗口结束后启动连续移动，不能把用户可见的
        // 「按住时重复单击动作」静默降级成只移动一次。
        let doubleClickRequiresOneShot = snapshot.recognizesDouble && !snapshot.single.isMouseMove
        if snapshot.mode == .repeatSingle,
           interactionModeOverride?(profileID ?? selectedRemoteProfileID, button) == nil,
           timing.migratedRepeatButtons?.contains(button.rawValue) == true,
           snapshot.hasOpaqueBinding || doubleClickRequiresOneShot ||
            snapshot.recognizesLong || !snapshot.single.allowsHoldRepeat {
            snapshot.mode = .once
        }
        // A hold choice that the current actions cannot run is dropped, not turned into a
        // paused state: the button must keep its click and long press instead of going dead.
        // 方案接管时报废模式先留一层：这里的动作用的是基础映射，方案里的动作要等监听层
        // 解析后再判断，否则方案里配好方向键也会被误判成不可用。
        let modeFromProfile = interactionModeOverride?(profileID ?? selectedRemoteProfileID, button) != nil
        if let mode = snapshot.mode, !snapshot.blockers(for: mode).isEmpty,
           !(mode.isHoldDown && modeFromProfile) {
            snapshot.mode = .once
        }
        return snapshot
    }

    private static func migratingButtonInteraction(_ original: RemoteDeviceProfile) -> RemoteDeviceProfile {
        guard original.mappings.interactionSettings == nil else { return original }
        var profile = original
        var timing = RemoteButtonInteractionSettings()
        // Match the old software repeat scope. Native left/right passthrough remains native.
        if !profile.model.isChromecastRemote {
            for button in RemoteButton.allCases where HIDRemoteTiming.repeatIntervalMilliseconds(for: button) != nil {
                let single = profile.mappings.parsedButtonBindings[button] ?? Self.defaultBindings[button] ?? .disabled
                let secondary = profile.mappings.parsedSecondaryButtonBindings[button] ?? [:]
                let hasSecondary = secondary.values.contains { $0.action != .disabled }
                let configured = ConfiguredButtonAction(action: single, shortcut: profile.mappings.parsedButtonShortcuts[button])
                if configured.allowsHoldRepeat && !hasSecondary {
                    timing.modes[button.rawValue] = RemoteButtonHoldMode.repeatSingle.rawValue
                    timing.migratedRepeatButtons = (timing.migratedRepeatButtons ?? []) + [button.rawValue]
                }
            }
        }
        profile.mappings.interactionSettings = timing
        return profile
    }

    private static func migratedGestureTimings(
        _ stored: [String: RemoteButtonGestureTiming],
        profiles: [RemoteDeviceProfile],
        selectedProfileID: UUID?
    ) -> [String: RemoteButtonGestureTiming] {
        var result = stored
        var ordered = profiles
        if let selectedProfileID,
           let selectedIndex = ordered.firstIndex(where: { $0.id == selectedProfileID }) {
            ordered.insert(ordered.remove(at: selectedIndex), at: 0)
        }
        for profile in ordered where profile.model != .unknown && result[profile.model.rawValue] == nil {
            if let legacy = profile.mappings.interactionSettings?.timing, legacy.isValid {
                result[profile.model.rawValue] = legacy
            } else {
                result[profile.model.rawValue] = RemoteButtonGestureTiming()
            }
        }
        return result
    }

    private static func gestureTimingsAreWellFormed(
        _ timings: [String: RemoteButtonGestureTiming]
    ) -> Bool {
        timings.allSatisfy {
            guard let model = XiaomiRemoteModel(rawValue: $0.key) else { return false }
            return model != .unknown && $0.value.isValid
        }
    }

    private func ensureGestureTiming(for model: XiaomiRemoteModel, profileID: UUID) {
        guard model != .unknown, buttonGestureTimingsByModel[model.rawValue] == nil else { return }
        let legacy = remoteDeviceProfiles.first(where: { $0.id == profileID })?
            .mappings.interactionSettings?.timing
        if let legacy, legacy.isValid {
            buttonGestureTimingsByModel[model.rawValue] = legacy
        } else {
            buttonGestureTimingsByModel[model.rawValue] = RemoteButtonGestureTiming()
        }
    }

    private func saveSelectedRemoteProfileMappings() {
        guard !isLoadingStoredSettings,
              !isLoadingRemoteProfile,
              let selectedRemoteProfileID,
              let index = remoteDeviceProfiles.firstIndex(where: { $0.id == selectedRemoteProfileID })
        else { return }
        remoteDeviceProfiles[index].mappings = RemoteDeviceMappings(
            buttonBindings: buttonBindings,
            buttonShortcuts: buttonShortcuts,
            buttonApplicationProfileIDs: buttonApplicationProfileIDs,
            buttonMouseMoveDistances: buttonMouseMoveDistances,
            secondaryButtonBindings: secondaryButtonBindings,
            buttonRapidPressEnabled: buttonRapidPressEnabled,
            interactionSettings: interactionSettings
        )
    }

    private func saveButtonGestureTimings() {
        guard !isLoadingStoredSettings, !gestureTimingsStorageIsReadOnly else { return }
        guard let data = Self.encodedGestureTimings(
            buttonGestureTimingsByModel,
            rawValues: gestureTimingRawValues,
            preservedValues: preservedRawGestureTimings
        ) else { return }
        defaults.set(data, forKey: Keys.buttonGestureTimingsByModel)
        defaults.set(
            Self.currentButtonGestureTimingsSchemaVersion,
            forKey: Self.buttonGestureTimingsSchemaVersionKey
        )
        if buttonGestureTimingsByModel.isEmpty && preservedRawGestureTimings.isEmpty {
            defaults.removeObject(forKey: Self.buttonGestureTimingsPreviousBackupKey)
        } else {
            defaults.set(data, forKey: Self.buttonGestureTimingsPreviousBackupKey)
        }
    }

    private func saveButtonGestureLearnings() {
        guard !isLoadingStoredSettings, !gestureLearningsStorageIsReadOnly else { return }
        guard let data = Self.encodedGestureLearnings(
            buttonGestureLearningsByModel,
            rawValues: gestureLearningRawValues,
            preservedValues: preservedRawGestureLearnings
        ) else { return }
        defaults.set(data, forKey: Keys.buttonGestureLearningsByModel)
        defaults.set(
            Self.currentButtonGestureLearningsSchemaVersion,
            forKey: Self.buttonGestureLearningsSchemaVersionKey
        )
        if buttonGestureLearningsByModel.isEmpty && preservedRawGestureLearnings.isEmpty {
            defaults.removeObject(forKey: Self.buttonGestureLearningsPreviousBackupKey)
        } else {
            defaults.set(data, forKey: Self.buttonGestureLearningsPreviousBackupKey)
        }
    }

    private static let knownGestureTimingJSONKeys: Set<String> = [
        "doubleClickMilliseconds", "longPressMilliseconds", "repeatSingleStartMilliseconds",
    ]
    private static let knownGestureLearningJSONKeys: Set<String> = [
        "singleClickMilliseconds", "doubleClickMilliseconds", "longPressMilliseconds",
        "suggestedDoubleClickMilliseconds", "suggestedLongPressMilliseconds",
    ]

    private static func decodeGestureTimingsPreservingUnknown(
        _ data: Data,
        rawValues: inout [String: [String: Any]],
        preservedValues: inout [String: Any]
    ) -> [String: RemoteButtonGestureTiming]? {
        guard let object = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else {
            return nil
        }
        var decoded: [String: RemoteButtonGestureTiming] = [:]
        var raw: [String: [String: Any]] = [:]
        var preserved: [String: Any] = [:]
        for (key, value) in object {
            guard let model = XiaomiRemoteModel(rawValue: key), model != .unknown,
                  let valueData = try? JSONSerialization.data(withJSONObject: value),
                  let timing = try? JSONDecoder().decode(
                      RemoteButtonGestureTiming.self,
                      from: valueData
                  ),
                  timing.isValid
            else {
                preserved[key] = value
                continue
            }
            decoded[key] = timing
            if let dictionary = value as? [String: Any] {
                raw[key] = dictionary
            }
        }
        rawValues = raw
        preservedValues = preserved
        return decoded
    }

    private static func decodeGestureLearningsPreservingUnknown(
        _ data: Data,
        rawValues: inout [String: [String: Any]],
        preservedValues: inout [String: Any]
    ) -> [String: StoredButtonGestureLearning]? {
        guard let object = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else {
            return nil
        }
        var decoded: [String: StoredButtonGestureLearning] = [:]
        var raw: [String: [String: Any]] = [:]
        var preserved: [String: Any] = [:]
        for (key, value) in object {
            guard let model = XiaomiRemoteModel(rawValue: key), model != .unknown,
                  let valueData = try? JSONSerialization.data(withJSONObject: value),
                  let learning = try? JSONDecoder().decode(
                      StoredButtonGestureLearning.self,
                      from: valueData
                  )
            else {
                preserved[key] = value
                continue
            }
            decoded[key] = learning
            if let dictionary = value as? [String: Any] {
                raw[key] = dictionary
            }
        }
        rawValues = raw
        preservedValues = preserved
        return decoded
    }

    private static func encodedGestureTimings(
        _ timings: [String: RemoteButtonGestureTiming],
        rawValues: [String: [String: Any]],
        preservedValues: [String: Any]
    ) -> Data? {
        var object = preservedValues
        for (key, timing) in timings {
            guard let data = try? JSONEncoder().encode(timing),
                  let typed = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
            else {
                AppLogger.shared.write(
                    "SETTINGS GESTURE_TIMINGS phase=skipped reason=encode_failed"
                )
                return nil
            }
            object[key] = overlayingJSONObject(
                known: typed,
                raw: rawValues[key],
                knownKeys: knownGestureTimingJSONKeys
            )
        }
        guard JSONSerialization.isValidJSONObject(object) else { return nil }
        return try? JSONSerialization.data(withJSONObject: object, options: [.sortedKeys])
    }

    private static func encodedGestureLearnings(
        _ learnings: [String: StoredButtonGestureLearning],
        rawValues: [String: [String: Any]],
        preservedValues: [String: Any]
    ) -> Data? {
        var object = preservedValues
        for (key, learning) in learnings {
            guard let data = try? JSONEncoder().encode(learning),
                  let typed = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
            else {
                AppLogger.shared.write(
                    "SETTINGS GESTURE_LEARNINGS phase=skipped reason=encode_failed"
                )
                return nil
            }
            object[key] = overlayingJSONObject(
                known: typed,
                raw: rawValues[key],
                knownKeys: knownGestureLearningJSONKeys
            )
        }
        guard JSONSerialization.isValidJSONObject(object) else { return nil }
        return try? JSONSerialization.data(withJSONObject: object, options: [.sortedKeys])
    }

    private static func containsKnownModelKey(_ preserved: [String: Any]) -> Bool {
        preserved.keys.contains { key in
            guard let model = XiaomiRemoteModel(rawValue: key) else { return false }
            return model != .unknown
        }
    }

    private func saveUnifiedBaseBindings() {
        guard !unifiedBaseBindingsStorageIsReadOnly else { return }
        guard let data = Self.encodedUnifiedBaseBindings(
            unifiedBaseBindings,
            rawObjects: unifiedBaseBindingRawObjects,
            preservedEntries: preservedRawUnifiedBaseBindings
        ) else { return }
        defaults.set(data, forKey: "unifiedBaseBindings")
        defaults.set(
            Self.currentUnifiedBaseBindingsSchemaVersion,
            forKey: Self.unifiedBaseBindingsSchemaVersionKey
        )
        if unifiedBaseBindings.isEmpty && preservedRawUnifiedBaseBindings.isEmpty {
            defaults.removeObject(forKey: Self.unifiedBaseBindingsPreviousBackupKey)
        } else {
            defaults.set(data, forKey: Self.unifiedBaseBindingsPreviousBackupKey)
        }
    }

    private static let knownUnifiedBindingJSONKeys: Set<String> = [
        "remoteProfileID", "button", "trigger", "configured",
    ]

    private static func unifiedBindingIdentity(_ binding: UnifiedButtonBinding) -> String {
        "\(binding.remoteProfileID?.uuidString ?? "global")|\(binding.button.rawValue)|\(binding.trigger.rawValue)"
    }

    private static func unifiedBindingIdentity(from object: [String: Any]) -> String? {
        guard let button = object["button"] as? String,
              RemoteButton(rawValue: button) != nil,
              let trigger = object["trigger"] as? String,
              ButtonTrigger(rawValue: trigger) != nil
        else { return nil }
        let profile: String
        if let raw = object["remoteProfileID"] as? String {
            guard let id = UUID(uuidString: raw) else { return nil }
            profile = id.uuidString
        } else if object["remoteProfileID"] == nil || object["remoteProfileID"] is NSNull {
            profile = "global"
        } else {
            return nil
        }
        return "\(profile)|\(button)|\(trigger)"
    }

    private static func decodeUnifiedBaseBindingsPreservingUnknown(
        _ data: Data,
        rawObjects: inout [String: [String: Any]],
        preservedEntries: inout [Any]
    ) -> [UnifiedButtonBinding]? {
        guard let elements = (try? JSONSerialization.jsonObject(with: data)) as? [Any] else {
            return nil
        }
        var bindings: [UnifiedButtonBinding] = []
        var preserved: [Any] = []
        var objects: [String: [String: Any]] = [:]
        for element in elements {
            guard let object = element as? [String: Any],
                  let identity = unifiedBindingIdentity(from: object),
                  let elementData = try? JSONSerialization.data(withJSONObject: object),
                  let binding = try? JSONDecoder().decode(
                      UnifiedButtonBinding.self,
                      from: elementData
                  )
            else {
                preserved.append(element)
                continue
            }
            bindings.append(binding)
            objects[identity] = object
        }
        rawObjects = objects
        preservedEntries = preserved
        return bindings
    }

    private static func encodedUnifiedBaseBindings(
        _ bindings: [UnifiedButtonBinding],
        rawObjects: [String: [String: Any]],
        preservedEntries: [Any]
    ) -> Data? {
        var elements: [Any] = []
        for binding in bindings {
            guard let data = try? JSONEncoder().encode(binding),
                  let typed = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
            else {
                AppLogger.shared.write(
                    "SETTINGS UNIFIED_BINDINGS phase=skipped reason=encode_failed"
                )
                return nil
            }
            elements.append(
                overlayingUnifiedBinding(
                    known: typed,
                    raw: rawObjects[unifiedBindingIdentity(binding)]
                )
            )
        }
        elements.append(contentsOf: preservedEntries)
        guard JSONSerialization.isValidJSONObject(elements) else { return nil }
        return try? JSONSerialization.data(withJSONObject: elements, options: [.sortedKeys])
    }

    private static func overlayingUnifiedBinding(
        known: [String: Any],
        raw: [String: Any]?
    ) -> [String: Any] {
        var merged = overlayingJSONObject(
            known: known,
            raw: raw,
            knownKeys: knownUnifiedBindingJSONKeys
        ) as? [String: Any] ?? known
        if let raw, let configured = known["configured"], let rawConfigured = raw["configured"] {
            merged["configured"] = overlayingConfiguredAction(
                known: configured,
                raw: rawConfigured
            )
        }
        return merged
    }

    private func saveCustomApplicationProfiles() {
        guard !isLoadingStoredSettings, !customApplicationProfilesStorageIsReadOnly else { return }
        guard let data = Self.encodedApplicationProfiles(
            customApplicationProfiles,
            rawObjects: customApplicationProfileRawObjects,
            preservedEntries: preservedRawApplicationProfiles
        ) else { return }
        defaults.set(data, forKey: Keys.customApplicationProfiles)
        defaults.set(
            Self.currentCustomApplicationProfilesSchemaVersion,
            forKey: Self.customApplicationProfilesSchemaVersionKey
        )
        if customApplicationProfiles.isEmpty && preservedRawApplicationProfiles.isEmpty {
            defaults.removeObject(forKey: Self.customApplicationProfilesPreviousBackupKey)
        } else {
            defaults.set(data, forKey: Self.customApplicationProfilesPreviousBackupKey)
        }
    }

    /// 当前 schema 的档案字段。已知字段由当前值决定，未知字段保留。
    private static let knownApplicationProfileJSONKeys: Set<String> = [
        "id", "displayName", "bundleIdentifier", "applicationPath",
        "focusStrategy", "focusShortcut", "accessibilityTarget", "scrollRegionTarget",
    ]
    private static let knownAccessibilityTargetJSONKeys: Set<String> = [
        "role", "identifier", "title", "description", "help",
        "placeholder", "context", "windowTitle", "normalizedFrame",
    ]
    private static let knownScrollRegionTargetJSONKeys: Set<String> = [
        "role", "identifier", "windowTitle", "context",
        "normalizedFrame", "source", "strategy",
    ]
    private static let knownNormalizedFrameJSONKeys: Set<String> = ["x", "y", "width", "height"]

    private static func decodeApplicationProfilesPreservingUnknown(
        _ data: Data,
        rawObjects: inout [String: [String: Any]],
        preservedEntries: inout [Any]
    ) -> [CustomApplicationProfile]? {
        guard let elements = (try? JSONSerialization.jsonObject(with: data)) as? [Any] else {
            return nil
        }
        var profiles: [CustomApplicationProfile] = []
        var preserved: [Any] = []
        var objects: [String: [String: Any]] = [:]
        for element in elements {
            guard let object = element as? [String: Any],
                  let elementData = try? JSONSerialization.data(withJSONObject: object),
                  let profile = try? JSONDecoder().decode(
                      CustomApplicationProfile.self,
                      from: elementData
                  )
            else {
                preserved.append(element)
                continue
            }
            profiles.append(profile)
            objects[profile.id.uuidString] = object
        }
        rawObjects = objects
        preservedEntries = preserved
        return profiles
    }

    private static func encodedApplicationProfiles(
        _ profiles: [CustomApplicationProfile],
        rawObjects: [String: [String: Any]],
        preservedEntries: [Any]
    ) -> Data? {
        var elements: [Any] = []
        for profile in profiles {
            guard let data = try? JSONEncoder().encode(profile),
                  let typed = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
            else {
                AppLogger.shared.write(
                    "SETTINGS CUSTOM_APPS phase=skipped reason=encode_failed"
                )
                return nil
            }
            elements.append(
                overlayingApplicationProfile(known: typed, raw: rawObjects[profile.id.uuidString])
            )
        }
        elements.append(contentsOf: preservedEntries)
        guard JSONSerialization.isValidJSONObject(elements) else { return nil }
        return try? JSONSerialization.data(withJSONObject: elements, options: [.sortedKeys])
    }

    private static func overlayingApplicationProfile(
        known: [String: Any],
        raw: [String: Any]?
    ) -> [String: Any] {
        var merged = overlayingJSONObject(
            known: known,
            raw: raw,
            knownKeys: knownApplicationProfileJSONKeys
        ) as? [String: Any] ?? known
        guard let raw else { return merged }
        if let value = known["focusShortcut"], let rawValue = raw["focusShortcut"] {
            merged["focusShortcut"] = overlayingJSONObject(
                known: value,
                raw: rawValue,
                knownKeys: knownShortcutJSONKeys
            )
        }
        for key in ["accessibilityTarget", "scrollRegionTarget"] {
            guard let value = known[key], let rawValue = raw[key] else { continue }
            let knownKeys = key == "accessibilityTarget"
                ? knownAccessibilityTargetJSONKeys
                : knownScrollRegionTargetJSONKeys
            var nested = overlayingJSONObject(
                known: value,
                raw: rawValue,
                knownKeys: knownKeys
            )
            if var nestedDictionary = nested as? [String: Any],
               let rawDictionary = rawValue as? [String: Any],
               let frame = nestedDictionary["normalizedFrame"],
               let rawFrame = rawDictionary["normalizedFrame"] {
                nestedDictionary["normalizedFrame"] = overlayingJSONObject(
                    known: frame,
                    raw: rawFrame,
                    knownKeys: knownNormalizedFrameJSONKeys
                )
                nested = nestedDictionary
            }
            merged[key] = nested
        }
        return merged
    }

    private static func preserveUnreadableStore(
        _ data: Data,
        liveKey: String,
        unreadableBackupKey: String,
        defaults: UserDefaults
    ) {
        let corruptKey = "\(liveKey).corrupt"
        if let previous = defaults.data(forKey: corruptKey), previous != data,
           defaults.data(forKey: unreadableBackupKey) == nil {
            defaults.set(previous, forKey: unreadableBackupKey)
        } else if defaults.data(forKey: unreadableBackupKey) == nil {
            defaults.set(data, forKey: unreadableBackupKey)
        }
        defaults.set(data, forKey: corruptKey)
    }

    /// 空集合且存在上一份非空备份时视为丢失并恢复；显式清空会在保存时删除备份。
    private enum JSONCollectionShape {
        case array
        case dictionary
    }

    private static func collectionDataRestoringBackupIfNeeded(
        forKey key: String,
        previousBackupKey: String,
        unreadableBackupKey: String,
        shape: JSONCollectionShape,
        defaults: UserDefaults
    ) -> Data? {
        let live = defaults.data(forKey: key)
        if let live {
            if let count = jsonCollectionCount(live, shape: shape) {
                if count > 0 { return live }
            } else {
                guard let backup = defaults.data(forKey: previousBackupKey),
                      let backupCount = jsonCollectionCount(backup, shape: shape),
                      backupCount > 0
                else { return live }
                preserveUnreadableStore(
                    live,
                    liveKey: key,
                    unreadableBackupKey: unreadableBackupKey,
                    defaults: defaults
                )
                defaults.set(backup, forKey: key)
                AppLogger.shared.write(
                    "SETTINGS STORE_RECOVERY result=restored_from_backup key=\(key)"
                )
                return backup
            }
        }
        guard let backup = defaults.data(forKey: previousBackupKey),
              let backupCount = jsonCollectionCount(backup, shape: shape), backupCount > 0
        else { return live }
        defaults.set(backup, forKey: key)
        AppLogger.shared.write("SETTINGS STORE_RECOVERY result=restored_from_backup key=\(key)")
        return backup
    }

    private static func jsonCollectionCount(_ data: Data, shape: JSONCollectionShape) -> Int? {
        guard let object = try? JSONSerialization.jsonObject(with: data) else { return nil }
        switch shape {
        case .array:
            return (object as? [Any])?.count
        case .dictionary:
            return (object as? [String: Any])?.count
        }
    }

    private static func refreshPreviousBackup(
        _ data: Data,
        previousBackupKey: String,
        shape: JSONCollectionShape,
        defaults: UserDefaults
    ) {
        guard defaults.data(forKey: previousBackupKey) == nil,
              let count = jsonCollectionCount(data, shape: shape), count > 0
        else { return }
        defaults.set(data, forKey: previousBackupKey)
    }

    /// 第一次合并前快照用于追溯原始状态；每次合并前的最新快照用于恢复最近一次操作。
    /// 两者都只保存原始数据，不包含任何设备名称或用户内容日志。
    private func preserveRemoteProfilesBeforeMerge() {
        Self.persistRemoteProfilesRecoverySnapshot(
            remoteDeviceProfiles,
            selectedProfileID: selectedRemoteProfileID,
            defaults: defaults
        )
    }

    private func preserveRemoteProfilesBeforeRecovery() {
        guard !didPreserveRecoverySnapshot else { return }
        didPreserveRecoverySnapshot = true
        preserveRemoteProfilesBeforeMerge()
    }

    private static func persistRemoteProfilesRecoverySnapshot(
        _ profiles: [RemoteDeviceProfile],
        selectedProfileID: UUID?,
        defaults: UserDefaults
    ) {
        guard let data = try? JSONEncoder().encode(profiles) else { return }
        let selection = selectedProfileID?.uuidString ?? ""
        defaults.set(data, forKey: Self.mergedRemoteProfilesLatestBackupKey)
        defaults.set(selection, forKey: Self.mergedRemoteProfileLatestSelectionBackupKey)
        if defaults.data(forKey: Self.mergedRemoteProfilesBackupKey) == nil {
            defaults.set(data, forKey: Self.mergedRemoteProfilesBackupKey)
            defaults.set(selection, forKey: Self.mergedRemoteProfileSelectionBackupKey)
        }
        AppLogger.shared.write(
            "SETTINGS REMOTE_PROFILES phase=completed result=recovery_snapshot_saved reason=merge"
        )
    }

    /// 从最近一次（默认）或第一次合并前快照恢复档案。没有设置页入口，供隔离诊断或后续 UI 使用。
    @discardableResult
    func restoreMergedRemoteProfilesBackup(latest: Bool = true) -> Bool {
        let dataKey = latest
            ? Self.mergedRemoteProfilesLatestBackupKey
            : Self.mergedRemoteProfilesBackupKey
        let selectionKey = latest
            ? Self.mergedRemoteProfileLatestSelectionBackupKey
            : Self.mergedRemoteProfileSelectionBackupKey
        guard let data = defaults.data(forKey: dataKey),
              let profiles = Self.decodingProfilesAllowingUnknownEntries(data),
              !profiles.isEmpty
        else { return false }
        remoteDeviceProfiles = profiles
        let restoredID = defaults.string(forKey: selectionKey)
            .flatMap(UUID.init(uuidString:))
            .flatMap { id in profiles.contains(where: { $0.id == id }) ? id : nil }
            ?? profiles.first?.id
        guard let restoredID else { return false }
        selectRemoteProfile(restoredID)
        AppLogger.shared.write(
            "SETTINGS REMOTE_PROFILES phase=completed result=restored reason=merge_backup"
        )
        return true
    }

    /// 档案存储只读时，内存中的临时档案和选中项都不能写回磁盘。
    private var remoteProfileStorageIsReadOnly: Bool {
        remoteProfilesSchemaReadOnly || unreadableStoredRemoteProfiles != nil
    }

    /// Never rewrite unreadable profiles or a corrupt scoped-binding store. Profile
    /// selection also checks this gate before invoking recovery.
    private var canRecoverRemoteProfileData: Bool {
        unreadableStoredRemoteProfiles == nil &&
            !corruptedSettingKeys.contains(Keys.remoteDeviceProfiles) &&
            !unifiedBaseBindingsStorageIsReadOnly
    }

    /// Reattach custom data that older builds left under profile IDs that are no longer active.
    ///
    /// Three cases are handled:
    /// - `unifiedBaseBindings` still references an old profile ID.
    /// - A 1.9.21-style fallback is the only profile and matches a richer history record.
    /// - The selected known profile lost only its keyboard shortcuts when 2.0.8 removed the
    ///   older record; the old shortcut remains in a migration snapshot.
    ///
    /// A reset profile with a known identity is not replayed wholesale. Shortcut recovery is
    /// narrower, runs once per profile, and only fills a missing shortcut plus its
    /// `customShortcut` action when the current value is still default.
    @discardableResult
    func recoverRemoteProfileDataIfNeeded() -> Bool {
        guard canRecoverRemoteProfileData else { return false }
        let restoredShortcuts = recoverMissingShortcutsFromHistoricalSnapshotsIfNeeded()
        let restoredProfiles = recoverRemoteProfileDataFromSnapshotsIfNeeded()
        let restoredMappings = restoreCustomMappingsFromRecoverySnapshotsIfNeeded()
        return restoredShortcuts || restoredProfiles || restoredMappings
    }

    private func recoverRemoteProfileDataFromSnapshotsIfNeeded() -> Bool {
        let activeIDs = Set(remoteDeviceProfiles.map(\.id))
        let orphanIDs = Set(unifiedBaseBindings.compactMap(\.remoteProfileID))
            .subtracting(activeIDs)
        let fallbackProfile = Self.legacyFallbackProfileForRecovery(remoteDeviceProfiles)
        guard !orphanIDs.isEmpty || fallbackProfile != nil else { return false }

        var snapshots: [UUID: RemoteDeviceProfile] = [:]
        var snapshotOrder: [UUID] = []
        for key in Self.remoteProfileRecoverySnapshotKeys {
            guard let data = defaults.data(forKey: key),
                  let profiles = Self.decodingProfilesAllowingUnknownEntries(data)
            else { continue }
            for profile in profiles {
                let isOrphan = orphanIDs.contains(profile.id)
                let isFallbackCandidate = fallbackProfile.map {
                    Self.fallbackRecoveryCandidate(profile, matches: $0)
                } ?? false
                guard isOrphan || isFallbackCandidate else { continue }
                if let existing = snapshots[profile.id] {
                    snapshots[profile.id] = Self.mergingRecoveredProfile(
                        existing,
                        with: profile
                    )
                } else {
                    snapshots[profile.id] = profile
                    snapshotOrder.append(profile.id)
                }
            }
        }
        guard !snapshots.isEmpty else { return false }

        var replacements: [UUID: UUID] = [:]
        var selectedMappingsChanged = false
        var preservedBeforeRecovery = false
        var usedFallback = false
        for recoveredID in snapshotOrder {
            guard let recovered = snapshots[recoveredID] else { continue }
            let targetID: UUID
            if let fallbackProfile,
               Self.fallbackRecoveryCandidate(recovered, matches: fallbackProfile) {
                targetID = fallbackProfile.id
                usedFallback = true
            } else {
                guard let matchedID = Self.uniqueRecoveryTargetID(
                    for: recovered,
                    in: remoteDeviceProfiles
                ) else {
                    continue
                }
                targetID = matchedID
            }

            guard let index = remoteDeviceProfiles.firstIndex(where: {
                $0.id == targetID
            }) else { continue }
            var candidate = remoteDeviceProfiles[index]
            Self.fillMissingRemoteProfileDisplayFields(
                in: &candidate,
                from: recovered
            )
            Self.fillUniqueRecoveredIdentifiers(
                in: &candidate,
                from: recovered,
                activeProfileID: targetID,
                active: remoteDeviceProfiles
            )
            candidate.mappings = Self.mergingMissingRecoveredMappings(
                candidate.mappings,
                with: recovered.mappings
            )
            if let model = candidate.model != .unknown ? candidate.model : nil,
               let timing = candidate.mappings.interactionSettings?.timing,
               timing.isValid,
               timing != RemoteButtonGestureTiming(),
               buttonGestureTimingsByModel[model.rawValue] == nil ||
                   buttonGestureTimingsByModel[model.rawValue]
                       == RemoteButtonGestureTiming() {
                buttonGestureTimingsByModel[model.rawValue] = timing
            }
            if candidate != remoteDeviceProfiles[index] {
                if !preservedBeforeRecovery {
                    preserveRemoteProfilesBeforeRecovery()
                    preservedBeforeRecovery = true
                }
                remoteDeviceProfiles[index] = candidate
                if targetID == selectedRemoteProfileID {
                    selectedMappingsChanged = true
                }
            }
            replacements[recovered.id] = targetID
        }

        let remappedBindings = remapScopedBindings(replacements)
        if selectedMappingsChanged, let selected = selectedRemoteProfile {
            loadRemoteProfileMappings(selected)
        }
        guard !replacements.isEmpty || remappedBindings > 0 else {
            AppLogger.shared.write(
                "SETTINGS REMOTE_PROFILE_RECOVERY phase=completed result=skipped " +
                    "reason=no_unique_target profiles=\(snapshots.count) " +
                    "bindings=\(orphanIDs.count)"
            )
            return false
        }
        AppLogger.shared.write(
            "SETTINGS REMOTE_PROFILE_RECOVERY phase=completed result=restored " +
                "reason=\(usedFallback ? "legacy_fallback" : "orphaned_bindings") " +
                "profiles=\(replacements.count) bindings=\(remappedBindings)"
        )
        return true
    }

    /// 从历史快照恢复活动档案丢失的自定义按键映射。
    ///
    /// 两种恢复方式：
    /// - 快照档案按 `hardwareIdentity`、HID 指纹或蓝牙标识唯一匹配一个活动档案。
    /// - 同一型号下只剩一个未匹配的快照档案和一个未恢复的活动档案时，按排除法恢复；
    ///   多于一个候选就不猜。
    ///
    /// 只补缺失字段，已有值优先；身份字段和显示名保持活动档案的值。每个快照档案
    /// 只评估一次，用户以后主动重置的按键不会被旧快照再次补回。
    private func restoreCustomMappingsFromRecoverySnapshotsIfNeeded() -> Bool {
        let activeIDs = Set(remoteDeviceProfiles.map(\.id))
        var evaluated = Set(defaults.stringArray(forKey: Self.mappingRecoveryEvaluatedKey) ?? [])

        var candidates: [RemoteDeviceProfile] = []
        for key in Self.remoteProfileRecoverySnapshotKeys {
            guard let data = defaults.data(forKey: key),
                  let profiles = Self.decodingProfilesAllowingUnknownEntries(data)
            else { continue }
            for profile in profiles {
                guard !activeIDs.contains(profile.id),
                      !evaluated.contains(profile.id.uuidString),
                      Self.hasCustomActionMappings(profile.mappings)
                else { continue }
                if let index = candidates.firstIndex(where: { $0.id == profile.id }) {
                    candidates[index] = Self.mergingRecoveredProfile(candidates[index], with: profile)
                } else {
                    candidates.append(profile)
                }
            }
        }
        guard !candidates.isEmpty else { return false }

        var claimedTargetIDs = Set<UUID>()
        var usedCandidateIDs = Set<UUID>()
        var restoredCount = 0
        var preservedBeforeRecovery = false

        @discardableResult
        func apply(_ recovered: RemoteDeviceProfile, to targetID: UUID) -> Bool {
            guard !claimedTargetIDs.contains(targetID),
                  let index = remoteDeviceProfiles.firstIndex(where: { $0.id == targetID })
            else { return false }
            // 匹配成立就占用目标并记录已评估，与是否需要补写字段无关。
            claimedTargetIDs.insert(targetID)
            usedCandidateIDs.insert(recovered.id)
            evaluated.insert(recovered.id.uuidString)
            var candidate = remoteDeviceProfiles[index]
            candidate.mappings = Self.mergingMissingRecoveredMappings(
                candidate.mappings,
                with: recovered.mappings
            )
            guard candidate != remoteDeviceProfiles[index] else { return false }
            if !preservedBeforeRecovery {
                preserveRemoteProfilesBeforeRecovery()
                preservedBeforeRecovery = true
            }
            let selected = targetID == selectedRemoteProfileID
            remoteDeviceProfiles[index] = candidate
            if selected { loadRemoteProfileMappings(candidate) }
            restoredCount += 1
            return true
        }

        var matchedCandidatesByTarget: [UUID: [RemoteDeviceProfile]] = [:]
        for candidate in candidates {
            guard let targetID = Self.uniqueRecoveryTargetID(
                for: candidate,
                in: remoteDeviceProfiles
            ) else { continue }
            matchedCandidatesByTarget[targetID, default: []].append(candidate)
        }
        for (targetID, matched) in matchedCandidatesByTarget {
            // 匹配到同一台设备的候选都退出排除法，即使它们互相冲突、不会应用。
            for candidate in matched { usedCandidateIDs.insert(candidate.id) }
            // 多份历史档案指向同一台设备时，无法判断哪份是用户的最终配置，不猜。
            guard matched.count == 1, let candidate = matched.first else { continue }
            // 匹配成功即视为已评估：用户以后主动重置的按键不会被同一份快照补回。
            evaluated.insert(candidate.id.uuidString)
            if apply(candidate, to: targetID) {
                AppLogger.shared.write(
                    "SETTINGS REMOTE_PROFILE_RECOVERY phase=completed result=restored " +
                        "reason=identity_match profiles=1"
                )
            }
        }

        // 同一型号的两台设备。身份匹配完成后只剩一条旧快照和一条未恢复的活动档案时，
        // 按排除法恢复；多于一条候选就不猜。
        var activeByModel: [XiaomiRemoteModel: [RemoteDeviceProfile]] = [:]
        for profile in remoteDeviceProfiles where !claimedTargetIDs.contains(profile.id) {
            activeByModel[profile.model, default: []].append(profile)
        }
        var candidatesByModel: [XiaomiRemoteModel: [RemoteDeviceProfile]] = [:]
        for candidate in candidates where !usedCandidateIDs.contains(candidate.id) {
            candidatesByModel[candidate.model, default: []].append(candidate)
        }
        for (model, modelCandidates) in candidatesByModel {
            guard model != .unknown,
                  modelCandidates.count == 1,
                  let active = activeByModel[model],
                  active.count == 1,
                  let candidate = modelCandidates.first,
                  !Self.eliminationIdentityContradicts(candidate, target: active[0])
            else { continue }
            // 唯一配对成立即视为已评估，即使当前没有缺失字段需要补写。
            evaluated.insert(candidate.id.uuidString)
            if apply(candidate, to: active[0].id) {
                AppLogger.shared.write(
                    "SETTINGS REMOTE_PROFILE_RECOVERY phase=completed result=restored " +
                        "reason=unique_remaining_candidate model=\(model.rawValue) profiles=1"
                )
            }
        }

        if !evaluated.isEmpty {
            defaults.set(evaluated.sorted(), forKey: Self.mappingRecoveryEvaluatedKey)
        }
        guard restoredCount == 0 else { return true }
        AppLogger.shared.write(
            "SETTINGS REMOTE_PROFILE_RECOVERY phase=completed result=skipped " +
                "reason=no_matching_target candidates=\(candidates.count)"
        )
        return false
    }

    /// 2.0.8 could remove the old custom profile while the replacement already had another
    /// custom action. Its deduplication then skipped copying the old shortcuts, and 2.0.9 had
    /// no orphan binding or legacy fallback to trigger the broader recovery. Restore only the
    /// missing keyboard shortcuts from historical snapshots, once per selected profile.
    private func recoverMissingShortcutsFromHistoricalSnapshotsIfNeeded() -> Bool {
        guard canRecoverRemoteProfileData,
              let selected = selectedRemoteProfile else { return false }
        let evaluatedIDs = Set(
            defaults.stringArray(forKey: Self.shortcutRecoveryEvaluatedKey) ?? []
        )
        guard !evaluatedIDs.contains(selected.id.uuidString) else { return false }

        let defaultBindings = Self.defaultBindings
        let selectedBindings = selected.mappings.parsedButtonBindings
        let missingButtons = RemoteButton.allCases.filter { button in
            guard selected.mappings.parsedButtonShortcuts[button] == nil,
                  !hasExplicitBaseBinding(
                      for: button,
                      trigger: .singleClick,
                      profileID: selected.id
                  )
            else { return false }
            let action = selectedBindings[button] ?? defaultBindings[button] ?? .disabled
            let defaultAction = defaultBindings[button] ?? .disabled
            return action == .customShortcut || action == defaultAction
        }
        guard !missingButtons.isEmpty else {
            markShortcutRecoveryEvaluated(selected.id)
            return false
        }

        let activeIDs = Set(remoteDeviceProfiles.map(\.id))
        var shortcutsByButton: [RemoteButton: [CustomKeyboardShortcut]] = [:]
        var matchedProfileCount = 0
        var shortcutConflict = false
        var readSnapshot = false
        for key in Self.remoteProfileRecoverySnapshotKeys {
            guard let data = defaults.data(forKey: key),
                  let profiles = Self.decodingProfilesAllowingUnknownEntries(data)
            else { continue }
            readSnapshot = true
            for profile in profiles {
                guard !activeIDs.contains(profile.id),
                      profile.id != selected.id,
                      Self.uniqueRecoveryTargetID(
                          for: profile,
                          in: remoteDeviceProfiles
                      ) == selected.id
                else { continue }
                matchedProfileCount += 1
                let recoveredBindings = profile.mappings.parsedButtonBindings
                for button in missingButtons {
                    let recoveredAction = recoveredBindings[button]
                        ?? defaultBindings[button] ?? .disabled
                    guard recoveredAction == .customShortcut,
                          let shortcut = profile.mappings.parsedButtonShortcuts[button]
                    else { continue }
                    if !shortcutsByButton[button, default: []].contains(shortcut) {
                        shortcutsByButton[button, default: []].append(shortcut)
                        if shortcutsByButton[button]?.count ?? 0 > 1 {
                            shortcutConflict = true
                        }
                    }
                }
            }
        }
        guard readSnapshot else { return false }

        var updated = selected
        var recoveredCount = 0
        for button in missingButtons {
            guard let shortcuts = shortcutsByButton[button],
                  shortcuts.count == 1,
                  let shortcut = shortcuts.first
            else { continue }
            let currentAction = selectedBindings[button]
                ?? defaultBindings[button] ?? .disabled
            if currentAction == .customShortcut {
                // The action is already correct; only the shortcut was removed.
            } else {
                let defaultAction = defaultBindings[button] ?? .disabled
                guard currentAction == defaultAction else { continue }
                updated.mappings.buttonBindings[button.rawValue] = .customShortcut
            }
            updated.mappings.buttonShortcuts[button.rawValue] = shortcut
            recoveredCount += 1
        }

        guard recoveredCount > 0,
              let index = remoteDeviceProfiles.firstIndex(where: {
                  $0.id == selected.id
              })
        else {
            guard matchedProfileCount > 0 else { return false }
            AppLogger.shared.write(
                "SETTINGS REMOTE_PROFILE_RECOVERY phase=completed " +
                    "result=skipped reason=" +
                    "\(shortcutConflict ? "shortcut_conflict" : "no_usable_shortcut") " +
                    "profiles=\(matchedProfileCount) bindings=\(missingButtons.count)"
            )
            return false
        }
        preserveRemoteProfilesBeforeRecovery()
        remoteDeviceProfiles[index] = updated
        loadRemoteProfileMappings(updated)
        markShortcutRecoveryEvaluated(selected.id)
        AppLogger.shared.write(
            "SETTINGS REMOTE_PROFILE_RECOVERY phase=completed " +
                "result=restored_shortcuts reason=historical_migration " +
                "profiles=1 bindings=\(recoveredCount)"
        )
        return true
    }

    private func markShortcutRecoveryEvaluated(_ profileID: UUID) {
        var evaluated = Set(
            defaults.stringArray(forKey: Self.shortcutRecoveryEvaluatedKey) ?? []
        )
        guard evaluated.insert(profileID.uuidString).inserted else { return }
        defaults.set(evaluated.sorted(), forKey: Self.shortcutRecoveryEvaluatedKey)
    }

    private static func legacyFallbackProfileForRecovery(
        _ profiles: [RemoteDeviceProfile]
    ) -> RemoteDeviceProfile? {
        guard profiles.count == 1, let profile = profiles.first,
              profile.model == .unknown,
              profile.hidFingerprint == nil else { return nil }
        return profile
    }

    private static func fallbackRecoveryCandidate(
        _ candidate: RemoteDeviceProfile,
        matches fallback: RemoteDeviceProfile
    ) -> Bool {
        guard candidate.id != fallback.id,
              candidate.model != .unknown else { return false }
        func identity(_ profile: RemoteDeviceProfile) -> String? {
            profile.hardwareIdentity
                ?? RemoteDeviceIdentity.legacyToken(storedName: profile.customName)
        }
        let fallbackIdentity = identity(fallback)
        let candidateIdentity = identity(candidate)
        if let fallbackIdentity, !fallbackIdentity.isEmpty,
           let candidateIdentity, !candidateIdentity.isEmpty,
           fallbackIdentity != candidateIdentity {
            return false
        }
        if let fallbackIdentifier = fallback.bluetoothIdentifier,
           candidate.bluetoothIdentifier == fallbackIdentifier {
            return true
        }
        guard let fallbackIdentity, !fallbackIdentity.isEmpty else { return false }
        return candidateIdentity == fallbackIdentity
    }

    /// Merge two snapshots of the same profile without letting a later snapshot erase a
    /// custom category that only the earlier one retained.
    private static func mergingRecoveredProfile(
        _ existing: RemoteDeviceProfile,
        with candidate: RemoteDeviceProfile
    ) -> RemoteDeviceProfile {
        var merged = existing
        Self.fillMissingRemoteProfileDisplayFields(in: &merged, from: candidate)
        if merged.hardwareIdentity == nil {
            merged.hardwareIdentity = candidate.hardwareIdentity
        }
        if merged.hidFingerprint == nil {
            merged.hidFingerprint = candidate.hidFingerprint
        }
        if merged.bluetoothIdentifier == nil {
            merged.bluetoothIdentifier = candidate.bluetoothIdentifier
        }
        merged.mappings = Self.mergingMissingRecoveredMappings(
            merged.mappings,
            with: candidate.mappings
        )
        return merged
    }

    /// Fill only categories that are still default on the fallback profile. Used after an
    /// older build replaced the profile array with one fallback while custom data survived in
    /// a migration snapshot.
    private static func mergingMissingRecoveredMappings(
        _ target: RemoteDeviceMappings,
        with recovered: RemoteDeviceMappings
    ) -> RemoteDeviceMappings {
        var merged = target
        let targetBindings = target.parsedButtonBindings
        let recoveredBindings = recovered.parsedButtonBindings
        for button in RemoteButton.allCases {
            let defaultAction = Self.defaultBindings[button] ?? .disabled
            let targetAction = targetBindings[button] ?? defaultAction
            let targetWasDefault = targetAction == defaultAction
            var action = targetAction
            if targetWasDefault,
               let recoveredAction = recoveredBindings[button],
               recoveredAction != defaultAction {
                merged.buttonBindings[button.rawValue] = recoveredAction
                action = recoveredAction
            }
            // 目标按键还是默认动作时，快照里的动作和快捷键一起补。目标按键已有
            // 自定义动作时，只接受同一动作的快捷键；否则旧快捷键会挂到另一个动作上。
            let snapshotAction = recoveredBindings[button] ?? defaultAction
            if targetWasDefault || action == snapshotAction,
               merged.buttonShortcuts[button.rawValue] == nil,
               let shortcut = recovered.buttonShortcuts[button.rawValue] {
                merged.buttonShortcuts[button.rawValue] = shortcut
            }
            if merged.buttonApplicationProfileIDs?[button.rawValue] == nil,
               let applicationProfileID = recovered.buttonApplicationProfileIDs?[button.rawValue] {
                var applicationProfileIDs = merged.buttonApplicationProfileIDs ?? [:]
                applicationProfileIDs[button.rawValue] = applicationProfileID
                merged.buttonApplicationProfileIDs = applicationProfileIDs
            }
            if merged.buttonRapidPressEnabled?[button.rawValue] == nil,
               recovered.buttonRapidPressEnabled?[button.rawValue] == true {
                var rapidPressEnabled = merged.buttonRapidPressEnabled ?? [:]
                rapidPressEnabled[button.rawValue] = true
                merged.buttonRapidPressEnabled = rapidPressEnabled
            }
            if merged.buttonMouseMoveDistances?[button.rawValue] == nil,
               let distance = recovered.buttonMouseMoveDistances?[button.rawValue] {
                var distances = merged.buttonMouseMoveDistances ?? [:]
                distances[button.rawValue] = distance
                merged.buttonMouseMoveDistances = distances
            }
            guard let recoveredSecondary =
                recovered.secondaryButtonBindings[button.rawValue] else { continue }
            var secondary = merged.secondaryButtonBindings[button.rawValue] ?? [:]
            for (triggerKey, binding) in recoveredSecondary {
                if var existing = secondary[triggerKey] {
                    if existing.action == binding.action {
                        if existing.shortcut == nil { existing.shortcut = binding.shortcut }
                        if existing.applicationProfileID == nil {
                            existing.applicationProfileID = binding.applicationProfileID
                        }
                        if existing.macroID == nil { existing.macroID = binding.macroID }
                        if existing.mouseMoveDistance == nil {
                            existing.mouseMoveDistance = binding.mouseMoveDistance
                        }
                        secondary[triggerKey] = existing
                    }
                } else {
                    secondary[triggerKey] = binding
                }
            }
            if !secondary.isEmpty {
                merged.secondaryButtonBindings[button.rawValue] = secondary
            }
        }
        merged.interactionSettings = Self.mergingRecoveredInteractionSettings(
            kept: merged.interactionSettings,
            discarded: recovered.interactionSettings
        )
        return merged
    }

    /// Complementary recovery merge for interaction settings. Existing explicit values win,
    /// but missing modes and custom timing from another snapshot are retained. A migration-only
    /// snapshot still carries real hold behavior and must not be dropped.
    private static func mergingRecoveredInteractionSettings(
        kept: RemoteButtonInteractionSettings?,
        discarded: RemoteButtonInteractionSettings?
    ) -> RemoteButtonInteractionSettings? {
        guard let discarded else { return kept }
        let recovered = sanitizingRecoveredInteractionSettings(discarded)
        guard var merged = kept else {
            return recovered == RemoteButtonInteractionSettings() ? nil : recovered
        }
        let defaultTiming = RemoteButtonGestureTiming()
        if merged.doubleClickMilliseconds == defaultTiming.doubleClickMilliseconds,
           recovered.doubleClickMilliseconds != defaultTiming.doubleClickMilliseconds {
            merged.doubleClickMilliseconds = recovered.doubleClickMilliseconds
        }
        if merged.longPressMilliseconds == defaultTiming.longPressMilliseconds,
           recovered.longPressMilliseconds != defaultTiming.longPressMilliseconds {
            merged.longPressMilliseconds = recovered.longPressMilliseconds
        }
        let migrated = Set(merged.migratedRepeatButtons ?? [])
        for (button, mode) in recovered.modes {
            if let existing = merged.modes[button] {
                guard existing == RemoteButtonHoldMode.repeatSingle.rawValue,
                      migrated.contains(button),
                      mode != existing else { continue }
            }
            merged.modes[button] = mode
            if merged.modes[button] == RemoteButtonHoldMode.repeatSingle.rawValue,
               recovered.migratedRepeatButtons?.contains(button) == true {
                var mergedMigrated = merged.migratedRepeatButtons ?? []
                if !mergedMigrated.contains(button) {
                    mergedMigrated.append(button)
                }
                merged.migratedRepeatButtons = mergedMigrated
            } else {
                merged.migratedRepeatButtons?.removeAll { $0 == button }
            }
        }
        return merged
    }

    /// A migration marker is only meaningful while the stored mode is the synthesized
    /// `repeatSingle`. Older payloads can pair the marker with another mode; normalize before
    /// merging so the marker cannot make a real hold choice look replaceable.
    private static func sanitizingRecoveredInteractionSettings(
        _ settings: RemoteButtonInteractionSettings
    ) -> RemoteButtonInteractionSettings {
        guard let migrated = settings.migratedRepeatButtons else { return settings }
        var normalized = settings
        normalized.migratedRepeatButtons = migrated.filter { button in
            normalized.modes[button] == RemoteButtonHoldMode.repeatSingle.rawValue
        }
        return normalized
    }

    /// Fill display-only metadata. Identifiers are deliberately not copied: they may already
    /// belong to another active profile and must be proven, not guessed.
    private static func fillMissingRemoteProfileDisplayFields(
        in target: inout RemoteDeviceProfile,
        from recovered: RemoteDeviceProfile
    ) {
        if target.model == .unknown, recovered.model != .unknown {
            target.model = recovered.model
        }
        if target.lastKnownBluetoothName == nil {
            target.lastKnownBluetoothName = recovered.lastKnownBluetoothName
        }
        if target.customName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
           !recovered.customName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
           RemoteDeviceIdentity.legacyToken(storedName: recovered.customName) == nil {
            target.customName = recovered.customName
        }
    }

    /// Fill identifiers only when no other active profile already owns them. This keeps the
    /// recovered UUID reusable by later BLE/HID registration without creating a duplicate.
    private static func fillUniqueRecoveredIdentifiers(
        in target: inout RemoteDeviceProfile,
        from recovered: RemoteDeviceProfile,
        activeProfileID: UUID,
        active: [RemoteDeviceProfile]
    ) {
        let others = active.filter { $0.id != activeProfileID }
        if target.hardwareIdentity == nil,
           let identity = recovered.hardwareIdentity,
           !identity.isEmpty,
           !others.contains(where: { $0.hardwareIdentity == identity }) {
            target.hardwareIdentity = identity
        }
        if target.hidFingerprint == nil,
           let fingerprint = recovered.hidFingerprint,
           !fingerprint.isEmpty,
           !others.contains(where: { $0.hidFingerprint == fingerprint }) {
            target.hidFingerprint = fingerprint
        }
        if target.bluetoothIdentifier == nil,
           let identifier = recovered.bluetoothIdentifier,
           !others.contains(where: { $0.bluetoothIdentifier == identifier }) {
            let matchesHIDFingerprint = target.hidFingerprint.map { fingerprint in
                RemoteIdentityFingerprint.candidates(for: identifier).contains(fingerprint)
            } ?? true
            if matchesHIDFingerprint {
                target.bluetoothIdentifier = identifier
            }
        }
    }

    /// A recovered profile can only be attached when one active profile wins at the strongest
    /// available identity tier. Ambiguous matches stay untouched.
    private static func uniqueRecoveryTargetID(
        for recovered: RemoteDeviceProfile,
        in active: [RemoteDeviceProfile]
    ) -> UUID? {
        func uniqueMatch(_ matches: [RemoteDeviceProfile]) -> UUID? {
            matches.count == 1 ? matches[0].id : nil
        }
        func hardwareIdentity(_ profile: RemoteDeviceProfile) -> String? {
            profile.hardwareIdentity
                ?? RemoteDeviceIdentity.legacyToken(storedName: profile.customName)
        }
        if let identity = hardwareIdentity(recovered), !identity.isEmpty {
            let matches = active.filter { hardwareIdentity($0) == identity }
            if !matches.isEmpty { return uniqueMatch(matches) }
            let activeHasIdentity = active.contains {
                hardwareIdentity($0)?.isEmpty == false
            }
            if activeHasIdentity { return nil }
        }
        if let fingerprint = recovered.hidFingerprint, !fingerprint.isEmpty {
            let matches = active.filter { $0.hidFingerprint == fingerprint }
            if !matches.isEmpty { return uniqueMatch(matches) }
            // No active profile has this HID. If the active profile sharing the Bluetooth
            // identifier already has a different HID, the two records contradict each other.
            // If it has no HID at all, the HID was never captured for the active split and
            // Bluetooth identity is still the only available link.
            guard let identifier = recovered.bluetoothIdentifier else { return nil }
            let sameBluetooth = active.filter { $0.bluetoothIdentifier == identifier }
            if sameBluetooth.contains(where: { $0.hidFingerprint?.isEmpty == false }) {
                return nil
            }
            return uniqueMatch(sameBluetooth)
        }
        if let identifier = recovered.bluetoothIdentifier {
            return uniqueMatch(active.filter { $0.bluetoothIdentifier == identifier })
        }
        return nil
    }

    /// 排除法恢复只在身份不矛盾时使用。同一蓝牙标识下 HID 指纹不同，说明两条档案
    /// 明确描述不同设备，不能按“剩下的那一台”配对。
    private static func eliminationIdentity(_ profile: RemoteDeviceProfile) -> String? {
        if let identity = profile.hardwareIdentity, !identity.isEmpty {
            return identity
        }
        return RemoteDeviceIdentity.legacyToken(storedName: profile.customName)
    }

    private static func eliminationIdentityContradicts(
        _ candidate: RemoteDeviceProfile,
        target: RemoteDeviceProfile
    ) -> Bool {
        // 稳定硬件身份（序列号摘要）不同，说明两条档案属于不同设备，排除法必须放弃。
        // 旧档案把序列号存成设备名，这里按同一规则还原身份。
        if let candidateIdentity = eliminationIdentity(candidate),
           let targetIdentity = eliminationIdentity(target),
           candidateIdentity != targetIdentity {
            return true
        }
        guard let candidateHID = candidate.hidFingerprint, !candidateHID.isEmpty,
              let candidateIdentifier = candidate.bluetoothIdentifier,
              candidateIdentifier == target.bluetoothIdentifier,
              let targetHID = target.hidFingerprint, !targetHID.isEmpty
        else { return false }
        return candidateHID != targetHID
    }

    /// Move scoped bindings from replaced profiles to the kept profile.
    ///
    /// Existing bindings on the kept profile win. The method is idempotent and returns the
    /// number of moved bindings.
    @discardableResult
    private func remapScopedBindings(_ replacements: [UUID: UUID]) -> Int {
        guard !replacements.isEmpty else { return 0 }
        struct ScopedBindingKey: Hashable {
            let profileID: UUID
            let button: RemoteButton
            let trigger: ButtonTrigger
        }
        var result: [UnifiedButtonBinding] = []
        var occupied = Set<ScopedBindingKey>()
        for binding in unifiedBaseBindings {
            guard let profileID = binding.remoteProfileID else {
                result.append(binding)
                continue
            }
            if replacements[profileID] != nil { continue }
            result.append(binding)
            occupied.insert(ScopedBindingKey(
                profileID: profileID,
                button: binding.button,
                trigger: binding.trigger
            ))
        }
        var moved = 0
        var conflicts: [UnifiedButtonBinding] = []
        for binding in unifiedBaseBindings {
            guard let profileID = binding.remoteProfileID,
                  let targetID = replacements[profileID],
                  targetID != profileID else { continue }
            var remapped = binding
            remapped.remoteProfileID = targetID
            let key = ScopedBindingKey(
                profileID: targetID,
                button: binding.button,
                trigger: binding.trigger
            )
            guard occupied.insert(key).inserted else {
                conflicts.append(remapped)
                continue
            }
            result.append(remapped)
            moved += 1
        }
        if !conflicts.isEmpty {
            persistScopedBindingConflicts(conflicts)
        }
        guard moved > 0 || !conflicts.isEmpty else { return 0 }
        unifiedBaseBindings = result
        return moved
    }

    /// Keep a conflicting old binding out of the active list but do not discard the bytes.
    /// The kept profile's explicit binding wins; the old value remains auditable here.
    private func persistScopedBindingConflicts(_ conflicts: [UnifiedButtonBinding]) {
        guard !conflicts.isEmpty else { return }
        var stored: [UnifiedButtonBinding] = []
        if let data = defaults.data(forKey: Self.remappedScopedBindingConflictsKey) {
            if let decoded = try? JSONDecoder().decode(
                [UnifiedButtonBinding].self,
                from: data
            ) {
                stored = decoded
            } else {
                let corruptKey = Self.remappedScopedBindingConflictsKey + ".corrupt"
                if defaults.data(forKey: corruptKey) == nil {
                    defaults.set(data, forKey: corruptKey)
                }
                AppLogger.shared.write(
                    "SETTINGS REMOTE_PROFILE_RECOVERY phase=completed " +
                        "result=archive_preserved_unreadable"
                )
            }
        }
        stored.append(contentsOf: conflicts)
        guard let data = try? JSONEncoder().encode(stored) else { return }
        defaults.set(data, forKey: Self.remappedScopedBindingConflictsKey)
        AppLogger.shared.write(
            "SETTINGS REMOTE_PROFILE_RECOVERY phase=completed " +
                "result=conflict_preserved bindings=\(conflicts.count)"
        )
    }

    private func saveRemoteDeviceProfiles() {
        guard !isLoadingStoredSettings else { return }
        persistRemoteProfiles()
    }

    /// 保存设备档案。无法完整读取的原始数据绝不覆盖；当前构建不认识的条目和字段
    /// 原样写回。更高 schema 版本的数据只读运行。
    private func persistRemoteProfiles(updatePreviousBackup: Bool = true) {
        guard !remoteProfilesSchemaReadOnly else {
            AppLogger.shared.write(
                "SETTINGS REMOTE_PROFILES phase=skipped reason=newer_schema"
            )
            return
        }
        guard unreadableStoredRemoteProfiles == nil else {
            AppLogger.shared.write(
                "SETTINGS REMOTE_PROFILES phase=skipped reason=unreadable_stored_data"
            )
            return
        }
        var elements: [Any] = []
        for profile in remoteDeviceProfiles {
            guard let data = try? JSONEncoder().encode(profile),
                  let typed = try? JSONSerialization.jsonObject(with: data)
            else {
                AppLogger.shared.write(
                    "SETTINGS REMOTE_PROFILES phase=skipped reason=encode_failed"
                )
                return
            }
            elements.append(
                Self.overlayingUnknown(known: typed, onto: rawProfileObjects[profile.id]) ?? typed
            )
        }
        elements.append(contentsOf: preservedRawProfileEntries)
        guard JSONSerialization.isValidJSONObject(elements),
              let output = try? JSONSerialization.data(
                  withJSONObject: elements,
                  options: [.sortedKeys]
              )
        else { return }
        defaults.set(output, forKey: Keys.remoteDeviceProfiles)
        defaults.set(
            Self.currentRemoteProfilesSchemaVersion,
            forKey: Self.remoteProfilesSchemaVersionKey
        )
        if updatePreviousBackup {
            if remoteDeviceProfiles.isEmpty && preservedRawProfileEntries.isEmpty {
                defaults.removeObject(forKey: Self.remoteDeviceProfilesPreviousBackupKey)
            } else {
                defaults.set(output, forKey: Self.remoteDeviceProfilesPreviousBackupKey)
            }
        }
    }

    private static func preservedProfileIDs(in entries: [Any]) -> Set<UUID> {
        Set(entries.compactMap { element in
            guard let object = element as? [String: Any],
                  let id = object["id"] as? String
            else { return nil }
            return UUID(uuidString: id)
        })
    }

    /// 逐条解码历史快照。当前构建不认识的条目跳过，不影响其他档案。
    private static func decodingProfilesAllowingUnknownEntries(
        _ data: Data
    ) -> [RemoteDeviceProfile]? {
        guard let elements = (try? JSONSerialization.jsonObject(with: data)) as? [Any] else {
            return nil
        }
        return elements.compactMap { element in
            guard let object = element as? [String: Any],
                  let elementData = try? JSONSerialization.data(withJSONObject: object)
            else { return nil }
            return try? JSONDecoder().decode(RemoteDeviceProfile.self, from: elementData)
        }
    }

    /// 主档案缺失、为空或无法解析时，从上一份非空快照自愈。无法解析的原字节先备份。
    private static func restorePreviousRemoteProfilesIfNeeded(
        data: inout Data?,
        defaults: UserDefaults
    ) {
        if let live = data,
           let array = (try? JSONSerialization.jsonObject(with: live)) as? [Any],
           !array.isEmpty {
            if defaults.data(forKey: remoteDeviceProfilesPreviousBackupKey) == nil {
                defaults.set(live, forKey: remoteDeviceProfilesPreviousBackupKey)
            }
            return
        }
        guard let backup = defaults.data(forKey: remoteDeviceProfilesPreviousBackupKey),
              let backupArray = (try? JSONSerialization.jsonObject(with: backup)) as? [Any],
              !backupArray.isEmpty
        else { return }
        if let live = data {
            preserveUnreadableStore(
                live,
                liveKey: Keys.remoteDeviceProfiles,
                unreadableBackupKey: unreadableRemoteProfilesBackupKey,
                defaults: defaults
            )
        }
        defaults.set(backup, forKey: Keys.remoteDeviceProfiles)
        data = backup
        AppLogger.shared.write(
            "SETTINGS STORE_RECOVERY result=restored_from_backup key=remoteDeviceProfiles"
        )
    }

    /// 逐条解码设备档案。无法解码的条目保留原始 JSON。顶层不是数组时返回 nil，
    /// 调用方必须保留原始字节并且不写回。
    private static func decodeProfilesPreservingUnknown(
        _ data: Data,
        rawEntries: inout [Any],
        rawObjects: inout [UUID: [String: Any]]
    ) -> [RemoteDeviceProfile]? {
        guard let elements = (try? JSONSerialization.jsonObject(with: data)) as? [Any] else {
            return nil
        }
        var profiles: [RemoteDeviceProfile] = []
        var preserved: [Any] = []
        var objects: [UUID: [String: Any]] = [:]
        for element in elements {
            guard let object = element as? [String: Any],
                  let elementData = try? JSONSerialization.data(withJSONObject: object),
                  let profile = try? JSONDecoder().decode(
                      RemoteDeviceProfile.self,
                      from: elementData
                  )
            else {
                preserved.append(element)
                continue
            }
            profiles.append(profile)
            objects[profile.id] = object
        }
        rawEntries = preserved
        rawObjects = objects
        if !preserved.isEmpty {
            AppLogger.shared.write(
                "SETTINGS REMOTE_PROFILES phase=completed result=preserved_unknown_entries " +
                    "count=\(preserved.count) decoded=\(profiles.count)"
            )
        }
        return profiles
    }

    /// 当前 schema 的档案字段。已知字段完全由当前值决定，nil 字段从结果中删除；
    /// 只有 schema 不认识的字段和按键才原样保留。
    private static let knownProfileJSONKeys: Set<String> = [
        "id", "model", "customName", "lastKnownBluetoothName",
        "bluetoothIdentifier", "hidFingerprint", "hardwareIdentity", "mappings",
    ]

    private static let knownMappingJSONKeys: Set<String> = [
        "buttonBindings", "buttonShortcuts", "buttonApplicationProfileIDs",
        "buttonMouseMoveDistances", "secondaryButtonBindings",
        "buttonRapidPressEnabled", "interactionSettings",
    ]

    private static let knownInteractionSettingJSONKeys: Set<String> = [
        "doubleClickMilliseconds", "longPressMilliseconds", "modes", "migratedRepeatButtons",
    ]

    private static let knownConfiguredActionJSONKeys: Set<String> = [
        "action", "shortcut", "applicationProfileID", "macroID", "mouseMoveDistance",
    ]

    private static let knownShortcutJSONKeys: Set<String> = [
        "keyCode", "modifierFlagsRawValue", "keyLabel",
    ]

    private static func overlayingUnknown(known: Any, onto raw: Any?) -> Any? {
        guard let rawDictionary = raw as? [String: Any],
              let knownDictionary = known as? [String: Any]
        else { return known }
        var merged = rawDictionary.filter { !knownProfileJSONKeys.contains($0.key) }
        for (key, value) in knownDictionary where knownProfileJSONKeys.contains(key) {
            if key == "mappings", let nestedKnown = value as? [String: Any],
               let nestedRaw = rawDictionary[key] as? [String: Any] {
                merged[key] = overlayingMappingFields(known: nestedKnown, onto: nestedRaw)
            } else {
                merged[key] = value
            }
        }
        return merged
    }

    private static func overlayingMappingFields(
        known: [String: Any],
        onto raw: [String: Any]
    ) -> [String: Any] {
        var merged = raw.filter { !knownMappingJSONKeys.contains($0.key) }
        for (key, value) in known where knownMappingJSONKeys.contains(key) {
            switch key {
            case "buttonBindings", "buttonApplicationProfileIDs",
                 "buttonMouseMoveDistances", "buttonRapidPressEnabled":
                guard let typed = value as? [String: Any] else {
                    merged[key] = value
                    continue
                }
                merged[key] = overlayingButtonKeyedDictionary(
                    known: typed,
                    raw: raw[key] as? [String: Any]
                )
            case "buttonShortcuts":
                guard let typed = value as? [String: Any] else {
                    merged[key] = value
                    continue
                }
                merged[key] = overlayingButtonKeyedDictionary(
                    known: typed,
                    raw: raw[key] as? [String: Any],
                    mergingKnownValue: { knownValue, rawValue in
                        overlayingJSONObject(
                            known: knownValue,
                            raw: rawValue,
                            knownKeys: knownShortcutJSONKeys
                        )
                    }
                )
            case "secondaryButtonBindings":
                guard let typed = value as? [String: Any] else {
                    merged[key] = value
                    continue
                }
                merged[key] = overlayingSecondaryButtonBindings(
                    known: typed,
                    raw: raw[key] as? [String: Any]
                )
            case "interactionSettings":
                guard let typed = value as? [String: Any] else {
                    merged[key] = value
                    continue
                }
                merged[key] = overlayingInteractionSettings(
                    known: typed,
                    raw: raw[key] as? [String: Any]
                )
            default:
                merged[key] = value
            }
        }
        // 可选字典整个为 nil 时，只保留当前版本不认识的条目；已知条目按删除处理。
        for key in knownMappingJSONKeys where known[key] == nil {
            switch key {
            case "buttonApplicationProfileIDs", "buttonMouseMoveDistances",
                 "buttonRapidPressEnabled":
                let preserved = (raw[key] as? [String: Any] ?? [:])
                    .filter { RemoteButton(rawValue: $0.key) == nil }
                if !preserved.isEmpty { merged[key] = preserved }
            case "interactionSettings":
                let preserved = (raw[key] as? [String: Any] ?? [:])
                    .filter { !knownInteractionSettingJSONKeys.contains($0.key) }
                if !preserved.isEmpty { merged[key] = preserved }
            default:
                break
            }
        }
        return merged
    }

    /// 按键字典：当前版本认识的按键由当前值决定（含删除）；不认识的按键保留原始值，
    /// 因为当前版本可能已经按自己的规则改写了同一个键。
    private static func overlayingButtonKeyedDictionary(
        known: [String: Any],
        raw: [String: Any]?,
        mergingKnownValue: ((Any, Any) -> Any)? = nil
    ) -> [String: Any] {
        var merged = (raw ?? [:]).filter { RemoteButton(rawValue: $0.key) == nil }
        for (key, value) in known where RemoteButton(rawValue: key) != nil {
            if let mergingKnownValue, let rawValue = raw?[key] {
                merged[key] = mergingKnownValue(value, rawValue)
            } else {
                merged[key] = value
            }
        }
        return merged
    }

    private static func overlayingSecondaryButtonBindings(
        known: [String: Any],
        raw: [String: Any]?
    ) -> [String: Any] {
        let rawButtons = raw ?? [:]
        var merged = rawButtons.filter { RemoteButton(rawValue: $0.key) == nil }
        let buttons = Set(known.keys).union(rawButtons.keys)
            .filter { RemoteButton(rawValue: $0) != nil }
        for button in buttons {
            let rawTriggers = rawButtons[button] as? [String: Any] ?? [:]
            let typedTriggers = known[button] as? [String: Any] ?? [:]
            var inner: [String: Any] = [:]
            for (trigger, value) in rawTriggers where ButtonTrigger(rawValue: trigger) == nil {
                inner[trigger] = value
            }
            for (trigger, value) in typedTriggers where ButtonTrigger(rawValue: trigger) != nil {
                inner[trigger] = overlayingConfiguredAction(
                    known: value,
                    raw: rawTriggers[trigger]
                )
            }
            if !inner.isEmpty { merged[button] = inner }
        }
        return merged
    }

    private static func overlayingConfiguredAction(known: Any, raw: Any?) -> Any {
        guard let rawDictionary = raw as? [String: Any],
              let knownDictionary = known as? [String: Any]
        else { return known }
        var merged = rawDictionary.filter { !knownConfiguredActionJSONKeys.contains($0.key) }
        for (key, value) in knownDictionary where knownConfiguredActionJSONKeys.contains(key) {
            if key == "shortcut", let nestedRaw = rawDictionary[key] {
                merged[key] = overlayingJSONObject(
                    known: value,
                    raw: nestedRaw,
                    knownKeys: knownShortcutJSONKeys
                )
            } else {
                merged[key] = value
            }
        }
        return merged
    }

    private static func overlayingJSONObject(
        known: Any,
        raw: Any?,
        knownKeys: Set<String>
    ) -> Any {
        guard let rawDictionary = raw as? [String: Any],
              let knownDictionary = known as? [String: Any]
        else { return known }
        var merged = rawDictionary.filter { !knownKeys.contains($0.key) }
        for (key, value) in knownDictionary where knownKeys.contains(key) {
            merged[key] = value
        }
        return merged
    }

    private static func overlayingInteractionSettings(
        known: [String: Any],
        raw: [String: Any]?
    ) -> [String: Any] {
        var merged = (raw ?? [:]).filter { !knownInteractionSettingJSONKeys.contains($0.key) }
        for (key, value) in known where knownInteractionSettingJSONKeys.contains(key) {
            switch key {
            case "modes":
                guard let typed = value as? [String: Any] else {
                    merged[key] = value
                    continue
                }
                merged[key] = overlayingButtonKeyedDictionary(
                    known: typed,
                    raw: raw?["modes"] as? [String: Any]
                )
            case "migratedRepeatButtons":
                guard let typed = value as? [Any] else {
                    merged[key] = value
                    continue
                }
                let unknownRaw = (raw?[key] as? [Any] ?? []).filter { element in
                    guard let button = element as? String else { return true }
                    return RemoteButton(rawValue: button) == nil
                }
                var seen = Set<String>()
                merged[key] = (typed + unknownRaw).compactMap { element -> String? in
                    guard let text = element as? String else { return nil }
                    return seen.insert(text).inserted ? text : nil
                }
            default:
                merged[key] = value
            }
        }
        return merged
    }

    private func saveContinuousRecordingPowerBindingBackup() {
        guard let continuousRecordingPowerBindingBackup else {
            defaults.removeObject(forKey: Keys.continuousRecordingPowerBindingBackup)
            return
        }
        if let data = try? JSONEncoder().encode(continuousRecordingPowerBindingBackup) {
            defaults.set(data, forKey: Keys.continuousRecordingPowerBindingBackup)
        }
    }

    private func applyContinuousRecordingExperimentState(
        enabled: Bool,
        backup: ConfiguredButtonAction?
    ) {
        let enabled = enabled && Self.continuousRecordingExperimentAvailable
        if enabled {
            let current = configuredAction(for: .power, trigger: .singleClick)
            continuousRecordingPowerBindingBackup = Self.safeContinuousRecordingBackup(
                backup ?? current
            )
            experimentalContinuousRecordingEnabled = true
            customMappingEnabled = true
            setAction(.toggleLongRecording, for: .power, trigger: .singleClick)
            return
        }

        experimentalContinuousRecordingEnabled = false
        if backup != nil || action(for: .power) == .toggleLongRecording {
            let restored = Self.safeContinuousRecordingBackup(
                backup ?? ConfiguredButtonAction(action: .escape, shortcut: nil)
            )
            setAction(restored.action, for: .power, trigger: .singleClick)
            setShortcut(restored.shortcut, for: .power, trigger: .singleClick)
            setApplicationProfileID(
                restored.applicationProfileID,
                for: .power,
                trigger: .singleClick
            )
        }
        continuousRecordingPowerBindingBackup = nil
    }

    private static func safeContinuousRecordingBackup(
        _ binding: ConfiguredButtonAction
    ) -> ConfiguredButtonAction {
        guard binding.action == .toggleLongRecording else { return binding }
        return ConfiguredButtonAction(action: .escape, shortcut: nil)
    }

    private static func dayKey(for date: Date, calendar: Calendar) -> String {
        let components = calendar.dateComponents([.year, .month, .day], from: date)
        return String(
            format: "%04d-%02d-%02d",
            components.year ?? 0,
            components.month ?? 0,
            components.day ?? 0
        )
    }

    private static func date(fromDayKey key: String, calendar: Calendar) -> Date? {
        let parts = key.split(separator: "-").compactMap { Int($0) }
        guard parts.count == 3 else { return nil }
        return calendar.date(from: DateComponents(year: parts[0], month: parts[1], day: parts[2]))
    }

    private static func weekInterval(
        containing date: Date,
        calendar: Calendar
    ) -> DateInterval? {
        let startOfDay = calendar.startOfDay(for: date)
        let weekday = calendar.component(.weekday, from: startOfDay)
        let daysSinceWeekStart = (weekday - calendar.firstWeekday + 7) % 7
        guard
            let start = calendar.date(byAdding: .day, value: -daysSinceWeekStart, to: startOfDay),
            let end = calendar.date(byAdding: .day, value: 7, to: start)
        else { return nil }
        return DateInterval(start: start, end: end)
    }

    private static func usageStatistics(
        from daily: DailyUsageStatistics?
    ) -> UsageStatistics {
        UsageStatistics(
            buttonPressCount: daily?.buttonPressCount ?? 0,
            voiceDuration: max(0, daily?.voiceDuration ?? 0)
        )
    }

    private func usageStatistics(
        in interval: DateInterval,
        calendar: Calendar
    ) -> UsageStatistics {
        dailyStatistics.reduce(
            into: UsageStatistics(buttonPressCount: 0, voiceDuration: 0)
        ) { result, entry in
            guard
                let day = Self.date(fromDayKey: entry.key, calendar: calendar),
                day >= interval.start,
                day < interval.end
            else { return }
            result = UsageStatistics(
                buttonPressCount: Self.addingCount(
                    entry.value.buttonPressCount,
                    to: result.buttonPressCount
                ),
                voiceDuration: Self.addingDuration(
                    entry.value.voiceDuration,
                    to: result.voiceDuration
                )
            )
        }
    }

    private func usageStatistics(
        before date: Date,
        calendar: Calendar
    ) -> UsageStatistics {
        dailyStatistics.reduce(
            into: UsageStatistics(buttonPressCount: 0, voiceDuration: 0)
        ) { result, entry in
            guard
                let day = Self.date(fromDayKey: entry.key, calendar: calendar),
                day < date
            else { return }
            result = UsageStatistics(
                buttonPressCount: Self.addingCount(
                    entry.value.buttonPressCount,
                    to: result.buttonPressCount
                ),
                voiceDuration: Self.addingDuration(
                    entry.value.voiceDuration,
                    to: result.voiceDuration
                )
            )
        }
    }

    private static func recordActivityProvenance(
        in metadata: inout DailyUsageMetadata,
        startingAt: Date,
        endingAt: Date,
        calendar: Calendar
    ) {
        let firstDate = min(startingAt, endingAt)
        let lastDate = max(startingAt, endingAt)
        metadata.schemaVersion = 1
        metadata.firstActivityAt = metadata.firstActivityAt.map { min($0, firstDate) } ?? firstDate
        metadata.lastActivityAt = metadata.lastActivityAt.map { max($0, lastDate) } ?? lastDate
        metadata.timeZoneIdentifiers.insert(calendar.timeZone.identifier)
        metadata.calendarIdentifiers.insert(String(describing: calendar.identifier))
    }

    private static func usageMetadata(
        from daily: DailyUsageStatistics?
    ) -> UsageStatisticsMetadata {
        guard let metadata = daily?.metadata else { return UsageStatisticsMetadata() }
        var result = UsageStatisticsMetadata(
            firstActivityAt: metadata.firstActivityAt,
            lastActivityAt: metadata.lastActivityAt,
            buttonPressCountByControl: metadata.buttonPressCountByControl,
            buttonPressCountByHour: metadata.buttonPressCountByHour,
            voiceSessionCount: metadata.voiceSessionCount,
            voiceSessionCountByEndHour: metadata.voiceSessionCountByEndHour,
            voiceDurationByEndHour: metadata.voiceDurationByEndHour,
            longestVoiceSessionDuration: max(0, metadata.longestVoiceSessionDuration),
            timeZoneIdentifiers: metadata.timeZoneIdentifiers,
            calendarIdentifiers: metadata.calendarIdentifiers,
            schemaVersions: metadata.schemaVersion > 0 ? [metadata.schemaVersion] : []
        )
        for (rawSource, count) in metadata.buttonPressCountBySource {
            addCount(
                count,
                for: UsageEventSource(rawValue: rawSource) ?? .unknown,
                to: &result.buttonPressCountBySource
            )
        }
        for (rawSource, count) in metadata.voiceSessionCountBySource {
            addCount(
                count,
                for: UsageEventSource(rawValue: rawSource) ?? .unknown,
                to: &result.voiceSessionCountBySource
            )
        }
        for (rawSource, duration) in metadata.voiceDurationBySource {
            addDuration(
                duration,
                for: UsageEventSource(rawValue: rawSource) ?? .unknown,
                to: &result.voiceDurationBySource
            )
        }
        for (rawSource, duration) in metadata.longestVoiceSessionDurationBySource {
            let source = UsageEventSource(rawValue: rawSource) ?? .unknown
            result.longestVoiceSessionDurationBySource[source] = max(
                result.longestVoiceSessionDurationBySource[source] ?? 0,
                max(0, duration)
            )
        }
        return result
    }

    private func usageMetadata(
        in interval: DateInterval,
        calendar: Calendar
    ) -> UsageStatisticsMetadata {
        dailyStatistics.reduce(into: UsageStatisticsMetadata()) { result, entry in
            guard
                let day = Self.date(fromDayKey: entry.key, calendar: calendar),
                day >= interval.start,
                day < interval.end
            else { return }
            Self.merge(Self.usageMetadata(from: entry.value), into: &result)
        }
    }

    private static func merge(
        _ metadata: UsageStatisticsMetadata,
        into result: inout UsageStatisticsMetadata
    ) {
        if let firstActivityAt = metadata.firstActivityAt {
            result.firstActivityAt = result.firstActivityAt.map {
                min($0, firstActivityAt)
            } ?? firstActivityAt
        }
        if let lastActivityAt = metadata.lastActivityAt {
            result.lastActivityAt = result.lastActivityAt.map {
                max($0, lastActivityAt)
            } ?? lastActivityAt
        }
        for (source, count) in metadata.buttonPressCountBySource {
            addCount(count, for: source, to: &result.buttonPressCountBySource)
        }
        for (control, count) in metadata.buttonPressCountByControl {
            addCount(count, for: control, to: &result.buttonPressCountByControl)
        }
        for (hour, count) in metadata.buttonPressCountByHour {
            addCount(count, for: hour, to: &result.buttonPressCountByHour)
        }
        result.voiceSessionCount = addingCount(
            metadata.voiceSessionCount,
            to: result.voiceSessionCount
        )
        for (source, count) in metadata.voiceSessionCountBySource {
            addCount(count, for: source, to: &result.voiceSessionCountBySource)
        }
        for (hour, count) in metadata.voiceSessionCountByEndHour {
            addCount(count, for: hour, to: &result.voiceSessionCountByEndHour)
        }
        for (source, duration) in metadata.voiceDurationBySource {
            addDuration(duration, for: source, to: &result.voiceDurationBySource)
        }
        for (hour, duration) in metadata.voiceDurationByEndHour {
            addDuration(duration, for: hour, to: &result.voiceDurationByEndHour)
        }
        result.longestVoiceSessionDuration = max(
            result.longestVoiceSessionDuration,
            metadata.longestVoiceSessionDuration
        )
        for (source, duration) in metadata.longestVoiceSessionDurationBySource {
            result.longestVoiceSessionDurationBySource[source] = max(
                result.longestVoiceSessionDurationBySource[source] ?? 0,
                duration
            )
        }
        result.timeZoneIdentifiers.formUnion(metadata.timeZoneIdentifiers)
        result.calendarIdentifiers.formUnion(metadata.calendarIdentifiers)
        result.schemaVersions.formUnion(metadata.schemaVersions)
    }

    private static func addCount<Key: Hashable>(
        _ value: UInt64,
        for key: Key,
        to values: inout [Key: UInt64]
    ) {
        values[key] = addingCount(value, to: values[key] ?? 0)
    }

    private static func addDuration<Key: Hashable>(
        _ duration: TimeInterval,
        for key: Key,
        to values: inout [Key: TimeInterval]
    ) {
        values[key] = addingDuration(duration, to: values[key] ?? 0)
    }

    private static func addingCount(_ value: UInt64, to total: UInt64) -> UInt64 {
        let (result, overflow) = total.addingReportingOverflow(value)
        return overflow ? .max : result
    }

    private static func addingDuration(
        _ duration: TimeInterval,
        to total: TimeInterval
    ) -> TimeInterval {
        let result = max(0, total) + max(0, duration)
        return result.isFinite ? result : .greatestFiniteMagnitude
    }

    private static func normalizedVoiceSessionRanking(
        _ records: [VoiceSessionUsageRecord]
    ) -> [VoiceSessionUsageRecord] {
        Array(
            records
                .filter { $0.duration.isFinite && $0.duration > 0 }
                .sorted {
                    if $0.duration == $1.duration {
                        return $0.endedAt > $1.endedAt
                    }
                    return $0.duration > $1.duration
                }
                .prefix(10)
        )
    }

    static let defaultBindings: [RemoteButton: ButtonAction] = [
        .power: .escape,
        .up: .arrowUp,
        .left: .arrowLeft,
        .ok: .returnKey,
        .right: .arrowRight,
        .down: .arrowDown,
        .back: .deleteBackward,
        .volumeUp: .volumeUp,
        .home: .showDesktop,
        .volumeDown: .volumeDown,
        .menu: .contextMenu,
        .tv: .appSwitcher,
        .playPause: .playPause,
        .mute: .volumeMute,
    ]
}
