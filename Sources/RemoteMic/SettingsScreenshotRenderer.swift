import AppKit
import SwiftUI
#if canImport(SayAllButtonProfiles)
import SayAllButtonProfiles
#endif

@MainActor
enum SettingsScreenshotRenderer {
    private enum RenderingError: Error, LocalizedError {
        case invalidSize(String)
        case invalidAppearance(String)
        case invalidLanguage(String)
        case bitmapCreationFailed
        case profileFixtureRootRequired
        case pngCreationFailed

        var errorDescription: String? {
            switch self {
            case let .invalidSize(value):
                return "Unsupported settings screenshot size: \(value). Use WIDTHxHEIGHT."
            case let .invalidAppearance(value):
                return "Unsupported settings screenshot appearance: \(value)."
            case let .invalidLanguage(value):
                return "Unsupported settings screenshot language: \(value)."
            case .bitmapCreationFailed:
                return "The settings screenshot bitmap could not be created."
            case .profileFixtureRootRequired:
                return "Mapping fixtures require an isolated storage root inside the screenshot directory."
            case .pngCreationFailed:
                return "The settings screenshot bitmap could not be encoded as PNG."
            }
        }
    }

    private static let sections: [SettingsSection] = [
        .mapping,
        .voiceInput,
        .applications,
        .commonPhrases,
        .macros,
        .buttonProfiles,
        .membership,
        .statistics,
        .transcripts,
        .connection,
        .about,
    ]

    static func renderAll(
        to outputDirectory: URL,
        sizeValue: String?,
        appearanceName: String?,
        languageName: String?
    ) throws {
        let size = try screenshotSize(from: sizeValue)
        let appearance = try screenshotAppearance(from: appearanceName)
        let language = try screenshotLanguage(from: languageName)
        let sidebarFixture = ProcessInfo.processInfo.environment[
            "REMOTE_MIC_SETTINGS_SCREENSHOT_SIDEBAR_FIXTURE"
        ]
        let supplementalSettings = sidebarFixture == nil ? nil : SupplementalSettingsIntegration(
            provider: SidebarScreenshotProvider()
        )
        let sidebarAccountDisplayName: String? = sidebarFixture.map { value in
            if language == .english {
                return value == "long" ? "Christopher Alexander Anderson" : "Christopher Anderson"
            }
            return "春风十里无线麦设计验证账户"
        } ?? (language == .english ? "Test account" : "测试账户")
        let opensShortcutEditor = ProcessInfo.processInfo.environment[
            "REMOTE_MIC_SETTINGS_SCREENSHOT_OPEN_SHORTCUT_EDITOR"
        ] == "1"
        let opensActionEditor = ProcessInfo.processInfo.environment[
            "REMOTE_MIC_SETTINGS_SCREENSHOT_OPEN_ACTION_EDITOR"
        ] == "1"
        // 动作编辑区与按住编辑区一样可以针对任意按键截图，证据才能覆盖快捷键和 focus 绑定。
        let actionEditorButton = ProcessInfo.processInfo.environment[
            "REMOTE_MIC_SETTINGS_SCREENSHOT_ACTION_BUTTON"
        ].flatMap(RemoteButton.init(rawValue:)) ?? .ok
        let opensHoldEditor = ProcessInfo.processInfo.environment[
            "REMOTE_MIC_SETTINGS_SCREENSHOT_OPEN_HOLD_EDITOR"
        ] == "1"
        // 按住编辑区可以针对任意按键截图：方向键才有「按住执行」入口，证据需要能选到它们。
        let holdEditorButton = ProcessInfo.processInfo.environment[
            "REMOTE_MIC_SETTINGS_SCREENSHOT_HOLD_BUTTON"
        ].flatMap(RemoteButton.init(rawValue:)) ?? .ok
        let initialActionFilter = ProcessInfo.processInfo.environment[
            "REMOTE_MIC_SETTINGS_SCREENSHOT_ACTION_FILTER"
        ]
        let opensMappingEditor = opensShortcutEditor || opensActionEditor
        let showsGestureTiming = ProcessInfo.processInfo.environment[
            "REMOTE_MIC_SETTINGS_SCREENSHOT_GESTURE_TIMING"
        ] == "1"
        let showsStandardKeyboard = ProcessInfo.processInfo.environment[
            "REMOTE_MIC_SETTINGS_SCREENSHOT_SHORTCUT_MODE"
        ] == "keyboard"
        let expandsShare = ProcessInfo.processInfo.environment[
            "REMOTE_MIC_SETTINGS_SCREENSHOT_EXPAND_SHARE"
        ] == "1"
        let usesSiriRemote = ProcessInfo.processInfo.environment[
            "REMOTE_MIC_SETTINGS_SCREENSHOT_SIRI_REMOTE"
        ] == "1"
        let usesChromecast = ProcessInfo.processInfo.environment[
            "REMOTE_MIC_SETTINGS_SCREENSHOT_CHROMECAST"
        ] == "1"
        let usesChromecastVoiceInput = ProcessInfo.processInfo.environment[
            "REMOTE_MIC_SETTINGS_SCREENSHOT_VOICE_CHROMECAST"
        ] == "1"
        let showsRemoteCards = ProcessInfo.processInfo.environment[
            "REMOTE_MIC_SETTINGS_SCREENSHOT_REMOTE_CARDS"
        ] == "1"
        let onlySection = ProcessInfo.processInfo.environment["REMOTE_MIC_SETTINGS_SCREENSHOT_SECTION"]
        let interactive = ProcessInfo.processInfo.environment["REMOTE_MIC_SETTINGS_SCREENSHOT_INTERACTIVE"] == "1"
        let showsConfigurationDropTarget = ProcessInfo.processInfo.environment[
            "REMOTE_MIC_SETTINGS_SCREENSHOT_DROP_TARGET"
        ] == "1"
        let mappingScenario = ProcessInfo.processInfo.environment["REMOTE_MIC_SETTINGS_SCREENSHOT_MAPPING_SCENARIO"]
        let membershipAccess = ProcessInfo.processInfo.environment[
            "REMOTE_MIC_SETTINGS_SCREENSHOT_MEMBERSHIP_ACCESS"
        ]
        let showsPhoneRemoteInvitation = ProcessInfo.processInfo.environment[
            "REMOTE_MIC_SETTINGS_SCREENSHOT_PHONE_REMOTE_INVITATION"
        ] == "waiting"
        let noticeFixture = ProcessInfo.processInfo.environment[
            "REMOTE_MIC_SETTINGS_SCREENSHOT_NOTICE"
        ]
        if mappingScenario != nil {
            guard let storage = ProcessInfo.processInfo.environment["SAYALL_MACRO_STORAGE_ROOT"],
                  URL(fileURLWithPath: storage).standardizedFileURL.path.hasPrefix(outputDirectory.standardizedFileURL.path + "/")
            else { throw RenderingError.profileFixtureRootRequired }
        }
        try FileManager.default.createDirectory(
            at: outputDirectory,
            withIntermediateDirectories: true
        )

        let suiteName = "RemoteMic.SettingsScreenshot.\(UUID().uuidString)"
        guard let defaults = InMemoryUserDefaults(suiteName: suiteName) else {
            throw RenderingError.bitmapCreationFailed
        }
        defer {
            defaults.removePersistentDomain(forName: suiteName)
        }

        let settings = AppSettings(defaults: defaults)
        settings.applicationLanguage = language
        settings.completeOnboarding()
        // 显式截图夹具：默认值由产品设置决定，截图需要同时覆盖开关开/关。
        if let value = ProcessInfo.processInfo.environment[
            "REMOTE_MIC_SETTINGS_SCREENSHOT_SIRI_REMOTE_TOUCH_DISABLED"
        ] {
            settings.siriRemoteTouchEnabled = value != "1"
        }
        if let value = ProcessInfo.processInfo.environment[
            "REMOTE_MIC_SETTINGS_SCREENSHOT_MOUSE_CLICK_ON_OK"
        ] {
            settings.mouseClickOnOKEnabled = value != "off"
            // 鼠标动作只有在按键映射开启时才可编辑；截图夹具同时打开映射，
            // 避免把开关渲染成只读的灰色状态。
            settings.customMappingEnabled = true
        }
        if let value = ProcessInfo.processInfo.environment[
            "REMOTE_MIC_SETTINGS_SCREENSHOT_MOUSE_CURSOR_INDICATOR"
        ] {
            settings.mouseCursorIndicatorEnabled = value != "off"
            settings.customMappingEnabled = true
        }
        if let value = ProcessInfo.processInfo.environment[
            "REMOTE_MIC_SETTINGS_SCREENSHOT_ACTION_FEEDBACK"
        ] {
            settings.showActionFeedback = value != "off"
        }
        if let value = ProcessInfo.processInfo.environment[
            "REMOTE_MIC_SETTINGS_SCREENSHOT_ACTION_FEEDBACK_SUCCESS"
        ] {
            settings.showActionSuccessFeedback = value != "off"
        }
        if let modelName = ProcessInfo.processInfo.environment[
            "REMOTE_MIC_SETTINGS_SCREENSHOT_REMOTE_MODEL"
        ], let remoteModel = XiaomiRemoteModel(rawValue: modelName) {
            let profileID = settings.registerHIDRemote(
                fingerprint: "settings-screenshot-\(remoteModel.rawValue)"
            )
            settings.updateRemoteProfileModel(profileID, model: remoteModel)
            settings.selectRemoteProfile(profileID)
        }
        if showsGestureTiming, let profileID = settings.selectedRemoteProfileID {
            settings.updateRemoteProfileModel(profileID, model: .rc003)
        }
        if ProcessInfo.processInfo.environment[
            "REMOTE_MIC_SETTINGS_SCREENSHOT_APPLICATIONS_FIXTURE"
        ] == "1" {
            // 空路径和旧机器路径都要能显示本机 App 图标，供「聚焦与翻页」页面取证。
            settings.addCustomApplicationProfile(CustomApplicationProfile(
                displayName: language == .english ? "Notes" : "备忘录",
                bundleIdentifier: "com.apple.Notes",
                applicationPath: ""
            ))
            settings.addCustomApplicationProfile(CustomApplicationProfile(
                displayName: "Safari",
                bundleIdentifier: "com.apple.Safari",
                applicationPath: "/Applications/Does Not Exist.app"
            ))
            settings.addCustomApplicationProfile(CustomApplicationProfile(
                displayName: "Finder",
                bundleIdentifier: "com.apple.finder",
                applicationPath: "/Applications/Does Not Exist.app"
            ))
        }
        if ProcessInfo.processInfo.environment["REMOTE_MIC_SETTINGS_SCREENSHOT_MISSING_ROUTINE"] == "1" {
            // Isolated upgrade fixture for the production cleanup page.
            let missing = ConfiguredButtonAction(action: .combinationAction, shortcut: nil,
                macroID: "local.screenshot-missing")
            settings.setBaseBinding(missing, for: .up, trigger: .singleClick,
                profileID: settings.selectedRemoteProfileID)
        }
        if ProcessInfo.processInfo.environment["REMOTE_MIC_SETTINGS_SCREENSHOT_MISSING_MACRO_ON_OK"] == "1" {
            // 动作编辑器默认打开确定键；单独开关，避免影响既有 MISSING_ROUTINE 截图。
            let missing = ConfiguredButtonAction(action: .combinationAction, shortcut: nil,
                macroID: "local.screenshot-missing")
            settings.setBaseBinding(missing, for: .ok, trigger: .singleClick,
                profileID: settings.selectedRemoteProfileID)
        }
        if let iconIdentifier = ProcessInfo.processInfo.environment[
            "REMOTE_MIC_SETTINGS_SCREENSHOT_APP_ICON"
        ] {
            settings.appIconIdentifier = AppIconIdentifier(rawValue: iconIdentifier)
        }
        var remoteCardSystemNames: [UUID: String] = [:]
        var remoteCardBatteryLevels: [UUID: Int] = [:]
        var remoteCardPowerStates: [UUID: RemotePowerState] = [:]
        if showsRemoteCards {
            let xiaomiID = settings.registerBluetoothRemote(
                identifier: UUID(uuidString: "00000000-0000-0000-0000-000000000101")!
            )
            settings.updateRemoteProfileModel(xiaomiID, model: .rc003)
            settings.bindHIDFingerprint("settings-screenshot-xiaomi", to: xiaomiID)
            let appleID = settings.registerHIDRemote(fingerprint: "settings-screenshot-apple-remote")
            settings.updateRemoteProfileModel(appleID, model: .appleSiriRemoteA2854)
            let chromecastID = settings.registerChromecastRemote()
            settings.selectRemoteProfile(appleID)
            remoteCardSystemNames = [
                xiaomiID: "书房遥控器",
                appleID: "客厅 Apple TV",
                chromecastID: "Bedroom Remote",
            ]
            remoteCardBatteryLevels = [
                xiaomiID: 78,
                chromecastID: 42,
            ]
            remoteCardPowerStates = [
                xiaomiID: .charging,
                chromecastID: .onBattery,
            ]
        }
#if SAYALL_SIRI_REMOTE_ENABLED
        if usesSiriRemote {
            let profileID = settings.registerAppleSiriRemote(
                fingerprint: "settings-screenshot-siri-remote"
            )
            settings.selectRemoteProfile(profileID)
            if ProcessInfo.processInfo.environment[
                "REMOTE_MIC_SETTINGS_SCREENSHOT_SIRI_REMOTE_STATE"
            ] == "retry" {
                settings.siriRemoteEnabled = true
                settings.siriRemoteNeedsUserAction = true
            }
        }
#else
        _ = usesSiriRemote
#endif
#if SAYALL_CHROMECAST_ENABLED
        if usesChromecast {
            let profileID = settings.registerChromecastRemote()
            settings.selectRemoteProfile(profileID)
        }
#else
        _ = usesChromecast
#endif
        if usesChromecastVoiceInput {
            let profileID = settings.registerChromecastRemote()
            settings.selectRemoteProfile(profileID)
        }
        if opensShortcutEditor {
            settings.customMappingEnabled = true
            settings.setAction(.customShortcut, for: .ok, trigger: .singleClick)
            settings.setShortcut(
                KeyboardShortcutPreset.spotlight.shortcut,
                for: .ok,
                trigger: .singleClick
            )
        }
        if let voiceKeyModeValue = ProcessInfo.processInfo.environment[
            "REMOTE_MIC_SETTINGS_SCREENSHOT_VOICE_KEY_MODE"
        ], let voiceKeyMode = VoiceKeyMode(rawValue: voiceKeyModeValue) {
            settings.voiceKeyMode = voiceKeyMode
        }
        if let voiceToolValue = ProcessInfo.processInfo.environment[
            "REMOTE_MIC_SETTINGS_SCREENSHOT_VOICE_TOOL"
        ], let voiceTool = VoiceInputTool(rawValue: voiceToolValue) {
            settings.voiceInputTool = voiceTool
            if let preferredMode = voiceTool.preferredVoiceKeyMode {
                settings.voiceKeyMode = preferredMode
                settings.voiceFnTapModeEnabled = false
            } else if voiceTool.requiresFunctionTap {
                settings.voiceKeyMode = .function
                settings.voiceFnTapModeEnabled = true
            }
        }
        if let voiceInputModeValue = ProcessInfo.processInfo.environment[
            "REMOTE_MIC_SETTINGS_SCREENSHOT_VOICE_INPUT_MODE"
        ], let voiceInputMode = VoiceInputMode(rawValue: voiceInputModeValue) {
            settings.voiceInputMode = voiceInputMode
        }
        if let value = ProcessInfo.processInfo.environment[
            "REMOTE_MIC_SETTINGS_SCREENSHOT_AUTO_INPUT_SOURCE"
        ] {
            settings.automaticInputSourceSwitchEnabled = value != "off"
            let requestedTarget = ProcessInfo.processInfo.environment[
                "REMOTE_MIC_SETTINGS_SCREENSHOT_AUTO_INPUT_SOURCE_ID"
            ]
            let usesFixtureSources = ProcessInfo.processInfo.environment[
                "REMOTE_MIC_SETTINGS_SCREENSHOT_INPUT_SOURCE_NAMES"
            ] != nil
            if requestedTarget == "none" {
                settings.automaticInputSourceTargetID = nil
            } else {
                settings.automaticInputSourceTargetID = requestedTarget
                    ?? (usesFixtureSources
                        ? VoiceInputSettingsScreenshotFixture.sourceIDPrefix + "1"
                        : SystemInputSourceCatalog.selectableKeyboardSources().first?.id)
            }
            if let restore = ProcessInfo.processInfo.environment[
                "REMOTE_MIC_SETTINGS_SCREENSHOT_AUTO_INPUT_RESTORE"
            ] {
                settings.restorePreviousInputSourceEnabled = restore != "off"
            }
        }
        if let voiceTriggerValue = ProcessInfo.processInfo.environment[
            "REMOTE_MIC_SETTINGS_SCREENSHOT_VOICE_TRIGGER_SHORTCUT"
        ] {
            settings.voiceKeyMode = .function
            settings.voiceFnTapModeEnabled = true
            settings.voiceTriggerShortcut = voiceTriggerValue == "chord"
                ? CustomKeyboardShortcut(
                    keyCode: 63,
                    modifierFlags: [.function, .shift],
                    keyLabel: "Fn"
                )
                : CustomKeyboardShortcut(
                    keyCode: 1,
                    modifierFlags: [.function, .shift],
                    keyLabel: "S"
                )
        }
        seedStatisticsForScreenshot(settings)
        let historyDirectory = outputDirectory.appendingPathComponent(UUID().uuidString)
        let transcriptStore = TranscriptArchiveStore(
            rootDirectoryURL: historyDirectory.appendingPathComponent("transcripts")
        )
        let recordingStore = RecordingAssetStore(
            rootDirectoryURL: historyDirectory.appendingPathComponent("recordings")
        )
        let transcriptState = ProcessInfo.processInfo.environment[
            "REMOTE_MIC_SETTINGS_SCREENSHOT_TRANSCRIPT_STATE"
        ]
        if ProcessInfo.processInfo.environment["REMOTE_MIC_SETTINGS_SCREENSHOT_MIXED_HISTORY"] == "1" {
            try seedMixedHistory(transcriptStore: transcriptStore, recordingStore: recordingStore)
        }
        if transcriptState == "off" {
            settings.localTranscriptHistoryEnabled = false
            settings.localTranscriptAllowedBundleIdentifiers = []
        } else if transcriptState == "empty" {
            settings.localTranscriptHistoryEnabled = true
            settings.localOriginalAudioRecordingEnabled = false
            settings.localTranscriptAllowedBundleIdentifiers = []
        } else if transcriptState == "populated" {
            settings.localTranscriptHistoryEnabled = true
            settings.localOriginalAudioRecordingEnabled = true
            settings.addAllowedTranscriptApplications([
                "com.apple.Notes",
                "com.apple.dt.Xcode",
            ])
        } else if ProcessInfo.processInfo.environment[
            "REMOTE_MIC_SETTINGS_SCREENSHOT_MIXED_HISTORY"
        ] == "1" {
            settings.localTranscriptHistoryEnabled = true
            settings.localOriginalAudioRecordingEnabled = true
            settings.addAllowedTranscriptApplications([
                "com.apple.Notes",
                "com.apple.dt.Xcode",
            ])
        }
        if interactive && onlySection == SettingsSection.transcripts.rawValue {
            // Give interactive review a disposable record without accessing user history.
            try transcriptStore.append(TranscriptRecord(
                sessionID: UUID(), startedAt: Date().addingTimeInterval(-2), endedAt: Date(),
                applicationName: "SayAll", bundleIdentifier: "com.sayall.screenshot",
                source: .unknown, originalTranscript: "SayAll UI review"
            ))
            settings.localTranscriptHistoryEnabled = true
            settings.addAllowedTranscriptApplications(["com.sayall.screenshot"])
        }
        let model = BridgeAppModel(
            settings: settings,
            membershipFeature: mappingScenario == nil && membershipAccess == nil
                ? MembershipFeatureIntegration()
                : MembershipFeatureIntegration(configuration: nil),
            transcriptArchiveStore: transcriptStore,
            recordingAssetStore: recordingStore
        )
        model.configureSettingsScreenshotDefaults()
        if usesChromecastVoiceInput, let selectedID = settings.selectedRemoteProfileID {
            model.configureRemoteCardsForSettingsScreenshot(
                profileIDs: [selectedID],
                systemNames: [:],
                batteryLevels: [:],
                powerStates: [:]
            )
        }
        if let rawModel = ProcessInfo.processInfo.environment[
            "REMOTE_MIC_SETTINGS_SCREENSHOT_REMOTE_MODEL"
        ], let remoteModel = XiaomiRemoteModel(rawValue: rawModel) {
            let profileID = settings.registerHIDRemote(fingerprint: "settings-screenshot-selected-remote")
            settings.updateRemoteProfileModel(profileID, model: remoteModel)
            model.selectRemoteProfile(profileID)
        }
        if ProcessInfo.processInfo.environment[
            "REMOTE_MIC_SETTINGS_SCREENSHOT_REMOTE_MODEL"
        ] != nil,
           ProcessInfo.processInfo.environment[
               "REMOTE_MIC_SETTINGS_SCREENSHOT_REMOTE_CONNECTED"
           ] == "1",
           let selectedID = settings.selectedRemoteProfileID {
            model.configureRemoteCardsForSettingsScreenshot(
                profileIDs: [selectedID],
                systemNames: [:],
                batteryLevels: [:],
                powerStates: [:]
            )
        }
        if ProcessInfo.processInfo.environment[
            "REMOTE_MIC_SETTINGS_SCREENSHOT_MOUSE_MOVE"
        ] == "1" {
            // 鼠标移动动作与距离输入的生产截图夹具。必须在最终设备选择之后写入，
            // 否则后续 selectRemoteProfile 会切到另一台档案。
            settings.setBaseBinding(
                ConfiguredButtonAction(
                    action: .mouseMoveRight,
                    shortcut: nil,
                    mouseMoveDistance: 42
                ),
                for: .right,
                trigger: .singleClick,
                profileID: settings.selectedRemoteProfileID
            )
            settings.setHoldMode(.repeatSingle, for: .right)
        }
        if let state = ProcessInfo.processInfo.environment["REMOTE_MIC_SETTINGS_SCREENSHOT_MAC_MICROPHONE"] {
            model.configureMacMicrophoneForSettingsScreenshot(state)
        }
        if let state = ProcessInfo.processInfo.environment[
            "REMOTE_MIC_SETTINGS_SCREENSHOT_VOICE_OUTPUT"
        ] {
            model.configureVoiceOutputForSettingsScreenshot(state)
        }
        if showsRemoteCards {
            model.configureRemoteCardsForSettingsScreenshot(
                profileIDs: Set(remoteCardSystemNames.keys),
                systemNames: remoteCardSystemNames,
                batteryLevels: remoteCardBatteryLevels,
                powerStates: remoteCardPowerStates
            )
        }
        if let scenario = ProcessInfo.processInfo.environment["REMOTE_MIC_SETTINGS_SCREENSHOT_REMOTE_RECOVERY"] {
            model.configureRemoteRecoveryForSettingsScreenshot(scenario)
        }
        if let scenario = ProcessInfo.processInfo.environment["REMOTE_MIC_SETTINGS_SCREENSHOT_CARD_SCENARIO"] {
            if scenario == "connection-page-offline-selection" {
                model.configureConnectionPageOfflineSelectionForSettingsScreenshot()
            } else {
                model.configureUnifiedRemoteCardsForSettingsScreenshot(scenario)
            }
        }
        if let state = ProcessInfo.processInfo.environment[
            "REMOTE_MIC_SETTINGS_SCREENSHOT_APPLE_REMOTE_COMPONENT"
        ] {
            model.configureAppleRemoteComponentEntryForSettingsScreenshot(state)
        }
        let updateInformation = UpdateInformationStore(userDefaults: defaults)
        seedAvailableUpdate(updateInformation, language: language)
        if ProcessInfo.processInfo.environment[
            "REMOTE_MIC_SETTINGS_SCREENSHOT_UPDATE_SEEN"
        ] == "1" {
            updateInformation.markAvailableUpdateSeen()
        }
        let localization = LocalizationStore(settings: settings, resourceBundle: RemoteMicResourceBundle.mainOrDevelopment)
        model.privateFeature.updateLocaleIdentifier(localization.locale.identifier)
        model.macroFeature.updateLocaleIdentifier(localization.locale.identifier)
        model.macroFeature.loadProfilesForScreenshot()
        if let rawState = ProcessInfo.processInfo.environment[
            "REMOTE_MIC_SETTINGS_SCREENSHOT_BACKGROUND_ITEM"
        ] {
            let state: SettingsBackgroundItemState?
            switch rawState.lowercased() {
            case "enabled":
                state = .enabled
            case "disabled":
                state = .disabled
            case "notconfigured", "not-configured", "not_configured":
                state = .notConfigured
            case "unavailable":
                state = .unavailable
            case "checking", "unknown":
                state = .unknown
            default:
                state = nil
            }
            if let state {
                model.macroFeature.setBackgroundItemPermissionForScreenshot(state)
            }
        }
        switch ProcessInfo.processInfo.environment["REMOTE_MIC_SETTINGS_SCREENSHOT_MAPPING_ACCESS"] {
        case "authorized": model.macroFeature.updateButtonProfilesAccess(.authorized)
        case "requiresPlus": model.macroFeature.updateButtonProfilesAccess(.requiresPlus)
        default: break
        }
        var seededProfileID: UUID? = ProcessInfo.processInfo.environment[
            "REMOTE_MIC_SETTINGS_SCREENSHOT_PROFILE"
        ].flatMap { name in
            model.macroFeature.mappingProfiles(device: nil).first { $0.name == name }?.id
        }
        if let mappingScenario {
            model.macroFeature.updateButtonProfilesAccess(.authorized)
            if ["member", "viewer", "copy", "disabled"].contains(mappingScenario) {
                let binding = UnifiedButtonBinding(remoteProfileID: nil, button: .ok, trigger: .singleClick,
                    configured: .init(action: mappingScenario == "disabled" ? .disabled : .commandCopy, shortcut: nil))
                seededProfileID = model.macroFeature.createMappingProfile(
                    named: language == .english ? "A long saved key profile for presentation" : "演示用的长名称键位方案与按住设置",
                    copying: nil, bindings: [binding], holdModes: [RemoteButton.ok.rawValue: "once"])
            }
            if mappingScenario == "viewer" { model.macroFeature.updateButtonProfilesAccess(.requiresPlus) }
            #if canImport(SayAllButtonProfiles) && SAYALL_UNIFIED_BUTTON_CONFIGURATION
            if mappingScenario == "unavailable" {
                let device = settings.selectedRemoteProfileID
                settings.setBaseBinding(
                    ConfiguredButtonAction(action: .pageUp, shortcut: nil),
                    for: .up,
                    trigger: .singleClick,
                    profileID: device
                )
                settings.setBaseBinding(
                    ConfiguredButtonAction(action: .pageDown, shortcut: nil),
                    for: .down,
                    trigger: .singleClick,
                    profileID: device
                )
                let profileID = model.macroFeature.createMappingProfile(
                    named: language == .english ? "Missing References" : "引用失效",
                    copying: nil,
                    bindings: [
                        .init(
                            remoteProfileID: nil,
                            button: .ok,
                            trigger: .singleClick,
                            configured: .init(action: .commandCopy, shortcut: nil)
                        )
                    ],
                    holdModes: [:]
                )
                if let profileID {
                    // Both cells point at a shortcut ID that is deliberately absent from
                    // this isolated fixture. The production view must show the base
                    // fallback and the repair banner, not a dead "configuration unavailable".
                    model.macroFeature.setRawProfileBinding(
                        .shortcut(profileKey: "shortcut.screenshot-missing"),
                        profile: profileID,
                        button: .up,
                        trigger: .singleClick
                    )
                    model.macroFeature.setRawProfileBinding(
                        .shortcut(profileKey: "shortcut.screenshot-missing"),
                        profile: profileID,
                        button: .down,
                        trigger: .singleClick
                    )
                    seededProfileID = profileID
                }
            }
            #endif
        }
        if membershipAccess == "allowed" {
            model.membershipFeature.applyScreenshotState(isFeatureVisible: true, accessDecision: .allowed(validUntil: .distantFuture))
        }
        if membershipAccess == "requiresPlus" {
            model.macroFeature.updateButtonProfilesAccess(.requiresPlus)
            model.membershipFeature.applyScreenshotState(
                isFeatureVisible: true,
                accessDecision: .requiresPlus
            )
        }
        if showsPhoneRemoteInvitation {
            model.membershipFeature.applyScreenshotState(
                isFeatureVisible: true,
                accessDecision: .allowed(validUntil: .distantFuture),
                canStartCompanionConnection: true
            )
            model.configurePhoneRemoteConnectionForSettingsScreenshot()
        }
        model.membershipFeature.updateLocaleIdentifier(localization.locale.identifier)
        // 加载方案会按方案重写按住设置，按住相关的种子必须落在加载之后。
        if let holdModeValue = ProcessInfo.processInfo.environment[
            "REMOTE_MIC_SETTINGS_SCREENSHOT_HOLD_MODE"
        ], let holdMode = RemoteButtonHoldMode(rawValue: holdModeValue) {
            if holdMode == .repeatLong {
                settings.setAction(.returnKey, for: holdEditorButton, trigger: .longPress)
            }
            settings.setHoldMode(holdMode, for: holdEditorButton)
        } else if opensHoldEditor {
            settings.setAction(.returnKey, for: holdEditorButton, trigger: .longPress)
            settings.setHoldMode(.repeatLong, for: holdEditorButton)
        }
        // 「按住执行」只在按住目标是方向键时出现，证据截图必须能种出这个状态。
        if let holdActionValue = ProcessInfo.processInfo.environment[
            "REMOTE_MIC_SETTINGS_SCREENSHOT_HOLD_ACTION"
        ], let holdAction = ButtonAction(rawValue: holdActionValue) {
            settings.setAction(holdAction, for: holdEditorButton, trigger: .longPress)
        }
        if let holdSingleValue = ProcessInfo.processInfo.environment[
            "REMOTE_MIC_SETTINGS_SCREENSHOT_HOLD_SINGLE_ACTION"
        ], let holdSingle = ButtonAction(rawValue: holdSingleValue) {
            settings.setAction(holdSingle, for: holdEditorButton, trigger: .singleClick)
        }

        _ = NSApplication.shared
        AppIconController().apply(settings.appIconIdentifier, source: "screenshot")
        let previousAppearance = NSApp.appearance
        NSApp.appearance = appearance
        defer { NSApp.appearance = previousAppearance }
        if interactive {
            NSApp.setActivationPolicy(.regular)
            NSApp.finishLaunching()
        }

        // Interactive review uses the production view, navigation and window geometry,
        // with the same isolated fixture settings as the offscreen renderer.
        if ProcessInfo.processInfo.environment["REMOTE_MIC_SETTINGS_SCREENSHOT_INTERACTIVE"] == "1" {
            let section = sections.first { $0.rawValue == onlySection } ?? onlySection.map { SettingsSection(rawValue: $0) } ?? .mapping
            let controller = NSHostingController(rootView: SettingsView(
                model: model,
                updateInformation: updateInformation,
                initialSection: section,
                initialShareSection: section == .statistics && expandsShare ? section : nil,
                initialMappingEditingButton: section == .mapping && opensMappingEditor ? actionEditorButton : nil,
                initialMappingHoldEditingButton: section == .mapping && opensHoldEditor
                    ? holdEditorButton
                    : nil,
                initialMappingProfileID: section == .mapping ? seededProfileID : nil,
                initialMappingSaveScenario: section == .mapping ? mappingScenario : nil,
                initialShortcutPickerShowsKeyboard: showsStandardKeyboard,
                initialMappingActionFilter: initialActionFilter,
                initialMappingScrollsToGestureTiming: section == .mapping && showsGestureTiming,
                initialConfigurationDropTargeted: showsConfigurationDropTarget && section == .about,
                supplementalSettings: supplementalSettings,
                sidebarAccountDisplayName: sidebarAccountDisplayName
            ).environmentObject(localization).noticeHost())
            let window = NSWindow(contentRect: NSRect(origin: .zero, size: size),
                styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
                backing: .buffered, defer: false)
            window.title = "SayAll — Settings Review"
            window.titleVisibility = .hidden
            window.titlebarAppearsTransparent = true
            window.titlebarSeparatorStyle = .none
            window.isMovableByWindowBackground = false
            window.hidesOnDeactivate = false
            window.isReleasedWhenClosed = false
            window.minSize = size
            window.contentViewController = controller
            window.setContentSize(size)
            window.center()
            NSApp.setActivationPolicy(.regular)
            window.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
            showNoticeFixtureIfNeeded(noticeFixture, section: section, localization: localization)
            if ProcessInfo.processInfo.environment[
                "REMOTE_MIC_SETTINGS_SCREENSHOT_SCROLL_BOTTOM"
            ] == "1" {
                DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) {
                    scrollContentToBottom(in: window)
                }
            }
            NSApp.run()
            return
        }

        for section in sections where onlySection == nil || onlySection == section.rawValue {
            let rootView = SettingsView(
                model: model,
                updateInformation: updateInformation,
                initialSection: section,
                initialShareSection: section == .statistics && expandsShare ? section : nil,
                initialMappingEditingButton: section == .mapping && opensMappingEditor
                    ? actionEditorButton
                    : nil,
                initialMappingHoldEditingButton: section == .mapping && opensHoldEditor
                    ? holdEditorButton
                    : nil,
                initialMappingProfileID: section == .mapping ? seededProfileID : nil,
                initialMappingSaveScenario: section == .mapping ? mappingScenario : nil,
                initialShortcutPickerShowsKeyboard: showsStandardKeyboard,
                initialMappingActionFilter: initialActionFilter,
                initialMappingScrollsToGestureTiming: section == .mapping && showsGestureTiming,
                initialConfigurationDropTargeted: showsConfigurationDropTarget && section == .about,
                supplementalSettings: supplementalSettings,
                sidebarAccountDisplayName: sidebarAccountDisplayName,
                minimumContentSize: .zero
            )
            .environmentObject(localization)
            .frame(width: size.width, height: size.height)
            .noticeHost()
            let hostingController = NSHostingController(rootView: rootView)
            let window = NSWindow(
                contentRect: NSRect(origin: .zero, size: size),
                styleMask: interactive ? [.titled, .closable, .resizable] : [.borderless],
                backing: .buffered,
                defer: false
            )
            window.contentViewController = hostingController
            window.title = "SayAll — UI check"
            window.setContentSize(size)
            window.orderFront(nil)
            showNoticeFixtureIfNeeded(noticeFixture, section: section, localization: localization)
            if interactive {
                // The production settings view uses isolated screenshot data;
                // this bounded mode permits clicks without starting hardware.
                window.center()
                window.makeKeyAndOrderFront(nil)
                NSApp.activate(ignoringOtherApps: true)
                let deadline = Date().addingTimeInterval(300)
                while window.isVisible && Date() < deadline {
                    RunLoop.current.run(until: Date().addingTimeInterval(0.1))
                }
            }
            RunLoop.current.run(until: Date().addingTimeInterval(0.2))
            if ProcessInfo.processInfo.environment[
                "REMOTE_MIC_SETTINGS_SCREENSHOT_SCROLL_BOTTOM"
            ] == "1" {
                scrollContentToBottom(in: window)
                RunLoop.current.run(until: Date().addingTimeInterval(0.1))
            }
            window.contentView?.layoutSubtreeIfNeeded()
            window.contentView?.displayIfNeeded()

            guard let contentView = window.contentView,
                  contentView.bounds.size == size,
                  let representation = contentView.bitmapImageRepForCachingDisplay(
                      in: contentView.bounds
                  )
            else {
                throw RenderingError.bitmapCreationFailed
            }
            contentView.cacheDisplay(in: contentView.bounds, to: representation)
            guard let png = representation.representation(using: .png, properties: [:]) else {
                throw RenderingError.pngCreationFailed
            }
            let filename = String(
                format: "%@-%dx%d.png",
                section.rawValue,
                Int(size.width),
                Int(size.height)
            )
            try png.write(to: outputDirectory.appendingPathComponent(filename))
            window.orderOut(nil)
            window.contentViewController = nil
            NoticeCenter.shared.dismiss()
        }

    }

    /// 按需把提示气泡放进生产设置视图，供离屏截图复核视觉，不改变默认截图内容。
    private static func showNoticeFixtureIfNeeded(
        _ fixture: String?,
        section: SettingsSection,
        localization: LocalizationStore
    ) {
        guard section == .mapping, let fixture else { return }
        switch fixture {
        case "profile-created":
            NoticeCenter.shared.show(Notice(
                tier: .tip,
                title: localization.text("button_mapping.profile.created"),
                text: localization.text("button_mapping.profile.created.detail"),
                dismissal: .manual,
                position: .bottom,
                dismissible: false
            ))
        case "button-action-failed":
            NoticeCenter.shared.show(Notice(
                tier: .warning,
                title: localization.text("button_mapping.action_failed.title"),
                text: localization.text("button_mapping.action_failed.detail"),
                dismissal: .manual,
                position: .bottom,
                dismissible: false
            ))
        case "common-phrase-input-unavailable":
            NoticeCenter.shared.show(Notice(
                tier: .error,
                title: localization.text("common_phrases.error.input_unavailable"),
                dismissal: .manual
            ))
        case "automation-permission-denied":
            NoticeCenter.shared.show(Notice(
                tier: .error,
                title: localization.text("action_feedback.failure.automation_permission_denied.context"),
                text: localization.text("permission.automation.denied_notice"),
                dismissal: .manual,
                position: .bottom
            ))
        default:
            return
        }
    }

    private static func seedMixedHistory(
        transcriptStore: TranscriptArchiveStore,
        recordingStore: RecordingAssetStore
    ) throws {
        let calendar = Calendar.current
        let now = Date()
        for day in 0..<4 {
            guard let date = calendar.date(byAdding: .day, value: -day, to: now) else { continue }
            let sessionID = UUID()
            if day != 2 {
                try transcriptStore.append(TranscriptRecord(
                    sessionID: sessionID,
                    startedAt: date.addingTimeInterval(-120),
                    endedAt: date.addingTimeInterval(-60),
                    applicationName: "Notes", bundleIdentifier: "com.apple.Notes",
                    source: .bluetoothRemote, originalTranscript: "日期排序测试 / Date order fixture",
                    calendar: calendar
                ))
            }
            for audioSessionID in day == 0 ? [sessionID, UUID()] : [UUID()] {
                let draft = try recordingStore.begin(sessionID: audioSessionID,
                    startedAt: date.addingTimeInterval(-30), source: .bluetoothRemote, calendar: calendar)
                let writer = try VoiceRecordingWriter(url: draft.temporaryMediaURL)
                writer.append(samples: Array(repeating: Int16(0), count: 16_000))
                let finished = DispatchSemaphore(value: 0)
                writer.finish { _ in finished.signal() }
                guard finished.wait(timeout: .now() + 3) == .success else {
                    throw RecordingAssetStoreError.invalidAsset
                }
                _ = try recordingStore.commit(draft: draft, endedAt: date.addingTimeInterval(-29),
                    mediaURL: draft.temporaryMediaURL,
                    applicationName: "Notes", bundleIdentifier: "com.apple.Notes")
            }
        }
        for offset in 0..<2 {
            guard let date = calendar.date(byAdding: .day, value: -offset, to: now) else {
                continue
            }
            try transcriptStore.append(TranscriptRecord(
                sessionID: UUID(),
                startedAt: date.addingTimeInterval(-90),
                endedAt: date.addingTimeInterval(-30),
                applicationName: "Xcode",
                bundleIdentifier: "com.apple.dt.Xcode",
                source: .bluetoothRemote,
                originalTranscript: "Xcode fixture / 构建输出检查",
                calendar: calendar
            ))
        }
        if ProcessInfo.processInfo.environment[
            "REMOTE_MIC_SETTINGS_SCREENSHOT_OLDER_HISTORY"
        ] == "1",
            let olderDate = calendar.date(byAdding: .day, value: -8, to: now) {
            try transcriptStore.append(TranscriptRecord(
                sessionID: UUID(),
                startedAt: olderDate.addingTimeInterval(-60),
                endedAt: olderDate,
                applicationName: "Notes", bundleIdentifier: "com.apple.Notes",
                source: .bluetoothRemote, originalTranscript: "更早记录测试 / Older history fixture",
                calendar: calendar
            ))
        }
    }

    private static func seedAvailableUpdate(
        _ updateInformation: UpdateInformationStore,
        language: AppLanguage
    ) {
        let notes: String
        switch language {
        case .simplifiedChinese:
            notes = "优化设置页面结构\n权限与日志集中管理\n修复已知问题"
        case .system, .english:
            notes = "Refined the Settings layout\nCentralized permissions and logs\nFixed known issues"
        }
        // The screenshot fixture must stay newer than the host app. Otherwise the
        // About page shows an update to an older version after every release.
        let candidate = demoUpdateCandidate(
            currentVersion: Bundle.main.object(
                forInfoDictionaryKey: "CFBundleShortVersionString"
            ) as? String ?? "",
            currentBuild: Bundle.main.object(
                forInfoDictionaryKey: "CFBundleVersion"
            ) as? String ?? ""
        )
        updateInformation.setAvailable(
            displayVersion: candidate.displayVersion,
            buildVersion: candidate.buildVersion,
            archiveURL: nil,
            fallbackDescription: notes,
            localeIdentifier: language.rawValue
        )
    }

    static func demoUpdateCandidate(
        currentVersion: String,
        currentBuild: String
    ) -> (displayVersion: String, buildVersion: String) {
        let fallback = (displayVersion: "999.0.0", buildVersion: "999999999")
        guard let normalizedVersion = UpdateVersion.normalized(currentVersion) else {
            return fallback
        }
        var components = normalizedVersion.split(separator: ".").compactMap { Int($0) }
        guard let lastComponent = components.last else { return fallback }
        components[components.count - 1] = lastComponent + 1
        let displayVersion = components.map(String.init).joined(separator: ".")
        let buildVersion = Int(currentBuild).map { build in
            build == Int.max ? String(build) : String(build + 1)
        } ?? fallback.buildVersion
        return (displayVersion: displayVersion, buildVersion: buildVersion)
    }

    private static func seedStatisticsForScreenshot(_ settings: AppSettings) {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Asia/Shanghai") ?? .current
        let today = calendar.startOfDay(for: Date())
        for offset in 0..<364 {
            guard let date = calendar.date(byAdding: .day, value: -offset, to: today) else { continue }
            let buttonCount = (offset % 17 == 0) ? 9 : (offset % 5 == 0 ? 4 : (offset % 3 == 0 ? 1 : 0))
            for index in 0..<buttonCount {
                let button = RemoteButton.allCases[(offset + index) % RemoteButton.allCases.count]
                settings.recordButtonPress(
                    control: .remoteButton(button),
                    source: .bluetoothRemote,
                    at: date.addingTimeInterval(Double(index) * 11),
                    calendar: calendar
                )
            }
            if offset % 11 == 0 {
                settings.recordVoiceDuration(
                    TimeInterval(18 + (offset * 13) % 95),
                    startedAt: date.addingTimeInterval(3600),
                    source: .bluetoothRemote,
                    applicationName: ["Codex", "Claude", "Notion", "Zoom", "Slack"][(offset / 11) % 5],
                    at: date.addingTimeInterval(3660),
                    calendar: calendar
                )
            }
        }
        let topSessions: [(TimeInterval, String)] = [
            (85, "Codex"), (38, "Claude"), (38, "Notion"), (37, "Zoom"),
            (37, "Slack"), (29, "Figma"), (28, "VS Code"),
        ]
        for (index, session) in topSessions.enumerated() {
            let date = today.addingTimeInterval(-Double(index * 86_400 + 2_000))
            settings.recordVoiceDuration(
                session.0,
                startedAt: date.addingTimeInterval(-session.0),
                source: .bluetoothRemote,
                applicationName: session.1,
                at: date,
                calendar: calendar
            )
        }
    }

    private static func screenshotSize(from value: String?) throws -> NSSize {
        let value = value ?? "1020x772"
        let components = value.lowercased().split(separator: "x")
        guard components.count == 2,
              let width = Double(components[0]),
              let height = Double(components[1]),
              width >= 800,
              height >= 650
        else {
            throw RenderingError.invalidSize(value)
        }
        return NSSize(width: width, height: height)
    }

    private static func screenshotAppearance(from value: String?) throws -> NSAppearance? {
        switch value?.lowercased() ?? "light" {
        case "light": return NSAppearance(named: .aqua)
        case "dark": return NSAppearance(named: .darkAqua)
        case "system": return nil
        case let value: throw RenderingError.invalidAppearance(value)
        }
    }

    private static func screenshotLanguage(from value: String?) throws -> AppLanguage {
        switch value?.lowercased() ?? "zh-hans" {
        case "zh-hans", "zh", "chinese": return .simplifiedChinese
        case "en", "english": return .english
        case let value: throw RenderingError.invalidLanguage(value)
        }
    }

    private static func scrollContentToBottom(in window: NSWindow) {
        guard let contentView = window.contentView else { return }
        let scrollViews = descendants(of: contentView).compactMap { $0 as? NSScrollView }
        guard let scrollView = scrollViews.max(by: { $0.frame.width < $1.frame.width }),
              let documentView = scrollView.documentView
        else { return }
        let maximumY = max(0, documentView.frame.height - scrollView.contentView.bounds.height)
        scrollView.contentView.scroll(to: NSPoint(x: 0, y: maximumY))
        scrollView.reflectScrolledClipView(scrollView.contentView)
    }

    private static func descendants(of view: NSView) -> [NSView] {
        view.subviews.reduce(into: view.subviews) { result, child in
            result.append(contentsOf: descendants(of: child))
        }
    }
}

/// Layout-only metadata for the production sidebar, independent of private module availability.
@MainActor
private final class SidebarScreenshotProvider: NSObject {
    @objc func pagesForLocaleIdentifier(_ identifier: String) -> [[String: String]] {
        let chinese = identifier.lowercased().hasPrefix("zh")
        return [
            ["id": "layout-macros", "title": chinese ? "组合动作" : "Macros", "systemImage": "command.square"],
            ["id": "layout-profiles", "title": chinese ? "键位方案" : "Button Profiles", "systemImage": "rectangle.3.group"],
            ["id": "layout-membership", "title": chinese ? "会员" : "Membership", "systemImage": "crown.fill"],
            ["id": "layout-extra", "title": chinese ? "扩展入口" : "Extra Page", "systemImage": "chart.bar"],
            ["id": "layout-ai", "title": chinese ? "智能功能" : "AI Features", "systemImage": "sparkles"],
        ]
    }

    @objc func viewForPageID(_ pageID: String, localeIdentifier: String) -> NSView {
        // These pages exercise navigation geometry, not the optional modules' behavior.
        let label = NSTextField(labelWithString: localeIdentifier.hasPrefix("zh") ? "布局验证" : "Layout fixture")
        label.frame = NSRect(x: 28, y: 28, width: 300, height: 24)
        let view = NSView()
        view.addSubview(label)
        return view
    }
}
