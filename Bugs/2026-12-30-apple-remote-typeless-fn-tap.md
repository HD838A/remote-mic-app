# 苹果遥控器在 Typeless Fn 点按模式下持续按住 Fn

- 时间：2026-12-30 排查，2026-12-31 修复与真机验证
- 状态：候选修复完成，自动化通过；本机 2.1.7（714、715）苹果遥控器 + Typeless 正常按住、短按、长按工具回归和会话中退出 SayAll 均通过（2026-12-31）；等待合入与发布
- 影响范围：语音工具为 Typeless（自动启用「语音键模拟 Fn 点按」）且使用苹果 Siri Remote（A2854）发起语音
- 功能点：苹果遥控器语音、Fn 点按、虚拟音频、尾音排空
- 简单描述：苹果遥控器按 Siri 键时，Mac 把 Fn 从按下一直保持到音频排空完成后才松开（约 1.8–2.6 秒）。Typeless 只认短按一次开始、再短按一次停止，所以不出字。

## 原始记录与证据

- 本地 Mac `/Applications/SayAll.app` 2.1.7（713）会话 `4E38AE4D`（pid 26914），日志 `/Users/andy/SayAllEvidence/local-mac-2.1.7-apple-remote-voice-20261230/4E38AE4D-v2.log`：
  - 15:24:18 启动快照 `VOICE KEY fn_snapshot ... voice_key_mode=fn voice_fn_tap=false voice_tool=other`（当时是豆包输入法）。
  - 15:25:05.750 `VOICE INPUT tool_change completed tool=typeless mode=dictation`，按 `AppSettings.swift` 的工具切换逻辑自动打开「语音键模拟 Fn 点按」。
  - 15:25:14.057 第一次 Siri 键：`VOICE INPUT source_ready mode=fn trigger=software_fn_tap source_switched=false fn_neutralized=true`，随后 `VOICE KEY fn_submit mode=fn edge=down ... event_flags=8388608`；`APPLE REMOTE VOICE phase=started`、语音开始门控 26 ms 后释放、`APPLE REMOTE AUDIO routed ... accepted=true`。
  - 15:25:16.643 才出现 `VOICE KEY fn_submit mode=fn edge=up ... event_flags=0`，距按下 2586 ms，与 `APPLE REMOTE CONTROL control=siri phase=ended` → `APPLE REMOTE AUDIO capture_stop phase=completed` → `AUDIO DRAIN phase=completed` 对齐。
  - 同会话 4 次苹果遥控器语音的 Fn 按下到松开分别为 2586、2044、1936、1758 ms；音频链路全部正常（`APPLE REMOTE VOICE phase=completed ... enqueue_failures=0 route=MiRemoteV_2ch`，`PUBLIC_EVENT ... result=passed`）。
  - 对照同会话 15:36 的小米 RC003（`ATVV AUDIO routed ... route=fn_tap`）：Fn 按下到松开为 123、123、125、122、120 ms；停止时另有一对 120–123 ms 的按下 / 松开。
- 2026-12-26 用户提供的 2.0.18（509）日志解密副本 `/Users/andy/SayAllEvidence/bug-2.1.7-apple-remote-voice-20261230/decrypted.log`：其中 17 对软件 Fn 按下 / 松开同样在 `APPLE REMOTE CONTROL control=siri phase=ended`、`APPLE REMOTE AUDIO capture_stop phase=completed` 和 `AUDIO DRAIN phase=completed` 之后才松开（如 12:59:57.350 按下 → 13:00:00.328 松开，持续 2978 ms），日志出现 15 次 `external_tool_no_commit`。这不是 2.1.7 的回归。
- 现场对照：同一 2.1.7 安装，苹果遥控器 + Typeless 不出字；切到微信输入法（长按式）后同一按键路径正常出字。

## 代码根因

`BridgeAppModel.beginAppleRemoteVoice` 只调用 `updateVoiceKeyState(streaming: true, forceSoftware: true, owner: .appleRemote)` 按下当前语音键，直到 `completeAppleRemoteVoiceStop`（音频排空完成后）才调用 `releaseVoiceKeyIfNeeded(owner: .appleRemote, forceSoftware: true)` 松开。`voiceFnTapModeEnabled` 只接入 `VoiceFnTapSessionController`（实体 HID 映射、小米、移动语音）和 Chromecast 自己的 `ChromecastFunctionKeyDrive`，苹果遥控器路径没有点按转换。

Typeless 不支持长按收音（`VoiceInputCapabilityMatrix.swift:44-49`），只认一次短按开始、再一次短按停止。长按式工具（豆包输入法、微信输入法）走同一条长按路径正常。

## 修复

- 修改 `Sources/RemoteMic/BridgeAppModel.swift`：
  - 新增状态 `appleRemoteVoiceFnTapActive`、`appleRemoteVoiceFnTapReleaseWorkItem` 和常量 `appleRemoteVoiceFnTapDuration = 0.12`。
  - `beginAppleRemoteVoice` 按下语音键后快照 `settings.voiceFnTapModeEnabled`；开启时记录 `APPLE REMOTE VOICE fn_drive=taps phase=start_tap release_after_ms=120` 并调用 `scheduleAppleRemoteVoiceFnTapRelease()`，120 ms 后松开开始点按并记录 `phase=start_released`。
  - `completeAppleRemoteVoiceStop` 在 `appleRemoteVoiceFnTapActive` 为真时调用 `completeAppleRemoteVoiceFnTap()`：先补完尚未结束的开始点按，再发一次完整的 Fn 按下 / 松开并记录 `phase=stop_tap pressed=…`；关闭点按或长按工具仍走原有的 `releaseVoiceKeyIfNeeded`。
  - `resetAllAppleRemoteState`（App 停止、停用遥控器）对活动中的点按会话补发结束点按并取消定时释放。
- 新增 `Tests/RemoteMicTests/AppleRemoteTypelessFnTapTests.swift`：3 项源断言，覆盖开始点按调度、排空后的结束点按与长按分支、全局重置收尾。
- 测试文档：`Testing/AppleRemoteHardwareInterface.md` 新增「用例三之一：语音键模拟 Fn 点按（Typeless）」；`Testing/VoiceInputSettings.md` Typeless 第 6 项补苹果遥控器条目。
- 明确不做：不修改长按工具、Chromecast、小米和移动语音的 Fn 路径；不改变设置项、Mac 界面文案、输入法自动切换和音频路由。

## 自动化验证

- 定向回归：`SAYALL_PRIVATE_PLATFORM_MODE=public swift test --disable-keychain --disable-sandbox --filter 'AppleRemoteTypelessFnTapTests|VoiceStartResponsivenessTests|ATVVProtocolTests|SiriRemoteActivationTests'`：73 项、5 个 suite 全部通过（含新增 3 项）。
- 全量回归：`SAYALL_PRIVATE_PLATFORM_MODE=public swift test --disable-keychain --disable-sandbox`：2112 项、141 个 suite 全部通过。
- 静态检查：`git diff --check`、`zsh scripts/check-repository-boundaries.sh`、`bash scripts/verify-repository-governance.sh`。

## 真机验证（2026-12-31）

- 本地测试包：`~/Applications/SayAll.app`，2.1.7（714），源码 `7670a2c3`（`dirty=false`），`SayAllBuildChannel=local`，包含会员、按键方案和苹果遥控器组件（私有平台 2.29.0），Developer ID 签名（Team `L3QHLDRPAY`）。
- 会话 `13E41C76`（pid 62083），解密副本 `/Users/andy/SayAllEvidence/local-build-714-apple-remote-typeless-20261231/13E41C76.log`：`SIRI REMOTE COMPONENT ... component_installed=true`，登录后 `MEMBERSHIP ACCESS state=authorized`。
- 3 次苹果遥控器 + Typeless 会话（时间 UTC，本地 00:36–00:37）：
  - 16:36:23.287 按下：开始点按 down → up 121 ms（`phase=start_tap` → `phase=start_released`）；16:36:31.580 尾音排空完成，16:36:31.583–.585 结束点按（`phase=stop_tap pressed=true`）；`APPLE REMOTE VOICE phase=completed ... audio_batches=393 audio_samples=125760 enqueue_failures=0`。
  - 16:36:38.792 按下：开始点按 122 ms；16:36:46.494–.495 结束点按；`audio_batches=365 audio_samples=116800 enqueue_failures=0`。
  - 16:36:53.953 按下：开始点按 124 ms；16:37:01.289–.290 结束点按；`audio_batches=345 audio_samples=110400 enqueue_failures=0`。
- 用户实测结论：3 次均正常开始、出字并停止。

### 本地包 2.1.7（715）复测

- 会话 `0A39500C` 与 `AA0A4EBD`（pid 9948、12080），含本修复（该次本地构建同时包含 Chromecast 语音键模式可见性修复），解密副本在 `/Users/andy/SayAllEvidence/local-build-715-chromecast-visibility-20261231/`。两次启动期间 Chromecast 语音遥控器都处于连接状态（`CHROMECAST LINK state=connected`），苹果遥控器也已连接并被选中。
- 豆包输入法按住 2 次：`software_fn_hold`，按住 5.1–5.6 秒，`APPLE REMOTE VOICE phase=completed ... enqueue_failures=0`，长按工具路径未变。
- Typeless 第 1 次（16:52:47.371–16:52:53.007）：开始点按 123 ms；排空后结束点按 `stop_tap pressed=true`；`audio_batches=235 audio_samples=75200 enqueue_failures=0`。
- Typeless 第 2 次（16:53:01.769 开始）：开始点按 122 ms；会话进行中 16:53:06.799 退出 SayAll（`VOICE KEY fn_snapshot source=terminate_begin`）。退出流程记录 `APPLE REMOTE VOICE fn_drive=taps phase=reset_stop reason=app_stop`，补发完整结束点按（16:53:06.845 down → up，`stop_tap pressed=true`），`terminate_end fn_flag=false`，Fn 未残留。

## 真机验收边界

自动化只证明源码接线和既有回归。本地包 2.1.7（714、715）于 2026-12-31 已真机验证：

1. 苹果遥控器 + Typeless 正常按住 3 次（714），日志见上；
2. 用户实测短按（小于 150 ms）Siri 键正常；
3. 用户实测切回豆包输入法等长按工具仍为按住式（714、715）；
4. 按住 Siri 键期间退出 SayAll，补发结束点按且 Fn 不残留（715，会话 `AA0A4EBD`）。

仍未实测：

1. 按住 Siri 键期间停用苹果遥控器、遥控器断连后 Fn 不残留；
2. 正式签名发布包。步骤见 [`Testing/AppleRemoteHardwareInterface.md`](../Testing/AppleRemoteHardwareInterface.md)「用例三之一」。
