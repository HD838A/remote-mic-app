# 唤醒后第一次按语音键只重连，不启动语音（Intel 与 Apple Silicon 均复现）

- 时间：2026-12-06
- 状态：候选修复与自动化完成；等待 Intel、Apple Silicon 真实 RC001 / RC003 睡眠唤醒与第三方语音工具验收
- 影响范围：macOS；SayAll 2.0.18（build 509）；小米 RC001 / RC003；语音键 Fn 模式与其它长按模式；系统睡眠唤醒或久置断开后的第一次语音
- 功能点：BLE 语音链路唤醒恢复、自动失败预算、语音键意图、ATVV 会话启动时序
- 简单描述：Mac 睡眠或久置后，遥控器的 BLE 语音桥断开。唤醒后第一次按语音键时，这次按键只用于重连，不产生语音；从第二次按键起语音正常。
- 原始记录：issue [#1311](https://github.com/HD838A/remote-mic-app/issues/1311)；Apple Silicon 发布版 2.0.18 (509) 解密日志；Intel 反馈见 [2026-12-04 唤醒映射记录](./2026-12-04-voice-key-mapping-write-order.source.md) 的真机复验节。

## 错误证据

### Apple Silicon：2.0.18 (509) 日志（UTC）

```text
12:11:18 HID VOICE_USAGE source_kind=f5 edge=down
12:11:18 VOICE KEY reconnect_requested reason=voice_link_down source=hid_voice_usage
12:11:18 BLE RECOVERY_WINDOW operation_id=... phase=started result=recovering manual=false
12:11:2x PUBLIC_EVENT ... component=remote action=connection phase=failed result=failed reason=bridge_failed
12:11:2x BLE RECOVERY_WINDOW ... phase=completed result=paused attempts=1
12:11:25 BLE RECOVERY phase=skipped trigger=automatic reason=budget_paused source=bridge_start
12:11:25 SETTINGS REMOTE_PROFILE_PAIR ... model=rc001 reason=identity_mismatch group_count=2
12:19:28 VOICE KEY reconnect_requested reason=voice_link_down source=hid_voice_usage
12:19:29 ATVV STREAM accepted trace=36 model=rc001  duration_ms=49  samples=0  route=none
12:20:02 ATVV STREAM accepted trace=37 model=rc001  duration_ms=2175  samples=32160  route=virtual_audio
12:20:07 ATVV STREAM accepted trace=38 model=rc001  duration_ms=2204  samples=31920  route=virtual_audio
```

证据结论：

1. 第一次按下时语音链路已经断开；按下只触发 `voice_link_down` 重连。
2. 这次重连以 `bridge_failed` 结束，恢复窗口在 `attempts=1` 后进入 `paused`。
3. 恢复暂停后，普通自动恢复被 `budget_paused` 拒绝；不会有人替用户把链路重新拉起来。
4. 第二次按下才建立可用链路；`trace=36` 只有 49 ms、0 样本，说明第一次可观察的会话没有拿到音频。
5. 后续 `trace=37/38` 有完整样本并送达虚拟音频设备，说明 ATVV、虚拟麦克风和第三方文字链路本身正常。

### Intel：2026-12-05 同一形态

用户反馈，按原意整理：

- 打开 App 后语音键可用。
- 休眠约 10 分钟后唤醒，第一次按语音键会启动连接。
- 第二次按下开始，语音输入正常。

该机没有对应 `runtime.log`。因此当前只能确认 Intel 与 Apple Silicon 的用户现象一致，不能把日志时间顺序外推到 Intel 的具体握手阶段。

### 容易误判的排除项

- 不是 `F5 → Fn` 映射回读失败：同一机器的后续语音流完整送达，映射自愈与回读已有独立记录 `Bugs/2026-11-30-voice-key-stays-f5-after-system-wake.md`。
- 不是 ATVV 音频丢帧：`trace=37/38` 的样本数接近实时；问题发生在会话启动之前。
- 不是权限：按下边沿和后续语音都到达了应用层。
- 不是第三方工具私有状态：日志没有第三方 App 的输入或文字内容，`target_response` 仍是 `unknown`。

## 原因

### 1. 唤醒恢复被「睡前是否 Ready」和失败锁存挡住

`XiaomiBluetoothBridge.reconnectNow(trigger: .systemWake)` 的准入是：

```text
RemoteWakeRecoveryPolicy.shouldAttempt(
    wasReadyBeforeSuspension,
    wakeAttemptConsumed,
    wakeRecoveryFailed
)
```

它要求睡前 Ready，并且本次唤醒没有尝试过、没有失败过。以下任一情况都会让唤醒恢复直接跳过：

- 睡前遥控器已经因久置或上一次失败断开，`wasReadyBeforeSuspension=false`；
- 睡眠期间维护性暗唤醒先尝试过一次，握手失败后 `wakeRecoveryFailed=true`；
- 自动失败预算已经暂停，后续 `bridge.start(manual: false)` 走 `.automatic`，被 `budget_paused` 拒绝。

这不是新的连接失败，而是「用户已经回到机器前，但没有任何路径再尝试」。

### 2. 第一次语音键按下被重连路径消费，且不会补发会话

`BridgeAppModel.handleHIDVoiceUsageDown` 在链路未就绪时只做一件事：

```text
VOICE KEY reconnect_requested reason=voice_link_down
bridge.reconnectNow(trigger: .voiceKey)
```

按键本身不被消费，但也没有任何状态记录它。语义上这次按下是「请连接」，而不是「请开始语音」。重连需要时间；用户松键后，这次按下就结束了。下一次按下才会由遥控器重新发起 ATVV 流。

### 3. 语音键兜底路径只有一次握手，失败即暂停

`RemoteConnectionRecovery.claimAttempt` 对 `.systemWake` / `.voiceKey` 只允许 1 次握手。第一次握手因为遥控器尚未恢复广播、链路刚重建或瞬时失败时，恢复窗口直接进入 `.paused`。此时：

- 自动恢复不会在后台继续；
- 普通按键只唤醒 HID，不会重建 BLE 语音桥；
- 只有下一次语音键、手动重连或真实设备观察才能解除。

### 4. 根因归属

根因在 BLE 语音链路的恢复时序，不在 HID 映射写入顺序，也不在 ATVV 音频编码。修复必须让「用户在场」的唤醒先恢复链路，并让辅助恢复在第一次握手失败后仍有一次有界机会。

### 根因验证

旧策略的真值表可以直接复现「唤醒不恢复」：

| wasReadyBeforeSuspension | wakeAttemptConsumed | wakeRecoveryFailed | 旧结果 |
| --- | --- | --- | --- |
| true | false | false | 允许一次 |
| true | false | true | 跳过 |
| false | false | false | **跳过** |
| false | false | true | 跳过 |

日志里的第一次按下发生在 `wakeRecoveryFailed=true` 或 `wasReadyBeforeSuspension=false` 的区间，因此系统唤醒路径不会启动握手；按下只能落到 `.voiceKey` 路径。`.voiceKey` 在旧预算里只有一次握手，失败即暂停，与 `attempts=1 result=paused` 一致。

修复后的策略用例锁定：

- 用户在场屏幕唤醒在 `wasReadyBeforeSuspension=false`、`wakeRecoveryFailed=true` 时仍允许一次恢复；
- 维护性暗唤醒仍然不允许；
- 辅助恢复第一次握手失败后返回 2 秒重试，第二次失败后进入 `paused`。

## 三个修复方向

### 方向 1：按键排队

链路断开时记录语音键按下；链路就绪后自动为这次按键启动会话。

- 优点：直接覆盖「按下时链路未就绪」的窗口。
- 未采用：语音键按下只是意图，音频必须由遥控器 ATVV 流提供。用户松键后，重连成功也无法补出已经结束的麦克风音频。用主机 `MIC_OPEN` 强行补一个会话会在用户没有按住时打开麦克风，违反「松键尽快结束」和最小权限边界。
- 保留边界：如果用户一直按住，遥控器在链路恢复后仍会发 `STREAM_START`；这条路径不需要应用层伪造会话。

### 方向 2：用户在场唤醒恢复（本次采用）

屏幕唤醒（含显示已点亮的系统唤醒）代表用户回到机器前。选中遥控器语音链路未就绪时，在第一次按键之前启动一轮免预算恢复。

- 不依赖睡前 Ready，也不依赖自动失败预算；
- 不打断已经就绪的链路或正在进行的语音；
- 维护性暗唤醒不触发；
- 与 2026-11-30 的 `VOICE FN MAPPING wake_recovery` 同一用户在场语义。

### 方向 3：失败后有界重试（本次采用）

辅助恢复（系统唤醒、屏幕唤醒、语音键）在第一次握手失败后允许一次 2 秒重试，然后把明确终态写入恢复窗口。

- 只放宽辅助恢复，不改变自动恢复的三次/60 秒和十分钟六次失败预算；
- 第二次仍失败时进入 `paused`，连接页和菜单栏继续显示「自动连接已暂停」，日志记录 `attempts=2`；
- 不形成后台无限重试。

## 最小修复

- `RemoteConnectionRecoveryTrigger` 新增 `.screenWake`，不消耗自动失败预算。
- `BluetoothWakeRecoveryPolicy.shouldRecoverSelectedVoiceLinkAfterUserWake`：仅在 App 已启动、显示已点亮、选中小米蓝牙档案未连接、没有活跃语音或测试音时触发。
- `BridgeAppModel.handleSystemAudioLifecycle` 在 `systemDidWake` / `screenDidWake` 后优先尝试用户在场恢复；选中档案没有桥时按 `.screenWake` 创建并启动，已有桥时按 `.screenWake` 启动。未观察到配对睡眠事件（`changed=false`）但系统未挂起时也执行，避免漏掉启动阶段的唤醒通知。亮屏时若会话仍挂起，记住这次唤醒，在最后一个挂起原因解除时消费一次，避免“屏幕先亮、会话后恢复”漏掉唤醒。系统唤醒原有的全桥恢复保留，已进入用户在场恢复的选中桥不会重复检查。
- `XiaomiBluetoothBridge`：
  - `.screenWake` 清除暗唤醒失败锁存，允许睡前未 Ready 的桥恢复；
  - 10 秒冷却折叠成对的 `systemDidWake` / `screenDidWake` 通知；
  - 已 Ready 的链路直接跳过，不重建；
  - `.screenWake` 仍只允许一轮辅助按恢复，重试次数由恢复预算约束；
  - 通用挂起恢复 `resumeConnectionCycleIfNeeded` 遇到已启动的辅助恢复时不再取消并重启该轮次，避免提前消耗第二次握手；
  - 系统挂起取消已排队的重连任务时记录 `recoveryInterruptedBySuspension`，恢复后重新调度，避免“恢复仍是 active、但没有握手在执行”；
  - 若被睡眠取消的握手已经用尽本轮预算（例如第二次握手刚开始），恢复时把旧轮次收束为 `paused`，随后本次用户在场唤醒启动一轮新的有界恢复，attempt 从 1 重新开始；不能让亮屏加入一个已无剩余尝试的旧轮次；
  - `BLE RECOVERY_RETRY` 记录的是下一次尝试编号，首次失败输出 `attempt=2`。
- `RemoteConnectionRecovery`：辅助恢复允许 2 次握手，第二次延迟 2 秒；第二次仍失败则 `paused`。
- 新增日志：`SYSTEM AUDIO user_wake_voice_link recovery requested|skipped`、`BLE RECOVERY phase=requested ... recovery_trigger=screen_wake`、`BLE RECOVERY_RETRY trigger=... attempt=2`。
- 不修改：HID 映射写入顺序与回读、ATVV 音频格式、语音键手势、首字/尾字排空策略、第三方 App 集成边界。

## 验证

自动化（`SAYALL_PRIVATE_PLATFORM_MODE=public`）：

- `swift test --disable-keychain --disable-sandbox --filter 'RemoteConnectionRecoveryTests|BluetoothLifecycleTests'`：76 项 / 2 套件通过。
- 新增策略用例：用户在场唤醒资格（屏幕唤醒、屏幕已点亮的系统唤醒、暗唤醒排除、已连接/活跃语音/无目标排除）；屏幕唤醒绕过暂停预算；辅助恢复两次握手与 2 秒重试；第二次失败进入 `paused`；睡眠取消排队重试后恢复必须重新调度；被睡眠取消的第二次握手已用尽预算时，旧轮次收束为 `paused` 且新的用户在场唤醒以 attempt 1 重新开始。
- 新增接线用例：`BridgeAppModel` 调用用户在场恢复、亮屏与会话恢复分先后时保留并消费这次唤醒、`XiaomiBluetoothBridge` 接受 `.screenWake`、挂起中断后重调度的日志、预算耗尽时收束旧轮次的日志、重试日志记录下一次尝试编号。
- 全量公开测试：1814 项 / 132 套件通过。

待真机：

- Intel 与 Apple Silicon 各一台，RC001 / RC003；休眠 10 分钟唤醒后不点「立即重新连接」，第一次长按语音键即产生文字。
- 第一次握手失败时出现 `BLE RECOVERY_RETRY trigger=screen_wake attempt=2`，第二次成功。
- 在重试等待期间睡眠，唤醒后出现 `BLE RECOVERY phase=resumed result=scheduled reason=suspension_interrupted` 并继续握手。
- 在第二次握手刚开始时睡眠，唤醒后旧轮次应出现 `result=exhausted reason=suspension_interrupted`，随后本次亮屏启动新的 `recovery_trigger=screen_wake` 轮次，attempt 从 1 重新开始；第一次语音直接可用。
- 制造“会话离开 → 熄屏 → 亮屏 → 会话恢复”，亮屏出现 `recovery deferred`，会话恢复出现 `deferred_consumed=true`，第一次语音直接可用。
- 两次都失败时显示「自动连接已暂停」和 `attempts=2`，不静默。
- 不改变普通按键、映射写入顺序、极速按下/释放、连续语音和异常中断恢复。

## 验证边界

- 自动化使用虚拟时间和源码接线断言，不能证明 CoreBluetooth 的真实唤醒顺序、遥控器广播时机或系统 HID 服务重建。
- 没有取得 Intel 故障机的 `runtime.log`；Intel 结论来自用户现象和同形态 Apple Silicon 日志。
- 没有进行第三方语音工具的文字上屏验收；`ATVV STREAM accepted` 和样本入队都不能替代最终文字。
- 本修复不保证用户在恢复窗口内极速按下并立即松开时产生语音；该时间窗受遥控器重新广播和握手耗时限制。方向 1 不在本 PR 实现，原因见上。

## 与已有记录的关系

| 记录 | 已覆盖的缺口 | 与本条的区别 |
| --- | --- | --- |
| [2026-11-23 唤醒后自动重连暂停](./2026-11-23-fn-voice-recovery-paused.md) | 暂停后允许系统唤醒/语音键一轮免预算恢复 | 仍要求睡前 Ready 或语音键意图；不能覆盖屏幕唤醒时桥已离线 |
| [2026-11-30 唤醒后语音键保持 F5](./2026-11-30-voice-key-stays-f5-after-system-wake.md) | 唤醒后补写 `F5 → Fn` 映射 | 修 HID 映射，不修 BLE 语音桥恢复 |
| [2026-12-04 映射写入顺序](./2026-12-04-voice-key-mapping-write-order.source.md) | 唤醒后映射写入顺序与回读 | 同批 Intel/Apple Silicon 复验第一次暴露本条现象，但没有修恢复时序 |
| [2026-08-25 休眠唤醒后蓝牙失效](./2026-08-25-sleep-wake-and-doubao-voice-failure.md) | 唤醒后 `matched=0` 时的有限重试 | 依赖 ready 跃迁写 HID 映射，不覆盖 BLE 恢复预算 |
