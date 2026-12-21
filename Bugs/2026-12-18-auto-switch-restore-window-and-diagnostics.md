# 自动切换目标输入源时的恢复窗口与诊断日志

- 时间：2026-12-18
- 状态：候选修复完成（2.0.24 日志 + 本机 Build 614 复测）；待真机复测
- 影响范围：macOS「语音输入」页的「语音输入工具」+ 语音键 + 自动切换输入源
- 功能点：软件语音键释放后的目标来源提交窗口、目标来源列表刷新、系统输入源选择与恢复诊断日志

## 现场证据

- 日志：`2.0.24 (612)`，2026-12-18 10:00:31–10:49:31 UTC（本地 18:00–18:49）；另一份 10 日旧日志属于 `2.0.21 (540)`，没有自动切换事件。
- 本地 18:05:41 与 18:05:42 连续两次出现：
  - `VOICE INPUT source_prepare phase=requested mode=automatic result=failed managed=false elapsed_ms=0`
  - `VOICE INPUT source_prepare_failed mode=fn blocked=true`
  - `ATVV STREAM rejected reason=voice_key detail=voice_key_source_prepare_failed`
  说明目标已被枚举到，但系统选中调用返回失败，程序阻断了语音开始，没有静默回退到当前来源。
- 开启恢复原来源的会话中，10 次恢复全部记录 `source_restore ... result=selected`，但时机偏早：
  - Fn 会话为语音抬起后约 307–342 ms；
  - 右 Command 会话为语音抬起后约 1–157 ms，其中 18:29:23 仅 1–3 ms。
- 所有会话语义上的语音抬起都记录 `result=submitted` 或 `event_submitted`，没有抬起失败或事件提交失败；多个会话结束后 2–6 秒出现 OK 键映射到 Return，但日志不能证明这些按键是否用于关闭目标工具的语音条。
- **本机 Build 614 复测（2026-12-18 14:33:59Z、14:34:11Z，即本地 22:33–22:34）**：Fn 软件语音会话在音频排空并提交 Fn 释放后，`voice_key_release phase=settled elapsed_ms=382/338`，随后 `source_restore result=selected`（抬起后约 410 ms / 365 ms）；目标工具仍显示带下划线的组合文字，用户继续输入文字时该组合文字消失，说明 300 ms 提交窗口不足，原来源恢复过早。
- 日志没有目标来源列表内容、系统选中错误码或实际事件类型；目标列表只在打开页面、应用回到前台或切换开关时刷新，没有监听系统来源启用状态变化。

## 根因

1. **非 Fn 软件语音键没有有界提交窗口。**
   - [BridgeAppModel.swift](../Sources/RemoteMic/BridgeAppModel.swift) 的释放记录只在 `mode == .function && softwareFnHoldRequested` 时建立；右/左 Command 与 Option 模式不建立记录。
   - 蓝牙停止回调仅在 `softwareFnHoldRequested && heldVoiceKeyMode == .function` 时进入等待包装，其他模式在音频排空、提交抬起事件后立刻 `finishAfterAudioDrain`，于是系统输入源在抬起后很短时间就被切回。
   - 目标语音工具在切回后失去活动上下文，识别结果停在自身浮层或组合态，无法写入输入框。
2. **目标来源列表缺少实时刷新。**
   - [VoiceInputSettingsView.swift](../Sources/RemoteMic/VoiceInputSettingsView.swift) 只在 `onAppear`、`didBecomeActiveNotification` 和自动切换开关变化时重新枚举，没有监听系统的已启用输入源变化通知，展开下拉列表时也不重新读取。
   - 系统停用或移除来源后，页面仍可能持有旧快照，导致列表中残留不可用条目。
3. **选择与恢复失败缺少可定位字段。**
   - [OnboardingInputSourceSwitcher.swift](../Sources/RemoteMic/OnboardingInputSourceSwitcher.swift) 只返回稳定结果枚举，丢弃 `TISSelectInputSource` 的 `OSStatus`、目标是否存在/启用/可选择以及类别属性。
   - 语音键日志没有记录实际构造的事件类型与修饰位；音频排空后的提交窗口日志只覆盖 Fn，无法区分其他模式没有窗口，也无法从日志还原目标来源拒绝选中的具体原因。

## 修复与日志

- 将提交窗口策略抽为 `SoftwareVoiceKeyReleaseWindowPolicy`：Fn 继续要求 `softwareFnHoldRequested`，左右 Command/Option 在所有软件注入、实际切换过来源且开启恢复原来源的会话中等待有界提交窗口；关闭恢复原来源时不等待，保持目标来源。
- 提交窗口由 300 ms 调整为 1.5 s：Build 614 现场日志显示恢复前仅等待约 300 ms 时目标仍保留未提交组合文字；目标工具实测提交耗时上限约 0.9 s，1.5 s 提供有界余量，不改变音频排空与不 flush 边界。
- `BridgeAppModel` 的释放记录保存语音键模式；蓝牙停止回调统一经过 `waitForSoftwareVoiceKeyReleaseBeforeRestore`，没有释放记录时仍立即完成，不增加无切换会话的等待。
- 提交窗口日志统一为 `VOICE INPUT voice_key_release phase=scheduled|settled|aborted mode=<mode> ...`，记录 `settle_ms`、`delay_ms`、`elapsed_ms` 与原因；`source_ready` 增加 `source_switched`。
- [InputSourceCatalog.swift](../Sources/RemoteMic/InputSourceCatalog.swift) 暴露系统已启用输入源变化通知；设置页监听 `DistributedNotificationCenter`，在通知到达和展开目标列表时重新枚举，并记录 `VOICE INPUT source_catalog refresh trigger=... count=... target_configured=... target_available=...`。
- 输入源选择/恢复返回 `InputSourceSwitchOutcome`：记录 `target_present`、`target_enabled`、`target_select_capable`、`target_keyboard`，失败时记录 `error_domain=os_status` 与 `error_code`；`source_prepare_failed` 增加稳定 `reason`（`unavailable`、`failed`、`activation_timeout`、`target_changed`、`source_changed` 等），恢复失败日志也附带同样字段。日志不记录来源 ID、名称或用户内容。
- 语音键与 Fn 提交日志增加 `event_type` 与 `event_flags`；`event_type` 通过实际 CoreGraphics 构造结果读取，不在代码中假定所有 macOS 版本行为一致。

## 明确未修复的问题与验证边界

- **语音条不自动关闭**：日志证明本应用已提交抬起事件，但无法观察目标工具 UI 或判断其是否需要 Return 关闭。新增的事件类型、提交窗口与恢复日志用于在下一轮现场日志中区分事件处理、恢复时机与目标工具自身行为；不读取目标工具私有状态。
- **目标选中失败的具体原因**：`OSStatus`、目标属性与列表刷新日志补充后，需要现场日志确认是目标已停用/移除、列表过期还是系统选中返回其他错误。
- **1.5 s 提交窗口是否足够**：Build 614 现场日志证明 300 ms 不足以等待目标工具提交组合文字；本轮按已知实测提交耗时上限约 0.9 s 调整为 1.5 s 并保持可观测日志。更长语音或更慢设备仍需真机复测，不能把“已提交”写成“文字已上屏”。
- 本机只读 CoreGraphics 探针确认当前系统为 Fn、左右 Command、左右 Option 构造的事件类型均为 `flagsChanged`；未修改事件注入类型，也未新增事件类型相关修复。
- 本轮没有读取任何第三方 App 私有文件、数据库或内部状态。

## 自动化验证

- `SAYALL_PRIVATE_PLATFORM_MODE=public swift build --disable-keychain`：通过。
- `SAYALL_PRIVATE_PLATFORM_MODE=public swift test --disable-keychain`（合并最新 `origin/main` `bd0fd030` 后）：1930 tests / 134 suites 通过。
- 定向 `VoiceKeyModeTests|PreferredInputSourceMonitorTests|SettingsPageRegressionTests|VoiceInputSettingsTests` 通过。
- `scripts/verify-repository-governance.sh`、`scripts/check-repository-boundaries.sh`、`scripts/verify-localizations.sh`、`git diff --check`：通过。
- 新增回归覆盖：提交窗口策略覆盖 Fn 与非 Fn 软件语音键；输入源诊断字段包含目标属性与系统错误码且不包含来源 ID；系统启用来源通知名称；设置页监听通知、展开刷新与日志接线；Fn/非 Fn 语音键日志带事件类型与修饰位。

## 真实验证边界

- 自动化覆盖提交窗口策略、目标来源诊断字段与隐私边界、设置页刷新接线和日志字段；不驱动真实系统选中、真实遥控器音频或第三方工具文字提交。
- 待现场复测：左右 Command/Option 与 Fn + 自动切换 + 开启恢复时保持目标来源 1.5 s 后再恢复，确认带下划线组合文字先正常提交；目标停用/移除后列表实时刷新；目标选中失败日志包含系统错误码；语音条问题对应的本地时间与新日志顺序。
