# 提交窗口内快速重启会话提前恢复原来源

- 时间：2026-12-19
- 状态：候选修复完成；待真实遥控器与现场日志复测
- 影响范围：macOS 2.1.0 的「语音输入工具」+ Fn 软件语音键 + 自动切换目标来源 + 恢复原来源
- 功能点：连续快速语音会话复用目标来源时的有界提交窗口

## 现场证据

- 用户 2026-12-19 反馈：1.5 s 提交窗口上线后，语音文字仍停在带下划线的未提交状态，继续输入时会消失。
- 解密本机 Build 623 会话日志 `sayall.app-2026-12-19-session-95F25554.rmlog`（本地时间 2026-12-19 11:01）：
  - `03:01:31.904Z`：`VOICE INPUT voice_key_release phase=scheduled mode=fn settle_ms=1500 delay_ms=1500 reason=bluetooth_voice_stop`；第一会话释放后已启动 1.5 s 提交窗口。
  - `03:01:32.582Z`：约 680 ms 后第二会话开始，`VOICE INPUT session edge=down reason=voice_session_start mode=automatic target_present=true`。
  - `03:01:32.582Z`：`VOICE INPUT source_ready mode=fn trigger=software_fn_hold source_switched=false fn_neutralized=true`；第二会话没有新的 `source_prepare`，复用了第一会话留下的目标来源。
  - `03:01:43.438Z`：第二会话松开语音键并提交 `VOICE KEY fn_submit mode=fn edge=up result=submitted source=software`。
  - `03:01:43.442Z`：仅 3 ms 后出现 `VOICE INPUT source_restore mode=automatic result=selected reason=bluetooth_voice_stop`。
  - 整个会话日志只有第一会话的 `voice_key_release phase=scheduled`；第二会话没有进入提交窗口。
- 结论：Build 623 的 1.5 s 提交窗口本身已生效，但连续快速会话中第二会话绕过了该窗口。

## 根因

1. [BridgeAppModel.swift](../Sources/RemoteMic/BridgeAppModel.swift) 的 `beginVoiceInputSessionGeneration()` 在新会话开始时取消上一会话的提交窗口定时器并清空 `softwareVoiceKeyRelease`。
2. [PreferredInputSourceMonitor.swift](../Sources/RemoteMic/PreferredInputSourceMonitor.swift) 的 `beginVoiceSession()` 每次把 `lastExplicitSessionSwitchedInputSource` 重置为 `false`。第二会话开始时当前来源仍是目标来源，代码复用已有 `managedInputSourceSession` 并直接返回，没有再次设置该标志。
3. `BridgeAppModel.recordSoftwareVoiceKeyReleaseIfNeeded` 只按 `lastExplicitSessionSwitchedInputSource` 判断是否等待提交窗口；第二会话该值为 `false`，所以没有记录新的释放等待。音频排空回调没有等待记录，直接完成并调用 `source_restore`。
4. 目标工具在下划线组合文字提交前失去活动来源；用户继续输入时，未提交组合文字被替换或消失。

## 最小修复

- [PreferredInputSourceMonitor.swift](../Sources/RemoteMic/PreferredInputSourceMonitor.swift) 新增 `hasActiveManagedInputSourceSwitch`：管理会话仍存在、具有 `previousInputSourceID` 且与目标来源不同时为 `true`，表示目标来源仍来自一次尚未恢复的自动切换。
- [BridgeAppModel.swift](../Sources/RemoteMic/BridgeAppModel.swift) 的 `recordSoftwareVoiceKeyReleaseIfNeeded` 把提交窗口条件扩展为 `lastExplicitSessionSwitchedInputSource || hasActiveManagedInputSourceSwitch`；不修改 `source_ready_settle` 判断，复用目标来源的后续会话不会增加启动就绪延迟。
- 新增回归测试 `rapidRestartDuringCommitWindowKeepsCommitWindowEligibility`：第一会话释放后尚未恢复，第二会话复用目标来源且没有新的来源切换，仍满足提交窗口策略；并补充设置页源码接线断言。
- 本次未改动 1.5 s 数值、音频排空顺序、事件注入方式或目标来源选择逻辑。

## 验证

- 自动化：定向测试 `VoiceInputSettingsTests|SettingsPageRegressionTests|VoiceKeyModeTests` 通过（149 tests / 4 suites）；完整公开测试 `SAYALL_PRIVATE_PLATFORM_MODE=public swift test --disable-keychain` 通过（1937 tests / 135 suites）；治理、仓库边界、本地化和 `git diff --check` 通过。新增回归测试覆盖提交窗口内快速重启会话；`source_ready_settle` 逻辑未改，复用会话不会增加启动延迟。
- 真机验证边界：自动化不驱动真实遥控器、系统来源切换或第三方工具文字提交。需现场复测在 1.5 s 提交窗口内连续开始第二次会话，确认第二次及后续松键都出现 `voice_key_release phase=scheduled ... settle_ms=1500`，等待结束后才 `source_restore`，且组合文字先正常提交、不再消失。
