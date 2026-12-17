# 语音输入页第一步工具卡在 Fn 点按排空后仍置灰

- 时间：2026-12-17
- 状态：候选修复完成；待真实遥控器复测
- 影响范围：macOS「语音输入」设置页第一步工具卡
- 功能点：Typeless Fn 点按会话清理与设置页禁用状态
- 简单描述：用户反馈选中 Typeless 后，按住遥控器语音键时第一步工具卡置灰，松手后不会恢复正常；场景为 Fn 快捷键被豆包输入法占用且 Typeless 尚未打开。

## 原始记录与证据

- 用户于 2026-12-17 反馈并提供两张截图：按住语音键时第一步工具卡置灰；松手后页面仍保持置灰。
- 现场运行日志 `~/Library/Logs/RemoteMic/runtime.log`（Build 598，pid 32999）显示：
  - 14:23:10.518Z 至 14:23:12.902Z 的多次 Fn 点按会话在松手后完成 `AUDIO DRAIN`、`VOICE FN TAP drain phase=completed result=session_closed`，耗时约 84–257 ms。
  - 没有 `VOICE FN TAP failed`、未完成的 drain 或持续会话记录；状态机已回到空闲。
- 现象与日志组合表明：语音会话本身已经结束，问题出在设置页没有收到会话清理结束后的刷新通知。

## 代码根因

- `VoiceInputSettingsView` 第一步工具卡的禁用状态依赖 `model.isVoiceTriggerShortcutEditingBlocked`。
- 该计算属性为 `isStreaming || voiceFnTapSession.requiresCleanupBeforeMapping`。
- 松手后 `isStreaming` 先变为 `false`，但 `voiceFnTapSession.phase` 仍处于 `.draining`，视图在这次发布时渲染为禁用。
- 尾部音频排空完成后，`VoiceFnTapSessionController` 回到 `.idle`，但没有触发 `BridgeAppModel` 的 `objectWillChange`；SwiftUI 不再刷新，工具卡保持置灰，直到其他状态变化。
- Fn 快捷键被豆包输入法占用、Typeless 未打开时，会话仍走同一条 Fn 点按排空路径，因此同样触发该问题。

## 修复

- `VoiceFnTapSessionController` 新增可选 `onSessionIdle` 回调；`runIdleCompletions()` 在会话真正回到空闲且无远端抑制时触发回调。
- `BridgeAppModel` 注册 `onSessionIdle`，通过 `notifyVoiceFnTapCleanupStateChanged()` 在主线程发送 `objectWillChange`，让设置页重新计算禁用状态。
- 不改变语音会话状态机、音频排空顺序、Fn 点按时序或“语音会话中禁止切换工具”的产品规则。

## 自动化验证

- 新增 `VoiceFnTapSessionControllerTests.returningToIdleNotifiesCleanupObserverAfterDrain`：排空完成并结束停止点按后，空闲回调恰好触发一次。
- 定向测试 `SettingsPageRegressionTests|VoiceInputSettingsTests|VoiceFnTapSessionControllerTests|ChromecastIntegrationTests`：158 tests / 5 suites passed。
- 全量 `SAYALL_PRIVATE_PLATFORM_MODE=public swift test --disable-keychain`：1888 tests / 133 suites passed。
- 本地公开模式测试包构建通过（Build 600，`APP VERIFY PASS`）。

## 真实验证边界

- 自动化验证回调与状态机顺序；真实遥控器按住/松手、豆包输入法占用 Fn、Typeless 未打开的组合仍需按 `Testing/VoiceInputSettings.md` 复测。
- 本修复不改变 Typeless 未打开时不会产生文字的事实，只修复设置页控件在排空结束后不恢复的问题。
