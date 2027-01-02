import Foundation
import Testing
@testable import RemoteMic

@Suite("Application localization")
struct LocalizationTests {
    @Test func onboardingCopyExplainsMembershipTrialAndActualMicrophoneNames() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent()
        for language in ["zh-Hans", "en"] {
            let url = root.appendingPathComponent("Resources/\(language).lproj/Localizable.strings")
            let copy = try #require(PropertyListSerialization.propertyList(
                from: Data(contentsOf: url), format: nil
            ) as? [String: String])
            for (key, value) in copy where key.hasPrefix("onboarding.") {
                #expect(!value.hasSuffix("。") && (!value.hasSuffix(".") || value.hasSuffix("...")), "\(language): \(key)")
            }
            #expect(copy["onboarding.control_source.siri_remote.detail"]?.contains(language == "en" ? "membership" : "会员") == true)
            #expect(copy["onboarding.complete.siri_membership"]?.isEmpty == false)
            for key in [
                "onboarding.voice_tool.guide.open_other.detail",
                "onboarding.voice_tool.guide.screenshot.vokie_step_2",
            ] {
                #expect(copy[key]?.contains("SayAll") == true)
            }
            #expect(copy["onboarding.voice_tool.guide.screenshot.vokie_step_2"]?
                .contains("MiRemoteV 2ch") == true)
            let recommendation = try #require(copy["onboarding.voice_tool.other.detail"])
            #expect(recommendation == (language == "en"
                ? "Hold to send with the voice key"
                : "按住发送；沿用当前语音键"))
            let shortcut = try #require(copy["onboarding.voice_tool.guide.configure_other.detail"])
            for term in language == "en" ? ["Hold to Talk", "Long Press Mode", "Fn"] : ["按住说话", "长按模式", "Fn"] {
                #expect(shortcut.contains(term))
            }
            #expect(copy["onboarding.voice_tool.guide.screenshot.wechat_app"]?
                .contains(language == "en" ? "WeChat" : "微信 App") == true)
            #expect(copy["onboarding.voice_tool.guide.screenshot.feishu_settings_remove_shortcuts"]?
                .contains(language == "en" ? "Feishu" : "飞书") == true)
        }
    }

    @Test func remoteCardStatusDetailsMatchTheApprovedDesign() throws {
        let chinese = try strings(
            at: repositoryRoot.appendingPathComponent("Resources/zh-Hans.lproj/Localizable.strings")
        )
        let english = try strings(
            at: repositoryRoot.appendingPathComponent("Resources/en.lproj/Localizable.strings")
        )
        #expect(chinese["remote.card.detail.connected"] == "设备已连接，当前应当可用的按键和语音功能均正常。")
        #expect(chinese["remote.card.detail.checking"] == "设备已连接，正在确认按键及已授权的语音功能；尚未确认一切正常。")
        #expect(chinese["remote.card.detail.confirming"] == "设备已连接，正在确认功能状态；确认完成前不标记为正常。")
        #expect(chinese["remote.card.detail.buttons_failed"] == "设备已连接，但按键功能出现问题。")
        #expect(chinese["remote.card.detail.voice_failed"] == "设备已连接，但已授权的语音功能出现问题。")
        #expect(chinese["remote.card.detail.device_failed"] == "设备已连接，但按键和已授权的语音功能均出现问题。")
        #expect(chinese["remote.card.recover_voice"] == "恢复语音")
        #expect(chinese["remote.card.recover_voice.help"] == "重新尝试启动语音输出")
        #expect(english["remote.card.recover_voice"] == "Restore")
        #expect(english["remote.card.recover_voice.help"] == "Restore Voice")
        #expect(chinese["remote.card.detail.connected"]?.contains("第三方 App") == false)
        #expect(english["remote.card.detail.connected"] == "Device connected. The button and voice functions that should be available are working normally.")
        #expect(english["remote.card.detail.checking"] == "Device connected. Checking the buttons and entitled voice functions; not yet confirmed normal.")
        #expect(english["remote.card.detail.confirming"] == "Device connected. Confirming functional status; not marked normal until confirmed.")
        #expect(english["remote.card.detail.buttons_failed"] == "Device connected, but the buttons are not working.")
        #expect(english["remote.card.detail.voice_failed"] == "Device connected, but the entitled voice function is not working.")
        #expect(english["remote.card.detail.device_failed"] == "Device connected, but both the buttons and the entitled voice function are not working.")
    }

    @Test func permissionDragHelperCopyUsesUnifiedProductNaming() throws {
        let chinese = try strings(
            at: repositoryRoot.appendingPathComponent("Resources/zh-Hans.lproj/Localizable.strings")
        )
        let english = try strings(
            at: repositoryRoot.appendingPathComponent("Resources/en.lproj/Localizable.strings")
        )

        #expect(chinese["permission.helper.product"] == "无线麦 SayAll")
        #expect(english["permission.helper.product"] == "SayAll")
        #expect(chinese["permission.helper.drag"] == "拖我")
        #expect(english["permission.helper.drag"] == "Drag me")
        #expect(chinese["permission.helper.hint"] == "拖入列表，或点 + 添加")
        #expect(english["permission.helper.hint"] == "Drag into the list, or click + to add")
        #expect(chinese["permission.helper.idle"] == "拖入后自动检查")
        #expect(english["permission.helper.idle"] == "Checked after you drop it")
        #expect(chinese["permission.helper.checking"] == "已拖入，正在检查权限…")
        #expect(english["permission.helper.checking"] == "Added. Checking permission…")
        #expect(chinese["permission.helper.waiting"] == "还在等待系统授权")
        #expect(english["permission.helper.waiting"] == "Waiting for macOS permission")
        #expect(chinese["permission.helper.added"] == "已添加")
        #expect(english["permission.helper.added"] == "Added")
        #expect(chinese["permission.helper.drag_failed"] == "拖动失败，请点 + 添加")
        #expect(english["permission.helper.drag_failed"] == "Couldn't drag. Click + to add.")
        #expect(chinese["permission.helper.reopen"] == "重新打开系统设置")
        #expect(english["permission.helper.reopen"] == "Reopen System Settings")
        #expect(chinese["permission.helper.accessibility_label"]?.contains("无线麦 SayAll") == true)
        #expect(english["permission.helper.accessibility_label"]?.contains("SayAll") == true)
        #expect(chinese["permission.helper.product"]?.contains("Remote Mic") == false)
        #expect(english["permission.helper.product"] == "SayAll")
    }

    @Test func accessibilityPermissionCopyFollowsMacOSVersion() throws {
        let suiteName = "RemoteMicTests.Localization.AccessibilityEra.\(UUID().uuidString)"
        let defaults = try #require(TestUserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let settings = AppSettings(defaults: defaults)

        let versions: [(OperatingSystemVersion, String, String)] = [
            (
                OperatingSystemVersion(majorVersion: 26, minorVersion: 6, patchVersion: 2),
                "辅助功能",
                "Accessibility"
            ),
            (
                OperatingSystemVersion(majorVersion: 27, minorVersion: 0, patchVersion: 1),
                "辅助功能（新名称：设备控制和数据访问）",
                "Accessibility (new name: Device Control and Data Access)"
            ),
            (
                OperatingSystemVersion(majorVersion: 27, minorVersion: 2, patchVersion: 0),
                "辅助功能（新名称：设备控制和数据访问）",
                "Accessibility (new name: Device Control and Data Access)"
            ),
            (
                OperatingSystemVersion(majorVersion: 27, minorVersion: 3, patchVersion: 0),
                "辅助功能（新名称：系统与 App 保护覆盖）",
                "Accessibility (new name: System & App Protection Override)"
            ),
            (
                OperatingSystemVersion(majorVersion: 28, minorVersion: 0, patchVersion: 0),
                "辅助功能（新名称：系统与 App 保护覆盖）",
                "Accessibility (new name: System & App Protection Override)"
            ),
        ]

        for (version, expectedChinese, expectedEnglish) in versions {
            settings.applicationLanguage = .simplifiedChinese
            let chinese = LocalizationStore(
                settings: settings,
                resourceBundle: RemoteMicResourceBundle.mainOrDevelopment,
                operatingSystemVersion: version
            )
            #expect(chinese.text("permission.accessibility.title") == expectedChinese)
            let chineseStatus = chinese.text("button_mapping.permission.accessibility_required")
            #expect(chineseStatus.contains(expectedChinese))
            #expect(!chineseStatus.contains("%{"))

            settings.applicationLanguage = .english
            let english = LocalizationStore(
                settings: settings,
                resourceBundle: RemoteMicResourceBundle.mainOrDevelopment,
                operatingSystemVersion: version
            )
            #expect(english.text("permission.accessibility.title") == expectedEnglish)
            let englishStatus = english.text("button_mapping.permission.accessibility_required")
            #expect(englishStatus.contains(expectedEnglish))
            #expect(!englishStatus.contains("%{"))
        }

        let latest = OperatingSystemVersion(majorVersion: 27, minorVersion: 3, patchVersion: 0)
        settings.applicationLanguage = .simplifiedChinese
        let chinese = LocalizationStore(
            settings: settings,
            resourceBundle: RemoteMicResourceBundle.mainOrDevelopment,
            operatingSystemVersion: latest
        )
        #expect(chinese.text("voice_input.permission.title") == "需要「系统与 App 保护覆盖」权限")
        #expect(chinese.text("permission.guide.title") == "系统与 App 保护覆盖")
        #expect(chinese.text("permission.guide.step.add") == "点列表下方的“+”")
        #expect(chinese.text("permission.guide.step.choose_app").contains("最近请求"))
        #expect(chinese.text("permission.guide.step.override").contains("覆盖系统保护"))
        #expect(chinese.text("permission.guide.step.confirm").contains("允许系统与 App 保护覆盖"))
        #expect(chinese.text("permission.guide.scope.title") == "SayAll 会做什么，不会做什么")
        #expect(chinese.text("permission.guide.scope.body").contains("不会读取你的照片"))
        #expect(chinese.text("permission.guide.scope.body").contains("不会在后台操作其他 App"))

        settings.applicationLanguage = .english
        let english = LocalizationStore(
            settings: settings,
            resourceBundle: RemoteMicResourceBundle.mainOrDevelopment,
            operatingSystemVersion: latest
        )
        #expect(english.text("permission.guide.title") == "System & App Protection Override")
        #expect(english.text("permission.guide.step.confirm")
            .contains("Allow System & App Protection Override"))
        #expect(english.text("permission.guide.scope.title") == "What SayAll does and does not do")
        #expect(english.text("permission.guide.scope.body").contains("does not read your photos"))
    }

    @Test func backgroundItemPermissionCopyGivesExactRecoveryPathBySystemVersion() throws {
        let chinese = try strings(
            at: repositoryRoot.appendingPathComponent("Resources/zh-Hans.lproj/Localizable.strings")
        )
        let english = try strings(
            at: repositoryRoot.appendingPathComponent("Resources/en.lproj/Localizable.strings")
        )
        #expect(chinese["permission.background_item.title"] == "允许在后台")
        #expect(chinese["permission.status.not_configured"] == "未设置")
        #expect(chinese["permission.status.not_enabled"] == nil)
        #expect(english["permission.background_item.title"] == "Allow in the Background")
        #expect(english["permission.status.not_configured"] == "Not Set Up")
        #expect(english["permission.status.not_enabled"] == nil)
        for copy in [chinese, english] {
            for key in [
                "permission.background_item.description",
                "permission.background_item.not_configured_description",
                "permission.background_item.disabled_description",
                "permission.background_item.unavailable_description",
                "permission.background_item.checking_description",
                "permission.background_item.recheck",
            ] {
                let value = try #require(copy[key])
                #expect(!value.isEmpty)
                for internalTerm in [
                    "LaunchAgent", "launchctl", "SMAppService", "plist", "background item",
                ] {
                    #expect(!value.localizedCaseInsensitiveContains(internalTerm), "\(key): \(value)")
                }
            }
        }

        let suiteName = "RemoteMicTests.Localization.BackgroundItem.\(UUID().uuidString)"
        let defaults = try #require(TestUserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let settings = AppSettings(defaults: defaults)
        let cases: [(
            OperatingSystemVersion,
            String,
            String
        )] = [
            (
                OperatingSystemVersion(majorVersion: 27, minorVersion: 3, patchVersion: 0),
                "通用 → 登录项与扩展 → 后台App活动",
                "General → Login Items & Extensions → Background App Activity"
            ),
            (
                OperatingSystemVersion(majorVersion: 15, minorVersion: 7, patchVersion: 0),
                "通用 → 登录项与扩展 → 允许在后台",
                "General → Login Items & Extensions → Allow in the Background"
            ),
            (
                OperatingSystemVersion(majorVersion: 13, minorVersion: 7, patchVersion: 0),
                "通用 → 登录项 → 允许在后台",
                "General → Login Items → Allow in the Background"
            ),
        ]
        for (version, chinesePath, englishPath) in cases {
            settings.applicationLanguage = .simplifiedChinese
            let chineseLocalization = LocalizationStore(
                settings: settings,
                resourceBundle: RemoteMicResourceBundle.mainOrDevelopment,
                operatingSystemVersion: version
            )
            let chineseDescription = chineseLocalization.text(
                "permission.background_item.disabled_description"
            )
            #expect(chineseDescription.contains(chinesePath))
            #expect(chineseDescription.contains("打开系统设置"))
            #expect(chineseDescription.contains("定时与间隔触发不可用"))
            #expect(!chineseDescription.contains("%{"))
            #expect(chineseLocalization.text("permission.status.not_configured") == "未设置")

            settings.applicationLanguage = .english
            let englishLocalization = LocalizationStore(
                settings: settings,
                resourceBundle: RemoteMicResourceBundle.mainOrDevelopment,
                operatingSystemVersion: version
            )
            let englishDescription = englishLocalization.text(
                "permission.background_item.disabled_description"
            )
            #expect(englishDescription.contains(englishPath))
            #expect(englishDescription.contains("Open System Settings"))
            #expect(englishDescription.contains("remain unavailable"))
            #expect(!englishDescription.contains("%{"))
            #expect(englishLocalization.text("permission.status.not_configured") == "Not Set Up")
        }
    }

    @Test func communityHelpCopyUsesUnifiedProductNaming() throws {
        let chinese = try strings(
            at: repositoryRoot.appendingPathComponent("Resources/zh-Hans.lproj/Localizable.strings")
        )
        let english = try strings(
            at: repositoryRoot.appendingPathComponent("Resources/en.lproj/Localizable.strings")
        )

        #expect(chinese["community.help.entry"] == "配置有问题？扫码关注抖音、小红书，了解教程")
        #expect(chinese["community.help.title"] == "配置有问题？")
        #expect(chinese["community.help.intro"] == "扫码关注抖音或小红书，查看设置教程。")
        #expect(chinese["community.help.douyin_title"] == "抖音 · 无线麦 SayAll App")
        #expect(chinese["community.help.douyin_hint"] == "用抖音扫一扫")
        #expect(chinese["community.help.xiaohongshu_title"] == "小红书 · 无线麦 SayAll App")
        #expect(chinese["community.help.xiaohongshu_hint"] == "用小红书扫一扫")
        #expect(chinese["community.help.douyin_title"]?.contains("SayAll.App") == false)
        #expect(chinese["community.help.xiaohongshu_title"]?.contains("无线麦 App") == false)
        #expect(english["community.help.entry"] ==
            "Trouble with setup? Scan to follow Douyin or Xiaohongshu for tutorials")
        #expect(english["community.help.title"] == "Trouble with setup?")
        #expect(english["community.help.intro"] ==
            "Scan to follow Douyin or Xiaohongshu and view setup tutorials.")
        #expect(english["community.help.douyin_title"] == "Douyin · SayAll")
        #expect(english["community.help.xiaohongshu_title"] == "Xiaohongshu · SayAll")
        #expect(english["community.help.douyin_hint"] == "Scan with Douyin")
    }

    @Test func permissionBluetoothAndOnboardingCopyMatchButtons() throws {
        let chinese = try strings(
            at: repositoryRoot.appendingPathComponent("Resources/zh-Hans.lproj/Localizable.strings")
        )
        let english = try strings(
            at: repositoryRoot.appendingPathComponent("Resources/en.lproj/Localizable.strings")
        )

        #expect(chinese["permission.bluetooth.open_connection"] == "打开蓝牙连接")
        #expect(chinese["permission.bluetooth.open_privacy"] == "打开蓝牙权限")
        #expect(english["permission.bluetooth.open_connection"] == "Open Bluetooth Connection")
        #expect(english["permission.bluetooth.open_privacy"] == "Open Bluetooth Permission")
        #expect(chinese["onboarding.remote.open_bluetooth"] == "打开蓝牙连接")
        #expect(english["onboarding.remote.open_bluetooth"] == "Open Bluetooth Connection")
    }

    @Test func screenshotResourceFallbackLoadsRepositoryLocalizations() throws {
        let suiteName = "RemoteMicTests.Localization.ScreenshotFallback.(UUID().uuidString)"
        let defaults = try #require(TestUserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let settings = AppSettings(defaults: defaults)
        settings.applicationLanguage = .simplifiedChinese
        let localization = LocalizationStore(
            settings: settings,
            resourceBundle: RemoteMicResourceBundle.mainOrDevelopment
        )

        #expect(
            localization.text("onboarding.control_source.detail") ==
                "优先选择实体遥控器；只有当前安装包实际支持的设备和备用方式会显示"
        )
    }

    @Test func languageSelectionPersistsAndUpdatesTheLocaleImmediately() throws {
        let suiteName = "RemoteMicTests.Localization.(UUID().uuidString)"
        let defaults = try #require(TestUserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let settings = AppSettings(defaults: defaults)
        let localization = LocalizationStore(settings: settings)

        localization.select(.english)
        #expect(localization.language == .english)
        #expect(localization.locale.identifier == "en")
        #expect(localization.localizedWebsiteURL.absoluteString == "https://sayall.app/en/")
        #expect(AppSettings(defaults: defaults).applicationLanguage == .english)

        localization.select(.simplifiedChinese)
        #expect(localization.language == .simplifiedChinese)
        #expect(localization.locale.identifier == "zh-Hans")
        #expect(localization.localizedWebsiteURL.absoluteString == "https://sayall.app/")
        #expect(AppSettings(defaults: defaults).applicationLanguage == .simplifiedChinese)
    }

    @Test func appStoreLinksFollowTheSelectedLanguage() {
        #expect(AppLinks.iOSAppStore(for: Locale(identifier: "zh-Hans")).absoluteString ==
            "https://apps.apple.com/app/%E6%97%A0%E7%BA%BF%E9%BA%A6/id6797208067")
        #expect(AppLinks.iOSAppStore(for: Locale(identifier: "zh-Hant")).absoluteString ==
            AppLinks.chineseIOSAppStore.absoluteString)
        #expect(AppLinks.iOSAppStore(for: Locale(identifier: "en")).absoluteString ==
            "https://apps.apple.com/app/sayall/id6797208067")
        #expect(AppLinks.androidDownload.absoluteString ==
            "https://www.pgyer.com/sayall-android")
        #expect(AppLinks.mobileDownloadPage.absoluteString ==
            "https://sayall.app/mobile/")
        #expect(AppLinks.androidGooglePlay.absoluteString ==
            "https://play.google.com/store/apps/details?id=app.sayall.android")
    }

    @Test func simplifiedChineseCopyAvoidsForwardSlashes() throws {
        let chinese = try strings(
            at: repositoryRoot.appendingPathComponent("Resources/zh-Hans.lproj/Localizable.strings")
        )
        for (key, value) in chinese {
            #expect(!value.contains("/"), Comment(rawValue: key))
        }
    }

    @Test func readmesUseVersionIndependentMacDownloadEntries() throws {
        let stableURLs = [
            "https://download.sayall.app/mac/stable/apple",
            "https://download.sayall.app/mac/stable/intel",
        ]
        let previewURLs = [
            "https://download.sayall.app/mac/preview/apple",
            "https://download.sayall.app/mac/preview/intel",
        ]
        let releasesURL = "https://github.com/HD838A/remote-mic-app/releases"
        let expectations = [
            ("README.md", "## 下载与安装", "- 最新正式版：", "- 最新预览版："),
            ("README.en.md", "## Download and install", "- Latest stable release:", "- Latest preview:"),
        ]

        for (readmeName, sectionHeading, stablePrefix, previewPrefix) in expectations {
            let readme = try String(
                contentsOf: repositoryRoot.appendingPathComponent(readmeName),
                encoding: .utf8
            )
            let sectionStart = try #require(readme.range(of: sectionHeading))
            let remainingReadme = readme[sectionStart.upperBound...]
            let sectionEnd = remainingReadme.range(of: "\n## ")?.lowerBound ?? readme.endIndex
            let downloadSection = readme[sectionStart.lowerBound..<sectionEnd]
            let stableEntry = try #require(
                downloadSection.split(separator: "\n").first { $0.hasPrefix(stablePrefix) }
            )
            let previewEntry = try #require(
                downloadSection.split(separator: "\n").first { $0.hasPrefix(previewPrefix) }
            )

            for stableURL in stableURLs {
                #expect(stableEntry.contains("](\(stableURL))"))
            }
            #expect(!stableEntry.contains("/releases/"))
            for previewURL in previewURLs {
                #expect(previewEntry.contains("](\(previewURL))"))
            }
            #expect(previewEntry.contains("](\(releasesURL))"))
            #expect(!previewEntry.contains("/releases/tag/"))
        }
    }

    @Test func localizationFilesUseSemanticCompleteKeysAndMatchingFormats() throws {
        let localizationDirectories = try sourceLocalizationDirectories()
        let englishDirectory = try #require(
            localizationDirectories.first { $0.lastPathComponent == "en.lproj" }
        )
        let simplifiedChineseDirectory = try #require(
            localizationDirectories.first { $0.lastPathComponent == "zh-Hans.lproj" }
        )
        let english = try strings(at: englishDirectory.appendingPathComponent("Localizable.strings"))
        let chinese = try strings(
            at: simplifiedChineseDirectory.appendingPathComponent("Localizable.strings")
        )
        let englishInfo = try strings(at: englishDirectory.appendingPathComponent("InfoPlist.strings"))

        #expect(english["action.command_delete"] == "Delete to Line Start")
        #expect(english["button_mapping.action_filter.all"] == "All")
        #expect(english["shortcut.editor.instructions"]?.contains("single key") == true)
        #expect(english["shortcut.editor.instructions"]?.contains("recorded alone") == true)
        #expect(english["action.scroll_up"] == "Scroll Up")
        #expect(english["action.scroll_down"] == "Scroll Down")
        #expect(english["action.page_up_half"] == "Half Page Up")
        #expect(english["action.page_down_half"] == "Half Page Down")
        #expect(english["keyboard.key.delete"] == "Delete")
        #expect(english["keyboard.key.left"] == "Left")
        #expect(english["keyboard.key.right"] == "Right")
        #expect(english["keyboard.key.up"] == "Up")
        #expect(english["keyboard.key.down"] == "Down")
        #expect(english["about.support.feedback"] == "Feedback")
        #expect(english["onboarding.remote.first_pairing.wake"] == "Hold the TV button for about 2 seconds until the white light at the bottom starts flashing")
        #expect(english["onboarding.remote.first_pairing.pair"] == "Then hold Home + Menu together to enter Bluetooth pairing mode")
        #expect(english["onboarding.remote.button_waiting_detail"] == "Press the center OK button or an arrow button. Do not press the microphone/voice button")
        #expect(english["onboarding.remote.voice_button_mistake.title"] == "That was the voice button")
        #expect(english["onboarding.remote.voice_button_mistake.detail"] == "This step checks button controls. Press the center OK button or an arrow button instead")
        #expect(english["onboarding.voice_tool.other.title"] == "Voice Input Tool")
        #expect(english["onboarding.controls.siri.detail"]?.contains("Apple Remote") == true)
        #expect(english["onboarding.controls.siri.detail"]?.contains("Siri Remote") == false)
        #expect(chinese["onboarding.controls.siri.detail"]?.contains("苹果遥控器") == true)
        #expect(chinese["onboarding.controls.siri.detail"]?.contains("Siri Remote") == false)
        #expect(english["onboarding.voice_tool.detail"]?.contains("voice typing") == true)
        for (copy, name) in [(english, "WeChat"), (chinese, "微信")] {
            let hint = try #require(copy["onboarding.voice_tool.guide.screenshot.wechat_app_shortcuts"])
            #expect(hint.contains(name) && hint.contains("Fn"))
        }
        #expect(english.contains { entry in
            entry.key.hasPrefix("onboarding.") &&
                entry.value.localizedCaseInsensitiveContains("voice tool")
        } == false)
        #expect(english["onboarding.voice_tool.system_fn.conflict"] == "The macOS Fn action needs to be changed")
        #expect(english["remote.device.model.apple_siri_remote_a2854"] == "Apple Remote Type-C")
        #expect(english["remote.device.model.apple_siri_remote_a2540"] == "Apple Remote Lightning")
        #expect(english["siri_remote.activation.open_membership"] == "Unlock membership feature")
        #expect(english["remote.button.full.play_pause"] == "Play/Pause")
        #expect(english["connection.web.title"] == "SayAll WeChat Mini Program")
        #expect(english["connection.phone.download_page"] == "Download iOS or Android App")
        #expect(
            english["connection.web.help_short"]?.contains("WeChat") == true
        )

        // Counter words such as “次” do not exist in English, so this unit is intentionally empty.
        let intentionallyEmptyKeys: Set<String> = ["statistics.metric.count_unit"]
        #expect(!english.isEmpty)
        for (key, value) in english {
            #expect(key.range(of: #"^[a-z0-9]+(?:[._][a-z0-9]+)*$"#, options: .regularExpression) != nil)
            if !intentionallyEmptyKeys.contains(key) {
                #expect(!value.isEmpty)
            }
            #expect(value != key)
        }

        for directory in localizationDirectories {
            let localized = try strings(at: directory.appendingPathComponent("Localizable.strings"))
            let localizedInfo = try strings(at: directory.appendingPathComponent("InfoPlist.strings"))
            if directory.lastPathComponent == "zh-Hans.lproj" {
                #expect(localized["action.command_delete"] == "删除到行首")
                #expect(localized["button_mapping.action_filter.all"] == "全部")
                #expect(localized["shortcut.editor.instructions"]?.contains("单个按键") == true)
                #expect(localized["shortcut.editor.instructions"]?.contains("单独录入") == true)
                #expect(localized["action.scroll_up"] == "向上滚动")
                #expect(localized["action.scroll_down"] == "向下滚动")
                #expect(localized["action.page_up_half"] == "向上翻半页")
                #expect(localized["action.page_down_half"] == "向下翻半页")
                #expect(localized["about.support.feedback"] == "问题反馈")
                #expect(localized["onboarding.remote.first_pairing.wake"] == "长按 TV 键约 2 秒，直到遥控器底部白灯开始闪烁")
                #expect(localized["onboarding.remote.first_pairing.pair"] == "同时长按 Home（主页）+ Menu（菜单）键，进入蓝牙配对模式")
                #expect(localized["onboarding.remote.button_waiting_detail"] == "请短按圆盘中间的确定键或任意方向键，不要按语音键")
                #expect(localized["onboarding.remote.voice_button_mistake.title"] == "刚才按的是语音键")
                #expect(localized["onboarding.remote.voice_button_mistake.detail"] == "这一步检查普通控制键。请改为短按圆盘中间的确定键或任意方向键")
                #expect(localized["onboarding.voice_tool.system_fn.conflict"] == "系统仍在使用 Fn")
                #expect(localized["remote.device.model.apple_siri_remote_a2854"] == "苹果遥控器 Type-C")
                #expect(localized["remote.device.model.apple_siri_remote_a2540"] == "苹果遥控器 Lightning")
                #expect(localized["siri_remote.activation.open_membership"] == "点击开通会员功能")
                #expect(localized["connection.web.title"] == "无线麦 SayAll 微信小程序")
                #expect(localized["connection.phone.download_page"] == "下载 iOS 或 Android App")
                #expect(localized["connection.web.help_short"]?.contains("微信小程序") == false)
            }
            #expect(Set(localized.keys) == Set(english.keys))
            #expect(Set(localizedInfo.keys) == Set(englishInfo.keys))

            for key in english.keys {
                let englishValue = try #require(english[key])
                let localizedValue = try #require(localized[key])
                if !intentionallyEmptyKeys.contains(key) {
                    #expect(!localizedValue.isEmpty)
                }
                #expect(localizedValue != key)
                #expect(formatPlaceholders(in: localizedValue) == formatPlaceholders(in: englishValue))
                #expect(!containsRestrictedUserTerm(localizedValue))
            }
        }
    }

    @Test func focusAndScrollingPageUsesClearNames() throws {
        let localizationDirectories = try sourceLocalizationDirectories()
        let englishDirectory = try #require(
            localizationDirectories.first { $0.lastPathComponent == "en.lproj" }
        )
        let simplifiedChineseDirectory = try #require(
            localizationDirectories.first { $0.lastPathComponent == "zh-Hans.lproj" }
        )
        let english = try strings(at: englishDirectory.appendingPathComponent("Localizable.strings"))
        let chinese = try strings(
            at: simplifiedChineseDirectory.appendingPathComponent("Localizable.strings")
        )

        #expect(chinese["settings.section.applications"] == "聚焦与翻页")
        #expect(chinese["settings.section.applications.sidebar"] == "聚焦与翻页")
        #expect(english["settings.section.applications"] == "Focus & Scrolling")
        #expect(english["settings.section.applications.sidebar"] == "Focus/Scroll")
        #expect(chinese["custom_application.page.subtitle"]?.contains("不会改变按键绑定") == true)
        #expect(english["custom_application.page.subtitle"]?.contains("do not change button bindings") == true)
        #expect(chinese["custom_application.bindings.title"] == "哪些按键会打开它")
        #expect(english["custom_application.bindings.title"] == "Buttons that open it")
    }

    @Test func glossaryResourcesContainTheDocumentedTechnicalTerms() throws {
        for localization in ["en", "zh-Hans"] {
            let glossaryURL = repositoryRoot
                .appendingPathComponent("Resources")
                .appendingPathComponent("\(localization).lproj")
                .appendingPathComponent("Glossary.md")
            let glossary = try String(contentsOf: glossaryURL, encoding: .utf8)
            for term in ["RC003", "ATVV", "HID", "UUID", "Core Audio", "DMG", "PKG"] {
                #expect(glossary.contains(term))
            }
        }
    }

    @Test func localizedDocumentsFallBackToEnglish() throws {
        let fileManager = FileManager.default
        let temporaryRoot = fileManager.temporaryDirectory
            .appendingPathComponent("RemoteMicLocalizationTests-\(UUID().uuidString)")
        let bundleURL = temporaryRoot.appendingPathComponent("Localization.bundle")
        let contentsURL = bundleURL.appendingPathComponent("Contents")
        let resourcesURL = contentsURL.appendingPathComponent("Resources")
        let englishURL = resourcesURL.appendingPathComponent("en.lproj")
        let chineseURL = resourcesURL.appendingPathComponent("zh-Hans.lproj")
        defer { try? fileManager.removeItem(at: temporaryRoot) }

        try fileManager.createDirectory(at: englishURL, withIntermediateDirectories: true)
        try fileManager.createDirectory(at: chineseURL, withIntermediateDirectories: true)
        let info: [String: Any] = [
            "CFBundleDevelopmentRegion": "en",
            "CFBundleIdentifier": "com.hd838a.RemoteMic.LocalizationTests",
            "CFBundlePackageType": "BNDL"
        ]
        let infoData = try PropertyListSerialization.data(
            fromPropertyList: info,
            format: .xml,
            options: 0
        )
        try infoData.write(to: contentsURL.appendingPathComponent("Info.plist"))
        try Data("English glossary".utf8).write(to: englishURL.appendingPathComponent("Glossary.md"))

        let bundle = try #require(Bundle(url: bundleURL))
        let suiteName = "RemoteMicTests.LocalizationFallback.\(UUID().uuidString)"
        let defaults = try #require(TestUserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let settings = AppSettings(defaults: defaults)
        settings.applicationLanguage = .simplifiedChinese
        let localization = LocalizationStore(settings: settings, resourceBundle: bundle)
        let localizedURL = try #require(
            localization.localizedURL(forResource: "Glossary", withExtension: "md")
        )

        #expect(try String(contentsOf: localizedURL, encoding: .utf8) == "English glossary")
    }
}

private var repositoryRoot: URL {
    URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent()
        .deletingLastPathComponent()
        .deletingLastPathComponent()
}

private func sourceLocalizationDirectories() throws -> [URL] {
    let resourcesURL = repositoryRoot.appendingPathComponent("Resources")
    return try FileManager.default.contentsOfDirectory(
        at: resourcesURL,
        includingPropertiesForKeys: [.isDirectoryKey],
        options: [.skipsHiddenFiles]
    )
    .filter { $0.pathExtension == "lproj" }
    .sorted { $0.lastPathComponent < $1.lastPathComponent }
}

private func strings(at url: URL) throws -> [String: String] {
    let data = try Data(contentsOf: url)
    let propertyList = try PropertyListSerialization.propertyList(
        from: data,
        options: [],
        format: nil
    )
    return try #require(propertyList as? [String: String])
}

private func formatPlaceholders(in value: String) -> [String] {
    let expression = try! NSRegularExpression(pattern: #"%(?:[0-9]+\$)?[a-zA-Z@]"#)
    let range = NSRange(value.startIndex..., in: value)
    return expression.matches(in: value, range: range).compactMap { match in
        guard let range = Range(match.range, in: value) else { return nil }
        return String(value[range])
    }.sorted()
}

private func containsRestrictedUserTerm(_ value: String) -> Bool {
    value.range(
        of: #"RC003|ATVV|\bHID\b|\bUUID\b|virtual[ -]transport"#,
        options: [.regularExpression, .caseInsensitive]
    ) != nil
}
