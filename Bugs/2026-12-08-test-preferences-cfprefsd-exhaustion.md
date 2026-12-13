# 测试偏好耗尽 cfprefsd 文件描述符，2.0.19 安装后误显示 Onboarding

## 现象

- 2026-12-08 安装 2.0.19 (524) 后，SayAll 显示首次引导欢迎页。
- 磁盘上的 `~/Library/Preferences/com.hd838a.RemoteMic.plist` 仍包含 `onboarding.completedVersion=1`、`onboarding.voiceTool=doubao`、`selectedAudioDeviceUID=MiRemoteV2ch_UID`。

## 证据

- cfprefsd agent 在最近 24 小时记录 80,723 次 `Couldn't open <private> due to Too many open files`；12-08 00:00–01:10 为 42,769 次。
- cfprefsd 进程约有 510 个文件描述符，其中 505 个是 `~/Library/Preferences` 的目录句柄；重启用户级 cfprefsd 后降到 8 个，其中 1 个目录句柄。
- 故障时 `NSUserDefaults(suiteName: "com.hd838a.RemoteMic")` 的业务键全部为 `nil`；重启 cfprefsd 后恢复为 `onboarding.completedVersion=1`、`onboarding.voiceTool=doubao`。
- `~/Library/Preferences` 有 47,142 个文件；其中 30,696 个匹配本仓库测试前缀：`RemoteMicTests.*` 11,026、`RemoteButtonsTests.*` 9,923、`RemoteProfileContinuityTests.*` 2,491、`SayAll.*` 1,354、`UnifiedButtons.*` 1,189、`RemoteMicSelfTest.*` 186。
- 另有 790 个截图、面板预览和 Agent staging 临时偏好文件，包括 `RemoteMic.SettingsScreenshot.*`、`RemoteMic.OnboardingScreenshot.*` 和 `RemoteMic.ActionFeedbackScreenshot.*`。
- 12-07 22:22:09 一秒内写入 1,904 个 `RemoteMicTests.Onboarding.Fixture.*.plist`，说明 cfprefsd 在测试进程退出后批量写回。

## 根因

- 旧 `TestUserDefaults` 使用真实 `UserDefaults(suiteName:)`。`removePersistentDomain(forName:)` 只清理内存域并删除 plist，cfprefsd 在测试进程退出时仍会把域批量写回。
- 截图渲染器和 Agent 配置 staging 也使用真实临时 suite；短生命周期进程退出后同样可能留下 plist。
- 每个真实 suite 会让 cfprefsd 保留一个 `~/Library/Preferences` 目录句柄。suite 数量持续累积，达到文件描述符上限后，cfprefsd 无法再打开 App 的偏好文件。
- App 读到空偏好域，`onboardingCompletedVersion` 被当作 0，于是显示首次引导。安装包没有删除或覆盖用户配置。

## 修复

- 新增 [InMemoryUserDefaults.swift](../Sources/RemoteMic/InMemoryUserDefaults.swift)，用进程内存存储替代真实临时 suite。
- [TestUserDefaults.swift](../Tests/RemoteMicTests/TestUserDefaults.swift) 继承该内存实现，不再创建真实偏好域。
- [SelfTest/main.swift](../Tests/SelfTest/main.swift) 复用 `TestUserDefaults`；[scripts/test.sh](../scripts/test.sh) 编译内存实现和 helper。
- Onboarding、设置、操作反馈截图渲染器和 [AgentConfigurationCommand.swift](../Sources/RemoteMic/AgentConfigurationCommand.swift) 的 staging 改用 `InMemoryUserDefaults`。
- [TestUserDefaultsTests.swift](../Tests/RemoteMicTests/TestUserDefaultsTests.swift) 改为验证不落盘、同 suite 进程内共享和清理生效，并静态检查测试源码及四个 staging 入口不得直接创建真实偏好域。

## 验证

- 完整 `SAYALL_PRIVATE_PLATFORM_MODE=public swift test --disable-keychain --skip BuildSigningTests`：1,819 项 / 133 suites 通过。
- 完整测试前后 `~/Library/Preferences` 文件数保持 15,656；`RemoteMicTests.*`、`SayAll.*`、`RemoteButtonsTests.*`、`RemoteMicSelfTest.*` 和截图前缀新增 0。
- `SKIP_SWIFT_PACKAGE_BUILD=1 ./scripts/test.sh`：50/50 通过；`RemoteMicSelfTest.*` 新增 0。
- 重启 cfprefsd 后 App 直接进入按键映射设置页；最新 `app_launch` 事件为 `audio_device_kind=sayall_virtual voice_tool=doubao`。
- 两次一次性清理将 30,696 个测试偏好文件和 790 个截图/staging 偏好文件移入备份：
  - `~/Library/Application Support/SayAll/backups/test-preferences-20261208T014038/`
  - `~/Library/Application Support/SayAll/backups/screenshot-preferences-20261208T014737/`
  - 均含 `manifest.json`；`~/Library/Preferences` 文件数从 47,142 降到 15,656。

## 边界

- 本次验证覆盖测试基础设施、偏好守护进程恢复和 App 启动页面；未涉及真实遥控器、音频链路或第三方语音工具文字上屏。
- 2.0.19 安装包与 Onboarding 判定代码没有回归；回退 App 版本不能修复 cfprefsd 资源耗尽。
