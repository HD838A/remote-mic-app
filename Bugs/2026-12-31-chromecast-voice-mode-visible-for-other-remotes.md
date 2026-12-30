# 选中其他遥控器时语音输入页仍显示 Chromecast 语音键模式

- 时间：2026-12-31
- 状态：修复完成，自动化通过；本地包 2.1.7（715）界面已确认（选中苹果遥控器时隐藏，选中 Chromecast 时显示）；等待合入
- 影响范围：设置 → 语音输入页「语音触发方式」区域的「语音键模式（按一次说话 / 按住说话）」
- 功能点：Chromecast 语音键模式、语音输入页
- 简单描述：当前选中的遥控器是苹果遥控器时，只要有一只 Chromecast 遥控器在连接，「语音输入」页仍显示只属于 Chromecast 的「语音键模式」。

## 原始记录与证据

- 2026-12-31 用户实测本地包 2.1.7（714）：选中的遥控器是苹果遥控器，语音工具是豆包输入法，「语音输入」页仍出现「语音键模式」（按一次说话 / 按住说话）。
- 同包会话 `13E41C76`（pid 62083）解密日志 `/Users/andy/SayAllEvidence/local-build-714-apple-remote-typeless-20261231/13E41C76.log`：16:33:27 `CHROMECAST LINK state=connected(displayName: "Chromecast 语音遥控器")`。Chromecast 遥控器在后台连接，当前选中档案仍是苹果遥控器。
- `BridgeAppModel.isChromecastVoiceRemoteAvailable` 原实现为 `!connectedChromecastProfileIDs.isEmpty || settings.selectedRemoteProfile?.model.isChromecastRemote == true`。该逻辑来自 2026-12-17 提交 `81544dfc`，当时按「Chromecast 已连接时，即使切到其他遥控器档案，该模式仍应可见」实现。2026-12-31 产品确认：该模式只属于 Chromecast 遥控器，只在选中 Chromecast 档案时显示。

## 代码根因

`isChromecastVoiceRemoteAvailable` 把「任意 Chromecast 遥控器已连接」也算作可用，与当前选中的遥控器档案无关。`VoiceInputSettingsView.voiceKeySection` 只依据这个属性决定是否显示 `chromecastVoiceModeControl`，所以选中苹果或小米档案时也会出现 Chromecast 的语音键模式。

## 修复

- `Sources/RemoteMic/BridgeAppModel.swift`：`isChromecastVoiceRemoteAvailable` 改为 `settings.selectedRemoteProfile?.model.isChromecastRemote == true`，并更新注释。
- `Tests/RemoteMicTests/ChromecastIntegrationTests.swift`：断言新条件，并要求该属性不再读取 `connectedChromecastProfileIDs`。
- `Testing/ChromecastHardwareInterface.md` 用例 2：更新为只有选中 Chromecast 档案时显示，切到苹果或小米等其他档案后隐藏。
- 明确不做：不改变 Chromecast 语音键模式本身、运行时模式选择、其他设置页和遥控器连接逻辑。

## 验证

- 定向：`SAYALL_PRIVATE_PLATFORM_MODE=public swift test --disable-keychain --disable-sandbox --filter 'ChromecastIntegrationTests|SettingsPageRegressionTests|VoiceInputSettings'`：178 项、4 个 suite 通过。
- 全量：`SAYALL_PRIVATE_PLATFORM_MODE=public swift test --disable-keychain --disable-sandbox`：2112 项、141 个 suite 全部通过。
- 静态：`git diff --check`、`zsh scripts/check-repository-boundaries.sh`。

## 真机验证边界

自动化只证明源码条件和既有回归。本地包 2.1.7（715）已由用户确认：选中苹果遥控器时「语音键模式」隐藏；选中 Chromecast 遥控器时显示并可切换。
