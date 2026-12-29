# 运行中音频输出选择被清空后语音异常且无法自愈

- 时间：2026-12-29
- 状态：候选修复完成（含三轮复核修正），自动化与本地静态检查通过；等待连接页 UI 截图与真机复验。直接原因已确认，清空触发条件仍待复现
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

## 修复前代码核对

- `origin/main` = `9a0def16d13ca5c9b5a14a614851da161927ec72`（2026-12-29 18:00 +0800，2.1.6 Build 712）：修复前上述 1–5 均存在；2026-09-12 的前序修复仍只覆盖启动时的历史选择恢复。
- 已扫描全部 Open PR 标题与标签：未发现本问题的重复修复。#1017 是空闲释放后的后台恢复门禁，#1453 是 Chromecast 的 CoreAudio 状态闭环，#1450 是设置 UI 进程拆分，均不涉及空输出选择自愈或 Picker 回写保护。

## 最小修复（已实现，PR #1489）

修复约束：`不输出语音` 是有效用户选择，`Testing/MacIdleSleepAudioRelease.md`（用例六）和 `Testing/BluetoothDisconnectAudioRelease.md`（用例 4）要求休眠唤醒、断连重连后不得自动把空选择改回旧设备。因此最小修复不在语音启动、硬件变化、唤醒等自动路径恢复空选择，只修正“状态表达 + 用户主动恢复”。

1. **空选择时提供恢复入口，且只接受兼容虚拟输出**：`RemoteVoiceRecoveryPolicy.shouldOfferAudioRecovery` 增加 `canRestoreAudioSelection` 参数；空选择时由 `BridgeAppModel.recoverableAudioSelection(devices:)`（内部调用 `VirtualAudioSelectionRecoveryPolicy.resolve(...)`）得到非空 UID 才允许显示“恢复语音”。历史选择为物理扬声器等非兼容设备时，`resolve` 返回 `uid=nil`、`reason=remembered_device_unsupported`，不显示恢复入口，由用户手动在连接页选择；`VirtualAudioSelectionRecoveryPolicy.userRecoveryRestoredUID` 额外校验候选 `kind` 只能是 `.miRemoteV2ch` 或 `.blackHole2ch`。无可恢复候选时不显示，原有非空选择失败场景判定不变。
2. **用户点击时记录选择序号、有界枚举设备、先配置再提交，提交后才恢复默认输入**：`AppSettings.selectedAudioDeviceUID` 每次有效变更递增 `audioSelectionRevision`（空→设备→空也递增）。`recoverRemoteVoiceAudio()` 点击时通过 `UserAudioRecoveryRequestGate.begin(generation:selectionRevision:)` 记录请求；空选择时由 `UserAudioRecoveryEnumerationScheduler` 在一次性队列重新枚举 `CoreAudioDeviceCatalog.outputDevices()`，默认 2 秒（`AudioEngineStartCoordinator.defaultTimeout`）超时。枚举返回时由 `UserAudioRecoveryRequestGate.enumerationOutcome` 校验请求仍是最新、应用仍在运行、未在语音/测试音中且选择值与序号均未变化；失效时记录 `reason=selection_changed|audio_in_use|app_stopped` 并结束，不再调用 `ensureVirtualAudioOutputReady()`；超时记录 `reason=device_enumeration_timeout`、释放恢复状态，迟到结果被忽略。通过新鲜列表解析候选后，经 `configureVirtualAudioOutput(reason:selectionOverrideUID:userRecoverySelection:userRecoveryRequest:)` 配置；配置完成回调中仅当 `reportsReady`、请求期间序号未变、系统未挂起且 `selectedAudioDeviceUID` 仍为空时**先**写回选择并记录 `restored`，**再**执行 `restoreManagedDefaultInputIfAppropriate(reason:)`、状态更新、卡片日志与公开诊断事件；失败或改选保留原选择并记录 `reason=configure_failed|selection_changed|restore_not_committed|system_suspended`。该路径是运行期唯一写回空选择的入口，且必须由用户点击触发。
   - 已有音频选择但音频异常时点击恢复：请求创建后直接调用 `configureVirtualAudioOutput(reason: "user_requested_voice_recovery")`（或已就绪时直接收尾），不经过会把当前恢复当作等待目标的 `ensureVirtualAudioOutputReady`，避免自我等待。
   - 恢复进行中（枚举或配置阶段）收到语音启动或第二台遥控器就绪：`ensureVirtualAudioOutputReady` 的同步/异步入口通过 `UserAudioRecoveryRequestGate.activeRequestCanServeAudioPreparation` 判断当前恢复请求仍匹配当前选择与序号；匹配时同步入口记录 `AUDIO HEALTH waiting_for_user_recovery` 并返回 false 而不发起新配置，异步入口把回调加入 `voiceRecoveryReadyWaiters` 等待恢复结果；恢复结束时按最终结果回调等待者，语音启动复用该配置并排空/保留已缓冲音频，不再以空 UID 发起第二次配置。
   - 系统挂起：`recoverRemoteVoiceAudio` 在已挂起时以 `reason=system_suspended` 拒绝；枚举 gate 与配置写回判定均检查 `systemSuspended`；`handleSystemAudioLifecycle` 观察到挂起状态时调用 `cancelActiveVoiceRecoveryForSystemSuspend`，记录 `result=not_restored reason=system_suspended`、递增 `audioConfigurationGeneration` 使在途配置回调失效、清除恢复请求并通知等待者失败；迟到的配置完成回调若处于挂起状态会调用 `releaseVirtualAudioOutputIfUnused(reason: "configure_stale_while_suspended")`，确保不会重新持有音频资源。
3. **空选择时硬件变化只刷新列表，不自动恢复**：`scheduleAudioRecovery` 在 `selectedAudioDeviceUID` 为空时仍禁止自动恢复选择，但改为先调用 `refreshAudioDevices()` 更新 `audioDevices` 后再记录 `AUDIO RECOVERY ignored ... no_selected_device`；恢复入口随设备列表移除/重新出现同步更新。
4. **状态表达不再误导**：连接页底部状态行在 `selectedAudioDeviceUID.isEmpty` 时显示 `audio.output.disabled`（不输出语音），不再显示“语音已就绪，按住麦克风键即可说话”；其他状态保持原逻辑。
5. **诊断记录可观测信息并区分来源未知**：音频输出 Picker 写入处记录 `AUDIO SELECTION phase=changed source=settings_picker changed=<bool> before_empty=<bool> after_empty=<bool> interaction=pointer|keyboard|other|unknown`；显示器参数变化记录 `DISPLAY CHANGE phase=observed source=did_change_screen_parameters`；设备列表刷新沿用 `AUDIO DEVICES refresh_requested/refreshed`。`source=settings_picker` 只能证明经过同一 setter，缺少独立操作证据时触发来源仍应标为未知。真机对照三种场景：主动选择“不输出语音”、外接显示器合盖/开盖、跨屏移动窗口，确认后再决定是否需要回写保护。

明确不做：不改 `AppSettings` 持久化格式；不在自动路径恢复空选择；不改 Picker 选项、顺序或布局；不处理 `selected_unavailable` 等其他语音失败类型；卡片“语音异常”详情文案的中英文调整列为可选后续，不阻塞本修复。

## 验证结果与边界

- 定向测试：`SAYALL_PRIVATE_PLATFORM_MODE=public swift test --disable-keychain --disable-sandbox --filter 'AudioSelectionRecoveryTests|RemoteDeviceCardStatusTests'`，38 项 / 2 个 Suite 通过；覆盖空选择可恢复/不可恢复时的入口显示、历史物理设备不成为恢复候选、设备移除后重新出现、非空旧用例、非空选择恢复直接启动配置不自我等待、选择序号在停用往返中的递增、枚举期改选/再停用/启动语音/应用停止/迟到结果/系统挂起均使旧请求失效、配置期改选与停用再往返不写回、配置期系统挂起不写回、语音启动复用匹配的恢复请求、恢复写回成功/失败边界、默认输入恢复前置条件、配置回调内“先提交选择再恢复默认输入”的顺序、真实异步队列模拟（可控 semaphore 控制枚举顺序、超时后迟到结果与挂起取消），以及恢复/等待/挂起接线与诊断日志的静态断言。
- 完整测试：`SAYALL_PRIVATE_PLATFORM_MODE=public swift test --disable-keychain --disable-sandbox --skip BuildSigningTests`，2069 项 / 138 个 Suite 通过。
- 反向验证：临时还原 `shouldOfferAudioRecovery` 的空选择条件后 `emptyAudioSelectionOffersRecoveryOnlyWhenRestorable` 失败；临时让 `userRecoveryRestoredUID` 恒返回 nil 后 `userRecoveryPersistsCandidateOnlyAfterSuccessfulConfigurationWithoutNewSelection` 失败；临时放宽历史设备类型校验后 `rememberedPhysicalDeviceIsNeverRestoredAsVoiceOutput` 失败；临时移除选择序号校验后 `asyncRecoveryRejectsSelectionChangesDuringDeviceEnumeration` 与 `asyncEnumerationSchedulerRejectsSelectionChangesDuringWait` 失败；临时移除挂起判定后 `systemSuspendCancelsRecoveryDuringEnumerationAndConfiguration` 与 `asyncEnumerationSchedulerCancelsWhenSystemSuspendsDuringWait` 失败；恢复文件后定向测试重新通过。
- 静态检查：`git diff --check`、`bash scripts/verify-repository-governance.sh`、`zsh scripts/check-repository-boundaries.sh`、`./scripts/verify-localizations.sh` 均通过；复用现有本地化键，无新增文案。
- 未覆盖边界：连接页状态行属用户可见 UI 变更，尚未补生产界面实际运行截图，PR 保持 Draft；未在反馈机或真实外接显示器上复现“合盖触发空值写入”并验证点击“恢复语音”后的真机恢复；未真机回归“不输出语音”在睡眠唤醒、断连重连后的保持语义；卡片“语音异常”详情文案未改。

## 相关文件

- `Sources/RemoteMic/SettingsView.swift`
- `Sources/RemoteMic/BridgeAppModel.swift`
- `Sources/RemoteMic/RemoteDeviceCard.swift`
- `Sources/RemoteMic/AppSettings.swift`
- `Bugs/2026-09-12-miremotev-selection-lost-on-startup.md`（启动时选择恢复的前序记录）
- `Testing/MiRemoteVAudioStaleRecovery.md`
