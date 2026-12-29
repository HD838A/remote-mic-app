# 运行中音频输出选择被清空后语音异常且无法自愈

- 时间：2026-12-29
- 状态：调查完成，根因已定位；本记录不含代码改动，修复待单独开发与验证
- 影响范围：macOS 公开版 2.0.22（Build 561）现场；最新 `origin/main`（2.1.6 Build 712，`9a0def16`）仍存在。所有依赖共享虚拟音频输出的语音来源（小米蓝牙、苹果遥控器、Chromecast、手机/Web 远程、Mac 麦克风）都会受影响
- 功能点：连接页“音频输出”选择、运行期音频输出重绑与恢复、遥控器卡片语音状态
- 简单描述：运行中 `selectedAudioDeviceUID` 被写成空值后，所有语音会话以 `audio_output_unavailable` 失败，卡片持续“语音异常”；历史选择只在下一次启动恢复，运行中无自愈，空选择时“恢复语音”入口也不显示
- 原始记录：用户反馈与两份加密会话日志（`sayall.app-2026-12-29-session-CF2032EE.rmlog`、`sayall.app-2026-12-29-session-E14D107B.rmlog`），按内部受控流程解密，未复制语音内容、设备 UID 或用户身份；用户提供的现场截图只作外部证据，图片字节未入库

## 现场与证据

用户反馈：通过扩展坞连接显示器，合上 MacBook 后语音不能使用，揭开后恢复；小米蓝牙遥控器 2 与 2 Pro 两台同时显示“语音异常”。日志覆盖本地时间（UTC+8）2026-12-29 13:54:37–14:47:19（UTC 05:54:37Z–06:47:19Z），跨两次进程会话。

### 会话 1（13:54:37–14:06:59，正常到故障）

- 13:54:43–13:57:27：连续 27 次语音会话 `route=virtual_audio`、`enqueue_failures=0`；最后一次 trace=27 路由 37,920 个样本。
- 13:57:39.738（`05:57:39.738Z`）出现 `AUDIO REBIND begin reason=settings_change`，随后：

```text
AUDIO CONFIGURE skipped reason=no_selected_device ... selected={name=MiRemoteV 2ch id=98} ...
AUDIO CONFIGURE operation_id=3 phase=completed result=failed reason=configure_failed status_key=audio.output.none_selected
AUDIO REBIND finished reason=settings_change success=false status=audio.output.none_selected ready=false selected_available=false ... selected={none}
REMOTE CARD_READINESS ... state=voice_failed voice=failed voice_reason=audio_selection_empty audio_ready=false audio_selected=false
```

- 13:57:40–14:05:51：两台遥控器（rc003 与 rc001 交替）共 17 次语音会话全部失败：

```text
ATVV STREAM phase=failed result=failed reason=audio_output_unavailable completion=forced
ATVV STREAM summary ... route=none ... audio_ready=false ... samples=0
PUBLIC_EVENT ... component=voice ... phase=failed result=failed reason=no_samples ... audio_device_kind=not_configured
```

  同一时段卡片 `voice_reason=audio_selection_empty` 记录 11 次；两台遥控器同时异常与现场截图一致。
- 该时段没有任何 `AUDIO DEVICES refresh`、`AUDIO RECOVERY` 或硬件变化事件；启动设备列表始终包含虚拟输出，排除“设备消失”或 CoreAudio 枚举失败。

### 会话 2（14:07:01–14:47:19，重启后恢复）

- 启动即记录 `AUDIO SELECTION RECOVERY phase=candidate source=remembered_selection` 与 `phase=completed result=restored source=remembered_selection`，证明重启前持久化的当前选择为空，靠历史 `lastKnownAudioDeviceUID` 恢复。
- 重启后 0 次失败语音会话；14:07:06–14:08:02 连续 11 次语音成功。
- 14:08:22–14:08:24 出现 3 次 `AUDIO DEVICES refresh`（连接页“刷新设备”按钮）。
- 14:26:53 `SYSTEM AUDIO event=screen_did_sleep ... suspended=true reasons=screen_sleeping`，14:28:51 `screen_did_wake`，258 ms 内 `AUDIO READY`、`AUDIO REBIND finished ... success=true`，14:28:58 起语音继续成功（trace 12–17）。屏幕睡眠/唤醒路径本身正常恢复。

### 触发点

- `settings_change` 在公开宿主的运行期只有一个来源：连接页“音频输出”下拉框（`SettingsView.swift:2104-2113`）的 binding setter 先写 `settings.selectedAudioDeviceUID = value`，再调用 `applyAudioSettings()`（默认 `reason="settings_change"`）。日志能确定写入值为 `""`，即下拉框第一项“已停用”的 tag。
- 用户归因的“合盖”在该时刻没有日志支撑：13:57:39 前后无屏幕睡眠、系统挂起或 CoreAudio 设备/默认输出变化事件；会话 2 的屏幕睡眠→唤醒也验证了正常恢复。
- 日志无法区分这次空值写入是用户点选，还是窗口跨显示器/布局变化时 SwiftUI `Picker` 把空 tag 回写；后者属于待修复时补日志或复现确认的假设，置信度中。

## 根因

1. **空选择没有运行期自愈**：从 `lastKnownAudioDeviceUID` 恢复只在启动 `startAudioSubsystem()` 执行（`BridgeAppModel.swift:3948`）；运行期 `scheduleAudioRecovery` 遇到空选择直接记录 `AUDIO RECOVERY ignored ... no_selected_device` 并返回（`4590`），`resumeVirtualAudioOutputIfNeeded` 同样跳过（`12701`）。`ensureVirtualAudioOutputReady` 与语音启动只能拿空 UID 调 `configureAsync`，必然得到 `no_selected_device`。
2. **空选择被判为语音不可用**：`BridgeAppModel.swift:10905-10907` 把空选择映射为 `voice=failed`、`voice_reason=audio_selection_empty`，所有卡片显示“语音异常”。
3. **空选择时恢复入口被隐藏**：`RemoteVoiceRecoveryPolicy.shouldOfferAudioRecovery` 要求 `!selectedAudioDeviceUID.isEmpty`（`RemoteDeviceCard.swift:138`）；即使调用 `recoverRemoteVoiceAudio()`，也只会再次用空 UID 配置。
4. **全局单一选择放大影响**：所有遥控器共享同一个音频输出选择，因此同一时刻两台遥控器都异常；重连或切换遥控器不会修复，只能手动重选输出设备或重启。
5. **附带界面矛盾**：连接页底部状态行只在 `isStreaming` 时切换文案（`SettingsView.swift:1874-1878`），非流式时始终显示“语音已就绪，按住麦克风键即可说话”，与卡片“语音异常”同屏矛盾；2.0.22 与最新 main 一致。

## 最新代码核对

- `origin/main` = `9a0def16d13ca5c9b5a14a614851da161927ec72`（2026-12-29 18:00 +0800，2.1.6 Build 712）：上述 1–5 均未修复；2026-09-12 的前序修复仍只覆盖启动时的历史选择恢复。
- 已扫描全部 Open PR 标题与标签：未发现本问题的重复修复。#1017 是空闲释放后的后台恢复门禁，#1453 是 Chromecast 的 CoreAudio 状态闭环，#1450 是设置 UI 进程拆分，均不涉及空输出选择自愈或 Picker 回写保护。

## 最小修复方向（本记录未实施）

修复约束：`不输出语音` 是有效用户选择，`Testing/MacIdleSleepAudioRelease.md`（用例六）和 `Testing/BluetoothDisconnectAudioRelease.md`（用例 4）要求休眠唤醒、断连重连后不得自动把空选择改回旧设备。因此最小修复不在语音启动、硬件变化、唤醒等自动路径恢复空选择，只修正“状态表达 + 用户主动恢复”。

1. **空选择时提供恢复入口**：`RemoteVoiceRecoveryPolicy.shouldOfferAudioRecovery` 不再用 `!selectedAudioDeviceUID.isEmpty` 一刀切；空选择时由 `VirtualAudioSelectionRecoveryPolicy.resolve(selectedUID: "", rememberedUID: settings.lastKnownAudioDeviceUID, availableDevices: audioDevices, hasHistoricalConfiguration: settings.hasHistoricalAudioConfiguration)` 得到非空 UID 才视为可恢复。有历史可恢复设备时卡片显示“恢复语音”；无可恢复候选时不显示，保持现有测试语义。非空选择的失败场景判定不变。
2. **用户点击时先恢复选择再配置**：`BridgeAppModel.recoverRemoteVoiceAudio()` 在 `selectedAudioDeviceUID.isEmpty` 时先按同一策略取回 UID；成功则写回 `settings.selectedAudioDeviceUID`，记录 `AUDIO SELECTION RECOVERY phase=completed result=restored source=... trigger=user_recovery kind=...`，再执行现有 `ensureVirtualAudioOutputReady`；取不回时记录 `not_restored` 后结束，不用空 UID 调用配置。该路径是运行期唯一写回空选择的入口，且必须由用户点击触发。
3. **状态表达不再误导**：连接页底部状态行在 `selectedAudioDeviceUID.isEmpty` 时不再显示“语音已就绪，按住麦克风键即可说话”，改为显示 `audio.output.disabled`（不输出语音）或当前 `audioStatus`；其余状态保持现状。
4. **诊断写入来源**：在音频输出 Picker 写入处记录 `AUDIO SELECTION phase=changed source=settings_picker cleared=<bool>`（不带 UID）。下次若再出现“合盖后变空”，日志可直接区分用户选择还是窗口跨显示器时系统回写；若证实是系统回写，再单独补写保护（例如显式禁用标记或更换控件写法），本次不预先猜测。

明确不做：不改 `AppSettings` 持久化格式；不在自动路径恢复空选择；不改 Picker 选项、顺序或布局；不处理 `selected_unavailable` 等其他语音失败类型；卡片“语音异常”详情文案的中英文调整列为可选后续，不阻塞本修复。

实现时验证：

- 单测：`RemoteDeviceCardStatusTests` 覆盖空选择且可恢复时显示入口、空选择且不可恢复时不显示、原有非空用例不变；`AudioSelectionRecoveryTests` 覆盖空选择恢复判定与用户触发恢复的写回/日志边界。
- 静态检查：`git diff --check`、`bash scripts/verify-repository-governance.sh`、`zsh scripts/check-repository-boundaries.sh`、`scripts/verify-localizations.sh`。
- UI：连接页状态行属于用户可见 UI 变更，实现后需补生产界面实际运行截图再转 Ready。
- 真机：在反馈场景的空选择状态下点击“恢复语音”应无需重启即恢复语音；回归“不输出语音”在睡眠唤醒、断连重连后仍不会自动恢复旧设备。

## 验证边界

- 本记录只完成日志调查和代码核对，未改业务代码、未构建、未跑测试，也未在反馈机复现“合盖触发空值写入”。
- 修复实现后至少需要：运行期空选择恢复与 Picker 回写保护的单测；语音启动、硬件变化、系统唤醒三条路径的恢复回归；双遥控器同屏状态检查；真实合盖/跨显示器切屏与重启恢复的真机复验。

## 相关文件

- `Sources/RemoteMic/SettingsView.swift`
- `Sources/RemoteMic/BridgeAppModel.swift`
- `Sources/RemoteMic/RemoteDeviceCard.swift`
- `Sources/RemoteMic/AppSettings.swift`
- `Bugs/2026-09-12-miremotev-selection-lost-on-startup.md`（启动时选择恢复的前序记录）
- `Testing/MiRemoteVAudioStaleRecovery.md`
