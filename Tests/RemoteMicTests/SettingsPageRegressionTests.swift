import AppKit
import Foundation
import SwiftUI
import Testing
@testable import RemoteMic

@Suite("Settings page regression")
struct SettingsPageRegressionTests {
    @Test func sidebarAccountTitleKeepsEveryCharacterForWidthBasedWrapping() {
        #expect(SettingsPageBehavior.sidebarAccountTitle(accountDisplayName: nil, loginTitle: "登录") == "登录")
        #expect(SettingsPageBehavior.sidebarAccountTitle(accountDisplayName: "  ", loginTitle: "Login") == "Login")
        #expect(SettingsPageBehavior.sidebarAccountTitle(accountDisplayName: "abcdefgh", loginTitle: "Login") == "abcdefgh")
        #expect(SettingsPageBehavior.sidebarAccountTitle(accountDisplayName: "abcdefghijklmnopq", loginTitle: "Login") == "abcdefghijklmnopq")
        #expect(SettingsPageBehavior.sidebarAccountTitle(accountDisplayName: "一二三四五六七八九", loginTitle: "登录") == "一二三四五六七八九")
        #expect(SettingsPageBehavior.sidebarAccountTitle(accountDisplayName: "  Christopher Anderson  ", loginTitle: "Me") == "Christopher Anderson")
    }

    @MainActor @Test func sidebarWidthLeavesEqualInsetsAroundTheWidestRow() {
        let inset = SettingsPageBehavior.sidebarRowInset
        let label = SettingsPageBehavior.sidebarTextWidth(
            "Permissions",
            size: SettingsPageBehavior.sidebarRowFontSize
        )
        let width = SettingsPageBehavior.sidebarWidth(
            headerTitleWidth: 0,
            headerVersionWidth: 0,
            rowLabelWidths: [label]
        )
        let expected = (label + inset * 2
            + SettingsPageBehavior.sidebarRowIconWidth
            + SettingsPageBehavior.sidebarRowIconSpacing).rounded(.up)
        #expect(width == expected)
        #expect(width <= SettingsPageBehavior.sidebarWidthBounds.upperBound)
    }

    @MainActor @Test func sidebarWidthStaysInsideBoundsForShortLabels() {
        let label = SettingsPageBehavior.sidebarTextWidth(
            "按键",
            size: SettingsPageBehavior.sidebarRowFontSize
        )
        let width = SettingsPageBehavior.sidebarWidth(
            headerTitleWidth: 0,
            headerVersionWidth: 0,
            rowLabelWidths: [label]
        )
        #expect(width == SettingsPageBehavior.sidebarWidthBounds.lowerBound)
        #expect(width < 136)
    }

    @MainActor @Test func sidebarWidthKeepsTheBrandHeaderInside() {
        let header = SettingsPageBehavior.sidebarHeaderTextWidth("SayAll")
        let width = SettingsPageBehavior.sidebarWidth(
            headerTitleWidth: header,
            headerVersionWidth: 0,
            rowLabelWidths: [0]
        )
        let needed = (SettingsPageBehavior.sidebarRowInset * 2
            + SettingsPageBehavior.sidebarHeaderIconWidth
            + SettingsPageBehavior.sidebarHeaderIconSpacing + header).rounded(.up)
        #expect(width >= needed)
    }

    @MainActor @Test func sidebarRowsGrowForLongNamesWithoutShrinkingText() {
        func height(_ title: String, badge: Bool = false) -> CGFloat {
            NSHostingView(rootView: SettingsSidebarRow(
                title: Text(verbatim: title), systemImage: "person.crop.circle",
                showsUpdateBadge: badge
            ).frame(width: 124).fixedSize(horizontal: false, vertical: true)).fittingSize.height
        }
        #expect(height("Settings", badge: true) == 40)
        #expect(height("Button Profiles") == 40)
        #expect(height("Christopher Anderson") == 40)
        #expect(height("Christopher Alexander Anderson") > 40)
        #expect(height(String(repeating: "longusername", count: 6)) > 40)
    }

    @Test func webRemoteEntryDoesNotRequireAnInviteCode() throws {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let source = try String(
            contentsOf: root.appendingPathComponent("Sources/RemoteMic/SettingsView.swift"),
            encoding: .utf8
        )
        #expect(!source.contains("WebRemoteInvite"))
        #expect(!source.contains("webRemoteInvite"))
        #expect(source.contains("private func requestWebRemoteSession() {\n        openWebRemoteSession()\n    }"))
        #expect(source.contains("model.enableWebRemoteConnection()"))
        #expect(source.contains("guard model.webRemoteState.isEnabled else { return }"))
        #expect(source.contains(".onAppear { model.webRemoteSessionDidOpen() }"))
        #expect(source.contains(".onDisappear { model.webRemoteSessionDidClose() }"))
    }

    @Test func gestureSectionExplainsDisabledHoldOptionsAndShowsLearningProgress() throws {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let source = try String(
            contentsOf: root.appendingPathComponent("Sources/RemoteMic/SettingsView.swift"),
            encoding: .utf8
        )

        // A disabled option must say what it is missing, and two disabled options must
        // explain themselves instead of leaving the editor blank.
        #expect(source.contains("Text(holdBlockerText(blocker))"))
        #expect(source.contains("button_mapping.hold.blocker.long_configured"))
        #expect(source.contains("button_mapping.hold.repeat_prefix"))
        #expect(source.contains("button_mapping.hold.clear_long_to_enable"))
        // Both hold targets share one card height, so the pair cannot look ragged.
        #expect(source.contains("minHeight: 108, maxHeight: .infinity"))
        let holdPanelStart = try #require(source.range(of: "private func mappingHoldEditorPanel"))
        let holdPanelEnd = try #require(source.range(
            of: "private func mappingHoldOptionColumn",
            range: holdPanelStart.upperBound..<source.endIndex
        ))
        let holdPanel = source[holdPanelStart.lowerBound..<holdPanelEnd.lowerBound]
        // The panel is replaced by the next selection, so it needs no close button of its own.
        #expect(!holdPanel.contains("mappingHoldEditingButton = nil"))
        // One state colour only: no leftover orange warnings or link-blue actions.
        #expect(!holdPanel.contains(".orange"))
        #expect(!holdPanel.contains(".buttonStyle(.link)"))
        // Clicking the same hold entry again must still bring the editor into view.
        #expect(source.contains("requestMappingEditorScroll(focusHold: true)"))
        #expect(source.contains(".onChange(of: mappingEditorScrollRequest)"))
        #expect(source.contains(".id(\"mapping-hold-editor\")"))
        // Learning must state the three steps instead of leaving the count implicit.
        #expect(source.contains("button_mapping.learning.progress"))
        #expect(source.contains("localization.text(\"button_mapping.learning.step_of\")"))
        #expect(!source.contains("\\(number)/\\(total)"))
        // Internal range/step maths stays out of the user-facing panel.
        #expect(!source.contains("button_mapping.learning.adjusted"))
        // The panel no longer floods itself with the system accent colour.
        #expect(!source.contains("Color.accentColor.opacity(0.07)"))
    }

    @Test func mappingPageSelectsTheDefaultXiaomiStyleOnlyWhenTheSectionOpens() throws {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let source = try String(
            contentsOf: root.appendingPathComponent("Sources/RemoteMic/SettingsView.swift"),
            encoding: .utf8
        )

        #expect(source.contains("model.selectDefaultMappingRemoteIfAvailable()"))
        let hardwarePageStart = try #require(source.range(of: "private func hardwareMappingPage"))
        let hardwarePageEnd = try #require(source.range(
            of: "private var configurationImportBanner",
            range: hardwarePageStart.upperBound..<source.endIndex
        ))
        let hardwarePage = source[hardwarePageStart.lowerBound..<hardwarePageEnd.lowerBound]
        #expect(!hardwarePage.contains("selectDefaultMappingRemoteIfAvailable"))
    }

    @Test func mappingPageReappliesTheXiaomiDefaultAfterLateBluetoothReadiness() throws {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let modelSource = try String(
            contentsOf: root.appendingPathComponent("Sources/RemoteMic/BridgeAppModel.swift"),
            encoding: .utf8
        )

        // 启动时设置窗口常先于蓝牙就绪打开，那一刻只能得到 xiaomi_unavailable；
        // 小米 ready 之后必须再判一次默认画布，否则页面永远停在 Chromecast。
        let readyBranch = try #require(modelSource.range(
            of: "if case .ready = state {\n            refreshRemoteDeviceNames(reason: .connection)"
        ))
        let readyRemainder = modelSource[readyBranch.lowerBound...]
        let readyEnd = try #require(readyRemainder.range(of: "\n        }"))
        #expect(readyRemainder[..<readyEnd.upperBound].contains(
            "applyDefaultMappingRemoteAfterConnectionChange()"
        ))

        // 链路就绪不再改选中态。冷启动时 Chromecast 常比小米先 ready，小米 2 秒后才
        // ready，两边都「连接即选中」就会让画布 小米 → Chromecast → 小米 来回跳。
        // 只有首次使用（还没有选中项）才允许自动选，其余交给「上次选中 + 重连窗口」。
        let ensureStart = try #require(modelSource.range(
            of: "private func ensureChromecastProfile() -> UUID {"
        ))
        let ensureRemainder = modelSource[ensureStart.upperBound...]
        let ensureEnd = try #require(ensureRemainder.range(
            of: "private func refreshChromecastActiveControlIDs"
        ))
        let ensureBody = ensureRemainder[..<ensureEnd.lowerBound]
        #expect(ensureBody.contains("if settings.selectedRemoteProfile == nil {"))
        #expect(!ensureBody.contains("RemoteDeviceNamePolicy.shouldAdoptConnectionSelection("))

        let activateStart = try #require(modelSource.range(
            of: "private func activateRemoteProfile(for bridge: XiaomiBluetoothBridge) -> UUID? {"
        ))
        let activateRemainder = modelSource[activateStart.upperBound...]
        let activateEnd = try #require(activateRemainder.range(
            of: "/// Refresh display metadata without starting discovery"
        ))
        #expect(activateRemainder[..<activateEnd.lowerBound].contains(
            "if settings.selectedRemoteProfile == nil {"
        ))

        // 进入按键页以「上次选中」为起点，留出重连窗口；窗口到期仍未连上才回退。
        #expect(modelSource.contains("beginWaitingForPreviousRemote(trigger: \"mapping_page\")"))
        #expect(modelSource.contains("reason=previous_remote_absent"))
        #expect(modelSource.contains("RemoteDeviceNamePolicy.fallbackSelection("))
        // 自动回退只改变当前画布；已有首选设备时不得把回退目标写进持久化偏好。
        #expect(modelSource.contains("let persistsFallback = settings.selectedRemoteProfileID == nil"))
        #expect(modelSource.contains("persistSelection: persistsFallback"))

        // 用户手动点设备卡之后，连接事件不得把画布抢回小米。
        let settingsSource = try String(
            contentsOf: root.appendingPathComponent("Sources/RemoteMic/SettingsView.swift"),
            encoding: .utf8
        )
        #expect(settingsSource.contains("model.noteManualRemoteProfileSelection()"))
        // 补优选只在按键页可见时发生：其他页面的编辑不能被自动切换打断。
        #expect(modelSource.contains("guard isMappingPageVisible else {"))
        #expect(settingsSource.contains("model.setMappingPageVisible(selectedSection == .mapping)"))
    }

    @Test func remoteSelectorKeepsTheSelectedCardInView() throws {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let source = try String(
            contentsOf: root.appendingPathComponent("Sources/RemoteMic/SettingsView.swift"),
            encoding: .utf8
        )
        let selectorStart = try #require(source.range(of: "private func remoteDeviceSelector"))
        let selectorEnd = try #require(source.range(
            of: "private func remoteDeviceCard",
            range: selectorStart.upperBound..<source.endIndex
        ))
        let selectorSource = source[selectorStart.lowerBound..<selectorEnd.lowerBound]

        // 三款遥控器同时在线时卡片行放不下；选中的 Chromecast 排在最后，
        // 不主动滚动就完全看不见，用户会以为画布和顶部高亮对不上。
        #expect(selectorSource.contains("ScrollViewReader { proxy in"))
        #expect(selectorSource.contains(".id(profile.id)"))
        #expect(selectorSource.contains("revealSelectedRemoteCard(using: proxy"))
        #expect(selectorSource.contains(".onChange(of: settings.selectedRemoteProfileID)"))
        #expect(source.contains("proxy.scrollTo(selectedProfileID, anchor: .center)"))
    }

    @Test func holdChipUsesTheSharedCanvasChrome() throws {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let canvasSource = try String(
            contentsOf: root.appendingPathComponent("Sources/RemoteMic/RemoteMappingCanvas.swift"),
            encoding: .utf8
        )

        // 三种画布的「按住」胶囊必须是同一份规格，不能在各自画布里再写一遍数值。
        #expect(canvasSource.contains("enum RemoteMappingCardChrome"))
        #expect(canvasSource.contains("static let background = AnyShapeStyle(.quaternary)"))
        let chipStart = try #require(canvasSource.range(of: "Text(holdSummary(button))"))
        let remainder = canvasSource[chipStart.lowerBound...]
        let chipEnd = try #require(remainder.range(of: ".background("))
        let chip = remainder[..<chipEnd.upperBound]
        #expect(chip.contains("RemoteMappingCardChrome.HoldChip"))
        #expect(!chip.contains("size: 12"))
        #expect(!chip.contains("padding(.horizontal, 6)"))
        #expect(!chip.contains("cornerRadius: 5"))
    }

    @Test func settingsSidebarAndPageUseTheSameBackgroundColor() throws {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let settingsSource = try String(
            contentsOf: root.appendingPathComponent("Sources/RemoteMic/SettingsView.swift"),
            encoding: .utf8
        )

        #expect(
            settingsSource.contains(
                ".background(Color(nsColor: .controlBackgroundColor).ignoresSafeArea())"
            )
        )
        #expect(!settingsSource.contains(
            ".background(Color(nsColor: .windowBackgroundColor).ignoresSafeArea())"
        ))
    }

    @Test func connectionPageShowsCompatibilityAudioOnlyWhenMissing() throws {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let settingsSource = try String(
            contentsOf: root.appendingPathComponent("Sources/RemoteMic/SettingsView.swift"),
            encoding: .utf8
        )

        #expect(settingsSource.contains("audio.action.refresh_devices"))
        #expect(settingsSource.contains("model.hasCompatibleVoiceOutputDevice"))
        #expect(settingsSource.contains("audio.compatibility.missing_notice"))
        #expect(!settingsSource.contains("audioCompatibilityPanel"))
        #expect(!settingsSource.contains("audio.action.learn_virtual_microphones"))
        #expect(!settingsSource.contains("audio.action.send_test_tone"))
        #expect(!settingsSource.contains("model.testToneStatus.text(using: localization)"))
    }

    /// Chromecast 在连接页只出现在左侧当前设备面板和“连接过的设备”，
    /// 不得恢复独立的右侧连接卡片。
    @Test func connectionPageHasNoSeparateChromecastCard() throws {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let settingsSource = try String(
            contentsOf: root.appendingPathComponent("Sources/RemoteMic/SettingsView.swift"),
            encoding: .utf8
        )
        let modelSource = try String(
            contentsOf: root.appendingPathComponent("Sources/RemoteMic/BridgeAppModel.swift"),
            encoding: .utf8
        )

        #expect(!settingsSource.contains("chromecastConnectionCard"))
        #expect(!modelSource.contains("isChromecastHIDPresent"))
        #expect(settingsSource.contains("connectionRemotePhoto"))
    }

    @Test func connectionPageShowsVoiceKeyCompatibilityWarningOnlyFromModelState() throws {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let settingsSource = try String(
            contentsOf: root.appendingPathComponent("Sources/RemoteMic/SettingsView.swift"),
            encoding: .utf8
        )

        #expect(settingsSource.contains("model.voiceKeyCompatibilityWarning"))
        #expect(settingsSource.contains("model.refreshVoiceKeyCompatibilityWarning()"))
        #expect(settingsSource.contains("model.recheckRemoteInput()"))
        #expect(settingsSource.contains("warning.messageKey"))
        #expect(settingsSource.contains("connection.voice_key_compatibility.title"))
    }

    @Test func everyHardwareMappingPageUsesTheSharedHostEditor() throws {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let settingsSource = try String(
            contentsOf: root.appendingPathComponent("Sources/RemoteMic/SettingsView.swift"),
            encoding: .utf8
        )
        let packageSource = try String(
            contentsOf: root.appendingPathComponent("Package.swift"),
            encoding: .utf8
        )
        #expect(settingsSource.contains("#if SAYALL_SIRI_REMOTE_ENABLED && canImport(SayAllSiriRemote)"))
        #expect(settingsSource.contains("siriRemoteMappingPage"))
        #expect(settingsSource.contains("model.isAppleSiriRemote"))
        #expect(settingsSource.contains("SiriRemoteMappingCanvas("))
        // Siri 画布与共享画布共用继承/显式/不可用来源和主题色语义。
        #expect(settingsSource.contains("SAYALL_SIRI_PROFILE_ACTION_STYLE"))
        #expect(settingsSource.contains("siriRemoteCanvasActionSource"))
        #expect(settingsSource.contains("siriRemoteCanvasActionConfigured"))
        #expect(packageSource.contains("SAYALL_SIRI_PROFILE_ACTION_STYLE"))
        #expect(settingsSource.contains("private func hardwareMappingPage<HardwareCanvas: View>"))
        #expect(settingsSource.components(separatedBy: "hardwareMappingPage").count >= 4)
        #expect(settingsSource.components(separatedBy: "mappingEditorPanel(target)").count == 2)
        #expect(packageSource.contains("SAYALL_SIRI_REMOTE_ENABLED"))
        #expect(packageSource.contains("SAYALL_SIRI_REMOTE_PACKAGE_PATH"))
    }

    @Test func siriRemoteAddsPlayPauseAndMuteWithoutExpandingXiaomiLayout() {
        #expect(RemoteButton.xiaomiCases.count == 12)
        #expect(!RemoteButton.xiaomiCases.contains(.playPause))
        #expect(!RemoteButton.xiaomiCases.contains(.mute))
        #expect(RemoteButton.allCases.contains(.playPause))
        #expect(RemoteButton.allCases.contains(.mute))
    }

    @Test func permissionRecoveryRequestsMissingPermissionsAndOpensExactSystemSettings() {
        #expect(SettingsPageBehavior.permissionAction(for: .inputMonitoring, isGranted: false) == .request)
        #expect(SettingsPageBehavior.permissionAction(for: .accessibility, isGranted: false) == .request)
        #expect(SettingsPageBehavior.permissionAction(for: .automation, isGranted: false) == .request)
        #expect(SettingsPageBehavior.permissionAction(for: .bluetooth, isGranted: false) == .openSystemSettings(
            "x-apple.systempreferences:com.apple.BluetoothSettings"
        ))
        #expect(SettingsPageBehavior.bluetoothPrivacyAction == .openSystemSettings(
            "x-apple.systempreferences:com.apple.preference.security?Privacy_Bluetooth"
        ))
        #expect(SettingsPageBehavior.permissionAction(for: .inputMonitoring, isGranted: true) == .openSystemSettings(
            "x-apple.systempreferences:com.apple.preference.security?Privacy_ListenEvent"
        ))
        #expect(SettingsPageBehavior.permissionAction(for: .accessibility, isGranted: true) == .openSystemSettings(
            "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility"
        ))
        #expect(SettingsPageBehavior.permissionAction(for: .automation, isGranted: true) == .openSystemSettings(
            "x-apple.systempreferences:com.apple.preference.security?Privacy_Automation"
        ))

        var requestCount = 0
        var openedURLs: [String] = []
        SettingsPageBehavior.perform(
            .request,
            requestPermission: { requestCount += 1 },
            openSystemSettings: { openedURLs.append($0) }
        )
        SettingsPageBehavior.perform(
            SettingsPageBehavior.permissionAction(for: .accessibility, isGranted: true),
            requestPermission: { requestCount += 1 },
            openSystemSettings: { openedURLs.append($0) }
        )

        #expect(requestCount == 1)
        #expect(openedURLs == [
            "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility",
        ])
        #expect(SettingsPermissionAction.request.titleKey == "permission.action.request")
        #expect(SettingsPageBehavior.permissionAction(
            for: .inputMonitoring,
            isGranted: true
        ).titleKey == "permission.action.open_settings")
    }

    @Test func backgroundItemPermissionRoutesRecoveryAndDescribesEveryState() {
        #expect(SettingsPageBehavior.permissionAction(
            for: .backgroundItem,
            isGranted: false
        ) == .openLoginItems)
        #expect(SettingsPageBehavior.permissionAction(
            for: .backgroundItem,
            isGranted: true
        ) == .openLoginItems)
        #expect(SettingsPermissionAction.openLoginItems.titleKey == "permission.action.open_settings")

        var requestCount = 0
        var openedURLs: [String] = []
        var openedLoginItems = 0
        SettingsPageBehavior.perform(
            .openLoginItems,
            requestPermission: { requestCount += 1 },
            openSystemSettings: { openedURLs.append($0) },
            openLoginItems: { openedLoginItems += 1 }
        )
        #expect(requestCount == 0)
        #expect(openedURLs.isEmpty)
        #expect(openedLoginItems == 1)

        let states: [(
            SettingsBackgroundItemState,
            String,
            String,
            PermissionVisualState
        )] = [
            (
                .unknown,
                "permission.status.checking",
                "permission.background_item.checking_description",
                .checking
            ),
            (
                .notConfigured,
                "permission.status.not_configured",
                "permission.background_item.not_configured_description",
                .notEnabled
            ),
            (
                .enabled,
                "permission.status.enabled",
                "permission.background_item.description",
                .granted
            ),
            (
                .disabled,
                "permission.status.disabled",
                "permission.background_item.disabled_description",
                .disabled
            ),
            (
                .unavailable,
                "permission.status.unavailable",
                "permission.background_item.unavailable_description",
                .unavailable
            ),
        ]
        for (state, statusKey, descriptionKey, visualState) in states {
            #expect(state.statusTitleKey == statusKey)
            #expect(state.descriptionKey == descriptionKey)
            #expect(state.visualState == visualState)
        }
    }

    @Test func settingsPageShowsBackgroundItemBelowAutomationWithRecoveryActions() throws {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let settingsSource = try String(
            contentsOf: root.appendingPathComponent("Sources/RemoteMic/SettingsView.swift"),
            encoding: .utf8
        )
        let start = try #require(settingsSource.range(of: "private var inlinePermissionsSection"))
        let end = try #require(settingsSource.range(
            of: "private var inlineDiagnosticsSection",
            range: start.upperBound..<settingsSource.endIndex
        ))
        let permissionSection = settingsSource[start.lowerBound..<end.lowerBound]
        let automation = try #require(permissionSection.range(of: "for: .automation"))
        let backgroundItem = try #require(permissionSection.range(of: "for: .backgroundItem"))

        #expect(automation.lowerBound < backgroundItem.lowerBound)
        #expect(permissionSection.contains("if macroFeature.supportsBackgroundItemPermission"))
        #expect(permissionSection.contains("permission.background_item.title"))
        #expect(permissionSection.contains("secondaryActionDisabled: isRecheckingBackgroundItemPermission"))
        #expect(permissionSection.contains("refreshBackgroundItemPermission(showProgress: true)"))
        #expect(settingsSource.contains("openLoginItems: macroFeature.openBackgroundItemSettings"))
        #expect(settingsSource.contains("isRecheckingBackgroundItemPermission = true"))
        #expect(settingsSource.contains("permission.status.checking"))
        #expect(settingsSource.contains("permission.background_item.recheck"))
        #expect(!settingsSource.contains("\"permission.status.not_enabled\""))
    }

    @Test func backgroundItemBridgeAndScreenshotFixtureUseExplicitStates() async throws {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let packageSource = try String(
            contentsOf: root.appendingPathComponent("Package.swift"),
            encoding: .utf8
        )
        let integrationSource = try String(
            contentsOf: root.appendingPathComponent("Sources/RemoteMic/MacroFeatureIntegration.swift"),
            encoding: .utf8
        )
        let rendererSource = try String(
            contentsOf: root.appendingPathComponent("Sources/RemoteMic/SettingsScreenshotRenderer.swift"),
            encoding: .utf8
        )

        #expect(packageSource.contains("SAYALL_MACRO_BACKGROUND_ITEM_PERMISSION"))
        #expect(packageSource.contains("(2, 29, 0)"))
        #expect(integrationSource.contains(
            "#if canImport(SayAllMacroRemoteMic) && SAYALL_MACRO_BACKGROUND_ITEM_PERMISSION"
        ))
        #expect(integrationSource.contains("feature.recheckBackgroundItemPermission()"))
        #expect(integrationSource.contains("feature.openBackgroundItemSettings()"))
        #expect(rendererSource.contains("REMOTE_MIC_SETTINGS_SCREENSHOT_BACKGROUND_ITEM"))
        #expect(rendererSource.contains("setBackgroundItemPermissionForScreenshot"))
    }

    @MainActor @Test func backgroundItemScreenshotFixtureOverridesLiveLookup() async {
        let macroFeature = MacroFeatureIntegration(localeIdentifier: "zh-Hans")
        macroFeature.setBackgroundItemPermissionForScreenshot(.disabled)
        #expect(macroFeature.supportsBackgroundItemPermission)
        #expect(macroFeature.backgroundItemPermission == .disabled)
        #expect(await macroFeature.recheckBackgroundItemPermission() == .disabled)
    }

    @Test func hostEntryForwardsMacroBackgroundWakeBeforeStartingApp() throws {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let appSource = try String(
            contentsOf: root.appendingPathComponent("Sources/RemoteMic/RemoteMicApp.swift"),
            encoding: .utf8
        )
        let hook = try #require(appSource.range(
            of: "#if canImport(SayAllMacroRemoteMic) && SAYALL_MACRO_BACKGROUND_ITEM_PERMISSION"
        ))
        let main = try #require(appSource.range(of: "static func main()"))
        let agentConfigure = try #require(appSource.range(of: "\"--agent-configure\""))
        let wake = try #require(appSource.range(
            of: "MacroBackgroundWakeCommand.runIfRequested()"
        ))
        #expect(main.lowerBound < hook.lowerBound)
        #expect(hook.lowerBound < wake.lowerBound)
        #expect(wake.lowerBound < agentConfigure.lowerBound)
    }

    @Test func automationAuthorizationOutcomesRouteToGrantDeniedRecoveryOrRefresh() {
        #expect(SettingsPageBehavior.automationAuthorizationResult(
            for: .authorized(isDark: true)
        ) == .granted)
        #expect(SettingsPageBehavior.automationAuthorizationResult(
            for: .authorized(isDark: false)
        ) == .granted)
        #expect(SettingsPageBehavior.automationAuthorizationResult(
            for: .permissionDenied
        ) == .denied)
        #expect(SettingsPageBehavior.automationAuthorizationResult(
            for: .timedOut
        ) == .refresh)
        #expect(SettingsPageBehavior.automationAuthorizationResult(
            for: .failed
        ) == .refresh)
    }

    @Test func toggleDarkModeCardRoutesDeniedAuthorizationToRecovery() throws {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let source = try String(
            contentsOf: root.appendingPathComponent("Sources/RemoteMic/SettingsView.swift"),
            encoding: .utf8
        )
        let cardStart = try #require(source.range(of: "if action == .toggleDarkMode"))
        let cardEnd = try #require(
            source.range(of: "if action.isMouseMove", range: cardStart.upperBound..<source.endIndex)
        )
        let cardHandler = source[cardStart.upperBound..<cardEnd.lowerBound]
        #expect(cardHandler.contains("requestAutomationPermission()"))
        #expect(!cardHandler.contains("model.requestSystemAppearanceAuthorization"))

        let presenterStart = try #require(
            source.range(of: "private func presentAutomationPermissionDenied()")
        )
        let presenterEnd = try #require(
            source.range(
                of: "private func clearAutomationDeniedNotice()",
                range: presenterStart.upperBound..<source.endIndex
            )
        )
        let presenter = source[presenterStart.upperBound..<presenterEnd.lowerBound]
        #expect(presenter.contains(
            "openSettingsURL(SystemAppearanceController.automationSettingsURL)"
        ))
        #expect(presenter.contains("\"permission.automation.denied_notice\""))
        #expect(presenter.contains("dismissal: .manual"))
    }

    @Test func diagnosticSummaryCopiesOnlyDeterministicSanitizedStatus() {
        let snapshot = SettingsDiagnosticSnapshot(
            appVersion: "1.9.22 (183)",
            bluetoothGranted: true,
            inputMonitoringGranted: false,
            accessibilityGranted: true,
            runtimeLogAvailable: true
        )
        var pastedValues: [String] = []
        var auditLogs: [String] = []

        SettingsPageBehavior.copyDiagnosticSummary(
            snapshot,
            writeToPasteboard: { pastedValues.append($0) },
            writeAuditLog: { auditLogs.append($0) }
        )

        #expect(pastedValues == [[
            "SayAll settings diagnostics",
            "app_version=1.9.22 (183)",
            "permission_bluetooth=true",
            "permission_input_monitoring=false",
            "permission_accessibility=true",
            "runtime_log_available=true",
        ].joined(separator: "\n")])
        #expect(auditLogs == [
            "SETTINGS DIAGNOSTICS copied permission_bluetooth=true " +
                "permission_input_monitoring=false permission_accessibility=true",
        ])

        let copiedText = pastedValues[0].lowercased()
        for forbiddenField in ["/users/", "device_id", "transcript", "audio_content", "app_path"] {
            #expect(!copiedText.contains(forbiddenField))
        }
    }

    @Test func legacyPermissionNavigationResolvesToTheConsolidatedSettingsPage() {
        #expect(SettingsPageBehavior.visibleSection(for: .permissions) == .about)
        for section in SettingsSection.allCases where section != .permissions {
            #expect(SettingsPageBehavior.visibleSection(for: section) == section)
        }
    }

    @Test func settingsRouteIsTheConsolidatedSettingsPage() throws {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let source = try String(
            contentsOf: root.appendingPathComponent("Sources/RemoteMic/SettingsView.swift"),
            encoding: .utf8
        )

        #expect(source.contains("case .about: return \"settings.section.settings\""))
        #expect(source.contains("switch SettingsPageBehavior.visibleSection(for: selectedSection)"))
        #expect(source.contains("performPermissionAction(inputMonitoringAction)"))
        #expect(source.contains("SettingsPageBehavior.copyDiagnosticSummary("))
        #expect(source.contains("Text(verbatim: localization.text(\"settings.permissions.title\"))"))
        #expect(source.contains("Text(verbatim: localization.text(\"settings.general.title\"))"))
        #expect(source.contains("Button(localization.text(\"about.configuration.export\"), action: exportConfiguration)"))
        #expect(source.contains("Button(localization.text(\"about.configuration.import\"), action: importConfiguration)"))
        #expect(source.contains("about.preferences.show_status_bar_icon"))
        #expect(source.contains("about.preferences.launch_at_login"))
        #expect(source.contains("about.preferences.open_main_window_at_launch"))
        #expect(source.contains("diagnostics.logs.copy_summary"))
        #expect(source.contains("about.version.release_notes_title"))
    }

    @Test func applicationEditMenuPreservesStandardTextEditingShortcuts() throws {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let appSource = try String(
            contentsOf: root.appendingPathComponent("Sources/RemoteMic/RemoteMicApp.swift"),
            encoding: .utf8
        )
        for key in ["copy:", "paste:", "cut:", "undo:", "redo:", "selectAll:"] {
            #expect(appSource.contains("action: \"\(key)\""))
        }
        #expect(appSource.contains("item.target = nil"))
        #expect(appSource.contains("common.action.copy"))
        #expect(appSource.contains("common.action.select_all"))
    }

    @Test func versionTapRevealRequiresFiveConsecutiveTaps() {
        var counter = VersionTapRevealCounter()

        for expectedCount in 1...4 {
            let revealed = counter.registerTap()
            #expect(!revealed)
            #expect(counter.tapCount == expectedCount)
        }

        let revealed = counter.registerTap()
        #expect(revealed)
        #expect(counter.tapCount == 0)
        let revealedAgain = counter.registerTap()
        #expect(!revealedAgain)
        #expect(counter.tapCount == 1)
    }

    @Test func privateFeatureFallbackRemainsCompletelyHiddenWithoutPackage() {
        #if !canImport(SayAllAI)
        let privateFeature = PrivateFeatureIntegration(localeIdentifier: "zh-Hans")

        #expect(!privateFeature.isAvailable)
        #expect(!privateFeature.isFeatureVisible)
        #expect(!privateFeature.shouldShowEnrollment)
        #endif
    }

    @Test func membershipFeatureRequiresExplicitServiceConfiguration() {
        let membershipFeature = MembershipFeatureIntegration(configuration: nil)

        #expect(!membershipFeature.isFeatureVisible)
        #expect(membershipFeature.buttonProfilesAccessDecision == .unavailable)
    }

    @Test func serviceEnvironmentLivesInGeneralSettingsPageOutsideMembership() throws {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let settingsSource = try String(
            contentsOf: root.appendingPathComponent("Sources/RemoteMic/SettingsView.swift"),
            encoding: .utf8
        )
        let integrationSource = try String(
            contentsOf: root.appendingPathComponent(
                "Sources/RemoteMic/MembershipFeatureIntegration.swift"
            ),
            encoding: .utf8
        )
        #expect(!settingsSource.contains("case serviceEnvironment"))
        #expect(!settingsSource.contains("case .serviceEnvironment:"))
        #expect(settingsSource.contains("static let membership = SettingsSection"))
        #expect(settingsSource.contains("case .membership:"))
        #expect(settingsSource.contains("if membershipFeature.isEnvironmentSettingsVisible"))
        #expect(settingsSource.contains("membershipFeature.serviceEnvironmentSettingsView()"))
        #expect(integrationSource.contains("func serviceEnvironmentSettingsView()"))
        #expect(integrationSource.contains("adapter?.serviceEnvironmentSettingsView()"))
    }

    @Test func publicHostDoesNotOwnServiceEnvironmentConfiguration() throws {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let membership = try String(
            contentsOf: root.appendingPathComponent(
                "Sources/RemoteMic/MembershipFeatureIntegration.swift"
            ),
            encoding: .utf8
        )
        #expect(!membership.contains("ServiceEnvironment"))
        #expect(!membership.contains("membership-staging.sayall.app"))
        #expect(!membership.contains("keychainNamespace"))
    }

    @Test func commerceBridgeKeepsPrivateCodeOptionalAndRoutesEveryRemoteSource() throws {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let package = try String(
            contentsOf: root.appendingPathComponent("Package.swift"),
            encoding: .utf8
        )
        let membership = try String(
            contentsOf: root.appendingPathComponent(
                "Sources/RemoteMic/MembershipFeatureIntegration.swift"
            ),
            encoding: .utf8
        )
        let macro = try String(
            contentsOf: root.appendingPathComponent(
                "Sources/RemoteMic/MacroFeatureIntegration.swift"
            ),
            encoding: .utf8
        )
        let model = try String(
            contentsOf: root.appendingPathComponent("Sources/RemoteMic/BridgeAppModel.swift"),
            encoding: .utf8
        )
        let settings = try String(
            contentsOf: root.appendingPathComponent("Sources/RemoteMic/SettingsView.swift"),
            encoding: .utf8
        )

        #expect(package.contains("SAYALL_MEMBERSHIP_ADAPTER_PACKAGE_PATH"))
        #expect(package.contains("membership source packages are not supported"))
        #expect(package.contains("SAYALL_PRIVATE_ARTIFACT_PACKAGE_PATH"))
        #expect(package.contains("SAYALL_COMBINATION_ACTIONS_PATH"))
        #expect(package.contains("SAYALL_BUTTON_PROFILES_PACKAGE_PATH"))
        #expect(package.contains("SAYALL_BUTTON_PROFILES_PACKAGE_PATH requires SAYALL_COMBINATION_ACTIONS_PATH"))
        #expect(package.contains("private artifacts cannot be combined with private source packages"))
        #expect(package.contains("SayAllMembershipHostAdapter"))
        #expect(package.contains("SAYALL_MEMBERSHIP_ENABLED"))
        #expect(!package.contains("membershipAdapterPackagePath"))
        #expect(!package.contains(".product(name: \"SayAllMembershipCore\""))
        #expect(!package.contains(".product(name: \"SayAllMembershipUI\""))
        #expect(membership.contains("#if SAYALL_MEMBERSHIP_ENABLED && canImport(SayAllMembershipHostAdapter)"))
        #expect(membership.contains("import SayAllMembershipHostAdapter"))
        #expect(!membership.contains("import SayAllMembershipCore"))
        #expect(!membership.contains("import SayAllMembershipUI"))
        #expect(membership.contains("AnyView(EmptyView())"))
        #expect(membership.contains("@unknown default:"))
        #expect(macro.contains("func executeBoundAction("))
        #expect(macro.contains("#if canImport(SayAllButtonProfiles)"))
        #expect(!macro.contains("canImport(SayAllMembershipCore)"))
        #expect(macro.contains(".chromecastVoiceRemote"))
        #expect(macro.contains("buttonProfilesFeature.executeBoundAction("))
        #expect(macro.contains("feature.executeBoundMacro("))
        #expect(macro.contains("return false"))
        #expect(model.contains("overrideActionPerformer:"))
        #expect(model.contains("performButtonProfileBoundAction("))
        #expect(model.contains("private func performMobileConfiguredAction("))
        #expect(model.contains("webRemoteClient.onCommand"))
        #expect(model.contains("webRemoteClient.onButtonEvent"))
        #expect(model.contains("JSONDecoder().decode(ConfiguredButtonAction.self, from: payload)"))
        #expect(settings.contains("case .macros: macroFeatureVisible"))
        #expect(settings.contains("case .buttonProfiles: buttonProfilesVisible"))
        #expect(settings.contains("case .membership: membershipVisible"))

        #if !canImport(SayAllMacroRemoteMic) && !canImport(SayAllButtonProfiles)
        let macroFeature = MacroFeatureIntegration(localeIdentifier: "zh-Hans")
        #expect(!macroFeature.executeBoundAction(
            profileID: nil,
            button: .menu,
            trigger: .singleClick,
            hostActionPerformer: { _ in true },
            shortcutPerformer: { _, _ in true }
        ))
        #endif
    }

    @Test func nearbyMobileListenerOnlyStartsFromAUserConnectionEntry() throws {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let source = try String(
            contentsOf: root.appendingPathComponent("Sources/RemoteMic/BridgeAppModel.swift"),
            encoding: .utf8
        )

        let startup = try #require(source.range(of: "func startIfNeeded()"))
        let stop = try #require(source.range(
            of: "func stop()",
            range: startup.upperBound..<source.endIndex
        ))
        let startupSource = source[startup.lowerBound..<stop.lowerBound]
        #expect(!startupSource.contains("phoneRemoteServer.start()"))
        #expect(!startupSource.contains("watchBluetoothServer.start()"))

        let phoneEntry = try #require(source.range(of: "func enablePhoneRemoteConnection()"))
        let watchEntry = try #require(source.range(
            of: "func enableWatchRemoteConnection()",
            range: phoneEntry.upperBound..<source.endIndex
        ))
        let phoneEntrySource = source[phoneEntry.lowerBound..<watchEntry.lowerBound]
        #expect(phoneEntrySource.contains("isPhoneRemoteConnectionEnabled = true"))
        #expect(phoneEntrySource.contains("updateNearbyRemoteLifecycle(reason: \"enabled_by_user\")"))
        #expect(phoneEntrySource.contains("enabled: started && isPhoneRemoteConnectionEnabled"))
        #expect(source.contains("self?.phoneRemoteServer.start()"))
        #expect(source.contains("self?.watchBluetoothServer.start()"))

        let webEntry = try #require(source.range(
            of: "func enableWebRemoteConnection()",
            range: watchEntry.upperBound..<source.endIndex
        ))
        let watchEntrySource = source[watchEntry.lowerBound..<webEntry.lowerBound]
        #expect(watchEntrySource.contains("enablePhoneRemoteConnection()"))
        #expect(source.contains("func disablePhoneRemoteConnection()"))
        #expect(source.contains("phoneRemoteServer.stop()"))
        #expect(source.contains("watchBluetoothServer.stop()"))
        // 手机 / 网页收全量标题；Watch 走 BLE 通知、只看自定义键的小字典。
        #expect(source.contains("phoneRemoteServer.updateButtonTitles(titles)"))
        #expect(source.contains("webRemoteClient.updateButtonTitles(titles)"))
        #expect(source.contains("watchBluetoothServer.updateButtonTitles(watchTitles)"))
        #expect(source.contains("func togglePhoneRemoteConnection()"))
        #expect(source.contains("localization.text(\"connection.phone.cancel_waiting\")"))
        #expect(source.contains("response == .alertThirdButtonReturn"))
        #expect(source.contains("self.nearbyRemoteLifecycle.acceptsEvents(generation: generation)"))
        #expect(source.contains("guard self.isPhoneRemoteConnectionEnabled else"))
        #expect(source.contains("phoneRemoteServer.onInvitationChange"))
        #expect(source.contains("@Published private(set) var phoneRemoteInvitation"))
    }

    @Test func iphoneAndWatchVoiceSessionsRemainSourceIsolated() throws {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let source = try String(
            contentsOf: root.appendingPathComponent("Sources/RemoteMic/BridgeAppModel.swift"),
            encoding: .utf8
        )

        #expect(source.contains("case nearbyPhone"))
        #expect(source.contains("case nearbyWatch"))
        #expect(source.contains("phoneRemoteServer.onVoiceStartResult"))
        #expect(source.contains("source: .nearbyPhone,\n                    completion: completion"))
        #expect(source.contains("stopPhoneVoice(source: .nearbyPhone)"))
        #expect(source.contains("watchBluetoothServer.onVoiceStartResult"))
        #expect(source.contains("source: .nearbyWatch,\n                    completion: completion"))
        #expect(source.contains("stopPhoneVoice(source: .nearbyWatch)"))
        #expect(source.contains("case .deferUntilStopped"))
        #expect(source.contains("return .busy"))
        #expect(!source.contains("startPhoneVoice(source: .nearby)"))
    }

    @Test func mobileConnectionStatusMeetsFontAndSnapshotGates() throws {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let settingsSource = try String(
            contentsOf: root.appendingPathComponent("Sources/RemoteMic/SettingsView.swift"),
            encoding: .utf8
        )
        let appSource = try String(
            contentsOf: root.appendingPathComponent("Sources/RemoteMic/RemoteMicApp.swift"),
            encoding: .utf8
        )
        let rendererSource = try String(
            contentsOf: root.appendingPathComponent(
                "Sources/RemoteMic/SettingsScreenshotRenderer.swift"
            ),
            encoding: .utf8
        )

        #expect(!settingsSource.contains("Text(\"connection.phone.qr_badge\")"))

        let statusPill = try #require(settingsSource.range(of: "private struct StatusPill"))
        let statusPillBlock = settingsSource[statusPill.lowerBound...]
            .prefix(420)
        #expect(statusPillBlock.contains(".font(.system(size: 12, weight: .semibold))"))
        #expect(appSource.contains("REMOTE_MIC_SETTINGS_SCREENSHOT_DIR"))
        #expect(rendererSource.contains("width >= 800"))
        #expect(rendererSource.contains("height >= 650"))
        for section in ["connection", "mapping", "statistics", "about"] {
            #expect(rendererSource.contains(".\(section)"))
        }
        #expect(!rendererSource.contains("        .permissions,"))
    }

    @Test func mappingHeaderUsesCompactLayoutAtMinimumWindowWidth() throws {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let settingsSource = try String(
            contentsOf: root.appendingPathComponent("Sources/RemoteMic/SettingsView.swift"),
            encoding: .utf8
        )

        let mappingPage = try #require(settingsSource.range(of: "private var mappingPage: some View"))
        let sharedPage = try #require(settingsSource.range(
            of: "private func hardwareMappingPage<HardwareCanvas: View>",
            range: mappingPage.upperBound..<settingsSource.endIndex
        ))
        let editorPanel = try #require(settingsSource.range(
            of: "private func mappingEditorPanel",
            range: sharedPage.upperBound..<settingsSource.endIndex
        ))
        let mappingSource = settingsSource[sharedPage.lowerBound..<editorPanel.lowerBound]

        let headerStart = try #require(settingsSource.range(of: "private var mappingPageHeader"))
        let headerSource = settingsSource[headerStart.lowerBound..<mappingPage.lowerBound]
        let title = try #require(headerSource.range(of: "PageHeader(title:"))
        let subtitle = try #require(headerSource.range(of: "Text(localization.text(\"button_mapping.page.subtitle\"))"))
        let toggle = try #require(headerSource.range(of: "mappingHeaderToggle"))
        #expect(title.lowerBound < subtitle.lowerBound)
        #expect(subtitle.lowerBound < toggle.lowerBound)
        #expect(headerSource.contains("VStack(alignment: .leading, spacing: 6)"))
        #expect(!headerSource.contains("HStack(spacing: 16)"))
        // 卡片按底边对齐页头：底边固定后，页头到工具行的间距不再随控制器卡片高度变化。
        #expect(mappingSource.contains("HStack(alignment: .bottom, spacing: 14)"))
        #expect(!mappingSource.contains("HStack(alignment: .top, spacing: 14)"))
        // 页头参数见产品界面规范「Mac 设置窗口页头」：上 8 / 下 8。
        #expect(mappingSource.contains(".padding(.top, 8)"))
        #expect(mappingSource.contains(".padding(.bottom, 8)"))

        #expect(!mappingSource.contains("ViewThatFits(in: .horizontal)"))
        #expect(mappingSource.contains("private var mappingHeaderToggle"))
        #expect(!mappingSource.contains(".frame(width: 400)"))
        #expect(!mappingSource.contains(".frame(width: 320)"))
        #expect(mappingSource.contains(".frame(maxWidth: .infinity, alignment: .trailing)"))
        #expect(mappingSource.contains(".fixedSize(horizontal: true, vertical: false)"))

        #expect(settingsSource.contains("hardwareMappingPage {"))
        #expect(settingsSource.contains("mappingTouchSettingsPanel"))
    }

    /// 保存入口必须落在横向滚动区域之外，否则方案一多，它就会跟着方案左右漂移而不是右对齐。
    @Test func mappingProfileRowPinsTheSaveActionOutsideTheScrollingChips() throws {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let source = try String(
            contentsOf: root.appendingPathComponent("Sources/RemoteMic/SettingsView.swift"),
            encoding: .utf8
        )

        let selectorStart = try #require(source.range(of: "private var mappingProfileSelector"))
        let chipHelper = try #require(source.range(
            of: "private func mappingProfileChip",
            range: selectorStart.upperBound..<source.endIndex
        ))
        let rowSource = source[selectorStart.lowerBound..<chipHelper.lowerBound]

        let scrollChips = try #require(rowSource.range(of: "ScrollView(.horizontal"))
        let saveAction = try #require(rowSource.range(of: "mappingSaveAsProfileButton"))
        #expect(scrollChips.upperBound < saveAction.lowerBound)
        // 给滚动区域加 maxWidth: .infinity 会把它变成贪心视图，保存入口会被挤出右边界。
        #expect(!rowSource.contains(".frame(maxWidth: .infinity, alignment: .leading)"))
        // 滚动区域里的 Spacer 只会被压缩到最小长度，起不到右对齐作用。
        #expect(!rowSource.contains("Spacer(minLength:"))
        #expect(!rowSource.contains(".controlSize(.small)"))
        #expect(!rowSource.contains(".font(.system(size: 11))"))

        let saveButtonStart = try #require(source.range(of: "private var mappingSaveAsProfileButton"))
        let saveButtonEnd = try #require(source.range(
            of: "private func mappingMacroChoices",
            range: saveButtonStart.upperBound..<source.endIndex
        ))
        let saveButtonSource = source[saveButtonStart.lowerBound..<saveButtonEnd.lowerBound]
        // 保存、编辑、完成必须是同一份样式，切换方案时右侧只换文字，尺寸与描边不变。
        #expect(saveButtonSource.contains("mappingProfileRowButton("))

        let rowButtonStart = try #require(source.range(of: "private func mappingProfileRowButton"))
        let rowButtonSource = source[rowButtonStart.lowerBound..<saveButtonStart.lowerBound]
        // 中文标注字号不得小于 12pt，行内动作入口不能再退回 11pt 小号。
        #expect(rowButtonSource.contains(".font(.system(size: 12))"))
        // 入口只保留文字，不再带下载/编辑图标。
        #expect(!rowButtonSource.contains("square.and.arrow.down"))
        #expect(!rowButtonSource.contains("Image(systemName:"))
        #expect(rowButtonSource.contains(".fixedSize()"))
    }

    @Test func mappingSaveFailureCanRecoverCommittedValue() {
        var reloads = 0
        let result = ButtonMappingWriteRecovery.perform(write: { false }, reload: {
            reloads += 1
            return true
        }, matches: { true })
        #expect(result == .saved)
        #expect(reloads == 1)
    }

    /// 私有「默认」方案就是基础映射：行内只能出现一项，不能同时显示「基础映射」和「默认」。
    @Test func mappingProfileRowDoesNotDuplicateTheBaseEntry() throws {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let source = try String(
            contentsOf: root.appendingPathComponent("Sources/RemoteMic/SettingsView.swift"),
            encoding: .utf8
        )

        let selectorStart = try #require(source.range(of: "private var mappingProfileSelector"))
        let baseHelper = try #require(source.range(
            of: "private func baseMappingProfile",
            range: selectorStart.upperBound..<source.endIndex
        ))
        let rowSource = source[selectorStart.lowerBound..<baseHelper.lowerBound]

        // 基础映射项的名称优先取「默认」方案名，列表里只剩其余方案。
        #expect(rowSource.contains("baseProfile?.name ?? localization.text(\"button_mapping.base_profile\")"))
        #expect(rowSource.contains("ForEach(listedProfiles)"))
        #expect(!rowSource.contains("ForEach(macroFeature.mappingProfiles(device:"))
        // 组件无法区分可编辑性时回退到「基础映射 + 全部方案」，不能因此隐藏用户方案。
        #expect(rowSource.contains("baseMappingProfile(in: profiles)"))
        #expect(source.contains("profiles.first(where: \\.isDefault)"))
    }

    @Test func mappingProfileListStaysVisibleWithoutAutosaveInterface() throws {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let source = try String(
            contentsOf: root.appendingPathComponent("Sources/RemoteMic/SettingsView.swift"),
            encoding: .utf8
        )
        let integrationSource = try String(
            contentsOf: root.appendingPathComponent("Sources/RemoteMic/MacroFeatureIntegration.swift"),
            encoding: .utf8
        )

        let toolbarStart = try #require(source.range(of: "private var mappingProfileToolbar"))
        let canEditStart = try #require(source.range(
            of: "private var canEditMappingProfiles",
            range: toolbarStart.upperBound..<source.endIndex
        ))
        let selectorStart = try #require(source.range(
            of: "private var mappingProfileSelector",
            range: canEditStart.upperBound..<source.endIndex
        ))
        let baseHelper = try #require(source.range(
            of: "private func baseMappingProfile",
            range: selectorStart.upperBound..<source.endIndex
        ))
        let toolbarSource = source[toolbarStart.lowerBound..<canEditStart.lowerBound]
        let selectorSource = source[selectorStart.lowerBound..<baseHelper.lowerBound]

        // 方案列表、创建/复制入口不能绑定到新版自动保存接口；旧构件只把内容降为只读。
        #expect(!toolbarSource.contains("supportsMappingProfileAutosave"))
        #expect(source.contains("if macroFeature.isButtonProfilesVisible { mappingProfileToolbar }"))
        #expect(!selectorSource.contains("if macroFeature.supportsMappingProfileAutosave"))
        #expect(selectorSource.contains("if macroFeature.isButtonProfilesVisible"))
        #expect(selectorSource.contains("mappingSaveAsProfileButton"))
        #expect(integrationSource.contains("buttonProfilesFeature.profiles(for: device)"))
        #expect(integrationSource.contains("rawProfileBinding(device: device, profile: profile"))
        #expect(integrationSource.contains("createLegacyMappingProfile"))
        #expect(integrationSource.contains("legacyProfileHoldMode"))
        // 钉住的组合动作版本过期时仍必须可编辑；只在宏已被删除时降为只读。
        #expect(integrationSource.contains("editable = feature.savedMacroVersion(id: reference.macroID) != nil"))
        #expect(integrationSource.contains("supportedProfileHoldModes"))
        // 执行回退不能把宏库初次加载窗口或失效 focus 目标误判成可执行覆盖。
        #expect(integrationSource.contains("feature.hasLoadedLibrary, feature.savedMacroVersion"))
        #expect(integrationSource.contains("case .unavailable = buttonProfilesFeature.displayBinding("))
    }

    @Test func mappingProfileBindingStateAndClearEntryStayAvailable() throws {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let source = try String(
            contentsOf: root.appendingPathComponent("Sources/RemoteMic/SettingsView.swift"),
            encoding: .utf8
        )
        // 继承/显式/不可用必须在编辑区可见，并且不可用覆盖可以单独清除。
        #expect(source.contains("mappingProfileBindingControl(button: target.button, trigger: target.trigger)"))
        #expect(source.contains("\"button_mapping.binding.inherited\""))
        // 网格每键摘要显示实际动作，重复的“继承：”前缀只允许留在编辑区状态行。
        #expect(!source.contains("button_mapping.binding.inherited_prefix"))
        #expect(source.contains("\"button_mapping.binding.clear_override\""))
        #expect(source.contains("private func clearMappingOverride(button: RemoteButton, trigger: ButtonTrigger)"))
        #expect(source.contains("macroFeature.profileBindingMatches(nil, profile: profile"))
        // 引用失效时执行回退基础映射，编辑区允许直接替换，并有一次清理全部失效覆盖的入口。
        #expect(source.contains("button_mapping.binding.unavailable_detail"))
        #expect(source.contains("button_mapping.profile_unavailable.clear"))
        #expect(source.contains("private func clearUnavailableProfileBindings("))
        // 只有原始绑定存在时才算可清理的失效覆盖，整份方案读取失败不能被误报。
        #expect(source.contains("macroFeature.rawProfileBinding("))
        // 卡片显示基础回退，但主题色仍标为失效；按住判断使用同一个基础动作。
        #expect(source.contains("private func mappingActionIsConfigured("))
        #expect(source.contains("case .inherited, .unavailable:"))
        #expect(source.contains("case .unavailable: return true"))
        let canvas = try String(
            contentsOf: root.appendingPathComponent("Sources/RemoteMic/RemoteMappingCanvas.swift"),
            encoding: .utf8
        )
        #expect(canvas.contains("exclamationmark.triangle.fill"))
        #expect(canvas.contains("button_mapping.binding.unavailable_short"))
        // 会员只读门禁不能因直接修改而丢失。
        #expect(source.contains("return !macroFeature.supportsMappingProfileAutosave || !canEditMappingProfiles"))
        #expect(source.contains("guard !isMappingProfilePreviewOnly else { return false }"))
        #expect(source.contains("guard macroFeature.canUseMappingProfiles else { return false }"))
        #expect(source.contains("membershipFeature.buttonProfilesAccessDecision"))
        #expect(source.contains("mappingSaveAsProfileButton.disabled(!canEditMappingProfiles)"))
        #expect(source.contains("if editingMappingProfileID != nil && membershipCanUnlock"))
        // 方案里的按住只暴露组件能持久化的模式，并说明方向键按住属于默认方案。
        #expect(source.contains("macroFeature.supportedProfileHoldModes"))
        #expect(source.contains("button_mapping.hold.profile_repeat_only"))
    }

    @Test func profileDisabledBindingReadsAsNotSet() throws {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let source = try String(
            contentsOf: root.appendingPathComponent("Sources/RemoteMic/SettingsView.swift"),
            encoding: .utf8
        )
        let zh = try String(
            contentsOf: root.appendingPathComponent("Resources/zh-Hans.lproj/Localizable.strings"),
            encoding: .utf8
        )
        let en = try String(
            contentsOf: root.appendingPathComponent("Resources/en.lproj/Localizable.strings"),
            encoding: .utf8
        )
        // 方案里的 disabled 表示“本方案未设置动作”，不是禁用按键。
        #expect(source.contains("\"button_mapping.action.profile_not_set\""))
        #expect(!source.contains("button_mapping.action.profile_disabled"))
        #expect(!source.contains("button_mapping.action.profile_not_set_detail"))
        #expect(zh.contains("\"button_mapping.action.profile_not_set\" = \"未设置\";"))
        #expect(en.contains("\"button_mapping.action.profile_not_set\" = \"Not set\";"))
        // 基础映射的“无动作”和“禁用”保持独立，不改写它们的含义。
        #expect(zh.contains("\"button_mapping.action.not_set\" = \"无动作\";"))
        #expect(zh.contains("\"button_mapping.action.no_action\" = \"禁用\";"))
    }

    @Test func profileHoldSummaryUsesTheViewedProfileAction() throws {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let source = try String(
            contentsOf: root.appendingPathComponent("Sources/RemoteMic/SettingsView.swift"),
            encoding: .utf8
        )
        let integration = try String(
            contentsOf: root.appendingPathComponent("Sources/RemoteMic/MacroFeatureIntegration.swift"),
            encoding: .utf8
        )
        // 方案页可能浏览 A 方案，而按键页正在编辑 B 方案；按住标签必须按浏览的方案解析动作。
        #expect(source.contains("ProfileHoldPresentationResolver.resolve("))
        #expect(source.contains("profileHoldPresentation(for: button"))
        #expect(source.contains("holdModeProvider:"))
        #expect(integration.contains("holdModeProvider:"))
    }

    @Test func nonMemberMappingHeaderUsesContextualMembershipCTA() throws {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let source = try String(
            contentsOf: root.appendingPathComponent("Sources/RemoteMic/SettingsView.swift"),
            encoding: .utf8
        )
        let zh = try String(
            contentsOf: root.appendingPathComponent("Resources/zh-Hans.lproj/Localizable.strings"),
            encoding: .utf8
        )
        let en = try String(
            contentsOf: root.appendingPathComponent("Resources/en.lproj/Localizable.strings"),
            encoding: .utf8
        )
        let renderer = try String(
            contentsOf: root.appendingPathComponent("Sources/RemoteMic/SettingsScreenshotRenderer.swift"),
            encoding: .utf8
        )

        let gate = try #require(source.range(of: "private var showsMappingProfileMembershipCTA"))
        let gateEnd = try #require(source.range(
            of: "private func clearMappingSaveFeedback",
            range: gate.upperBound..<source.endIndex
        ))
        let gateSource = source[gate.lowerBound..<gateEnd.lowerBound]
        #expect(gateSource.contains("membershipFeature.isFeatureVisible"))
        #expect(gateSource.contains("membershipFeature.buttonProfilesAccessDecision == .requiresPlus"))
        #expect(gateSource.contains("!canEditMappingProfiles"))

        let cta = try #require(source.range(of: "private var mappingProfileMembershipCTA"))
        let ctaEnd = try #require(source.range(
            of: "private func mappingMacroChoices",
            range: cta.upperBound..<source.endIndex
        ))
        let ctaSource = source[cta.lowerBound..<ctaEnd.lowerBound]
        #expect(ctaSource.contains("selectedSection = .membership"))
        #expect(ctaSource.contains("MEMBERSHIP ENTRY source=mapping_profile_toolbar"))
        #expect(ctaSource.contains("button_mapping.profile.membership.open"))

        #expect(source.contains("if showsMappingProfileMembershipCTA {"))
        #expect(source.contains("mappingSaveAsProfileButton.disabled(!canEditMappingProfiles)"))
        #expect(source.contains("\"button_mapping.profile.membership.create_hint\""))
        #expect(source.contains("\"button_mapping.profile.membership.copy_hint\""))
        #expect(zh.contains("\"button_mapping.profile.membership.create_hint\" = \"开通后可创建新方案\";"))
        #expect(zh.contains("\"button_mapping.profile.membership.copy_hint\" = \"开通后可复制当前方案\";"))
        #expect(zh.contains("\"button_mapping.profile.membership.open\" = \"开通会员\";"))
        #expect(en.contains("\"button_mapping.profile.membership.create_hint\" = \"Membership unlocks new profiles\";"))
        #expect(en.contains("\"button_mapping.profile.membership.copy_hint\" = \"Membership unlocks profile copies\";"))
        #expect(en.contains("\"button_mapping.profile.membership.open\" = \"Open membership\";"))
        #expect(renderer.contains("REMOTE_MIC_SETTINGS_SCREENSHOT_MEMBERSHIP_ACCESS"))
        #expect(renderer.contains("applyScreenshotState("))
    }

    @Test func remoteMappingScrollsResetWhenSwitchingProfilesAndConnectionPhotoFollowsModel() throws {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let source = try String(
            contentsOf: root.appendingPathComponent("Sources/RemoteMic/SettingsView.swift"),
            encoding: .utf8
        )
        let connectionPanel = try #require(source.range(of: "private var connectionDevicePanel"))
        let mappingPage = try #require(source.range(
            of: "private var mappingPage",
            range: connectionPanel.upperBound..<source.endIndex
        ))
        let connectionSource = source[connectionPanel.lowerBound..<mappingPage.lowerBound]
        #expect(connectionSource.contains("private var connectionRemotePhoto"))
        #expect(connectionSource.contains("SiriRemoteConnectionPhoto()"))

        let mappingEnd = try #require(source.range(
            of: "private func mappingEditorPanel",
            range: mappingPage.upperBound..<source.endIndex
        ))
        let mappingSource = source[mappingPage.lowerBound..<mappingEnd.lowerBound]
        #expect(mappingSource.contains(".id(settings.selectedRemoteProfileID)"))
        #expect(mappingSource.components(
            separatedBy: ".id(settings.selectedRemoteProfileID)"
        ).count == 2)
    }

    @Test func connectionPageFallsBackToAnOnlineRemoteWhenSelectionIsOffline() throws {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let settingsSource = try String(
            contentsOf: root.appendingPathComponent("Sources/RemoteMic/SettingsView.swift"),
            encoding: .utf8
        )
        let connectionPage = try #require(settingsSource.range(of: "private var connectionPage"))
        let componentInstallation = try #require(settingsSource.range(
            of: "private var showsAppleRemoteComponentInstallation",
            range: connectionPage.upperBound..<settingsSource.endIndex
        ))
        let connectionSource = settingsSource[
            connectionPage.lowerBound..<componentInstallation.lowerBound
        ]
        #expect(connectionSource.contains("model.selectConnectedRemoteForConnectionPage()"))
        #expect(connectionSource.contains(".onChange(of: model.connectedRemoteProfileIDs)"))

        let modelSource = try String(
            contentsOf: root.appendingPathComponent("Sources/RemoteMic/BridgeAppModel.swift"),
            encoding: .utf8
        )
        let fallbackMethod = try #require(modelSource.range(
            of: "func selectConnectedRemoteForConnectionPage()"
        ))
        let fallbackMethodEnd = try #require(modelSource.range(
            of: "\n    }",
            range: fallbackMethod.upperBound..<modelSource.endIndex
        ))
        let fallbackSource = modelSource[
            fallbackMethod.lowerBound..<fallbackMethodEnd.lowerBound
        ]
        #expect(fallbackSource.contains("!remoteSelectionWasManual"))
        #expect(fallbackSource.contains("!isWaitingForPreviousRemote"))
        #expect(fallbackSource.contains("isRemoteConnected(selectedID)"))
        #expect(fallbackSource.contains("applyConnectedRemoteFallback(trigger: \"connection_page\")"))
    }

    @Test func voiceInputPageOwnsTheVoiceControlsWithoutFooterActions() throws {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let settingsSource = try String(
            contentsOf: root.appendingPathComponent("Sources/RemoteMic/SettingsView.swift"),
            encoding: .utf8
        )
        let voiceSource = try String(
            contentsOf: root.appendingPathComponent("Sources/RemoteMic/VoiceInputSettingsView.swift"),
            encoding: .utf8
        )

        #expect(SettingsPageBehavior.sidebarSections(
            privateFeatureVisible: false,
            macroFeatureVisible: false,
            buttonProfilesVisible: false,
            membershipVisible: false
        ).prefix(2) == [.mapping, .voiceInput])
        #expect(settingsSource.contains("case .voiceInput:"))
        #expect(settingsSource.contains("onOpenMapping: { selectedSection = .mapping }"))
        #expect(voiceSource.contains("voice_input.voice_key.title"))
        #expect(!voiceSource.contains("fnTapControl"))
        #expect(!voiceSource.contains("customModeAccessory"))
        #expect(!voiceSource.contains("customTriggerCard"))
        #expect(!voiceSource.contains("voice_input.custom.record"))
        #expect(voiceSource.contains("showsWebsiteLink(for:"))
        #expect(voiceSource.contains("Link(destination: website)"))
        #expect(voiceSource.contains("if selected, tool.isApplication"))
        #expect(voiceSource.contains("settings.voiceInputTool == tool"))
        #expect(!voiceSource.contains("voice_input.tool.status.manual"))
        #expect(!voiceSource.contains("website.host"))
        #expect(voiceSource.contains("automaticInputSourceCard"))
        #expect(voiceSource.contains("voice_input.auto_switch.title"))
        #expect(voiceSource.contains("toggleAutomaticInputSourceSwitch()"))
        #expect(voiceSource.contains("applyAutomaticInputSourceSwitchDefaultIfNeeded"))
        #expect(voiceSource.contains("currentInputSourceID: currentInputSourceID"))
        #expect(voiceSource.contains("chromecastVoiceModeControl"))
        #expect(voiceSource.contains("model.isChromecastVoiceRemoteAvailable"))
        #expect(voiceSource.contains("model.chromecastVoiceCapabilities"))
        #expect(voiceSource.contains("voiceTestCard"))
        #expect(voiceSource.contains("@State private var voiceTestText"))
        #expect(voiceSource.contains("voice_input.test.placeholder"))
        #expect(voiceSource.contains("Color(nsColor: .controlAccentColor)"))
        #expect(!voiceSource.contains("Color(red: 10 / 255, green: 132 / 255, blue: 255 / 255)"))
        #expect(voiceSource.contains("isVoiceTestFieldFocused = true"))
        #expect(voiceSource.contains("model.automaticInputSourceSwitchFailed"))
        #expect(voiceSource.contains("voice_input.auto_switch.failed_hint"))
        #expect(voiceSource.contains("VoiceInputToolActionService.isRunning"))
        #expect(voiceSource.contains("runningTools"))
        #expect(voiceSource.contains("isWarning: needsOpen"))
        #expect(voiceSource.contains("voice_input.tool.status.opened"))
        #expect(voiceSource.contains("voice_input.tool.status.not_opened"))
        #expect(voiceSource.contains("runningTools.contains(tool)"))
        #expect(voiceSource.contains("case danger"))
        #expect(voiceSource.contains("NSWorkspace.didLaunchApplicationNotification"))
        #expect(voiceSource.contains("NSWorkspace.didTerminateApplicationNotification"))
        #expect(!voiceSource.contains("voice_input.auto_switch.detail"))
        #expect(!voiceSource.contains("autoSwitchStatusIcon"))
        #expect(!voiceSource.contains("selected ? adaptiveGreen : .secondary"))
        #expect(voiceSource.contains("Spacer(minLength: 24)"))
        #expect(voiceSource.contains("inputSourceDropdownList"))
        #expect(voiceSource.contains("isInputSourceListExpanded"))
        #expect(!voiceSource.contains(".popover"))
        #expect(!voiceSource.contains("Label(source.name, systemImage: \"checkmark\")"))
        #expect(!settingsSource.contains("Color(red: 10 / 255, green: 132 / 255, blue: 255 / 255)"))
        #expect(settingsSource.contains("let selectedTint = Color.accentColor"))
        #expect(!settingsSource.contains("voiceHandoffRemainingCount"))
        #expect(!settingsSource.contains("voice_input.handoff.badge.remaining"))
        #expect(!voiceSource.contains("handoffCard"))
        #expect(!voiceSource.contains("VoiceToolHandoff"))

        let triggerStart = try #require(voiceSource.range(of: "private var triggerColumn"))
        let triggerEnd = try #require(voiceSource.range(
            of: "private var automaticInputSourceTargetName",
            range: triggerStart.upperBound..<voiceSource.endIndex
        ))
        #expect(!voiceSource[triggerStart.lowerBound..<triggerEnd.lowerBound].contains(
            "toolAvailabilityCard"
        ))
        let toolButtonStart = try #require(voiceSource.range(of: "private func toolButton"))
        let toolButtonEnd = try #require(voiceSource.range(
            of: "private func showsWebsiteLink",
            range: toolButtonStart.upperBound..<voiceSource.endIndex
        ))
        let toolButtonSource = voiceSource[toolButtonStart.lowerBound..<toolButtonEnd.lowerBound]
        #expect(toolButtonSource.contains(".frame(width: 14, height: 14)"))
        #expect(toolButtonSource.contains("lineWidth: selected ? 4 : 1.5"))
        let instructionsStart = try #require(voiceSource.range(of: "private var instructionsColumn"))
        let instructionsEnd = try #require(voiceSource.range(
            of: "private func blockedStateCard",
            range: instructionsStart.upperBound..<voiceSource.endIndex
        ))
        let instructionsSource = voiceSource[instructionsStart.lowerBound..<instructionsEnd.lowerBound]
        #expect(instructionsSource.contains(
            "if installationState(for: settings.voiceInputTool) != .manual"
        ))
        #expect(instructionsSource.contains("toolAvailabilityCard"))
        let cardStart = try #require(voiceSource.range(of: "private var toolAvailabilityCard"))
        let cardEnd = try #require(voiceSource.range(
            of: "private func toolPrimaryButton",
            range: cardStart.upperBound..<voiceSource.endIndex
        ))
        let cardSource = voiceSource[cardStart.lowerBound..<cardEnd.lowerBound]
        #expect(!cardSource.contains("voice_input.settings.open_app_settings"))
        #expect(!cardSource.contains("voice_input.tool.action.open_app"))
        #expect(cardSource.contains("voice_input.settings.open_app"))
        #expect(cardSource.contains("voice_input.tool.status.opened"))
        #expect(cardSource.contains("voice_input.tool.status.installed"))
        #expect(!cardSource.contains("toolStateTitle"))
        #expect(!cardSource.contains("voice_input.tool.activate.opened"))
        #expect(!cardSource.contains("openToolSettings"))
        #expect(!cardSource.contains("secondaryActionButton"))

        let selectStart = try #require(voiceSource.range(of: "private func selectTool"))
        let selectEnd = try #require(voiceSource.range(
            of: "private var pageHeader",
            range: selectStart.upperBound..<voiceSource.endIndex
        ))
        let selectSource = voiceSource[selectStart.lowerBound..<selectEnd.lowerBound]
        #expect(selectSource.contains("model.setVoiceInputTool(tool)"))
        #expect(!selectSource.contains("VoiceInputToolActionService.activate"))
        // 模式在 Fn 点按关闭时禁用；Typeless 在 Fn 语音键下自动启用 Fn 点按，不显示重复开关。
        #expect(voiceSource.contains("let enabled = fnTapReadyForVoiceInput && !model.isVoiceTriggerShortcutEditingBlocked"))
        #expect(voiceSource.contains("disabled(!enabled)"))
        #expect(voiceSource.contains("disabled(blocked)"))
        #expect(!voiceSource.contains("copySummary"))
        #expect(!voiceSource.contains("resetButton"))

        let bridgeSource = try String(
            contentsOf: root.appendingPathComponent("Sources/RemoteMic/BridgeAppModel.swift"),
            encoding: .utf8
        )
        let targetStart = try #require(bridgeSource.range(
            of: "private lazy var preferredInputSourceMonitor"
        ))
        let targetEnd = try #require(bridgeSource.range(
            of: "private lazy var voiceInputDestinationCoordinator",
            range: targetStart.upperBound..<bridgeSource.endIndex
        ))
        let targetSource = bridgeSource[targetStart.lowerBound..<targetEnd.lowerBound]
        #expect(targetSource.contains("automaticInputSourceTargetID ?? \"\""))
        #expect(bridgeSource.contains("availableInputSourceIDs: Set<String> = []"))
        #expect(bridgeSource.contains("applyAutomaticInputSourceSwitchDefaultIfNeeded"))
        let updateStart = try #require(bridgeSource.range(of: "private func updateVoiceKeyState"))
        let updateEnd = try #require(bridgeSource.range(
            of: "private func forceHardwareVoiceKeyRelease",
            range: updateStart.upperBound..<bridgeSource.endIndex
        ))
        let updateSource = bridgeSource[updateStart.lowerBound..<updateEnd.lowerBound]
        #expect(updateSource.contains("automaticInputSourceSwitchFailed = !prepared"))
        #expect(updateSource.contains("finishAfterAudioDrain(reason: \"pending_down_rejected\")"))
        let injectionStart = try #require(updateSource.range(
            of: "guard KeyboardInjector.setVoiceKeyPressed(mode, isPressed: shouldHold)"
        ))
        let injectionEnd = try #require(updateSource.range(
            of: "keyDiagnostic?.softwareKey(edge: edge, mode: mode.rawValue, result: \"event_submitted\")",
            range: injectionStart.upperBound..<updateSource.endIndex
        ))
        let injectionSource = updateSource[injectionStart.lowerBound..<injectionEnd.lowerBound]
        #expect(!injectionSource.contains("mode != .function"))
        #expect(injectionSource.contains("if shouldHold {"))
        #expect(injectionSource.contains("preferredInputSourceMonitor.endVoiceSession()"))
        #expect(injectionSource.contains("finishAfterAudioDrain(reason: \"event_submit_failed\")"))
        let endStart = try #require(bridgeSource.range(of: "private func endVoiceSessionIfNeeded"))
        let endEnd = try #require(bridgeSource.range(
            of: "private var currentVoiceUsageSource",
            range: endStart.upperBound..<bridgeSource.endIndex
        ))
        let endSource = bridgeSource[endStart.lowerBound..<endEnd.lowerBound]
        #expect(endSource.contains("preferredInputSourceMonitor.endVoiceSession()"))
        #expect(endSource.contains("preferredInputSourceMonitor.finishAfterAudioDrain"))
    }

    @Test func typelessSecondStepOmitsDuplicateFnTapSwitch() throws {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let voiceSource = try String(
            contentsOf: root.appendingPathComponent("Sources/RemoteMic/VoiceInputSettingsView.swift"),
            encoding: .utf8
        )
        let bridgeSource = try String(
            contentsOf: root.appendingPathComponent("Sources/RemoteMic/BridgeAppModel.swift"),
            encoding: .utf8
        )
        #expect(!voiceSource.contains("fnTapControl"))
        #expect(!voiceSource.contains("voice_input.fn_tap.title"))
        #expect(voiceSource.contains("else if settings.voiceInputTool == .typeless"))
        #expect(voiceSource.contains("typelessModeCards"))
        #expect(bridgeSource.contains("settings.voiceFnTapModeEnabled = true"))
        #expect(bridgeSource.contains("if settings.voiceInputTool.requiresFunctionTap {"))
        #expect(bridgeSource.contains("onSessionIdle:"))
        #expect(bridgeSource.contains("notifyVoiceFnTapCleanupStateChanged()"))
        #expect(bridgeSource.contains("objectWillChange.send()"))
        #expect(bridgeSource.contains("private var softwareFnHoldRequested: Bool"))
        #expect(bridgeSource.contains("softwareFnHold"))
        #expect(bridgeSource.contains("VOICE INPUT fn_hold"))
        #expect(bridgeSource.contains("VOICE INPUT source_ready"))
        #expect(bridgeSource.contains("waitForSoftwareVoiceKeyReleaseBeforeRestore"))
        #expect(bridgeSource.contains("VOICE INPUT voice_key_release"))
        #expect(bridgeSource.contains("voice_key_release phase=scheduled"))
        #expect(bridgeSource.contains("softwareVoiceKeyReleaseSettleMilliseconds = 1_500"))
        #expect(bridgeSource.contains("restoresPrevious: settings.restorePreviousInputSourceEnabled"))
        #expect(bridgeSource.contains("event_type=\\(eventType)"))
        #expect(bridgeSource.contains("waitForSoftwareFnSourceReady"))
        #expect(bridgeSource.contains("VOICE INPUT source_ready_settle"))
        #expect(bridgeSource.contains("lastExplicitSessionSwitchedInputSource"))
        #expect(bridgeSource.contains("hasActiveManagedInputSourceSwitch"))
        #expect(bridgeSource.contains("voiceKeyReleaseGeneration"))
        #expect(bridgeSource.contains("source_ready_settle result=aborted"))
        #expect(bridgeSource.contains("finishAfterAudioDrain(reason: \"source_ready_aborted\")"))
        #expect(voiceSource.contains("enabledInputSourcesDidChangeNotification"))
        #expect(voiceSource.contains("refreshInputSources(trigger: \"menu_open\")"))
        #expect(voiceSource.contains("refreshInputSources(trigger: \"enabled_sources_changed\")"))
        #expect(voiceSource.contains("source_catalog refresh"))
        #expect(voiceSource.contains("target_available="))
    }

    /// 语音键卡片只负责导航到独立的语音输入页，不再在按键页插入第二份编辑面板。
    @Test func voiceKeyCardNavigatesToTheDedicatedVoiceInputPage() throws {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let settingsSource = try String(
            contentsOf: root.appendingPathComponent("Sources/RemoteMic/SettingsView.swift"),
            encoding: .utf8
        )
        let voiceSource = try String(
            contentsOf: root.appendingPathComponent("Sources/RemoteMic/VoiceInputSettingsView.swift"),
            encoding: .utf8
        )

        #expect(settingsSource.contains("onVoiceSettings: openVoiceInputSettings"))
        #expect(settingsSource.contains("private func openVoiceInputSettings()"))
        #expect(settingsSource.contains("selectedSection = .voiceInput"))
        #expect(!settingsSource.contains("private func mappingVoiceSettingsPanel"))
        #expect(!settingsSource.contains("isMappingVoiceSettingsPresented"))
        #expect(voiceSource.contains("guidePanel"))
        #expect(voiceSource.contains("toolButton"))
        #expect(voiceSource.contains("typelessModeCards"))
    }

    @Test func voiceSessionStopDoesNotTriggerInputFocus() throws {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let source = try String(
            contentsOf: root.appendingPathComponent("Sources/RemoteMic/BridgeAppModel.swift"),
            encoding: .utf8
        )
        let voiceStart = try #require(source.range(of: "func bluetoothBridgeDidStartVoice"))
        let voiceStop = try #require(source.range(
            of: "func bluetoothBridgeDidStopVoice",
            range: voiceStart.upperBound..<source.endIndex
        ))
        let nextDelegate = try #require(source.range(
            of: "func bluetoothBridge(_ bridge: XiaomiBluetoothBridge, didDecode",
            range: voiceStop.upperBound..<source.endIndex
        ))
        let startSource = source[voiceStart.lowerBound..<voiceStop.lowerBound]
        let stopSource = source[voiceStop.lowerBound..<nextDelegate.lowerBound]

        #expect(!startSource.contains("focusFrontmostComposer"))
        #expect(!stopSource.contains("VoiceShortTapFocusPolicy"))
        #expect(!stopSource.contains("focusFrontmostComposer"))
        #expect(!stopSource.contains("voice_short_tap_focus"))
        #expect(!source.contains("settings.voiceShortTapFocusEnabled"))
    }

    @Test func settingsWindowDragsOnlyFromDedicatedTopArea() throws {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let appSource = try String(
            contentsOf: root.appendingPathComponent("Sources/RemoteMic/RemoteMicApp.swift"),
            encoding: .utf8
        )
        let settingsSource = try String(
            contentsOf: root.appendingPathComponent("Sources/RemoteMic/SettingsView.swift"),
            encoding: .utf8
        )
        let sidebarStart = try #require(settingsSource.range(of: "private var sidebar: some View {"))
        let visibleSectionsStart = try #require(settingsSource.range(
            of: "private var visibleSections: [SettingsSection]",
            range: sidebarStart.upperBound..<settingsSource.endIndex
        ))
        let sidebarSource = settingsSource[sidebarStart.lowerBound..<visibleSectionsStart.lowerBound]

        #expect(appSource.contains("window.isMovableByWindowBackground = false"))
        #expect(!appSource.contains("window.isMovableByWindowBackground = true"))
        #expect(settingsSource.contains("WindowDragArea()"))
        #expect(settingsSource.contains("window?.performDrag(with: event)"))
        #expect(settingsSource.contains("SettingsPageBehavior.sidebarTopDragHeight"))
        #expect(!sidebarSource.contains(".ignoresSafeArea(.container, edges: .top)"))
    }

    @Test func settingsWindowEstablishesItsFullSizeBeforeCentering() throws {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let appSource = try String(
            contentsOf: root.appendingPathComponent("Sources/RemoteMic/RemoteMicApp.swift"),
            encoding: .utf8
        )

        let frameSize = try #require(appSource.range(
            of: "private static let settingsWindowFrameSize = NSSize(width: 1067, height: 760)"
        ))
        let contentSize = try #require(appSource.range(
            of: "window.setContentSize(contentRect.size)"
        ))
        let autosave = try #require(appSource.range(
            of: "window.setFrameAutosaveName(\"RemoteMicSettings\")",
            range: contentSize.upperBound..<appSource.endIndex
        ))
        let center = try #require(appSource.range(
            of: "window.center()",
            range: autosave.upperBound..<appSource.endIndex
        ))

        #expect(frameSize.upperBound <= contentSize.lowerBound)
        #expect(contentSize.upperBound <= autosave.lowerBound)
        #expect(autosave.upperBound <= center.lowerBound)
    }

    @Test func settingsWindowKeepsStandardWindowActionsAndAppliesDockPreference() throws {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let appSource = try String(
            contentsOf: root.appendingPathComponent("Sources/RemoteMic/RemoteMicApp.swift"),
            encoding: .utf8
        )

        #expect(appSource.contains("window.hidesOnDeactivate = false"))
        #expect(appSource.contains("window.delegate = self"))
        #expect(appSource.contains("delegate.updateDockActivationPolicy(source: \"launch\")"))
        #expect(appSource.contains("isSettingsWindowOpen = true\n        updateDockActivationPolicy(source: \"window_open\")"))
        #expect(appSource.contains("isSettingsWindowOpen = false\n        updateDockActivationPolicy(source: \"window_close\")"))
        #expect(appSource.contains("model.settings.showDockIcon = isVisible\n        updateDockActivationPolicy(source: \"dock_toggle\")"))
        #expect(appSource.contains("updateDockActivationPolicy(source: \"configuration_import\")"))
        #expect(appSource.contains("func windowWillClose(_ notification: Notification)"))
        #expect(appSource.contains("func windowDidMiniaturize(_ notification: Notification)"))
        #expect(appSource.contains("func windowDidDeminiaturize(_ notification: Notification)"))
        #expect(appSource.contains("source: \"window_miniaturized\""))
        #expect(appSource.contains("source: \"window_deminiaturized\""))
        #expect(appSource.contains("#selector(showSettingsFromStatusMenu)"))
        #expect(!appSource.contains("window.canHide = false"))
        #expect(appSource.contains("NSApp.keyWindow?.performClose(nil)"))
        #expect(appSource.contains("performMiniaturize:"))
        #expect(appSource.contains("hideOtherApplications:"))
        #expect(appSource.contains("unhideAllApplications:"))
        #expect(appSource.contains("NSApp.windowsMenu = windowMenu"))
    }

    @Test(arguments: [false, true], [false, true])
    func dockPolicyHonorsPreferenceAndAnOpenSettingsWindow(
        showDockIcon: Bool,
        isSettingsWindowOpen: Bool
    ) {
        let policy = SettingsWindowActivationPolicy.value(
            showDockIcon: showDockIcon,
            isSettingsWindowOpen: isSettingsWindowOpen
        )
        #expect(policy == (!showDockIcon && !isSettingsWindowOpen ? .accessory : .regular))
    }

    @Test(arguments: [false, true], [false, true])
    func startupOpensSettingsIfBothEntryPointsAreDisabled(
        showDockIcon: Bool,
        showStatusBarIcon: Bool
    ) {
        #expect(AppEntryPointVisibilityPolicy.shouldShowMainWindow(
            baseLaunchDecision: false,
            showDockIcon: showDockIcon,
            showStatusBarIcon: showStatusBarIcon
        ) == (!showDockIcon && !showStatusBarIcon))
        #expect(AppEntryPointVisibilityPolicy.shouldShowMainWindow(
            baseLaunchDecision: true,
            showDockIcon: showDockIcon,
            showStatusBarIcon: showStatusBarIcon
        ))
    }

    @Test func menuBarVisibilityKeepsTheSystemReopenPath() throws {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let appSource = try String(
            contentsOf: root.appendingPathComponent("Sources/RemoteMic/RemoteMicApp.swift"),
            encoding: .utf8
        )
        #expect(appSource.contains("guard statusItem == nil else"))
        #expect(appSource.contains("NSStatusBar.system.removeStatusItem(statusItem)"))
        #expect(appSource.contains("source: \"configuration_import\""))
        #expect(appSource.contains("source=application_reopen"))
    }

    @Test func systemMediaAndVolumeSummariesUseUnambiguousLabels() throws {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let settingsSource = try String(
            contentsOf: root.appendingPathComponent("Sources/RemoteMic/SettingsView.swift"),
            encoding: .utf8
        )
        let chinese = try String(
            contentsOf: root.appendingPathComponent(
                "Resources/zh-Hans.lproj/Localizable.strings"
            ),
            encoding: .utf8
        )
        let english = try String(
            contentsOf: root.appendingPathComponent(
                "Resources/en.lproj/Localizable.strings"
            ),
            encoding: .utf8
        )
        let remoteButtonsSource = try String(
            contentsOf: root.appendingPathComponent("Sources/RemoteMic/RemoteButtons.swift"),
            encoding: .utf8
        )

        // 按键页、方案页、手机端共用同一套动作语义名：
        // 不再有 Vol+ / Vol- 短标签，音量、方向与内置按键动作统一读语义名表。
        #expect(!settingsSource.contains("action.system_volume_up_short"))
        #expect(!settingsSource.contains("action.system_volume_down_short"))
        #expect(chinese.contains(#""action.system_volume_up" = "增大音量""#))
        #expect(chinese.contains(#""action.system_volume_down" = "减小音量""#))
        #expect(chinese.contains(#""action.previous_command_left" = "上一首""#))
        #expect(chinese.contains(#""action.next_command_right" = "下一首""#))
        #expect(chinese.contains(#""action.show_desktop" = "显示桌面""#))
        #expect(chinese.contains(#""action.arrow_up" = "↑""#))
        #expect(english.contains(#""action.previous_command_left" = "Previous Track""#))
        #expect(english.contains(#""action.next_command_right" = "Next Track""#))
        #expect(english.contains(#""action.show_desktop" = "Show Desktop""#))
        #expect(remoteButtonsSource.contains(#"case .appSwitcher: return localization.text("action.app_switcher")"#))
        #expect(remoteButtonsSource.contains("if self == .showDesktop"))
    }

    /// 「锁定当前按键」的开关已移除，但它的行为固定保留：按下实体遥控器不得移动选中项，
    /// 否则正在编辑的按键会被刚按下的按键顶掉。
    @Test func mappingSelectionNeverFollowsPhysicalPresses() throws {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let settingsSource = try String(
            contentsOf: root.appendingPathComponent("Sources/RemoteMic/SettingsView.swift"),
            encoding: .utf8
        )

        // 没有开关、没有策略、也没有把 activeRemoteButtons 接回选中项的通路。
        #expect(!settingsSource.contains("isMappingSelectionLocked"))
        #expect(!settingsSource.contains("mappingSelectionLockControl"))
        #expect(!settingsSource.contains("MappingSelectionPolicy"))
        #expect(!settingsSource.contains(".onReceive(model.$activeRemoteButtons)"))
        #expect(!settingsSource.contains("button_mapping.selection_lock"))
        // 按键仍要在画布上显示按下态，锁定只影响选中项。
        #expect(settingsSource.contains("activeButtons: model.activeRemoteButtons"))
        for language in ["zh-Hans", "en"] {
            let strings = try String(
                contentsOf: root.appendingPathComponent(
                    "Resources/\(language).lproj/Localizable.strings"
                ),
                encoding: .utf8
            )
            #expect(!strings.contains("button_mapping.selection_lock"))
        }
    }

    /// 已配置动作的文字跟随系统主题色；未配置动作仍保持次要文字色。
    @Test func configuredActionTextUsesAccentColor() throws {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let canvas = try String(
            contentsOf: root.appendingPathComponent("Sources/RemoteMic/RemoteMappingCanvas.swift"),
            encoding: .utf8
        )
        let settings = try String(
            contentsOf: root.appendingPathComponent("Sources/RemoteMic/SettingsView.swift"),
            encoding: .utf8
        )

        #expect(canvas.contains("var actionConfigured: ((RemoteButton, ButtonTrigger) -> Bool)?"))
        #expect(canvas.contains("actionConfigured?(button, trigger) == true"))
        #expect(canvas.contains("? Color.accentColor"))
        #expect(settings.contains("actionConfigured: { button, trigger in"))
        #expect(settings.contains(
            "mappingConfiguration(for: button, trigger: trigger).action != .disabled"
        ))
    }

    @Test func customMappingPromptsOnlyWhenAnEnabledPermissionIsMissing() {
        #expect(MappingPermissionPolicy.requiresPrompt(
            enabled: true,
            inputMonitoringGranted: false,
            accessibilityGranted: true
        ))
        #expect(MappingPermissionPolicy.requiresPrompt(
            enabled: true,
            inputMonitoringGranted: true,
            accessibilityGranted: false
        ))
        #expect(!MappingPermissionPolicy.requiresPrompt(
            enabled: true,
            inputMonitoringGranted: true,
            accessibilityGranted: true
        ))
        #expect(!MappingPermissionPolicy.requiresPrompt(
            enabled: false,
            inputMonitoringGranted: false,
            accessibilityGranted: false
        ))
    }

    @Test func remoteMappingLayoutCoversEveryRealButtonWithExactConnectorAnchors() throws {
        let placements = RemoteMappingLayout.buttonPlacements
        #expect(placements.count == RemoteButton.xiaomiCases.count)
        #expect(Set(placements.map(\.button)) == Set(RemoteButton.xiaomiCases))

        let expectedAnchors: [RemoteButton: UnitPoint] = [
            .power: UnitPoint(x: 0.386, y: 0.099),
            .up: UnitPoint(x: 0.502, y: 0.179),
            .left: UnitPoint(x: 0.362, y: 0.246),
            .ok: UnitPoint(x: 0.502, y: 0.246),
            .right: UnitPoint(x: 0.638, y: 0.246),
            .down: UnitPoint(x: 0.502, y: 0.317),
            .back: UnitPoint(x: 0.406, y: 0.389),
            .volumeUp: UnitPoint(x: 0.604, y: 0.390),
            .home: UnitPoint(x: 0.406, y: 0.479),
            .volumeDown: UnitPoint(x: 0.604, y: 0.480),
            .menu: UnitPoint(x: 0.406, y: 0.569),
            .tv: UnitPoint(x: 0.604, y: 0.569),
        ]
        for placement in placements {
            let expected = expectedAnchors[placement.button]
            #expect(placement.anchor.x == expected?.x)
            #expect(placement.anchor.y == expected?.y)
            #expect((0...1).contains(placement.targetY))
        }

        let canvasWidth: CGFloat = 866
        let cardWidth: CGFloat = 250
        let leftEnd = RemoteMappingLayout.cardEdgePoint(
            side: .left,
            targetY: 0.5,
            canvasWidth: canvasWidth,
            cardWidth: cardWidth
        )
        let rightEnd = RemoteMappingLayout.cardEdgePoint(
            side: .right,
            targetY: 0.5,
            canvasWidth: canvasWidth,
            cardWidth: cardWidth
        )
        #expect(leftEnd == CGPoint(x: cardWidth, y: RemoteMappingLayout.canvasHeight / 2))
        #expect(rightEnd == CGPoint(x: canvasWidth - cardWidth, y: RemoteMappingLayout.canvasHeight / 2))
        #expect(RemoteMappingLayout.voiceAnchor == UnitPoint(x: 0.630, y: 0.099))
        #expect(RemoteMappingLayout.cardWidth(for: canvasWidth) == 300)

        let menuPlacement = try #require(placements.first { $0.button == .menu })
        let tvPlacement = try #require(placements.first { $0.button == .tv })
        let homePlacement = try #require(placements.first { $0.button == .home })
        let volumeDownPlacement = try #require(placements.first { $0.button == .volumeDown })
        #expect(menuPlacement.side == .left)
        #expect(tvPlacement.side == .right)
        #expect(homePlacement.side == .left)
        #expect(volumeDownPlacement.side == .right)

        for side in [RemoteMappingSide.left, .right] {
            let orderedAnchors = placements
                .filter { $0.side == side }
                .sorted { $0.targetY < $1.targetY }
                .map(\.anchor.y)
            #expect(zip(orderedAnchors, orderedAnchors.dropFirst()).allSatisfy { $0 <= $1 })
        }

        let start = CGPoint(x: canvasWidth / 2, y: 100)
        let leftEndPoint = CGPoint(x: 285, y: 160)
        let leftControls = RemoteMappingLayout.connectionControlPoints(
            start: start,
            end: leftEndPoint,
            side: .left
        )
        #expect(leftControls.start.x < start.x)
        #expect(leftControls.end.x > leftEndPoint.x)

        let rightEndPoint = CGPoint(x: canvasWidth - 285, y: 160)
        let rightControls = RemoteMappingLayout.connectionControlPoints(
            start: start,
            end: rightEndPoint,
            side: .right
        )
        #expect(rightControls.start.x > start.x)
        #expect(rightControls.end.x < rightEndPoint.x)

        #expect(RemoteMappingLayout.arrowTip(cardEdge: leftEndPoint, side: .left).x == leftEndPoint.x + 7)
        #expect(RemoteMappingLayout.arrowTip(cardEdge: rightEndPoint, side: .right).x == rightEndPoint.x - 7)
    }

    @Test func redesignedPagesKeepEveryExistingUserAction() throws {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let settingsSource = try String(
            contentsOf: root.appendingPathComponent("Sources/RemoteMic/SettingsView.swift"),
            encoding: .utf8
        )
        let mappingCanvasSource = try String(
            contentsOf: root.appendingPathComponent("Sources/RemoteMic/RemoteMappingCanvas.swift"),
            encoding: .utf8
        )
        let shortcutPickerSource = try String(
            contentsOf: root.appendingPathComponent("Sources/RemoteMic/KeyboardShortcutPicker.swift"),
            encoding: .utf8
        )
        let bridgeSource = try String(
            contentsOf: root.appendingPathComponent("Sources/RemoteMic/BridgeAppModel.swift"),
            encoding: .utf8
        )
        let voiceInputSource = try String(
            contentsOf: root.appendingPathComponent("Sources/RemoteMic/VoiceInputSettingsView.swift"),
            encoding: .utf8
        )
        let source = settingsSource + mappingCanvasSource + shortcutPickerSource + voiceInputSource

        for requiredAction in [
            "model.reconnect()",
            "model.applyAudioSettings()",
            "model.refreshAudioDevices()",
            "model.setAutomaticInputSourceSwitchEnabled",
            "model.togglePhoneRemoteConnection()",
            "model.toggleWatchRemoteConnection()",
            "requestWebRemoteSession()",
            "settings.clearTrustedPhoneIdentities()",
            "setMappingAction(action, for: button, trigger: trigger)",
            "if action == .toggleDarkMode",
            "requestAutomationPermission()",
            "SettingsPageBehavior.automationAuthorizationResult(for: outcome)",
            "permission.automation.title",
            "permission.automation.denied_notice",
            "setMappingShortcut(",
            "pickCustomApplicationProfile(",
            "recordCustomApplicationInput(profileID:",
            "setMappingApplicationProfileID(",
            ".openCustomApplication",
            "settings.resetBindings()",
        ] {
            #expect(source.contains(requiredAction), Comment(rawValue: requiredAction))
        }

        #expect(source.contains("Link(destination: AppLinks.mobileDownloadPage)"))
        let phoneEntry = try #require(source.range(of: "connection.phone.app_title"))
        let watchEntry = try #require(source.range(of: "connection.watch.title"))
        let webEntry = try #require(source.range(
            of: "connection.web.title",
            range: watchEntry.upperBound..<source.endIndex
        ))
        #expect(phoneEntry.lowerBound < watchEntry.lowerBound)
        #expect(watchEntry.lowerBound < webEntry.lowerBound)
        let mobileEntrySource = source[phoneEntry.lowerBound..<webEntry.lowerBound]
        #expect(mobileEntrySource.contains("connection.phone.download_page"))
        #expect(!mobileEntrySource.contains("connection.phone.platforms_badge"))
        #expect(!mobileEntrySource.contains("connection.phone.app_store_open"))
        #expect(!mobileEntrySource.contains("connection.phone.android_download"))
        #expect(!mobileEntrySource.contains("copyMobileAppLink"))
        #expect(!mobileEntrySource.contains("Menu {"))
        #expect(!source.contains("copiedMobileAppLink"))
        #expect(!source.contains("copyMobileAppLink"))
        #expect(!source.contains("connection.phone.copy_ios_link"))
        #expect(!source.contains("connection.phone.copy_android_link"))
        let downloadPageLink = try #require(mobileEntrySource.range(
            of: "Link(destination: AppLinks.mobileDownloadPage)"
        ))
        #expect(mobileEntrySource[downloadPageLink.lowerBound...].contains(
            "connection.phone.download_page"
        ))
        #expect(!mobileEntrySource.contains("connection.phone.android_title"))
        #expect(mobileEntrySource.contains("connection.phone.cancel_waiting"))
        #expect(mobileEntrySource.contains("connection.phone.connected"))
        #expect(mobileEntrySource.contains("connection.phone.disconnect"))
        #expect(mobileEntrySource.contains("connection.watch.cancel_waiting"))
        #expect(mobileEntrySource.contains("connection.watch.connected"))
        #expect(mobileEntrySource.contains("connection.watch.disconnect"))
        #expect(mobileEntrySource.contains("model.togglePhoneRemoteConnection()"))
        #expect(mobileEntrySource.contains("model.toggleWatchRemoteConnection()"))
        #expect(!mobileEntrySource.contains(".disabled(model.isPhoneRemoteConnectionEnabled)"))
        #expect(!mobileEntrySource.contains(".disabled(model.isWatchRemoteConnectionEnabled)"))
        #expect(!mobileEntrySource.contains(".foregroundStyle(.green)"))
        #expect(mobileEntrySource.contains(".foregroundStyle(model.isPhoneRemoteConnected"))
        #expect(mobileEntrySource.contains(".foregroundStyle(model.isWatchRemoteConnected"))
        #expect(mobileEntrySource.contains("? Color.green"))
        #expect(mobileEntrySource.contains("model.isPhoneRemoteConnectionEnabled ? .orange"))
        #expect(mobileEntrySource.contains("model.isWatchRemoteConnectionEnabled ? .orange"))
        #expect(bridgeSource.contains("@Published private(set) var isPhoneRemoteConnected = false"))
        #expect(bridgeSource.contains("@Published private(set) var isWatchRemoteConnected = false"))
        #expect(bridgeSource.contains("phoneRemoteServer.onConnectionStateChange"))
        #expect(bridgeSource.contains("watchBluetoothServer.onConnectionStateChange"))
        #expect(mobileEntrySource.contains("PhoneRemoteInvitationCard"))
        #expect(source.contains("ButtonTrigger.allCases"))
        #expect(!source.contains("isMappingSelectionLocked"))
        #expect(!mobileEntrySource.contains("ScrollView(.horizontal, showsIndicators: false)"))
        #expect(!source.contains("remoteDeviceBindingPanel"))
        #expect(!source.contains("SidebarGlassModifier"))
        #expect(source.contains(".focusEffectDisabled()"))
        #expect(source.contains("SettingsPageBehavior.sidebarTopDragHeight"))
        let sidebarStart = try #require(source.range(of: "private var sidebar: some View {"))
        let visibleSectionsStart = try #require(source.range(
            of: "private var visibleSections: [SettingsSection]",
            range: sidebarStart.upperBound..<source.endIndex
        ))
        let sidebarSource = source[sidebarStart.lowerBound..<visibleSectionsStart.lowerBound]
        #expect(!sidebarSource.contains(".ignoresSafeArea(.container, edges: .top)"))
        #expect(source.contains("showsAnchor: activeButtons.contains(placement.button)"))
        #expect(source.contains(".toggleStyle(.switch)"))
        #expect(source.contains("button_mapping.permission_prompt.open"))
        #expect(source.contains("onOpenMapping: { selectedSection = .mapping }"))
        #expect(source.contains("Text(verbatim: localization.text(\"button_mapping.rapid_press\"))"))
        #expect(source.contains("set: { settings.setAllowsRapidPress($0, for: button) }"))
        #expect(source.contains("button_mapping.hold.rapid_press_description"))
        #expect(source.contains("button_mapping.rapid_press_help"))
        #expect(source.contains("hardwareMappingPage {"))
        #expect(source.contains("openVoiceInputSettings"))
        #expect(source.contains("ScrollView(.horizontal, showsIndicators: false)"))
        #expect(source.contains("siriRemoteScrollArrowControl"))
        #expect(RemoteMappingLayout.remoteSize.height == 510)
        #expect(source.contains("!snapshot.single.action.allowsRepeat"))
        #expect(source.contains("onOpenMapping: { selectedSection = .mapping }"))
        #expect(source.contains("ButtonActionCategory.allCases"))
        #expect(source.contains("MappingActionFilter.visibleCases"))
        // 自定义按键紧接基础按键，按键速度排在最后。
        #expect(source.contains("[.all, .basicKeys, .customShortcuts, .systemAndMedia, .custom]"))
        #expect(source.contains("cases.append(contentsOf: [.commonPhrases, .applications])"))
        #expect(source.contains("cases.append(touchSurfaceVisible ? .touch : .mouse)"))
        #expect(source.contains("cases.append(contentsOf: [.hold, .buttonSpeed])"))
        #expect(source.contains("MouseMoveDistanceEditor"))
        #expect(source.contains("button_mapping.mouse_distance.label"))
        #expect(source.contains("settings.mouseClickOnOKEnabled"))
        #expect(source.contains("button_mapping.mouse_click_on_ok.label"))
        #expect(source.contains("button_mapping.action_filter.mouse"))
        #expect(source.contains("cases.append(.combinations)"))
        #expect(source.contains("mappingActionFilter = .customShortcuts"))
        #expect(source.contains("if category == .customShortcuts,"))
        #expect(source.contains("Button(localization.text(\"button_mapping.action_filter.custom_shortcuts\")"))
        #expect(source.contains("source=basic_keys_header"))
        #expect(source.contains("result=editor_presented"))
        #expect(source.contains("configured: configured\n                        )\n                        .disabled(isManagedPowerAction)"))
        // 顺序：打开 App → 鼠标/触摸 → 按住 → 按键速度。
        #expect(source.contains("cases.append(touchSurfaceVisible ? .touch : .mouse)"))
        #expect(source.contains("case .touch, .hold, .buttonSpeed:"))
        #expect(source.contains("touchSurfaceVisible: showsTouchSurfaceTab"))
        #expect(source.contains("mappingTouchSettingsPanel"))
        #expect(source.contains("button_mapping.action_filter.touch"))
        #expect(source.contains("mappingActionFilter == .hold"))
        #expect(source.contains("mapping-hold-tab"))
        // 点按键只打开动作编辑器，不能顺带把「按住」面板带出来。
        #expect(source.contains(
            "mappingHoldEditingButton = nil\n                    mappingEditingTarget = ShortcutEditingTarget("
        ))
        // 点按键时落在它已配置动作所属的胶囊；未配置、禁用或分类不可见时回落到「全部」。
        #expect(source.contains("mappingFilterForConfiguredAction("))
        #expect(source.contains("MappingActionFilter.configuredAction("))
        #expect(source.contains("action == .disabled ? nil : action.category"))
        // 打开编辑器滚到胶囊而不是面板顶部，否则胶囊会被顶出视口。
        #expect(source.contains("proxy.scrollTo(\"mapping-action-filter\", anchor: .top)"))
        #expect(source.contains("mappingActionFilterControl"))
        #expect(source.contains("customApplicationTargetPicker("))
        // 聚焦方式与滚动区域已迁到独立的「聚焦与翻页」页面，按键编辑区只留只读状态与跳转。
        #expect(source.contains("applicationsPage"))
        #expect(source.contains("custom_application.go_configure"))
        #expect(source.contains("applicationBindingSection"))
        // APP 档案必须能移除，且移除前要有二次确认与绑定检查。
        #expect(source.contains("removeCustomApplicationProfile"))
        #expect(source.contains("custom_application.remove_blocked"))
        #expect(source.contains("custom_application.remove_confirm_title"))
        #expect(source.contains("settings.section.applications"))
        #expect(source.contains("settings.section.applications.sidebar"))
        #expect(!source.contains("applicationFocusEditor("))
        #expect(!source.contains("applicationFocusProfileID"))
        #expect(source.contains("custom_application.focus.scope_note"))
        // 「App 输入框和滚动」只切换正在配置的 App，不得改写当前按键动作。
        #expect(!source.contains("bindCustomApplication("))
        // 聚焦方式与滚动区域是和动作分类平级的独立分区，不能再折叠进「打开具体 APP」的动作组。
        #expect(!source.contains("private func customApplicationEditor("))
        #expect(source.contains("ButtonActionCategory.allCases.filter(mappingActionFilter.includes)"))
        #expect(source.contains("category == .commonPhrases"))
        #expect(source.contains("category == .applications"))
        // 组合动作是和「常用语」并列的独立分类：按自己的分类位置渲染，
        // 不再寄生在「自定义动作」分组下面，也不再受该分组的筛选条件控制。
        #expect(source.contains("if category == .combinations {"))
        #expect(!source.contains("if mappingActionFilter.includes(.custom), macroFeature.isFeatureVisible"))
        #expect(source.contains("mappingActionFilter = .combinations"))
        // 「输入框」分类只有一个动作：提示语放在它右侧，指向真正配置学习入口的页面。
        // 「按住」「按键速度」是整块面板，只在「全部」或选中自己那颗胶囊时渲染；
        // 选中它们时动作编辑面板整块隐藏，避免两层边框和两个标题。
        #expect(source.contains("mappingActionFilter == .hold"))
        #expect(source.contains("mappingActionFilter == .buttonSpeed"))
        #expect(source.contains("mapping-hold-tab"))
        #expect(source.contains("mapping-button-speed-tab"))
        #expect(source.contains("mapping-touch-settings"))
        #expect(source.contains("mappingActionFilter != .touch"))
        #expect(source.contains("mappingActionFilter != .hold"))
        #expect(source.contains("mappingActionFilter != .buttonSpeed"))
        // 语音键不再是胶囊：它只在点击画布上的语音键卡片时出现。
        #expect(!source.contains("case .voiceKey"))
        // 标题图标与按键名按视觉居中成组；不同 SF Symbol 字形高度不同，
        // 用固定基线偏移会让菜单键、上下键看起来忽高忽低。
        #expect(!source.contains("alignmentGuide(.firstTextBaseline)"))
        // 横向滚动容器内容左右各留 2pt，避免 ScrollView 裁掉首个元素的描边和圆角。
        // 目前有四处：方案 chip、组合动作卡片、遥控器卡片、分类胶囊。
        #expect(source.components(separatedBy: ".padding(.horizontal, 2)").count - 1 >= 4)
        // 每次点按键都发滚动请求：重复点同一颗键时不能只依赖 onChange。
        #expect(source.contains("mappingFilterScrollRequest &+= 1"))
        #expect(source.contains("inputFocusActionControls("))
        #expect(source.contains("button_mapping.focus_input.app_adaptation_hint.prefix"))
        // 提示语里的「聚焦与翻页」页面入口是可点跳转的按钮，不是死文字。
        #expect(source.contains("focus-input-app-adaptation-link"))
        // 「目标 APP」选择器属于「打开 App」分类，切到其他胶囊后必须一起隐藏，
        // 不能只凭当前动作是「打开自定义 APP」就常驻。
        #expect(source.contains("mappingActionFilter.includes(.applications)"))
        #expect(source.contains("button_mapping.action_filter.all"))
        #expect(source.contains("macroFeature.configurationTransferView("))
        #expect(!source.contains("settings.portable_configuration.title"))
        #expect(source.contains(".frame(maxWidth: .infinity, alignment: .leading)"))
        #expect(source.contains("in: Capsule()"))
        #expect(source.contains(".accessibilityAddTraits(isSelected ? .isSelected : [])"))
        #expect(source.contains("LazyVGrid("))
        #expect(source.contains("button_mapping.action.disable_switch"))
        // 动作编辑面板保留停用开关，但不再提供「关闭」按钮。
        let editorPanelStart = try #require(settingsSource.range(of: "private func mappingEditorPanel"))
        let editorPanelEnd = try #require(settingsSource.range(
            of: "private func remoteDeviceSelector",
            range: editorPanelStart.upperBound..<settingsSource.endIndex
        ))
        let editorPanelSource = settingsSource[editorPanelStart.lowerBound..<editorPanelEnd.lowerBound]
        #expect(editorPanelSource.contains("button_mapping.action.disable_switch"))
        #expect(!editorPanelSource.contains("Button(\"common.action.close\")"))
        #expect(source.contains(").filter { $0 != .disabled && $0 != .combinationAction }"))
        #expect(!source.contains("DisclosureGroup(isExpanded: $isPresetApplicationActionsExpanded)"))
        #expect(!source.contains("isPresetApplicationActionsExpanded"))
        #expect(source.contains("custom_application.accessibility.learn_help"))
        #expect(!source.contains(".popover(item: $mappingEditingTarget)"))
        #expect(!source.contains(".sheet(item: $shortcutEditingTarget)"))
        #expect(!source.contains("ApplicationShortcutEditorSheet"))
        #expect(source.contains("shortcut.editor.click_first_help"))
        #expect(source.contains("shortcut.editor.recording_prompt"))
        #expect(source.contains("shortcut.editor.success"))
        #expect(source.contains("KeyboardShortcutPicker("))
        #expect(source.contains(".accessibilityLabel(Text(detail?() ?? title))"))
        #expect(source.contains("KeyboardShortcutPreset.allCases"))
        #expect(source.contains("StandardKeyboardKey.mainRows"))
        #expect(source.contains("StandaloneKeyboardModifier.allCases"))
        #expect(source.contains(".pickerStyle(.segmented)"))
        #expect(source.contains("requiresSiriRemoteMembership(for: profile)"))
        #expect(source.contains("remote.card.open_membership"))
        #expect(source.contains("selectedSection = .membership"))
        #expect(source.contains("membershipFeature.refreshIfNeeded()"))
        #expect(!source.contains("siri_remote.activation.disable"))
        #expect(!source.contains("NSEvent.addLocalMonitorForEvents(matching: .keyDown)"))
        #expect(!mappingCanvasSource.contains("size: 8"))
        #expect(!mappingCanvasSource.contains("size: 9"))
        #expect(!mappingCanvasSource.contains("size: 10"))
        #expect(!mappingCanvasSource.contains("size: 11"))
        #expect(!mappingCanvasSource.contains("minimumScaleFactor"))
        #expect(source.contains("remoteModel: settings.selectedRemoteProfile?.model"))
        #expect(source.range(of: "MappingRemotePhoto(model: remoteModel)")!.lowerBound < source.range(of: "connectionLines(metrics: metrics)")!.lowerBound)

        let voiceFnToggle = "Toggle(\"connection.voice_fn_tap.enabled\""
        #expect(!source.contains(voiceFnToggle))
        #expect(source.contains("onOpenMapping: { selectedSection = .mapping }"))
    }

    @Test func mappingCardsKeepThreeActionColumnsAndUseASeparateHoldEditor() throws {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let canvas = try String(
            contentsOf: root.appendingPathComponent("Sources/RemoteMic/RemoteMappingCanvas.swift"),
            encoding: .utf8
        )
        let settings = try String(
            contentsOf: root.appendingPathComponent("Sources/RemoteMic/SettingsView.swift"),
            encoding: .utf8
        )
        let renderer = try String(
            contentsOf: root.appendingPathComponent("Sources/RemoteMic/SettingsScreenshotRenderer.swift"),
            encoding: .utf8
        )
        let chinese = try String(
            contentsOf: root.appendingPathComponent("Resources/zh-Hans.lproj/Localizable.strings"),
            encoding: .utf8
        )

        #expect(canvas.contains("ForEach(ButtonTrigger.allCases)"))
        #expect(canvas.contains("Text(holdSummary(button))"))
        #expect(canvas.contains("onEditHold(button)"))
        #expect(canvas.contains("let cardHeight: CGFloat = 72"))
        #expect(settings.contains("mappingHoldEditorPanel(button)"))
        #expect(settings.contains("RemoteButtonHoldMode.selectableCases"))
        #expect(settings.contains(".disabled(profileUnsupported || !canWriteMappingHold(button) || !blockers.isEmpty)"))
        #expect(settings.contains("reconcileMappingHoldMode(afterChanging: button, operationID: operationID)"))
        #expect(settings.contains("guard let mode = RemoteButtonHoldModeDefault.storedMode"))
        #expect(!settings.contains("resolvedMode == .repeatSingle, repeatSingle.unavailableReason != nil"))
        #expect(!settings.contains("mappingInteractionControl"))
        #expect(!settings.contains("holdSingle"))
        #expect(renderer.contains("REMOTE_MIC_SETTINGS_SCREENSHOT_OPEN_HOLD_EDITOR"))
        #expect(renderer.contains("REMOTE_MIC_SETTINGS_SCREENSHOT_HOLD_MODE"))
        #expect(renderer.contains("REMOTE_MIC_SETTINGS_SCREENSHOT_REMOTE_MODEL"))
        #expect(chinese.contains("\"button_mapping.hold.repeat_prefix\" = \"按住时 重复单击动作 \""))
        #expect(chinese.contains("相当于按住键盘上的 %@，直到松手。"))
        #expect(chinese.contains("重复执行单击动作"))
        #expect(chinese.contains("重复执行长按动作"))
        #expect(settings.contains("blockers.map(holdBlockerText)"))
        #expect(chinese.contains("长按已设置为「%@」。要启用“重复执行单击动作”"))
        #expect(chinese.contains("或改选“重复执行长按动作”"))
        #expect(settings.contains("snapshot.allowsKeyHold = button.allowsKeyHold"))
        let panelStart = try #require(settings.range(of: "private func mappingHoldEditorPanel("))
        let modesStart = try #require(settings.range(of: "private func availableHoldModes("))
        let titleStart = try #require(settings.range(of: "private func mappingHoldOptionTitle("))
        let columnStart = try #require(settings.range(of: "private func mappingHoldOptionColumn("))
        let timingStart = try #require(settings.range(of: "private var mappingGestureTimingSection:"))
        let panel = settings[panelStart.lowerBound..<modesStart.lowerBound]
        #expect(!panel.contains("button_mapping.hold.current_setting"))
        #expect(!panel.contains("button_mapping.hold.timing_help"))
        let modes = settings[modesStart.lowerBound..<titleStart.lowerBound]
        #expect(modes.contains("snapshot.allowsKeyHold"))
        #expect(!modes.contains("blockers(for:"))
        let column = settings[columnStart.lowerBound..<timingStart.lowerBound]
        #expect(column.contains("button_mapping.hold.timing_help"))
        #expect(!settings.contains("button_mapping.hold.paused_tag"))
    }

    @Test func cloudPhoneRemoteUsesOnlyTheCloudflareRelayContract() throws {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let membershipSource = try String(
            contentsOf: root.appendingPathComponent(
                "Sources/RemoteMic/MembershipFeatureIntegration.swift"
            ),
            encoding: .utf8
        )
        let bridgeSource = try String(
            contentsOf: root.appendingPathComponent(
                "Sources/RemoteMic/BridgeAppModel.swift"
            ),
            encoding: .utf8
        )
        let compatibilitySource = try String(
            contentsOf: root.appendingPathComponent(
                "Sources/PublicRemoteCompatibility/Core/RemoteCompatibility.swift"
            ),
            encoding: .utf8
        )

        #expect(membershipSource.contains("adapter.createRemoteSessionWithDiagnostics("))
        #expect(membershipSource.contains("supportsRemoteSessionAuthorization"))
        #expect(bridgeSource.contains(".createRemoteSessionAuthorization("))
        #expect(bridgeSource.contains("idempotencyKey: idempotencyKey"))
        #expect(bridgeSource.contains("webRemoteState = .membershipRequired"))
        #expect(bridgeSource.contains("membership_check=bypassed"))
        #expect(bridgeSource.contains("/__local-test/remote-session"))
        #expect(!bridgeSource.contains("webRemoteBuildChannel"))
        #expect(!bridgeSource.contains("webRemoteServiceEnvironment == \"staging\""))
        #expect(bridgeSource.contains("Self.isLoopbackRelayURL(relayURL)"))
        #expect(!bridgeSource.contains("webRemoteMembershipBypassRequested"))
        #expect(bridgeSource.contains("var isWebRemoteMembershipBypassAvailable: Bool { false }"))
        #expect(bridgeSource.contains("func setWebRemoteMembershipBypassEnabled(_ enabled: Bool) {}"))
        let bypassPolicy = bridgeSource.components(separatedBy: "var isWebRemoteMembershipBypassEnabled: Bool {")[1]
            .components(separatedBy: "private static func isLoopbackRelayURL")[0]
        #expect(bypassPolicy.contains("membershipFeature.remoteSessionMembershipBypassEnabled"))
        #expect(!bypassPolicy.contains("WebRemoteConfiguration.relayURL()"))
        #expect(bridgeSource.contains("testMembershipBypass: isWebRemoteMembershipBypassEnabled"))
        let environmentSubscription = bridgeSource.components(
            separatedBy: "membershipEnvironmentCancellable ="
        )[1].components(separatedBy: "audioOutput.onConfigurationChange")[0]
        #expect(environmentSubscription.contains("self.webRemoteClient.stop()"))
        #expect(environmentSubscription.contains("self.webRemoteState = .disabled"))
        #expect(environmentSubscription.contains("self.webRemoteSessionGeneration &+= 1"))
        #expect(environmentSubscription.contains("self.webRemoteSessionIdempotencyKey = nil"))
        #expect(environmentSubscription.contains("reason=service_environment_changed"))
        #expect(membershipSource.contains("testMembershipBypass: testMembershipBypass"))
        #expect(!bridgeSource.contains("legacyVPS"))
        #expect(!bridgeSource.contains("legacy_vps"))
        #expect(bridgeSource.contains("type: \"sessionAttach\"") == false)
        #expect(bridgeSource.contains("relay_mode=cloudflare_v1"))
        #expect(compatibilitySource.contains("public enum WebRemoteSessionAuthorization"))
        #expect(compatibilitySource.contains("case cloudflareV1("))
        #expect(!compatibilitySource.contains("legacyVPS"))
    }

    @Test func remoteCardsShowCompleteNamesWithoutDuplicateConnectionSummary() throws {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let settingsSource = try String(
            contentsOf: root.appendingPathComponent("Sources/RemoteMic/SettingsView.swift"),
            encoding: .utf8
        )
        let appSource = try String(
            contentsOf: root.appendingPathComponent("Sources/RemoteMic/RemoteMicApp.swift"),
            encoding: .utf8
        )
        let chinese = try String(
            contentsOf: root.appendingPathComponent("Resources/zh-Hans.lproj/Localizable.strings"),
            encoding: .utf8
        )
        let english = try String(
            contentsOf: root.appendingPathComponent("Resources/en.lproj/Localizable.strings"),
            encoding: .utf8
        )

        #expect(chinese.contains(#""remote.device.model.rc001" = "小米蓝牙遥控器 2";"#))
        #expect(chinese.contains(#""remote.device.model.rc003" = "小米蓝牙遥控器 2 Pro";"#))
        #expect(english.contains(#""remote.device.model.rc001" = "Xiaomi Bluetooth Remote 2";"#))
        #expect(english.contains(#""remote.device.model.rc003" = "Xiaomi Bluetooth Remote 2 Pro";"#))
        #expect(chinese.contains(#""remote.device.model.apple_siri_remote_a2854" = "苹果遥控器 Type-C";"#))
        #expect(chinese.contains(#""remote.device.model.apple_siri_remote_a2540" = "苹果遥控器 Lightning";"#))

        let shared = try String(contentsOf: root.appendingPathComponent("Sources/RemoteMic/RemoteDeviceCard.swift"), encoding: .utf8)
        #expect(settingsSource.contains("return RemoteDeviceCard("))
        #expect(settingsSource.contains("remoteDeviceCard(profile, history: true)"))
        #expect(shared.contains("Text(modelName)"))
        #expect(shared.contains("Text(systemName)"))
        #expect(shared.contains("Image(systemName: \"bolt.fill\")"))
        #expect(shared.contains("SettingsPageBehavior.mappingRemoteCardHeight"))
        #expect(shared.contains("SettingsPageBehavior.mappingRemoteCardWidth"))
        // The whole card must route to device selection; a background-only gesture
        // leaves the text rows as dead zones. Text and battery carry their own gestures
        // because macOS Text views consume the click before the background.
        #expect(shared.components(separatedBy: ".onTapGesture(perform: onSelect)").count - 1 >= 6)
        for symbol in ["battery.0percent", "battery.25percent", "battery.50percent", "battery.75percent", "battery.100percent"] {
            #expect(shared.contains(symbol))
        }

        let panelStart = try #require(settingsSource.range(of: "private var connectionDevicePanel"))
        let panelEnd = try #require(settingsSource.range(
            of: "private var mappingPage",
            range: panelStart.upperBound..<settingsSource.endIndex
        ))
        let panelSource = settingsSource[panelStart.lowerBound..<panelEnd.lowerBound]
        #expect(!panelSource.contains("Text(selectedRemoteDisplayName)"))
        #expect(!panelSource.contains("StatusPill(text: connectionBadge"))

        #expect(appSource.contains(
            "fileMenu.addItem(menuItem(\"menu.open_log_folder\", action: #selector(showLog)))"
        ))
    }

    @Test func siriRemoteBatteryPresentationHidesOnlyWhenEveryPowerSignalIsUnavailable() {
        #expect(!RemoteBatteryPresentationPolicy.shouldShowBattery(
            model: .appleSiriRemoteA2854,
            level: nil,
            powerState: nil
        ))
        #expect(!RemoteBatteryPresentationPolicy.shouldShowBattery(
            model: .appleSiriRemoteA2540,
            level: nil,
            powerState: .unknown
        ))
        #expect(!RemoteBatteryPresentationPolicy.shouldShowBattery(
            model: .appleSiriRemoteA2854,
            level: nil,
            powerState: .onBattery
        ))
        #expect(RemoteBatteryPresentationPolicy.shouldShowBattery(
            model: .appleSiriRemoteA2854,
            level: 75,
            powerState: .unknown
        ))
        #expect(RemoteBatteryPresentationPolicy.shouldShowBattery(
            model: .appleSiriRemoteA2540,
            level: nil,
            powerState: .charging
        ))
        #expect(RemoteBatteryPresentationPolicy.shouldShowBattery(
            model: .rc003,
            level: nil,
            powerState: nil
        ))
    }

    @Test func remoteCardBatteryTrailsActionButtonsForEveryModel() throws {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let source = try String(
            contentsOf: root.appendingPathComponent("Sources/RemoteMic/RemoteDeviceCard.swift"),
            encoding: .utf8
        )
        let membership = try #require(source.range(of: "if let membershipTitle {"))
        let connection = try #require(source.range(of: "if let connectionTitle {"))
        let battery = try #require(source.range(of: "if showsBattery { batteryLabel }"))
        #expect(membership.lowerBound < battery.lowerBound)
        #expect(connection.lowerBound < battery.lowerBound)
        #expect(source.components(separatedBy: "if showsBattery { batteryLabel }").count - 1 == 1)
    }

    @Test func remoteSelectorsKeepAppleActivationCardsAndDiscoveryFallback() throws {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let source = try String(
            contentsOf: root.appendingPathComponent("Sources/RemoteMic/SettingsView.swift"),
            encoding: .utf8
        )

        let selectorStart = try #require(source.range(of: "private func remoteDeviceSelector"))
        let selectorEnd = try #require(source.range(
            of: "private func remoteDeviceCard",
            range: selectorStart.upperBound..<source.endIndex
        ))
        let selectorSource = source[selectorStart.lowerBound..<selectorEnd.lowerBound]

        #expect(selectorSource.contains("model.isRemoteConnected(profile.id)"))
        #expect(selectorSource.contains("(!vertical && profile.model.usesPrivateAdapter)"))
        #expect(selectorSource.contains("profile.model.isAppleSiriRemote") == false)
        #expect(selectorSource.contains("RemoteDeviceNamePolicy.sortedForCards("))
        #expect(selectorSource.contains("modelName: remoteModelName"))
        #expect(selectorSource.contains("systemName: { model.systemDeviceName(for: $0) }"))
        #expect(selectorSource.contains("ForEach(visibleProfiles)"))
        #expect(selectorSource.contains("remoteDeviceEmptyState(vertical: vertical)"))
        #expect(!selectorSource.contains("fillsWidth: visibleProfiles.count == 2"))
        #expect(selectorSource.contains("ViewThatFits(in: .horizontal)"))
        #expect(selectorSource.contains("cards.fixedSize(horizontal: true, vertical: false)"))
        #expect(selectorSource.contains(".frame(maxWidth: .infinity, alignment: .trailing)"))
        #expect(selectorSource.contains("ScrollView(.horizontal, showsIndicators: false)"))
        #expect(!selectorSource.contains("ScrollView(.horizontal, showsIndicators: true)"))
        #expect(!selectorSource.contains("ForEach(settings.remoteDeviceProfiles)"))
        #expect(source.contains("Button(localization.text(\"connection.action.reconnect\")"))
        #expect(source.contains("remote.device.system_name_unknown"))
    }

    /// 按键页空状态与已连接设备卡共用页头 HStack 的底边。
    /// 空状态一旦比设备卡高或宽，遥控器连上的瞬间就会把分隔线和整页内容顶上去。
    @Test func mappingEmptyRemoteStateMatchesRemoteCardSize() throws {
        #expect(SettingsPageBehavior.mappingRemoteCardWidth == 232)
        #expect(SettingsPageBehavior.mappingRemoteCardHeight == 72)

        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let source = try String(
            contentsOf: root.appendingPathComponent("Sources/RemoteMic/SettingsView.swift"),
            encoding: .utf8
        )

        let emptyStart = try #require(source.range(of: "private func remoteDeviceEmptyState"))
        let emptyEnd = try #require(source.range(
            of: "private func remoteDeviceCard",
            range: emptyStart.upperBound..<source.endIndex
        ))
        let emptySource = source[emptyStart.lowerBound..<emptyEnd.lowerBound]
        let horizontalStart = try #require(emptySource.range(of: "} else {"))
        let horizontalSource = emptySource[horizontalStart.upperBound...]

        #expect(emptySource.contains("if vertical"))
        #expect(emptySource.contains("VStack(alignment: .leading, spacing: 8)"))
        #expect(horizontalSource.contains("VStack(alignment: .leading, spacing: 4)"))
        #expect(horizontalSource.contains("width: SettingsPageBehavior.mappingRemoteCardWidth"))
        #expect(horizontalSource.contains("height: SettingsPageBehavior.mappingRemoteCardHeight"))
        #expect(horizontalSource.contains(".lineLimit(2)"))
        #expect(horizontalSource.contains(".fixedSize(horizontal: false, vertical: true)"))
        #expect(horizontalSource.contains(".layoutPriority(1)"))
        #expect(horizontalSource.contains("Button(localization.text(\"connection.action.reconnect\")"))
        #expect(source.contains("return RemoteDeviceCard("))
    }

    @Test func settingsPageKeepsVersionFeaturesTogetherAndLanguagesVisible() throws {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let source = try String(
            contentsOf: root.appendingPathComponent("Sources/RemoteMic/SettingsView.swift"),
            encoding: .utf8
        )

        let settingsPage = try #require(source.components(separatedBy: "private var aboutPage").last)
        #expect(settingsPage.contains("updateInformationContent"))
        #expect(settingsPage.contains("about.version.check_prerelease"))
        #expect(settingsPage.contains("about.version.update_to"))
        #expect(settingsPage.contains("settingsPage(contentPadding: 28)"))
        #expect(!settingsPage.contains("settings.application_updates.title"))
        #expect(!settingsPage.contains("about.version.recheck"))
        #expect(!settingsPage.contains("about.version.history"))
        #expect(settingsPage.contains("ForEach(AppLanguage.allCases)"))
        #expect(settingsPage.contains(".pickerStyle(.segmented)"))
        let languageSectionStart = try #require(
            settingsPage.range(of: "Text(verbatim: localization.text(\"about.preferences.language\"))")
        )
        let languageSectionEnd = try #require(
            settingsPage.range(
                of: "Text(verbatim: localization.text(\"about.preferences.restart_onboarding\"))",
                range: languageSectionStart.upperBound..<settingsPage.endIndex
            )
        )
        let languageSection = settingsPage[languageSectionStart.lowerBound..<languageSectionEnd.lowerBound]
        #expect(languageSection.contains(".frame(width: 300)"))
        #expect(languageSection.contains(".frame(maxWidth: .infinity, alignment: .leading)"))
        let languageRowIcon = settingsPage[..<languageSectionStart.lowerBound].suffix(200)
        #expect(languageRowIcon.contains("SettingsRowHeader(systemName: \"globe\""))
        #expect(!languageRowIcon.contains(".foregroundStyle(.green)"))
        let rowIconSource = try String(
            contentsOf: root.appendingPathComponent("Sources/RemoteMic/SettingsRowIcon.swift"),
            encoding: .utf8
        )
        #expect(rowIconSource.contains(".resizable()"))
        #expect(rowIconSource.contains(".frame(width: 18, height: 18)"))
        #expect(rowIconSource.contains(".frame(width: 34, height: 18)"))
        #expect(rowIconSource.contains("HStack(alignment: .center"))
        #expect(rowIconSource.contains("VStack(alignment: .leading, spacing: detailSpacing)"))
        #expect(!settingsPage.contains("help.glossary.open"))
        #expect(!settingsPage.contains("openGlossary"))

        let appSource = try String(
            contentsOf: root.appendingPathComponent("Sources/RemoteMic/RemoteMicApp.swift"),
            encoding: .utf8
        )
        #expect(appSource.contains("SPUStandardUserDriverDelegate"))
        #expect(appSource.contains("userDriverDelegate: self"))
        #expect(appSource.contains("standardUserDriverShouldShowVersionHistory(for item: SUAppcastItem) -> Bool"))
        #expect(appSource.contains("semantic_newer_but_sparkle_rejected"))
    }

    @Test func statisticsVoiceSessionRankingUsesAccentColorForDecorativeHighlight() throws {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let source = try String(
            contentsOf: root.appendingPathComponent("Sources/RemoteMic/SettingsView.swift"),
            encoding: .utf8
        )
        let panelStart = try #require(source.range(of: "private var statisticsVoiceSessionRankingPanel"))
        let panelEnd = try #require(
            source.range(
                of: "private var transcriptHistoryPage",
                range: panelStart.upperBound..<source.endIndex
            )
        )
        let panel = source[panelStart.lowerBound..<panelEnd.lowerBound]
        #expect(!panel.contains(".foregroundStyle(.orange)"))
        #expect(panel.contains(".foregroundStyle(Color.accentColor)"))
    }

    @Test func settingsPageUsesAnInlineAppIconPickerWithoutUnavailablePlaceholders() throws {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let settingsSource = try String(
            contentsOf: root.appendingPathComponent("Sources/RemoteMic/SettingsView.swift"),
            encoding: .utf8
        )
        let controllerSource = try String(
            contentsOf: root.appendingPathComponent("Sources/RemoteMic/AppIconController.swift"),
            encoding: .utf8
        )
        let buildSource = try String(
            contentsOf: root.appendingPathComponent("scripts/build-app.sh"),
            encoding: .utf8
        )
        let verifySource = try String(
            contentsOf: root.appendingPathComponent("scripts/verify-app.sh"),
            encoding: .utf8
        )

        #expect(settingsSource.contains("appIconPreferenceRow"))
        #expect(settingsSource.contains("ForEach(appIconCatalog.options)"))
        #expect(settingsSource.contains("settings.appIconIdentifier = option.id"))
        #expect(!settingsSource.contains("VStack(spacing: 5)"))
        #expect(settingsSource.contains(".accessibilityLabel(Text(verbatim: localization.text(option.titleKey)))"))
        #expect(!settingsSource.contains("Picker(\"about.preferences.app_icon\""))
        #expect(controllerSource.contains("struct AppIconIdentifier"))
        #expect(controllerSource.contains("let options: [AppIconOption]"))
        #expect(controllerSource.contains("subdirectory: \"AppIcons\""))
        #expect(controllerSource.contains("resourceName: \"faceted-duck\""))
        #expect(controllerSource.contains("contentScale: 0.92"))
        #expect(!controllerSource.contains("faceted-duck-intel"))
        #expect(buildSource.contains("Resources/AppIcons"))
        #expect(verifySource.contains("cmp -s"))
    }

    @Test func settingsPageOffersAnOptInLoginItemWithSystemApprovalRecovery() throws {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let settingsSource = try String(
            contentsOf: root.appendingPathComponent("Sources/RemoteMic/SettingsView.swift"),
            encoding: .utf8
        )
        let serviceSource = try String(
            contentsOf: root.appendingPathComponent("Sources/RemoteMic/LoginItemService.swift"),
            encoding: .utf8
        )

        #expect(settingsSource.contains("about.preferences.launch_at_login"))
        #expect(settingsSource.contains("loginItemService.setEnabled"))
        #expect(settingsSource.contains("loginItemService.openLoginItemsSettings"))
        #expect(settingsSource.contains("loginItemService.refresh()"))
        #expect(serviceSource.contains("SMAppService.mainApp"))
        #expect(serviceSource.contains("SMAppService.openSystemSettingsLoginItems()"))
        #expect(!serviceSource.contains("UserDefaults"))
    }

    @Test func privateFeatureUIIsDelegatedAndHiddenByDefault() throws {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let source = try String(
            contentsOf: root.appendingPathComponent("Sources/RemoteMic/SettingsView.swift"),
            encoding: .utf8
        )

        #expect(source.contains("privateFeature.isFeatureVisible"))
        #expect(source.contains("privateFeature.shouldShowEnrollment"))
        #expect(source.contains("privateFeature.settingsView()"))
        #expect(source.contains("privateFeature.enrollmentView()"))
        #expect(!source.contains("deepSeek"))
        #expect(!source.contains("postDictation"))

        let versionSummary = try #require(
            source.components(separatedBy: "Text(currentVersionWithBuild)").last?
                .components(separatedBy: "if case let .available(update)").first
        )
        #expect(!versionSummary.contains(".onTapGesture"))
        #expect(!versionSummary.contains(".gesture"))
    }

    @Test func settingsPageDisplaysBuildAfterTheVersion() throws {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let settingsSource = try String(
            contentsOf: root.appendingPathComponent("Sources/RemoteMic/SettingsView.swift"),
            encoding: .utf8
        )
        let englishLocalization = try String(
            contentsOf: root.appendingPathComponent("Resources/en.lproj/Localizable.strings"),
            encoding: .utf8
        )
        let chineseLocalization = try String(
            contentsOf: root.appendingPathComponent("Resources/zh-Hans.lproj/Localizable.strings"),
            encoding: .utf8
        )

        let sidebar = try #require(
            settingsSource.components(separatedBy: "private var sidebar").last?
                .components(separatedBy: "private var aboutPage").first
        )
        let aboutPage = try #require(settingsSource.components(separatedBy: "private var aboutPage").last)
        #expect(sidebar.contains("Text(currentVersion)"))
        #expect(!sidebar.contains("Text(currentVersionWithBuild)"))
        #expect(aboutPage.contains("Text(currentVersionWithBuild)"))
        #expect(settingsSource.contains("private var currentVersionWithBuild: String"))
        #expect(aboutPage.contains("about.version.current_with_build"))
        #expect(settingsSource.contains("CFBundleVersion"))
        #expect(englishLocalization.contains(
            "about.version.current_with_build\" = \"Version %1$@ (Build %2$@)\""
        ))
        #expect(chineseLocalization.contains(
            "about.version.current_with_build\" = \"版本 %1$@（Build %2$@）\""
        ))
    }

    @Test func macroFeatureUIIsDelegatedWithoutPublishingItsImplementation() throws {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let integration = try String(
            contentsOf: root.appendingPathComponent(
                "Sources/RemoteMic/MacroFeatureIntegration.swift"
            ),
            encoding: .utf8
        )
        let settings = try String(
            contentsOf: root.appendingPathComponent("Sources/RemoteMic/SettingsView.swift"),
            encoding: .utf8
        )
        let model = try String(
            contentsOf: root.appendingPathComponent("Sources/RemoteMic/BridgeAppModel.swift"),
            encoding: .utf8
        )
        let chinese = try String(
            contentsOf: root.appendingPathComponent(
                "Resources/zh-Hans.lproj/Localizable.strings"
            ),
            encoding: .utf8
        )
        let english = try String(
            contentsOf: root.appendingPathComponent(
                "Resources/en.lproj/Localizable.strings"
            ),
            encoding: .utf8
        )

        #expect(integration.contains("#if canImport(SayAllMacroRemoteMic)"))
        #expect(integration.contains("feature.executeBoundMacro"))
        #expect(integration.contains("feature.hasActiveBinding"))
        #expect(integration.contains("feature.noteButtonInteraction"))
        #expect(integration.contains("onBindingEditorActivityChanged"))
        #expect(integration.contains("@Published private(set) var isEditorActive"))
        #expect(settings.contains("macroFeature.settingsView"))
        #expect(settings.contains(".font(.system(size: 12))"))
        #expect(settings.contains("macroFeature.enrollmentView"))
        #expect(settings.contains("macroFeature.setEditorActive(false)"))
        #expect(settings.contains("if section != .macros"))
        #expect(model.contains("!self.macroFeature.isEditorActive &&"))
        #expect(model.contains("!suppressConfiguredAction &&"))
        #expect(model.contains("!holdConfiguredActionForPendingIdentity"))
        #expect(model.contains("if macroFeature.isEditorActive"))
        #expect(chinese.contains("输入框"))
        #expect(english.contains("Select Input Field"))
        #expect(!settings.contains("macro_buttons"))
        #expect(!settings.contains("EarlyAccessController"))
    }

    @Test func sidebarKeepsTheProductPriorityOrder() {
        #expect(SettingsPageBehavior.sidebarSections(
            privateFeatureVisible: true,
            macroFeatureVisible: true,
            buttonProfilesVisible: true,
            membershipVisible: true
        ) == [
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
        ])
    }

    @Test func updateBadgeBelongsOnlyToTheSettingsSidebarEntry() throws {
        for section in SettingsSection.allCases {
            #expect(SettingsPageBehavior.showsUpdateBadge(
                for: section,
                hasUnseenUpdate: true
            ) == (section == .about))
            #expect(SettingsPageBehavior.marksUpdateAsSeen(
                whenSelecting: section
            ) == (section == .about))
        }
        #expect(!SettingsPageBehavior.showsUpdateBadge(
            for: .about,
            hasUnseenUpdate: false
        ))

        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let source = try String(
            contentsOf: root.appendingPathComponent("Sources/RemoteMic/SettingsView.swift"),
            encoding: .utf8
        )
        #expect(source.contains("selectSidebarSection(section)"))
        #expect(source.contains("updateInformation.markAvailableUpdateSeen()"))
    }

    @Test func profileSidebarUsesTheLoginFallbackAndSanitizedAccountDisplayName() throws {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let source = try String(
            contentsOf: root.appendingPathComponent("Sources/RemoteMic/SettingsView.swift"),
            encoding: .utf8
        )
        let integration = try String(
            contentsOf: root.appendingPathComponent(
                "Sources/RemoteMic/MembershipFeatureIntegration.swift"
            ),
            encoding: .utf8
        )

        #expect(source.contains(
            "accountDisplayName: sidebarAccountDisplayName ?? membershipFeature.accountDisplayName"
        ))
        #expect(integration.contains("@Published private(set) var accountDisplayName: String?"))
        #expect(integration.contains("adapter.$accountDisplayName"))
    }

    @Test func defaultSettingsPageTracksTheFirstVisibleSidebarSection() throws {
        let visibleSections = SettingsPageBehavior.sidebarSections(
            privateFeatureVisible: false,
            macroFeatureVisible: false,
            buttonProfilesVisible: false,
            membershipVisible: false
        )
        #expect(SettingsPageBehavior.initialSection(
            requestedSection: nil,
            privateFeatureVisible: false,
            macroFeatureVisible: false,
            buttonProfilesVisible: false,
            membershipVisible: false
        ) == visibleSections.first)
        #expect(SettingsPageBehavior.initialSection(
            requestedSection: .about,
            privateFeatureVisible: false,
            macroFeatureVisible: false,
            buttonProfilesVisible: false,
            membershipVisible: false
        ) == .about)

        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let settingsSource = try String(
            contentsOf: root.appendingPathComponent("Sources/RemoteMic/SettingsView.swift"),
            encoding: .utf8
        )
        let rootViewSource = try String(
            contentsOf: root.appendingPathComponent("Sources/RemoteMic/RemoteMicRootView.swift"),
            encoding: .utf8
        )
        let appSource = try String(
            contentsOf: root.appendingPathComponent("Sources/RemoteMic/RemoteMicApp.swift"),
            encoding: .utf8
        )

        #expect(settingsSource.contains("initialSection: SettingsSection? = nil"))
        #expect(settingsSource.contains("SettingsPageBehavior.initialSection("))
        #expect(settingsSource.contains("SettingsPageBehavior.sidebarSections("))
        #expect(rootViewSource.contains("initialSettingsSection: SettingsSection? = nil"))
        #expect(appSource.contains("showSettingsWindow()"))
        #expect(!appSource.contains("showSettingsWindow(initialSection: .connection)"))
    }

    @Test func settingsScreenshotGateCoversEveryReleaseVisiblePage() throws {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let source = try String(
            contentsOf: root.appendingPathComponent(
                "Sources/RemoteMic/SettingsScreenshotRenderer.swift"
            ),
            encoding: .utf8
        )
        let sectionsStart = try #require(source.range(of: "private static let sections"))
        let listStart = try #require(source.range(
            of: "= [",
            range: sectionsStart.upperBound..<source.endIndex
        ))
        let listEnd = try #require(source.range(
            of: "]",
            range: listStart.upperBound..<source.endIndex
        ))
        let sections = source[listStart.lowerBound...listEnd.lowerBound]

        for section in [
            ".mapping",
            ".voiceInput",
            ".macros",
            ".buttonProfiles",
            ".membership",
            ".statistics",
            ".transcripts",
            ".connection",
            ".about",
        ] {
            #expect(sections.contains(section))
        }
        #expect(!sections.contains(".privateFeature"))
        #expect(source.contains(
            "model.privateFeature.updateLocaleIdentifier(localization.locale.identifier)"
        ))
        #expect(source.contains(
            "model.macroFeature.updateLocaleIdentifier(localization.locale.identifier)"
        ))
        #expect(source.contains("REMOTE_MIC_SETTINGS_SCREENSHOT_OPEN_ACTION_EDITOR"))
        #expect(source.contains("REMOTE_MIC_SETTINGS_SCREENSHOT_ACTION_BUTTON"))
        #expect(source.contains(
            "model.membershipFeature.updateLocaleIdentifier(localization.locale.identifier)"
        ))
        #expect(source.contains("REMOTE_MIC_SETTINGS_SCREENSHOT_OPEN_SHORTCUT_EDITOR"))
        #expect(source.contains("REMOTE_MIC_SETTINGS_SCREENSHOT_SHORTCUT_MODE"))
    }

    @Test func transcriptHistoryHasDedicatedSidebarPageAndUsesThePublicVoiceLifecycle() throws {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let settingsSource = try String(
            contentsOf: root.appendingPathComponent("Sources/RemoteMic/SettingsView.swift"),
            encoding: .utf8
        )
        let historySource = try String(
            contentsOf: root.appendingPathComponent(
                "Sources/RemoteMic/TranscriptHistorySection.swift"
            ),
            encoding: .utf8
        )
        let modelSource = try String(
            contentsOf: root.appendingPathComponent("Sources/RemoteMic/BridgeAppModel.swift"),
            encoding: .utf8
        )
        let captureSource = try String(
            contentsOf: root.appendingPathComponent(
                "Sources/RemoteMic/TranscriptCaptureCoordinator.swift"
            ),
            encoding: .utf8
        )

        let statisticsPage = try #require(
            settingsSource.components(separatedBy: "private var statisticsPage").last?
                .components(separatedBy: "private var transcriptHistoryPage").first
        )
        let transcriptPage = try #require(
            settingsSource.components(separatedBy: "private var transcriptHistoryPage").last?
                .components(separatedBy: "private var voiceSessionRankingCard").first
        )
        #expect(!statisticsPage.contains("TranscriptHistorySection(model: model, settings: settings)"))
        #expect(settingsSource.contains("static let transcripts = SettingsSection"))
        #expect(settingsSource.contains("case .transcripts: return \"settings.section.transcripts\""))
        #expect(transcriptPage.contains("TranscriptHistorySection(model: model, settings: settings)"))
        #expect(transcriptPage.contains(
            "PageHeader(title: localization.text(\"statistics.transcripts.title\"))\n"
                + "                    .fixedSize(horizontal: true, vertical: false)\n"
                + "                    .layoutPriority(2)"
        ))
        let titlePosition = try #require(transcriptPage.range(
            of: "PageHeader(title: localization.text(\"statistics.transcripts.title\"))"
        ))
        let privacyPosition = try #require(transcriptPage.range(
            of: "Text(localization.text(\"statistics.transcripts.privacy\"))"
        ))
        let spacerPosition = try #require(transcriptPage.range(of: "Spacer(minLength: 16)"))
        let togglePosition = try #require(transcriptPage.range(
            of: "Toggle(\n                    localization.text(\"statistics.transcripts.enable\")"
        ))
        #expect(titlePosition.lowerBound < privacyPosition.lowerBound)
        #expect(privacyPosition.lowerBound < spacerPosition.lowerBound)
        #expect(spacerPosition.lowerBound < togglePosition.lowerBound)
        #expect(transcriptPage.contains("$settings.localTranscriptHistoryEnabled"))
        #expect(transcriptPage.contains(".disabled(!settings.localTranscriptHistoryEnabled)"))
        #expect(settingsSource.contains("let policy = settings.transcriptAccessPolicy"))
        #expect(settingsSource.contains("policy.isAllowed(bundleIdentifier: $0.bundleIdentifier)"))
        #expect(transcriptPage.contains(".lineLimit(2)"))
        #expect(transcriptPage.contains(".fixedSize(horizontal: false, vertical: true)"))
        #expect(!transcriptPage.contains("StatusPill("))
        #expect(historySource.contains("allowedBundleIdentifiers.map { bundleIdentifier in"))
        #expect(historySource.contains("private var applicationManagementPanel"))
        #expect(historySource.contains("private var applicationSwitcherContent"))
        #expect(!historySource.contains("private var allowedApplicationsSection"))
        #expect(historySource.contains("xmark.circle.fill"))
        #expect(historySource.contains("Dictionary(grouping: entries"))
        #expect(historySource.contains("allApplicationsButton"))
        #expect(historySource.contains("selectedApplicationKey = nil"))
        #expect(historySource.contains("applicationKey: activeApplicationKey"))
        #expect(historySource.contains("applicationKey: nil"))
        #expect(historySource.contains(".sorted { $0.id > $1.id }"))
        #expect(historySource.contains("latestEndedAt: max("))
        #expect(historySource.contains("private var isApplicationSwitcherExpanded = false"))
        #expect(historySource.contains("ScrollViewReader { proxy in"))
        #expect(historySource.contains("LazyVGrid("))
        #expect(historySource.contains("private var expandedDayKeys: Set<String> = []"))
        #expect(!historySource.contains("ForEach(recordingDayGroups)"))
        #expect(historySource.contains("recordingAssetsBySessionID"))
        #expect(historySource.contains("statistics.transcripts.expand_applications"))
        #expect(!historySource.contains("statistics.transcripts.view_more_by_application"))
        #expect(!historySource.contains("hasEarlierEntries"))
        #expect(historySource.contains("static let recentWindow: TimeInterval"))
        #expect(historySource.contains("private func toggleDay(_ dayKey: String)"))
        #expect(historySource.contains("LazyVStack(alignment: .leading, spacing: 0)"))
        #expect(historySource.contains(
            "TranscriptHistoryPresentationPolicy.timelineItems("
        ))
        #expect(historySource.contains("ForEach(Array(items.enumerated()), id: \\.element.id)"))
        #expect(historySource.contains("timelineEntryView(entry, isLast: isLast)"))
        #expect(!historySource.contains("dayGroupView(group)"))
        #expect(!historySource.contains(".frame(width: 250, alignment: .topLeading)"))
        #expect(historySource.contains("private var deleteAllRow"))
        #expect(historySource.contains("let panel = NSOpenPanel()"))
        #expect(historySource.contains("panel.allowedContentTypes = [.application]"))
        #expect(historySource.contains("TranscriptAllowedAppsPickerDelegate"))
        #expect(historySource.contains("confirmationRequest = .addAllowedApplication"))
        #expect(historySource.contains("statistics.transcripts.allowed_apps.add_confirm.title"))
        #expect(historySource.contains(
            "removeAllowedApplication(\n                    applicationKey: application.id"
        ))
        #expect(historySource.contains(
            "model.deleteTranscriptApplication(bundleIdentifier: bundleIdentifier)"
        ))
        #expect(historySource.contains(
            "model.deleteRecordingApplication(bundleIdentifier: bundleIdentifier)"
        ))
        #expect(modelSource.contains("let applicationKeys = Set(transcriptRecords.lazy"))
        #expect(modelSource.contains("let applicationKeys = Set(recordingAssets.lazy"))
        #expect(!historySource.contains("statistics.transcripts.delete_application"))
        #expect(!historySource.contains("TranscriptAgentAccessSection"))
        #expect(historySource.contains(".buttonStyle(.borderless)"))
        #expect(!historySource.contains("private var overviewPanel"))
        #expect(!historySource.contains("private var privacyPanel"))
        #expect(historySource.contains("settings.localTranscriptHistoryEnabled"))
        #expect(historySource.contains("NSWorkspace.shared.urlForApplication"))
        #expect(historySource.contains("NSWorkspace.shared.icon(forFile:"))
        #expect(historySource.contains("applicationDisplayName"))
        #expect(historySource.contains("model.copyTranscript(record)"))
        #expect(!historySource.contains("model.revealRecording"))
        #expect(historySource.contains("model.deleteTranscriptRecord(record)"))
        #expect(historySource.contains("model.deleteTranscriptRecordAndRecording"))
        #expect(!historySource.contains("waveform.badge.minus"))
        #expect(historySource.contains("recordingPlaybackButton"))
        #expect(historySource.contains("recordingStopButton"))
        #expect(historySource.contains(
            "model.deleteTranscriptApplication(bundleIdentifier: bundleIdentifier)"
        ))
        #expect(historySource.contains(
            "model.deleteRecordingApplication(bundleIdentifier: bundleIdentifier)"
        ))
        #expect(historySource.contains("model.deleteAllTranscripts()"))
        #expect(historySource.contains("model.recordingPlaybackError"))
        #expect(historySource.contains("TRANSCRIPT HISTORY display_failed"))
        #expect(historySource.contains("reason = \"date_groups_collapsed\""))
        #expect(historySource.contains("displayed_count=\\(displayedCount)"))

        #expect(modelSource.contains("transcriptCaptureCoordinator.startSession("))
        #expect(modelSource.contains("if canCapture {"))
        #expect(modelSource.contains(
            "transcriptCaptureCoordinator.finishSession(endedAt: endedAt)"
        ))
        #expect(modelSource.contains("RECORDING ASSET playback_failed"))
        #expect(modelSource.contains("record_id=\\(asset.id.uuidString)"))
        #expect(modelSource.contains("session_id=\\(asset.sessionID.uuidString)"))
        #expect(modelSource.contains("AppLogger.stableToken(asset.applicationKey"))
        #expect(modelSource.contains("reason=\\(failure.logReason)"))
        #expect(modelSource.contains("stage=\\(stage.rawValue)"))
        #expect(modelSource.contains("RECORDING ASSET playback_integrity"))
        #expect(modelSource.contains("byte_count_match=\\(diagnostics.byteCountMatches)"))
        #expect(modelSource.contains("sha256_match=\\(diagnostics.sha256Matches)"))
        #expect(modelSource.contains("transcriptCaptureCoordinator.cancel()"))
        #expect(modelSource.contains("FrontmostApplicationMetadata.current()"))
        #expect(modelSource.contains("self.settings.localTranscriptHistoryEnabled &&"))
        #expect(modelSource.contains("!self.settings.localTranscriptAllowedBundleIdentifiers.isEmpty"))
        #expect(modelSource.contains("settings.transcriptAccessPolicy.isAllowed("))
        #expect(modelSource.contains("accessPolicy.canRecord("))
        #expect(modelSource.contains("cancelTranscriptAccessIfPolicyRevoked()"))
        #expect(modelSource.contains("reason: \"policy_revoked\""))
        #expect(modelSource.contains("recordingPlaybackAssetID"))
        #expect(modelSource.contains("isRecordingPlaybackPlaying"))
        #expect(modelSource.contains("audioPlayerDidFinishPlaying"))
        let refreshStart = try #require(modelSource.range(of: "func refreshTranscriptRecords()"))
        let refreshEnd = try #require(modelSource.range(of: "func playRecording("))
        let refreshBody = modelSource[refreshStart.lowerBound..<refreshEnd.lowerBound]
        #expect(refreshBody.contains("self.transcriptRecords != records"))
        #expect(refreshBody.contains("self.recordingAssets != assets"))
        #expect(!refreshBody.contains("recordingToggleCancellable ="))
        #expect(!captureSource.contains("PrivateFeatureIntegration"))
        #expect(!captureSource.contains("API"))
    }

    @Test func profileOwnsSharingAboveStatisticsWithoutASidebarEntry() throws {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let source = try String(
            contentsOf: root.appendingPathComponent("Sources/RemoteMic/SettingsView.swift"),
            encoding: .utf8
        )

        #expect(!source.contains("sharePanel(for: .about)"))
        #expect(!source.contains("Text(\"share.action\")"))
        #expect(!source.contains("share.sidebar.accessibility_label"))
        #expect(source.contains("if visibleSections.contains(.statistics)"))
        #expect(source.contains("sidebarButton(.statistics)"))
        #expect(source.contains("ShareCard(url: shareURL)"))
        #expect(!source.contains(".popover"))

        let profileStart = try #require(source.range(of: "private var statisticsPage"))
        let summaryStart = try #require(source.range(of: "private var statisticsSummaryGrid"))
        let profileSource = source[profileStart.lowerBound..<summaryStart.lowerBound]
        let sharePosition = try #require(profileSource.range(of: "sharePanel(for: .statistics)"))
        let metricsPosition = try #require(profileSource.range(of: "statisticsSummaryGrid"))
        #expect(sharePosition.lowerBound < metricsPosition.lowerBound)
    }

    @MainActor
    @Test(arguments: 0..<7)
    func calendarEndsAtBottomRightForEveryWeekday(offset: Int) throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try #require(TimeZone(identifier: "Asia/Shanghai"))
        let reference = try #require(calendar.date(from: DateComponents(year: 2026, month: 10, day: 10)))
        let today = try #require(calendar.date(byAdding: .day, value: offset, to: reference))
        let suite = "RemoteMicTests.Calendar.\(UUID().uuidString)"
        let defaults = try #require(TestUserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let settings = AppSettings(defaults: defaults)
        settings.recordButtonPress(at: today, calendar: calendar)
        let days = StatisticsCalendarDay.recentDays(settings: settings, endingAt: today, calendar: calendar)
        #expect(days.count == 26 * 7)
        let dates = try days.map { try #require($0.date) }
        #expect(dates.first == calendar.date(byAdding: .day, value: -181, to: today))
        #expect(dates.last == today)
        #expect(days.last?.buttonPressCount == 1)
        for index in 1..<dates.count {
            #expect(calendar.date(byAdding: .day, value: 1, to: dates[index - 1]) == dates[index])
        }
        for locale in [Locale(identifier: "zh_Hans"), Locale(identifier: "en")] {
            let labels = StatisticsCalendarDay.weekdaySymbols(firstDate: dates.first, calendar: calendar, locale: locale)
            let formatter = DateFormatter()
            formatter.locale = locale
            formatter.calendar = calendar
            formatter.timeZone = calendar.timeZone
            for row in 0..<7 {
                let weekday = calendar.component(.weekday, from: dates[row]) - 1
                #expect(labels[row] == formatter.shortWeekdaySymbols[weekday])
                #expect(calendar.component(.weekday, from: dates[25 * 7 + row]) - 1 == weekday)
            }
        }
    }

    @Test(arguments: [CGFloat(260), 320, 500, 900])
    func calendarHeightFitsAllRowsWithoutReservedBlankSpace(width: CGFloat) {
        let metrics = StatisticsHeatmapMetrics(width: width, columns: 26)
        #expect(metrics.cellSize >= 14 && metrics.cellSize <= 28)
        #expect(metrics.height == 18 + 8 + 7 * metrics.cellSize + 6 * 3)
        #expect(metrics.gridWidth == 26 * metrics.cellSize + 25 * 3)
        if width < 400 {
            #expect(metrics.height == 142)
            #expect(metrics.gridWidth > width) // End anchoring is required here.
        }
    }

    @MainActor
    @Test func calendarCountsReflectionsOnceAndAdvancesAcrossMidnight() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try #require(TimeZone(identifier: "Asia/Shanghai"))
        let today = try #require(calendar.date(from: DateComponents(year: 2026, month: 10, day: 12)))
        let yesterday = today.addingTimeInterval(-60)
        let record = TranscriptRecord(sessionID: UUID(), startedAt: yesterday, endedAt: yesterday,
            applicationName: "Fixture", bundleIdentifier: "com.sayall.fixture", source: .unknown,
            originalTranscript: "fixture", calendar: calendar)
        func asset(sessionID: UUID) -> RecordingAssetManifest {
            RecordingAssetManifest(schemaVersion: 1, id: UUID(), sessionID: sessionID,
                startedAt: record.startedAt, endedAt: record.endedAt,
                localDateKey: record.localDateKey, timeZoneIdentifier: record.timeZoneIdentifier,
                source: .unknown, applicationKey: record.applicationKey,
                applicationName: record.applicationName, bundleIdentifier: record.bundleIdentifier,
                relativeMediaPath: "fixture.m4a", durationMilliseconds: 1_000,
                byteCount: 0, sha256: "", format: "m4a")
        }
        let suite = "RemoteMicTests.CalendarCounts.\(UUID().uuidString)"
        let defaults = try #require(TestUserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let settings = AppSettings(defaults: defaults)
        let assets = [asset(sessionID: record.sessionID), asset(sessionID: UUID())]
        let before = StatisticsCalendarDay.recentDays(settings: settings, endingAt: yesterday,
            calendar: calendar, records: [record], assets: assets)
        let after = StatisticsCalendarDay.recentDays(settings: settings, endingAt: today,
            calendar: calendar, records: [record], assets: assets)
        #expect(before.last?.date == calendar.startOfDay(for: yesterday))
        #expect(before.last?.reflectionCount == 2)
        #expect(after.last?.date == today)
        #expect(after.last?.reflectionCount == 0)
        #expect(after[180].reflectionCount == 2)
        #expect(after.reduce(0) { $0 + $1.reflectionCount } == 2)
    }

    @Test func profileMetricsKeepApprovedWideSingleRowLayout() throws {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let source = try String(
            contentsOf: root.appendingPathComponent("Sources/RemoteMic/SettingsView.swift"),
            encoding: .utf8
        )
        let summary = try #require(source.range(of: "private var statisticsSummaryGrid"))
        let metrics = try #require(source.range(
            of: "private var statisticsMetrics",
            range: summary.upperBound..<source.endIndex
        ))
        let summarySource = source[summary.lowerBound..<metrics.lowerBound]

        #expect(summarySource.contains("ViewThatFits(in: .horizontal)"))
        #expect(summarySource.contains(".frame(minWidth: 170, maxWidth: .infinity)"))
        #expect(summarySource.contains("GridItem(.flexible()), GridItem(.flexible())"))
        #expect(source.contains("approved layout as one row at the default width"))

        let heatmap = try #require(source.range(of: "private struct StatisticsHeatmap: View"))
        let heatmapEnd = try #require(source.range(of: "private struct UsageStatisticCard", range: heatmap.upperBound..<source.endIndex))
        let heatmapSource = source[heatmap.lowerBound..<heatmapEnd.lowerBound]
        #expect(heatmapSource.contains("ScrollView(.horizontal, showsIndicators: false)"))
        #expect(heatmapSource.contains("weekdayLabels"))
        #expect(heatmapSource.contains("StatisticsHeatmapMetrics(width: proxy.size.width"))
        #expect(heatmapSource.contains("scrollProxy.scrollTo(\"calendar-trailing\", anchor: .trailing)"))
        #expect(heatmapSource.contains(".help(summary(for: day))"))
        #expect(source.contains("TimelineView(.everyMinute)"))
        #expect(heatmapSource.contains("height: cellSize"))
        #expect(heatmapSource.contains("let index = column * 7 + row"))
        #expect(heatmapSource.contains("StatisticsCalendarDay.weekdaySymbols("))
        #expect(!heatmapSource.contains("Array(symbols.dropFirst()) + [symbols[0]]"))
        #expect(source.contains("dailyUsageStatistics(endingAt: date, days: 26 * 7, calendar: calendar)"))
        #expect(!source.contains("Array(repeating: StatisticsCalendarDay.empty"))
        #expect(source.contains("let rankingWidth = max(360, availableWidth * 0.42)"))
        #expect(source.contains("ProposedViewSize(width: rankingWidth, height: nil)"))
        #expect(source.contains("statisticsVoiceSessionRankingPanel"))
        #expect(source.contains("statisticsCalendarPanel\n                            statisticsVoiceSessionRankingPanel"))
        #expect(source.contains("entries.prefix(10)"))
        #expect(source.contains("settings.voiceSessionRanking.prefix(10)"))
        #expect(source.contains(".frame(maxWidth: .infinity, alignment: .top)"))
        #expect(!heatmapSource.contains(".frame(height: 250"))
        #expect(source.contains("ForEach(0..<7, id: \\.self)"))
    }

    @Test func profileStatisticsReportsIntrinsicHeightForBottomContent() throws {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let source = try String(
            contentsOf: root.appendingPathComponent("Sources/RemoteMic/SettingsView.swift"),
            encoding: .utf8
        )
        let layoutStart = try #require(source.range(of: "private struct StatisticsColumnsLayout"))
        let settingsStart = try #require(source.range(of: "struct SettingsView"))
        let layoutSource = source[layoutStart.lowerBound..<settingsStart.lowerBound]
        let statisticsStart = try #require(source.range(of: "private var statisticsPage"))
        let summaryStart = try #require(source.range(
            of: "private var statisticsSummaryGrid",
            range: statisticsStart.upperBound..<source.endIndex
        ))
        let statisticsSource = source[statisticsStart.lowerBound..<summaryStart.lowerBound]

        #expect(layoutSource.contains("max(leftSize.height, rightSize.height)"))
        #expect(layoutSource.contains("ProposedViewSize(width: rankingWidth, height: nil)"))
        #expect(statisticsSource.contains("StatisticsColumnsLayout"))
        #expect(!statisticsSource.contains("GeometryReader"))
        #expect(!statisticsSource.contains(".frame(minHeight: 648)"))
        #expect(source.contains("statistics.ranking.view_all"))
    }


    @Test func corruptedSettingsBannerIsNotShown() throws {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let settingsSource = try String(
            contentsOf: root.appendingPathComponent("Sources/RemoteMic/SettingsView.swift"),
            encoding: .utf8
        )
        #expect(!settingsSource.contains("corruptedSettingsBanner"))
    }

    @Test func mappingPageResetsAllDeviceScopedStateAtStableParentLevel() throws {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let source = try String(
            contentsOf: root.appendingPathComponent("Sources/RemoteMic/SettingsView.swift"),
            encoding: .utf8
        )
        #expect(source.contains(".id(\"mapping-page-top\")"))
        #expect(source.contains(".id(settings.selectedRemoteProfileID)"))
        // 清理监听必须在型号页面之外，跨型号切换才不会被移除。
        #expect(source.contains(".onChange(of: settings.selectedRemoteProfileID) { _ in"))
        #expect(source.contains("guard !mappingInteractionBelongsToSelectedRemote else { return }"))
        #expect(source.contains("resetMappingPageForRemoteChange()"))
        #expect(source.contains("private func resetMappingPageForRemoteChange()"))
        #expect(source.contains("mappingPageStateDeviceID = settings.selectedRemoteProfileID"))
        #expect(source.contains("mappingEditingTarget = nil"))
        #expect(source.contains("mappingActionFilter = .all"))
        #expect(source.contains("selectedRemoteButton = .ok"))
        #expect(source.contains("editingMappingProfileID = nil"))
        #expect(source.contains("if mappingInteractionBelongsToSelectedRemote,"))
        #expect(!source.contains("proxy.scrollTo(\"mapping-page-top\", anchor: .top)"))
    }

    @Test func macroLibraryNavigationKeepsSelectionAndClearsOnlySearch() throws {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let source = try String(
            contentsOf: root.appendingPathComponent("Sources/RemoteMic/SettingsView.swift"),
            encoding: .utf8
        )

        let choices = try #require(source.components(separatedBy: "private func mappingMacroChoices(").last)
            .components(separatedBy: "private var mappingPageHeader")[0]
        #expect(choices.contains("let searchQuery = mappingMacroSearch.trimmingCharacters(in: .whitespacesAndNewlines)"))
        #expect(choices.contains("$0.name.localizedCaseInsensitiveContains(searchQuery)"))
        #expect(choices.contains("$0.id.localizedCaseInsensitiveContains(searchQuery)"))
        #expect(choices.contains("Array(matchingActions.prefix(10))"))
        #expect(choices.contains("frame(maxWidth: 280)"))
        #expect(choices.contains("ScrollView(.horizontal, showsIndicators: false)"))
        #expect(choices.contains("frame(width: 180, alignment: .leading)"))
        #expect(choices.contains(".lineLimit(2)"))
        #expect(!choices.contains("VStack(spacing: 6)"))
        let manage = try #require(choices.components(separatedBy: "button_mapping.manage_macros\")) {").last)
        #expect(manage.contains("mappingMacroSearch = \"\""))
        #expect(!source.contains("button_mapping.return_choose_macro"))
        #expect(source.contains("onBindToButton: {"))
        #expect(source.contains("mappingEditingTarget = nil"))
    }

    @MainActor @Test func screenshotDemoUpdateStaysNewerThanTheHostApp() {
        let candidate = SettingsScreenshotRenderer.demoUpdateCandidate(
            currentVersion: "2.0.2",
            currentBuild: "320"
        )
        #expect(candidate.displayVersion == "2.0.3")
        #expect(candidate.buildVersion == "321")
        #expect(UpdateVersion.isNewer(candidate.displayVersion, than: "2.0.2"))
    }

    @MainActor @Test func screenshotDemoUpdateBumpsTheLastVersionComponentAndBuild() {
        let twoPart = SettingsScreenshotRenderer.demoUpdateCandidate(
            currentVersion: "2.0",
            currentBuild: "5"
        )
        #expect(twoPart.displayVersion == "2.1")
        #expect(twoPart.buildVersion == "6")

        let fourPart = SettingsScreenshotRenderer.demoUpdateCandidate(
            currentVersion: "2.0.1.4",
            currentBuild: "999"
        )
        #expect(fourPart.displayVersion == "2.0.1.5")
        #expect(fourPart.buildVersion == "1000")
        #expect(UpdateVersion.isNewer(fourPart.displayVersion, than: "2.0.1.4"))
    }

    @MainActor @Test func screenshotDemoUpdateFallsBackWhenBundleMetadataIsMissing() {
        let candidate = SettingsScreenshotRenderer.demoUpdateCandidate(
            currentVersion: "",
            currentBuild: ""
        )
        #expect(candidate.displayVersion == "999.0.0")
        #expect(candidate.buildVersion == "999999999")
        #expect(UpdateVersion.isNewer(candidate.displayVersion, than: "2.0.2"))
        #expect(Int(candidate.buildVersion)! > 320)
    }

    @Test func mappingActionShortcutHintsUseCompactStyleWithoutChangingTileHeight() throws {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let source = try String(
            contentsOf: root.appendingPathComponent("Sources/RemoteMic/SettingsView.swift"),
            encoding: .utf8
        )
        let gridStart = try #require(source.range(of: "private func mappingActionGrid("))
        let gridEnd = try #require(source.range(
            of: "private func inputFocusActionControls(",
            range: gridStart.upperBound..<source.endIndex
        ))
        let gridSource = source[gridStart.lowerBound..<gridEnd.lowerBound]
        #expect(gridSource.contains("shortcutHint: action.mappingShortcutHint(using: localization)"))

        let labelStart = try #require(source.range(of: "private func mappingActionLabel("))
        let labelEnd = try #require(source.range(
            of: "private func inlineShortcutEditor(",
            range: labelStart.upperBound..<source.endIndex
        ))
        let labelSource = source[labelStart.lowerBound..<labelEnd.lowerBound]
        #expect(labelSource.contains("shortcutHint: String? = nil"))
        #expect(labelSource.contains("Text(shortcutHint)"))
        #expect(labelSource.contains(".font(.system(size: 10, weight: .medium))"))
        #expect(labelSource.contains(".fixedSize(horizontal: true, vertical: false)"))
        #expect(labelSource.contains("minHeight: 34"))
        #expect(!labelSource.contains("minimumScaleFactor"))
    }
}
