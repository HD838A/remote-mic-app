# 自动切换输入法到豆包后语音启动失败且未恢复原输入法

- 时间：2026-12-18
- 状态：候选修复完成；待真实遥控器与豆包输入法复测
- 影响范围：macOS「语音输入」页的「语音输入工具」+ Fn 语音键 + 自动切换输入法
- 功能点：自动切换输入法与软件 Fn 触发、输入法恢复状态机
- 简单描述：自动切换到豆包输入法后，按遥控器语音键有时豆包语音不启动；失败会话之后原输入法不恢复，并且在后续已成功会话中继续停留在豆包输入法。
- 关联记录：[2026-12-17 自动切换输入法到豆包后语音偶尔不唤起](./2026-12-17-auto-switch-doubao-fn-race.md)

## 现场证据

- Build 606（pid 54488）日志时间 16:57:42–17:00:02Z，共 13 次软件 Fn 会话，其中 4 次（16:58:16、16:58:51、16:59:12、16:59:33）出现：
  - `VOICE KEY fn_observe source=session_tap ... synthetic=true pressed=true`，出现在 `fn_submit edge=down` 之后 17–57 ms。
  - 约 100–230 ms 后出现 `VOICE INPUT function_key edge=down mode=automatic`，说明全局 Fn 观察把软件 Fn 按下当成了物理 Fn。
  - 下一次会话创建 transcript 快照时 `text_changes=0`，对应豆包语音未启动、没有文字上屏。
  - 没有出现匹配的 `function_key edge=up`，随后 `finishAfterAudioDrain` 没有输出 `source_restore`。
- 同批会话中，没有上述 `fn_observe pressed=true` / `function_key edge=down` 的会话正常产生文字变化（`text_changes=3–13`）。
- 4 次失败会话都刚发生过输入源切换（`source_prepare phase=requested`，耗时仅 1–2 ms）；而 16:59:07 的切换耗时 5 ms 且成功，未出现 `fn_observe pressed=true`。
- 状态机后果：失败会话把 `.functionKey` 加入 `managedInputSourceSession.owners`；软件 Fn 释放没有对应的物理 `function_key edge=up`，`.functionKey` 永久残留。之后 `finishAfterAudioDrain` 因 `owners` 非空直接返回，不恢复原输入法，直到用户再次按键产生一次 `function_key edge=up`（例如 16:58:46、16:59:01、16:59:26）才恢复。16:59:12 失败后，16:59:16 和 16:59:21 两次成功会话也没有恢复；16:59:33 失败后，16:59:37 的长会话同样未恢复。
- 不读取豆包输入法私有状态；以上结论只来自本应用脱敏日志和公开系统输入源 API 行为。

## 根因

1. 输入源切换确认（`currentInputSourceID() == target`）不代表豆包输入法已经准备好消费本次软件 Fn。刚切换后的 1–2 ms 内发送 Fn 时，Fn 事件可能未被豆包消费而穿透到 session tap 和全局 Fn 观察。
2. `PreferredInputSourceMonitor` 的全局 `flagsChanged` 观察把带 `KeyboardInjector.syntheticEventMarker` 的软件 Fn 按下当成了真实物理 Fn，增加 `.functionKey` 会话所有者；软件 Fn 释放被目标输入法消费或未送达观察器，导致所有者无法移除，恢复被无限推迟。

## 修复

- 全局 Fn 观察忽略带 `syntheticEventMarker` 的事件，只把真实物理 Fn 记入输入法会话所有者；软件 Fn 会话仅由 `.explicitVoice` 所有者管理恢复。
- 显式语音会话发生实际输入源切换时，确认目标选中后等待 120 ms 有界就绪窗口（`VOICE INPUT source_ready_settle`），再发送软件 Fn 按下；目标已是当前输入法时不等待。等待使用 `voiceKeyReleaseGeneration` 复核：期间只要发生松键状态更新就记录 `source_ready_settle result=aborted reason=voice_key_released`，结束输入法会话、显式完成排空恢复（`finishAfterAudioDrain(reason: "source_ready_aborted")`）且不发送软件 Fn 按下。
- 软件 Fn 释放收尾改为音频排空并提交释放后保留 300 ms 有界提交窗口（`fn_hold_release phase=scheduled` → `phase=settled`），再恢复原输入法。Code review 发现目标输入法会优先消费合成 Fn 释放，session tap 经常观察不到；原等待观察器的实现会在每次会话留下未消费的 waiter，并产生 550 ms 不稳定延迟，因此改为不依赖事件观察的有界窗口。
- Code review 撤销了“映射已中和时跳过 `applyHIDSettings`”的改动：保留每次软件 Fn hold 会话开始前的既有映射复核与事件 tap 初始化，避免弱化其他语音键路径的映射健康保证。

## 2026-12-18 Code review 复核

- 单独按物理 Fn（含 Mac 自带键盘）且没有语音会话时不再切换输入源；显式语音会话启动时若 Fn 仍按住，会把 `.functionKey` 物理所有者补入会话，避免会话先结束、Fn 后松开时提前恢复，并确保激活失败时松 Fn 后立即恢复。
- 普通配置导入补齐 `automaticInputSourceSwitchEnabled`、`automaticInputSourceTargetID`、`restorePreviousInputSourceEnabled`，避免导出再导入时清空自动切换设置。
- Typeless 翻译启动从仅 Fn + keyCode 56 改为 `Fn + Shift` 纯修饰键组合，实际发出 Fn、Shift 的 `flagsChanged` 按下/释放，不发送无效主键事件。
- 自定义语音触发按住释放时先移除对应修饰键标志再发送 `flagsChanged`，避免释放事件仍声明修饰键处于按下状态。
- 移除语音输入页未使用的 `triggerColumnDetail` 及对应三条未引用文案键。

## 自动化验证

- `PreferredInputSourceMonitorTests.globalMonitorIgnoresSyntheticVoiceKeyEdges`：验证全局 Fn 观察过滤合成事件并放行物理事件。
- `VoiceInputSettingsTests.explicitSessionReportsFreshInputSourceSwitchOnlyWhenSwitched`：验证仅实际切换时标记新切换会话。
- `AutomaticInputSourceSettingsTests`：验证普通配置导出/导入保留自动切换开关、目标和恢复选项；单独按 Fn 不切换输入源；Fn 按住时启动的语音会话等待 Fn 释放再恢复；激活失败时松 Fn 后恢复。
- `VoiceInputSettingsTests.typelessTranslateStartEmitsFnAndShiftModifierChord`：验证 Typeless 翻译启动实际发出 Fn、左 Shift 的 `flagsChanged` 序列。
- `VoiceTriggerShortcutSettingsTests`：验证自定义按住触发释放事件不再携带已释放修饰键。
- `SettingsPageRegressionTests`：静态检查 `waitForSoftwareFnSourceReady`、`VOICE INPUT source_ready_settle`、`lastExplicitSessionSwitchedInputSource`、`voiceKeyReleaseGeneration`、`source_ready_aborted` 排空恢复与 `fn_hold_release phase=scheduled`。
- 定向测试 `AutomaticInputSourceSettingsTests|VoiceInputSettingsTests|VoiceTriggerShortcutSettingsTests|PreferredInputSourceMonitorTests|SettingsPageRegressionTests|ShortcutLifecycleTests|VoiceFnTapSessionControllerTests`：191 tests / 7 suites passed。
- 全量 `SAYALL_PRIVATE_PLATFORM_MODE=public swift test --disable-keychain`（合并 `origin/main` `851506b9` 后）：1909 tests / 133 suites passed。
- 自测 `50 passed / 0 failed`；本地化与仓库治理检查通过。
- 2026-12-18 Code review 前本地公开模式测试包 Build 609 已通过构建；本次复核改动后的构建与真机结果见 PR 描述。

## 真实验证边界

- 120 ms 就绪窗口和排空释放后的 300 ms 提交窗口属于有界等待，不替代音频排空；其数值需要真实遥控器 + 豆包输入法连续复测确认。
- 自动化不证明豆包输入法接受合成 Fn 或恢复后文字提交完成；需真机复测豆包启动成功率、文字提交状态与原输入法恢复。
- 若仍出现启动失败，需结合新日志中 `source_ready_settle`、`fn_observe synthetic=true`、`function_key edge` 与 `source_restore` 的顺序继续定位，不读取豆包私有状态。
