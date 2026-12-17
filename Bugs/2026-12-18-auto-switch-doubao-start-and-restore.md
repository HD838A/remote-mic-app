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
3. `startBluetoothVoice` 在每次软件 Fn 会话开始时再次调用 `applyHIDSettings`，即使映射已中和也会重写 HID 映射并重启 session tap，增加启动耗时和事件观察不确定性。

## 修复

- 全局 Fn 观察忽略带 `syntheticEventMarker` 的事件，只把真实物理 Fn 记入输入法会话所有者；软件 Fn 会话仅由 `.explicitVoice` 所有者管理恢复。
- 显式语音会话发生实际输入源切换时，确认目标选中后等待 120 ms 有界就绪窗口（`VOICE INPUT source_ready_settle`），再发送软件 Fn 按下；目标已是当前输入法时不等待。等待期间蓝牙语音已停止时记录 `source_ready_settle result=aborted reason=voice_stopped`，结束输入法会话且不发送软件 Fn 按下。
- 软件 Fn hold 在映射已中和且 session tap 正在运行时，不再在每次语音开始重复执行 `applyHIDSettings`；仅映射失效或 tap 未运行时重新应用。
- 保留上一修复的软件 Fn 释放收尾：排空后等待合成 Fn 释放观察（300 ms 上限）并留出目标输入法处理窗口，再恢复原输入法。

## 自动化验证

- `PreferredInputSourceMonitorTests.globalMonitorIgnoresSyntheticVoiceKeyEdges`：验证全局 Fn 观察过滤合成事件并放行物理事件。
- `VoiceInputSettingsTests.explicitSessionReportsFreshInputSourceSwitchOnlyWhenSwitched`：验证仅实际切换时标记新切换会话。
- `SettingsPageRegressionTests`：静态检查 `waitForSoftwareFnSourceReady`、`VOICE INPUT source_ready_settle` 与 `lastExplicitSessionSwitchedInputSource`。
- 定向测试相关套件：175 tests / 4 suites passed（另复跑先前受并发构建影响的应用切换测试通过）。
- 全量 `SAYALL_PRIVATE_PLATFORM_MODE=public swift test --disable-keychain`：1904 tests / 133 suites passed。
- 本地公开模式测试包构建通过（Build 608，`APP VERIFY PASS`）。

## 真实验证边界

- 120 ms 就绪窗口和 release 处理窗口属于有界等待，不替代音频排空；其数值需要真实遥控器 + 豆包输入法连续复测确认。
- 自动化不证明豆包输入法接受合成 Fn 或恢复后文字提交完成；需真机复测豆包启动成功率、文字提交状态与原输入法恢复。
- 若仍出现启动失败，需结合新日志中 `source_ready_settle`、`fn_observe synthetic=true`、`function_key edge` 与 `source_restore` 的顺序继续定位，不读取豆包私有状态。
