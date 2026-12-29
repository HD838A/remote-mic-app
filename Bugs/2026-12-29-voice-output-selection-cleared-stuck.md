# 运行中音频输出选择被清空后语音异常且无法自愈

- 时间：2026-12-29
- 状态：直接原因已确认，清空触发条件待复现；本记录不含代码改动，修复待单独开发与验证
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

- 13:57:40–14:05:51：共 17 次语音会话全部失败（RC003 14 次、RC001 3 次）：

```text
ATVV STREAM phase=failed result=failed reason=audio_output_unavailable completion=forced
ATVV STREAM summary ... route=none ... audio_ready=false ... samples=0
PUBLIC_EVENT ... component=voice ... phase=failed result=failed reason=no_samples ... audio_device_kind=not_configured
```

  全部 17 次路由和播放样本数为 0，但 trace 28、42（operation_id 28、52）各解码 240 个 PCM 样本，并在配置取消时各丢弃 240 个；摘要的 `samples=0` 与 `no_samples` 不能证明遥控器没有送来音频。
- 13:57:40–14:05:51 内卡片 `voice_reason=audio_selection_empty` 记录 9 条，整个首进程共 11 条；13:57:39.913 首次异常时仅 RC003 连接，14:01:30.602 两台才同时记录 `voice_failed`。
- 故障期没有 `AUDIO DEVICES refresh`，启动设备快照包含虚拟输出，但无法据此排除期间设备短暂变化。14:03:19.734 出现 `MAC MICROPHONE INPUT phase=switch_requested result=applied`；14:03:19.898 `seq=2264–2266` 共 3 条 `AUDIO RECOVERY ignored reason=hardware_change ... no_selected_device`（`default_input` 1 次、`devices` 2 次），均晚于 13:57:39 的首次空选择，说明应用收到硬件变化通知后因未选择设备跳过了恢复。

### 会话 2（14:07:01–14:47:19，重启后恢复）

- 启动即记录 `AUDIO SELECTION RECOVERY phase=candidate source=remembered_selection` 与 `phase=completed result=restored source=remembered_selection`，证明重启前持久化的当前选择为空，靠历史 `lastKnownAudioDeviceUID` 恢复。
- 重启后 0 次失败语音会话；14:07:06–14:08:02 连续 11 次语音成功（全部为 RC003）。
- 14:08:22–14:08:24 出现 3 次 `AUDIO DEVICES refresh`（连接页“刷新设备”按钮）。
- 14:26:53 `SYSTEM AUDIO event=screen_did_sleep ... suspended=true reasons=screen_sleeping`；14:28:51.781 `screen_did_wake`，到 14:28:52.050 的 `AUDIO READY` 为 269 ms，到 14:28:52.202 的重绑完成为 421 ms（原日志 `elapsed_ms=258` 只是配置内部耗时）；14:28:58 起语音继续成功（trace 12–17，全部为 RC003）。屏幕唤醒后恢复音频正常，但屏幕睡眠通知本身不能判定物理合盖或开盖。第二进程 17 次语音均观察到本地播放完成，未验证 RC001 恢复或第三方工具文字上屏。

### 触发点

- `settings_change` 在公开宿主的运行期只来自连接页“音频输出”下拉框的 binding setter（v2.0.22 `SettingsView.swift:2090-2100`，当前 main `2104-2113`）：先写 `settings.selectedAudioDeviceUID = value`，再调用 `applyAudioSettings()`（默认 `reason="settings_change"`）。日志只能证明写入经过同一 setter 且值为 `""`（下拉框“不输出语音”的 tag），不能证明是用户主动停用、合盖触发，还是窗口跨显示器/布局变化时 SwiftUI `Picker` 把空 tag 回写。
- 13:57:39 前后没有屏幕睡眠、系统挂起或 CoreAudio 默认输出变化事件；会话 2 的屏幕睡眠→唤醒也正常恢复。但屏幕睡眠通知本身无法直接判定物理合盖/开盖。
- 结论：直接原因是共享音频输出选择为空；清空触发条件仍待复现。现有证据不足以认定用户主动停用、合盖或 SwiftUI 跨屏回写。

## 直接原因与缺陷链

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
2. **用户点击时先配置候选设备，成功后再写回**：沿用启动恢复的成功判定。`recoverRemoteVoiceAudio()` 在 `selectedAudioDeviceUID.isEmpty` 时先用 `VirtualAudioSelectionRecoveryPolicy.resolve(...)` 取得候选 UID（先不改设置），用候选 UID 执行现有配置/`ensureVirtualAudioOutputReady` 流程；仅当配置成功且 `settings.selectedAudioDeviceUID` 仍为空（用户期间未改选）时写回 `settings.selectedAudioDeviceUID = uid`，并记录 `AUDIO SELECTION RECOVERY phase=completed result=restored source=... trigger=user_recovery kind=...`；取不到候选或配置失败时保留原空选择，记录 `not_restored` 与具体原因。该路径是运行期唯一写回空选择的入口，必须由用户点击触发。
3. **状态表达不再误导**：连接页底部状态行在 `selectedAudioDeviceUID.isEmpty` 时不再显示“语音已就绪，按住麦克风键即可说话”，改为显示 `audio.output.disabled`（不输出语音）或当前 `audioStatus`；其余状态保持现状。
4. **诊断记录可观测信息并区分来源未知**：在 Picker 写入处分别记录可观测的用户操作分类、变更前后是否为空、设备列表刷新与显示器变化时间（带稳定 `operation_id` 关联，不记录 UID）；`source=settings_picker` 只能证明经过同一 setter。缺少独立操作证据时把触发来源标为未知。真机对照三种场景：主动选择“不输出语音”、外接显示器合盖/开盖、跨屏移动窗口，确认后再决定是否需要回写保护。

明确不做：不改 `AppSettings` 持久化格式；不在自动路径恢复空选择；不改 Picker 选项、顺序或布局；不处理 `selected_unavailable` 等其他语音失败类型；卡片“语音异常”详情文案的中英文调整列为可选后续，不阻塞本修复。

实现时验证：

- 单测：`RemoteDeviceCardStatusTests` 覆盖空选择且可恢复时显示入口、空选择且不可恢复时不显示、原有非空用例不变；`AudioSelectionRecoveryTests` 覆盖空选择恢复判定、用户主动恢复成功/失败/期间改选时不写回的写回与日志边界。
- 静态检查：`git diff --check`、`bash scripts/verify-repository-governance.sh`、`zsh scripts/check-repository-boundaries.sh`、`scripts/verify-localizations.sh`。
- UI：连接页状态行属于用户可见 UI 变更，实现后需补生产界面实际运行截图再转 Ready。
- 真机：在反馈场景的空选择状态下点击“恢复语音”应无需重启即恢复语音；回归“不输出语音”在睡眠唤醒、断连重连后仍不会自动恢复旧设备；并对照主动停用、合盖/开盖、跨屏移动窗口三种场景确认清空触发条件。

## 验证边界

- 本记录只完成日志调查和代码核对，未改业务代码、未构建、未跑测试，也未在反馈机复现“合盖触发空值写入”。
- 修复实现后至少需要：空选择可恢复判定与用户主动恢复的自动化测试；连接页状态行修复及截图；三种清空场景的真机对照，以及“不输出语音”不被自动改回的回归。

## 相关文件

- `Sources/RemoteMic/SettingsView.swift`
- `Sources/RemoteMic/BridgeAppModel.swift`
- `Sources/RemoteMic/RemoteDeviceCard.swift`
- `Sources/RemoteMic/AppSettings.swift`
- `Bugs/2026-09-12-miremotev-selection-lost-on-startup.md`（启动时选择恢复的前序记录）
- `Testing/MiRemoteVAudioStaleRecovery.md`
