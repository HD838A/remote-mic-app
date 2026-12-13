# 系统唤醒后语音键保持原始 F5，语音工具收不到 Fn 长按

- 时间：2026-11-30
- 状态：候选修复与自动化完成；Sentry 上传与用户提供的 5 份日志**都不是报障机**，现场根因仍未知；真实 RC003 睡眠唤醒待验收
- 影响范围：macOS；SayAll 2.0.x（用户反馈 2.0.12，同一设备在 1.9.21 正常）；小米 RC001 / RC003；语音触发键为 Fn 或 Fn 点按
- 功能点：语音键 `F5 → Fn` 原生映射、系统唤醒恢复、HID 服务重新附着
- 简单描述：休眠唤醒后长按语音键只剩连续系统提示音，语音输入无法启动；在语音工具重新录制快捷键时显示遥控器语音键是 `f5`。
- 原始记录：用户反馈（2026-11-30）。用户提供的 5 份日志经核对来自另一台 Mac，不是报障机；本文的判定来自当前 `origin/main` 的代码路径与 `v1.9.21` 对照，不表述为已在反馈机复现。

## 现场证据

用户描述（按原意整理）：

- SayAll 2.0.12 出现，同一只遥控器在 1.9.21 正常。
- 休眠一段时间唤醒后长按语音键，持续播放「哒哒哒哒」提示音，语音输入无法启动。
- 用户以为语音工具里的 Fn 绑定被改动，重新录制快捷键时，语音工具把遥控器语音键录成 `f5`。

`f5` 这一项是直接证据：按键到达系统时仍是原始 F5，说明 SayAll 的 `F5 → Fn` 映射当时不在。系统收到的是一串无人处理的 F5 连发，与提示音持续播放的现象一致；语音工具绑定的是 Fn，因此不会进入语音输入。

## Sentry 公开诊断事件（2026-11-30 补充，同日修正归属）

用户点击过「发送诊断信息」。在 `sayall/sayall-mac-prod` 的 Logs 中，近 14 天来自 `2.0.12 (471)` 的上传只有两批：

| 接收时间（北京时间） | 版本 / 系统 | 事件概况 | 与反馈机的关系 |
| --- | --- | --- | --- |
| 11-29 18:47 | 2.0.12 (471) / macOS 14 arm64 | 220 次 `voice session started/accepted`，5 次 `no_samples`，**0 次** `voice_key_press_failed` | 系统一致；按「故障时才点发送诊断」推断就是反馈机（无设备标识可完全确认） |
| 11-30 04:28 | 2.0.12 (471) / macOS 27 arm64 | 147 条事件中 0 次语音成功；21 次 `voice_key_press_failed`、21 次 `bridge_failed`、9 次 `bluetooth_unavailable`；仅 7 次 `connected/ready` | 反馈机为 macOS 14，**排除** |

反馈机确认为 macOS 14 后，04:28 那批（macOS 27）不能作为本现场的证据；它是一台独立机器的故障样本，`voice_key_press_failed` 在那台机器上的机制（软件语音键未提交，`KeyboardInjector.setVoiceKeyPressed` 在辅助功能未生效时直接返回 `false`）另行记录，不并入本条结论。

macOS 14 这批的 `occurred_at_ms` 跨度约为 11-26 18:49 至 11-29 18:44（北京时间，约 72 小时），有 220 次 `started/accepted`。这批**不能当作健康证据**：

- `phase=started result=accepted reason=trigger_observed` 是在 `ATVV STREAM accepted` 之后立即记录的，只表示 **App 这一侧**接受了遥控器音频流，不代表系统收到了 Fn，更不代表语音工具出字；同一 schema 的 `native_delivery` 与 `target_response` 都是 `unknown`。
- Fn 硬件模式下 `updateVoiceKeyState` 走 `hardware_path_unobserved` 提前返回，本来就不会产生 `voice_key_press_failed`。0 次提交失败不能证明按键送达。
- 用户不会在一切正常时点「发送诊断信息」。这批应当按「故障状态下主动上传」来读，而不是健康基线。

所以这批与反馈的故障并不矛盾：它只能证明 App 侧音频链路在工作；F5 有没有被重新映射、语音工具有没有收到 Fn，事件里看不到。5 次 `no_samples`（收到触发但解码 0 样本）和若干 `bridge_failed` / `bluetooth_unavailable` 是其中仅有的负面信号。

结论：Sentry 目前既不能证实也不能否定本条的代码路径。要定论需要故障时段的 `runtime.log`（`HID PERMISSIONS`、`VOICE FN MAPPING`、`HID START rejected`、`BLE RECOVERY ... trigger=system_wake`），或者在复现后重新点击一次「发送诊断信息」。

## 现场日志核验（2026-11-30，同日修正归属）

用户提供了 5 份解密日志（按 `sayall-rmlog-decrypt` 流程处理，只引用诊断字段）。**核对后确认这些日志来自另一台 Mac，不是报障机**：这台机器整夜空闲、0 次屏幕唤醒，报障时刻没有任何按键；报障机的日志目前一份都没有。

| 会话 | 版本 | 关键统计 |
| --- | --- | --- |
| 2F0A654D | 2.0.12 (471) | 2 次屏幕唤醒、32 次语音按下、16 次映射写入 |
| 63B0C502 | 2.0.12 (471) | 2 次语音会话，全部正常 |
| F2534118 | 2.0.13 (481) | 503 次 `system_did_wake`、12 次 `screen_did_wake`、223 次映射写入、36 次语音按下 |
| F2534118.part-1 | 2.0.13 (481) | 1400 次唤醒、0 次语音按下（整段睡眠） |
| F2534118.part-2 | 2.0.13 (481) | 23:50Z–10:38Z（07:50–18:38）共 190 次暗唤醒、0 次屏幕唤醒；10:36Z 之前 0 条 HID 报告；10:36Z 连续 10 次语音全部成功 |

核验结果（只描述这台被观测的 Mac，不能作为本条的现场证据）：

1. 映射写入正常：223 次 `VOICE FN MAPPING` 全部 `applied=true matched=1 voice_readback=matched`；没有 `wake_not_eligible`、`matched=0`、`voice_key_press_failed`、`HID START rejected`。
2. 每次 `screen_did_wake` 之后 0.6–1.4 秒内都有一次映射写入。
3. 36 次语音按下都有对应的 `ATVV STREAM START`，`enqueue_failures=0`，普通按键正常。
4. **这批日志只用于修正修复本身的触发条件**：`systemDidWake` 在睡眠期间约每 40 秒被维护性暗唤醒触发一次（5 小时 503 次），真正的屏幕唤醒只有 12 次。原实现会在整夜产生约 500 次补写链、数千行日志，已改为以 `screenDidWake` 为主、`systemDidWake` 仅在屏幕已点亮时触发。
5. 该机器在设备重枚举后有约 1 秒的空窗（53 次 `HID DEVICE rejected reason=native_mapping_not_verified`，每次在 1.2 秒内补写成功）。这是代码行为的旁证，不是本条现场证据；本条修复也关不掉这个窗口。
6. 结论：这些日志**既不能证实也不能否定**本条的根因。报障机的映射状态、按键记录与权限全部未知。

### 这轮修复能改善多少

| | 1.9.x | 2.0.10+（修复前） | 本 PR |
| --- | --- | --- | --- |
| 唤醒后是否一定会重写映射 | 会（唤醒无条件 `reconnectNow` → ready → 写） | **可能一次都不写**（`wake_not_eligible` 时直到手动重连） | 会（屏幕唤醒后主动补一次） |
| 写之前的真空 | 0.5 秒级（同样走 500ms 重试） | 有写入时 0.6–1.4 秒；没写入时无限期 | 最好约 0.5 秒，一般 0.6–1.0 秒 |

结论：本 PR 把「无限期缺失」拉回「1 秒级」，但**不能把真空压到 1.9.x 以下**。下限由 IOHID service 的枚举时刻决定（日志实测 0.3–0.6 秒），任何代码都无法在服务出现前写入；要再短只能改成「F5 按下时映射未就绪就注入 Fn」的软件兜底。

后续取证：需要报障那台 Mac 的 `runtime.log`，或在该机上复现后重新发送诊断；重点看按下前最后一次 `VOICE FN MAPPING`、是否出现 `wake_not_eligible`、`HID START rejected`。另外确认语音工具「长按模式」仍然绑定 `fn`——用户重新录制过快捷键，若保存成 `f5`，映射生效时反而永远收不到。

## 代码事实

1. RC001 / RC003 的语音键在 HID 上报 F5（usage page 7、usage `0x3E`）。`RemoteVoiceFunctionMappingPolicy.remoteVoiceKey` 把它映射为 Apple Fn（`0xFF000003`），由 `RemoteVoiceFunctionMapper.apply()` 通过服务的 `UserKeyMapping` 写入。
2. 这条映射只在 `BridgeAppModel.applyHIDSettings()` → `applyVoiceFunctionMapping()` 里写。
3. `applyHIDSettings()` 由 `bluetoothBridge(_:didChange:)` 在桥从非 ready 进入 ready 时触发；`shouldReapplyHIDSettings` 对 ready → ready 返回 `false`。
4. 唤醒路径 `handleSystemAudioLifecycle` 只恢复虚拟音频和蓝牙语音链路，不写 HID 映射。
5. 2.0 起唤醒重连受 `RemoteWakeRecoveryPolicy.shouldAttempt(wasReadyBeforeSuspension:)` 约束。睡前不满足就绪条件时记录 `BLE RECOVERY phase=skipped trigger=system_wake reason=wake_not_eligible`，不产生 ready 跃迁。
6. HID 设备重新附着时，`HIDRemoteMonitor.prepareNativeKeyMapping()` 调用的 `prepareNativeKeys` 只接到 `remoteNativeKeyMapper.prepare()`，只中和方向键、OK、音量等普通键，不包含语音键映射。
7. 对照 `v1.9.21`：每次唤醒无条件执行 `recoverAfterSystemWake() → reconnectNow()`，必然经过一次 ready 跃迁并重写映射；`RemoteNativeKeyMapper.swift` 首次出现在 `v2.0.0`。

所以「1.9.21 正常、2.0.12 出现」有明确的版本差异，不需要假设用户改过配置。唤醒后普通键可用、唯独语音键变成 F5，正是第 6 条的签名：普通键在中和设备附着时补上了，语音键没有。

## 根因

唤醒不会直接写回语音键映射：写入只挂在蓝牙 ready 跃迁上，而 2.0 起唤醒重连又可能因为不满足资格条件被整段跳过。只要这次唤醒没有产生「非 ready → ready」跃迁，HID 服务重建之后就没有任何路径再写 `F5 → Fn`，语音键会保持原始 F5，直到手动重连或重启 App。

这是本条登记并修复的代码缺口。Sentry 上另一台 macOS 27 机器的 21 次 `voice_key_press_failed` 属于独立故障面（软件按键没有提交成功），与本条无关，也不由此修复覆盖；本条的现场定论仍以 `runtime.log` 为准。

## 与已有记录的关系

| 记录 | 已覆盖的缺口 | 与本条的区别 |
| --- | --- | --- |
| [2026-08-25 休眠唤醒后蓝牙失效](./2026-08-25-sleep-wake-and-voice-failure.md) | 唤醒后 `matched=0` 时按 0.5/1/2/4/8 秒重试 `applyHIDSettings()` | 仍然依赖 ready 跃迁；唤醒完全没有跃迁时不会触发 |
| [2026-11-13 断连后映射没有写回](./2026-11-13-voice-key-reconnect-mapping-not-reapplied.md) | 设备匹配后校验失败的重试接线 | 修的是「写入失败不重试」，不覆盖「根本没有写入」 |
| [2026-11-23 唤醒后自动重连暂停](./2026-11-23-fn-voice-recovery-paused.md) | 唤醒与语音键意图不再消耗自动失败预算 | 修的是恢复预算，不改变「唤醒不写 HID 映射」的结构 |
| [2026-11-23 校验失败后整场不接管](./2026-11-23-native-mapping-verify-failure-no-retry.md) | 服务存在但回读不一致时的有限重试 | 同上，属于写入后的失败路径 |

上述四份记录都没有覆盖「唤醒后没有任何一次 ready 跃迁」这一条。

## 最小修复

- 新增 `VoiceFunctionMappingWakeRecoveryPolicy`：以 `screenDidWake`（用户真正回到机器前）为触发，`systemDidWake` 只在屏幕已经点亮时补一次；App 已启动且自定义映射开启才排程；0.5 / 2 / 5 / 10 秒四次有界尝试，不持续轮询。现场日志显示暗唤醒是屏幕唤醒的 40 倍，不能按系统唤醒排程。
- 四次尝试**全部执行**，不因某一次写入成功提前停止：唤醒初期可能先枚举到睡眠前的旧服务，写入成功后系统才重建出真正在用的服务，提前停止会漏掉后者。
- `handleSystemAudioLifecycle` 在 `changed` 早退**之前**接线，保证没有观察到配对睡眠事件的唤醒也会补写；`event.isSuspending` 时取消，App 停止时取消。
- 语音进行中（`isStreaming`、`bluetoothVoiceActive`、闩锁按住任一成立）跳过整条补写链：改写 `UserKeyMapping` 可能打断已经按住的 Fn，这一次按下也来不及补救。
- 补写只调用 `voiceFunctionMapper.apply(...)`，不重建 HID 监视、不重启 Siri Remote / Chromecast，避免唤醒期间增加 `HID START` 重复注册的风险；模式判定与 `applyHIDSettings` 一致（Fn 点按模式与非 Fn 模式都中和物理键）。
- 新增诊断：`VOICE FN MAPPING wake_recovery phase=scheduled|applied|completed|cancelled`，`applied` 行带 `mode`、`matched`、`result`、`native_delivery=unknown`；`completed` 行带 `attempts` 与 `last_result`。
- 不修改 `RemoteWakeRecoveryPolicy` 的唤醒重连语义、`HIDMappingRecoveryPolicy` 的既有预算，以及语音键按下/释放时序。

## 验证

自动化（`SAYALL_PRIVATE_PLATFORM_MODE=public`，公开模式）：

- `swift test --disable-keychain --disable-sandbox --filter 'BluetoothLifecycleTests'`：53 项 / 1 套件通过。
- 新增 `userVisibleWakeReappliesVoiceKeyMappingWithoutABluetoothTransition`：锁定唤醒排程门槛（`screenDidWake`，或屏幕已点亮的 `systemDidWake`；＋已启动＋自定义映射开启）、暗唤醒不排程、四次退避序列与越界收敛。
- 新增 `systemWakeVoiceMappingReapplyIsWiredIntoTheLifecycle`：锁定策略接到 `BridgeAppModel` 生命周期、排程、App 停止取消，以及语音进行中跳过（`reason=voice_active`）的接线。
- 全量公开测试：1768 项 / 128 套件通过。
- 本机未复现原故障，不能表述为已修复现场问题。

## 流程复盘（2026-11-30）

### 为什么会漏

1. **两条各自正确的策略组合出缺口**：映射只在 ready 跃迁时写（`shouldReapplyHIDSettings` 在 1.9.21 就有）；2.0.6 给唤醒加了自动恢复预算，2.0.10 换成「睡前 Ready 才允许一次唤醒恢复」的资格门槛。唤醒不产生跃迁时，没有任何路径重写 `F5 → Fn`。
2. **手工用例把两个分支写成「或」**：`Testing/VoiceKeyModes.md` 的 2B 自 2026-08-28 起就覆盖「遥控器久置断开，或让 Mac 休眠唤醒」。2.0.10 之后这是两条不同路径：睡前已断开会 `wake_not_eligible`，睡前 Ready 会正常重连。只跑后者一定通过。
3. **失败判定只覆盖旧形态**：2B 原来只要求「`matched=0` 后出现有限次 `HID MAPPING RECOVERY`」，没有覆盖「整场完全没有 `VOICE FN MAPPING` 行」这种缺失型失败，照旧清单复查会判通过。
4. **改动唤醒逻辑的 PR 在硬件验收未完成时合入**：PR #1193 正文明确写「真实硬件、系统权限、音频或第三方 App 验收：未完成」，验收清单是「7 次睡眠后语音能用」，没有把「映射是否被重写」列为观察项。
5. **自动化只到层、不到组合**：`RemoteWakeRecoveryPolicy`（跳过逻辑）、`shouldReapplyHIDSettings`（ready→ready 不重挂）、`RemoteVoiceFunctionMapper`（写入）各有测试，但没有一条断言「唤醒被跳过时映射仍必须生效」。
6. **诊断只有缺失型信号**：`native_delivery` 始终是 `unknown`，日志无法正向证明 Fn 送达，人工复查最容易漏掉「少了一行」。

结论：核心功能出问题不是因为没有用例，而是因为**跨层不变量没有归属**——睡眠/唤醒归蓝牙，映射归 HID 层，两边各自正确，组合错误无人负责，也没有门禁强制在合并前跑那条硬件矩阵。

### 本 PR 同步的改动

- `Testing/VoiceKeyModes.md`：把 2B 拆成 2B-1（睡前已断开）与 2B-2（睡前 Ready），并补充「`wake_not_eligible` 后整场没有任何 `VOICE FN MAPPING` 行」判失败。
- 自动化：新增唤醒补写的策略与接线测试（见验证节），把「唤醒必须触发一次映射重写」变成可回归的断言。

### 仍待落地（不在本 PR）

- 触碰唤醒或 HID 映射的 PR，硬件矩阵未完成时只能保持 Draft；需要改 `BRANCH_MANAGEMENT.md`，属于独立治理变更。
- 发布前核心路径冒烟固定包含「睡眠唤醒后第一次语音」。

## 诊断信息与现场取证

### 已用过的公开数据源

- Sentry Logs：`sentry log list sayall/sayall-mac-prod --period 14d --limit 1000 --json`，再按 `app_version` / `app_build` / `os_major` 过滤。本次只有 `2.0.12 (471)` 两批，明细见上文。
- 公开事件流不含权限状态、`HID PERMISSIONS` 和 `UserKeyMapping` 结果，不能替代 `runtime.log`；`voice session started/accepted` 也不能当作「语音工具收到了 Fn」。

### 需要从反馈机取得的日志

文件：`~/Library/Logs/RemoteMic/runtime.log`。

| 关键字 | 说明 | 判定方向 |
| --- | --- | --- |
| `SYSTEM AUDIO event=system_did_wake` | 唤醒入口 | 之后应有 `BLE RECOVERY` 或 `VOICE FN MAPPING wake_recovery` |
| `BLE RECOVERY ... trigger=system_wake` | 唤醒重连 | `skipped ... reason=wake_not_eligible` 表示没有 ready 跃迁 |
| `VOICE FN MAPPING applied=... matched=... voice_readback=...` | `F5 → Fn` 写入 | `matched=0` 是没枚举到服务；`applied=false` 是写入失败 |
| `HID NATIVE MAPPING phase=prepare result=...` | 普通键中和 | `failed reason=mapping_not_verified` 会连带让 HID monitor 拒绝接管 |
| `HID START rejected power_suppressed=false` | 监视器未启动 | 与上一条同时出现时，普通键也不会被处理 |
| `HID PERMISSIONS input=... accessibility=...` | 权限快照 | `accessibility=false` 时软件语音键注入必然失败 |
| `VOICE KEY start_rejected reason=...` | 软件按键被拒 | 区分「没写映射」与「写了但注入失败」 |
| `VOICE KEY fn_submit ... reason=accessibility_denied` | Fn 注入被拒 | 直接指向辅助功能授权 |

### 修复后的验收口径

1. 睡眠 → 唤醒 → 不点「立即重新连接」→ 第一次长按语音键。
2. 日志应出现 `VOICE FN MAPPING wake_recovery phase=scheduled`、`phase=applied ... matched>=1`，最后 `phase=completed attempts=4`。
3. 只有 `matched>=1` 不能证明系统收到了 Fn，仍须语音工具实际出字。
4. 如果看到 `phase=cancelled reason=voice_active`，说明唤醒后立刻按了键，属于预期跳过，需要换一次唤醒重测。

## 未覆盖

- 未取得 2.0.12 反馈机的 `runtime.log`，无法区分「唤醒没有触发写入」与「写入后回读失败」。本条修的是前者；后者由 2026-11-23 的校验失败重试覆盖，两者可以同时存在。
- 未在真实 RC003 上执行「睡眠 → 唤醒 → 不点立即重新连接 → 第一次长按语音键」。验收时应确认日志出现 `VOICE FN MAPPING wake_recovery phase=completed`、`matched=1`，且语音工具能出字。
- 自动化只能证明策略与接线，不能证明 CoreBluetooth 唤醒时序、IOHIDSystem 服务重建或第三方工具收到 Fn。
