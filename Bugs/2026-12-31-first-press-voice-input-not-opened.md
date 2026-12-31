# 启动后首次按住语音键未唤起输入法

- 时间：2026-12-31
- 状态：候选修复完成；待真实 RC001 / RC003 与豆包输入法冷启动验收
- 影响范围：macOS「语音输入」页的「语音输入工具」+ Fn 按住 + 自动切换输入法
- 功能点：软件 Fn 首按闭环恢复、首段 PCM 完整性、松键排空与输入法恢复
- 简单描述：App 启动后，当前输入法不是目标输入法时，首次按住语音键并松开可能没有唤起豆包语音输入；首次会话音频已完整收到但读端没有打开，后续会话恢复正常。
- 关联记录：[2026-12-18 自动切换输入法到豆包后语音启动失败且未恢复原输入法](./2026-12-18-auto-switch-doubao-start-and-restore.md)、[2026-12-17 自动切换输入法到豆包后语音偶尔不唤起](./2026-12-17-auto-switch-doubao-fn-race.md)

## 现场证据

- 现场版本：SayAll `2.1.8 (736)`，对应源码 `c536087d`；日志时段 2026-12-31 21:53–21:55。
- 配置：Fn 语音键、语音输入工具「其他」、开启自动切换输入法并恢复原输入法；启动时映射中和与回读匹配。
- 首次会话：
  - `VOICE INPUT fn_route ... route=software cause=target_mismatch target_match=false neutralized=true`。
  - `source_prepare result=selected current_matches_target=true elapsed_ms=17`，随后 `source_ready_settle settle_ms=120`。
  - 首次软件 Fn 按下提交后约 27 ms 出现 `VOICE KEY fn_observe source=session_tap ... synthetic=true pressed=true`。
  - `VOICE START GATE phase=released ... reason=timeout waited_ms=801`；该会话累计 309 批、74,160 样本，`enqueue_failures=0`。
  - 输入法没有打开虚拟麦克风读端，首次文字未上屏。
- 后续两次会话：读端分别在 166 ms 与 86 ms 出现 `reason=reader_opened`，且首次按下后的合成 Fn 回漏不再出现。
- 证据边界：以上只来自 SayAll 自身脱敏日志、公开 `TIS` / `CGEvent` 与本机 CoreAudio 读端观察，不读取豆包输入法私有状态或文件。

## 根因

1. `TISSelectInputSource` 返回且当前输入源等于目标，只证明系统选中了目标输入法，不证明输入法已准备好消费合成 Fn。
2. 目标输入法冷启动后未及时消费首次软件 Fn；事件穿透回 SayAll 的 session tap，可公开观察为 `fn_observe synthetic=true pressed=true`。随后整个按键期间目标都没有打开虚拟麦克风读端。
3. 2026-12-18 引入的固定 120 ms `source_ready_settle` 窗口没有真机连续验收；现场首次会话在该窗口后提交的 Fn 仍然回漏，说明固定等待不足。
4. 原有松键路径会立即 flush `VoiceStartAudioGate` 并调用 `audioOutput.endSessionAfterDraining`；若此时音频仍在 gate 中且输出队列没有 pending，排空会立即完成并提前释放 Fn 与恢复输入源，导致首段音频丢失。

## 修复

- 新增 `SoftwareFnTriggerRecoveryPolicy`：每次软件 Fn 按住会话只允许一次有界补救；必须同时满足“合成 Fn 回漏被 session tap 观察到”和“CoreAudio 明确报告虚拟读端关闭”才触发重试；读者打开、读者未知、会话失效或未观察到回漏时均不重试。
- `KeyboardEventSuppressor` 在 session tap 中线程安全地记录最近一次合成 Fn 按下时间；`KeyboardInjector.postSoftwareFunctionKeyState` 只发送恢复所需的合成 Fn 边沿，不改变 `VoiceKeyLatch` 逻辑按住状态，也不伪造初次 `fn_submit` 日志。
- 恢复只在小米蓝牙软件 Fn 按住路径启用：回漏后等待 80 ms grace，发送一次合成 Fn 抬起，间隔 60 ms 再发送唯一一次合成 Fn 按下；对应门控等待上限从 800 ms 延长到 1200 ms，下一次会话自动复位，仍不超过 24,000 样本缓冲上限。
- 首段 PCM 继续保留在 `VoiceStartAudioGate`，恢复逻辑不 flush、不清空、不重建前缀；读端打开后按原顺序一次性送入虚拟设备。
- 正常松键遇到恢复中或读端尚未确认时，延迟 `finishBluetoothVoice` 的 gate flush、`endSessionAfterDraining`、Fn 抬起与输入源恢复，直到 gate 放行并成功完成前缀入队，或硬上限失败后再走既有排空与恢复。恢复期间的新会话进入既有启动队列，队列中新会话的停止仍先于重复 stop 忽略逻辑被记录。
- 断连、App 停止、会话取消等硬取消清除待执行恢复与延迟停止，记录 `completion=forced`、`undelivered_prefix_samples` 和原因，并沿用既有 Fn 释放清理，不留下按下状态。
- 日志新增 `VOICE KEY fn_trigger_ack`、`VOICE KEY fn_trigger_retry`、`VOICE START GATE` 与 `ATVV AUDIO voice_start_gate` 的前缀/读端字段；`prefix_enqueued` 只表示前缀进入本机虚拟音频队列，`prefix_preserved=true` 要求读端确认且前缀完整入队，`target_delivery` 和 `target_response` 保持 `unknown`，硬失败记录 `prefix_preserved=false` 与未送达前缀样本数；`reader_confirmed=true` 仅表示 CoreAudio 观察到读端打开。
- 已知取舍：软件 Fn 按住且虚拟读端尚未确认时，即使尚未观察到合成 Fn 回漏，正常松键也会在 gate 放行或硬上限前保持逻辑 Fn 与输入源（最长 1200 ms），以覆盖读端在松键后才打开的首字场景；重试仍严格要求回漏且读端明确关闭，最多一次。读端探测未返回时门控仍按硬上限超时，不会在缺少明确关闭证据时盲重试。

## 自动化验证

- 定向测试 `SoftwareFnTriggerRecoveryPolicyTests|VoiceStartResponsivenessTests`：50 项 / 2 suites 通过。
- 全量 `SAYALL_PRIVATE_PLATFORM_MODE=public swift test --disable-keychain`：2151 项 / 148 suites 通过；`SAYALL_PRIVATE_PLATFORM_MODE=public swift build --disable-keychain` 通过。
- 项目自测 `SKIP_SWIFT_PACKAGE_BUILD=1 ./scripts/test.sh`：50 passed / 0 failed。
- 静态检查：`git diff --check`、`./scripts/verify-repository-governance.sh origin/main`、`./scripts/check-repository-boundaries.sh`、`./scripts/verify-localizations.sh` 全部通过。
- 覆盖：无回漏零重试、回漏且读端关闭最多一次重试、读者打开/未知不重试、重试 gap 中读者打开取消按下、会话失效中止、正常松键后仍完成补救、首段 240 样本与多批前缀跨重试与读端打开只送达一次且顺序一致、延长等待仅对当前会话生效、session tap 仅记录合成 Fn 按下。
- 源码接线断言覆盖：恢复策略创建、门控轮询推进、正常松键延迟释放、前缀入队先于释放日志与恢复完成日志、硬取消日志字段、延迟停止期间新会话入队与队列停止顺序。
- 以上只证明自动化与源码接线范围；未执行真实硬件和第三方输入法验收。

## 真实验证边界

- 必须使用真实 RC001 / RC003、真实豆包输入法，关闭豆包全局快捷键，并在每次启动 App 前把当前输入法设为其他来源，连续 10 次冷启动首按全部唤起并上屏，不能以第二次成功替代。
- 10 次分别朗读首字/首词不同的短句，核对首字完整、不缺失、不重复、尾字完整且只上屏一次。
- 另测正常已就绪会话不增加等待、不重复发送 Fn；快速松键发生在 grace/gap/等待读端、断连与 App 停止；回退验证 Fn 点按、原生 Fn、Command/Option、Apple Remote、Chromecast、手机和网页语音。
- 若硬上限内仍无法确认读端打开，日志必须保留 `completion=forced` 与未送达前缀记录；系统不能强制第三方输入法消费触发，不得把事件提交、样本数或入队成功写成文字上屏成功。
- 未完成上述真机矩阵前，本修复仅标记为候选，不得宣称问题已在真实环境解决。
