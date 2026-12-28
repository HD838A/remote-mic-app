# 自动切换输入法到豆包后语音偶尔不唤起

- 时间：2026-12-17
- 状态：候选修复完成；待真实遥控器与豆包输入法复测
- 影响范围：macOS「语音输入」页的「语音输入工具」+ Fn 语音键 + 自动切换输入法
- 功能点：自动切换输入法与 Fn 语音触发顺序
- 简单描述：目标输入法为豆包输入法、当前输入法为其他输入法，且豆包输入法未开启全局快捷键时，按住遥控器语音键后输入法会切到豆包，但豆包语音偶尔无法唤起；修复后复测发现语音有时停在带下划线的未提交状态。

## 原始记录与证据

- 用户于 2026-12-17 反馈该场景，要求检查本机日志；日志不足时补充完整诊断。
- 本机 `~/Library/Logs/RemoteMic/runtime.log`（Build 601，pid 47972）15:49 的自动切换会话显示：
  - 15:49:35.211Z 语音会话开始；15:49:35.326Z `VOICE INPUT source_prepare mode=automatic result=selected managed=true`。
  - 15:49:35.231Z 已出现 `VOICE KEY fn_observe source=session_tap ... pressed=true`，比输入法切换确认早约 95 ms；该会话在切换完成前 Fn 已送达系统。
  - 15:49 的其余 managed 会话中 `source_prepare` 耗时 64–278 ms，`HID VOICE_USAGE edge=down` 晚于 `source_prepare` 约 30–80 ms；只有上述会话捕获到切换前 Fn 边沿。
  - 日志中的 `external_capture=unknown` 无法证明豆包输入法内部是否开始收音，但已足以确认 Fn 边沿与输入法切换存在竞争。
- 现有实现：语音输入工具 + Fn + 自动切换时仍使用物理 F5→Fn 映射；`updateVoiceKeyState` 在语音流开始后才等待目标输入法确认，物理 Fn 不受 SayAll 延迟控制。豆包输入法未开启全局快捷键时只在成为当前输入法后处理 Fn，提前到达的 Fn 会丢失，因此偶尔不唤起。

## 修复

- 当语音输入工具使用 Fn 且开启自动切换时，HID 语音键映射改为中和物理语音键；不再让物理 Fn 提前到达系统。
- 自动切换在确认目标输入法选中后，由 `KeyboardInjector` 软件发送 Fn 按下；松键且音频尾部排空后软件释放 Fn，再恢复原输入法。
- 映射中和失败或辅助功能未授权时回退原物理 Fn 路径并记录 `VOICE INPUT fn_hold_fallback`，不阻断已有语音路径。
- 开关自动切换时重新应用 HID 映射；唤醒恢复和映射健康检查使用同一中和策略。
- 补充完整诊断日志：
  - `VOICE INPUT source_prepare phase=requested` 与 `phase=completed`：结果、目标是否匹配、耗时。
  - `VOICE INPUT source_ready`：`trigger=software_fn_hold|software_fn_tap|software_modifier|hardware_mapping` 与 `fn_neutralized`。
  - `VOICE INPUT fn_hold phase=triggered|released`：软件 Fn 按下/释放提交。
  - `ATVV AUDIO diagnostic ... trigger_path=software_fn_hold`。
  - `VOICE INPUT function_key edge=down|up`：全局 Fn 观察是否到达自动切换监控。

## 复测发现：语音停在未提交状态

- Build 604 日志（pid 22321）显示，会话 1 在 `16:30:02.579Z` 提交软件 Fn 释放，`16:30:02.587Z` 就恢复了原输入法（间隔 8 ms）；而 session tap 在 `16:30:02.638Z` 才观察到该合成 Fn 释放（比输入法恢复晚 51 ms）。会话 2、3、5、6 的恢复间隔也只有 1–25 ms。
- `VOICE KEY fn_observe source=session_tap ... synthetic=true pressed=false` 晚于 `source_restore`，说明目标输入法在 Fn 释放送达前就失去了当前输入源上下文，组合文字留在下划线状态。
- 修复：软件 Fn 释放后先等待 `KeyboardEventSuppressor` 观察到合成 Fn 释放（300 ms 上限），再保留 200 ms 目标输入法处理窗口，之后才恢复原输入法；日志新增 `VOICE INPUT fn_hold_release observed=... elapsed_ms=...` 与 `phase=settled settle_ms=...`。
- 2026-12-18 Code review 更新：目标输入法会优先消费合成 Fn 释放，session tap 观察不可靠；已改为排空并提交释放后的 300 ms 有界提交窗口，详见 [Build 606 复测记录](./2026-12-18-auto-switch-doubao-start-and-restore.md)。

## 自动化验证

- `VoiceMappingHealthPolicyTests`：验证软件 Fn hold 要求中和物理语音键。
- `ATVVAudioDiagnosticsTests.softwareFnHoldIsReportedAsItsOwnTriggerPath`：验证诊断路径。
- 定向 `VoiceInputSettingsTests|PreferredInputSourceMonitorTests|VoiceMappingHealthPolicyTests|ATVVAudioDiagnosticsTests|SettingsPageRegressionTests|VoiceFnTapSessionControllerTests|ChromecastIntegrationTests`：192 tests / 8 suites passed。
- 全量 `SAYALL_PRIVATE_PLATFORM_MODE=public swift test --disable-keychain`：1901 tests / 133 suites passed。
- 本地公开模式测试包构建通过（Build 604，`APP VERIFY PASS`）；收尾修复后重新构建并复测。

## 真实验证边界

- 自动化不证明豆包输入法对合成 Fn 的响应；需在真实遥控器、豆包输入法未开启全局快捷键、当前其他输入法的组合下连续复测。
- 不读取豆包输入法私有配置或内部状态；只使用公开系统输入源 API 和公开键盘事件。
