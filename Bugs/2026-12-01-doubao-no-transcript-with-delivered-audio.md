# 遥控器音频已送达虚拟设备，豆包有波形但不出字

- 时间：2026-12-01
- 状态：调查中；2026-12-05 补输入框文字长度时间线；2026-12-12 移除豆包面板观察器（同步 AX 读取阻塞语音启动），等待新的现场日志
- 影响范围：macOS 27 arm64；无线麦 SayAll 2.0.10 (442) / 2.0.11 (461) / 2.0.15 (491)；小米遥控器 RC001；豆包输入法；`MiRemoteV 2ch`
- 功能点：ATVV 语音音频路由、虚拟音频写点、语音诊断可观测范围
- 简单描述：90 次按下全部建立了语音流，89 次音频完整渲染进 `MiRemoteV 2ch`、0 丢样本，用户仍报告「十次有九次不出字」。App 侧没有可观测的音频丢失，但设备侧信号与豆包是否提交都在诊断边界之外，无法定论。
- 原始记录：用户反馈（2026-12-01）附 10 份 `.rmlog`；跟踪 Issue [#1268](https://github.com/HD838A/remote-mic-app/issues/1268)

## 现场证据

用户描述（按原意整理）：按住语音键说话，约十次有九次没有反应；麦克风输入电平有反应，豆包在 Dock 附近的波形也在动，但输入框不出字。同一用户另报 TV 键映射 Command+Tab 无效，属独立问题，不在本条。

日志版本链：用户 11-28 03:22 由 1.9.21 升级到 2.0.10，之后升到 2.0.11、2.0.15。目录内那份 `runtime.log` 是 1.9.21 阶段的残留，不作为本条证据。

90 次按下（`ATVV AUDIO diagnostic phase=completed`）的分布：

| 指标 | 结果 |
| --- | --- |
| `ATVV STREAM START` / 诊断完成 | 90 / 90 |
| `observed_result=received_audio_playback_observed` | 89 |
| `observed_result=local_delivery_failed` | 1（2026-11-28T11:11:09Z，7.7 秒） |
| `dropped_samples` / `unaccounted_samples` | 0 / 0 |
| `scheduled_samples` = `played_samples` | 89 次相等 |
| `output_selected` / `output_actual` | `miremotev_2ch` / `miremotev_2ch`，`output_bound=true` |
| `coverage_pct` | 中位 93.1，最低 87.0（不含上述 15% 那次） |
| `VOICE FN MAPPING` | 全部 `applied=true matched=1 voice_readback=matched`，0 次 `matched=0` |
| `HID PERMISSIONS` | `input=true accessibility=true` |
| `HID VOICE_USAGE` Fn down/up | 各 86；缺的 4 次对应 `fn_event_tap_running=false`，音频仍送达 |

唯一那次本地失败的字段：`completion=forced`、`enqueue_failures=71`、`interrupted_samples=2400`、`unaccounted_samples=17040`。

## 代码事实

1. **播放完成是真渲染**。`playedSamples` 只在 `player.scheduleBuffer(..., completionCallbackType: .dataPlayedBack)` 的回调里累加（`Sources/RemoteMic/AudioOutput.swift:1435-1446` → `:1715`）。`scheduled == played` 表示每一帧都被设备渲染，而不是「已提交」。
2. **尾音电平是增益前的样本**。`BluetoothVoiceTailDiagnostics`（`Sources/RemoteMic/BridgeAppModel.swift:615-664`）保存最近 4800 个样本（300 ms），`finalWindow` 取最后 1600 个（100 ms）；写入点在 `routeBluetoothVoiceSamples`（`:8462`），在 `audioOutput.enqueue` 之前；快照在 stop 时取（`last_audio_age_ms` 12–30 ms）。它不含排空阶段追加的静音，因此「末窗静音」是真实内容而非测量假象——这条曾在本条调查中被误判过一次，记录在此避免重复。
3. **写点存在未被记录的增益与硬限幅**。`makeBuffer`（`Sources/RemoteMic/AudioOutput.swift:1370-1390`）在写缓冲前乘 `用户音量 / 100` 并用 `VirtualAudioOutputLevelPolicy.clampedSample` 的 `min(1, max(-1, ·))` 限幅（`VirtualAudioLevelPolicy.swift:57-61`）。该机器 `AUDIO AUDIBILITY repair ... user_volume_percent=360`，即 ×3.6，超过 9102（−11.1 dBFS）的样本被削平。`v1.9.21` 的 `makeBuffer` 只有 `Float(samples[index]) / Float(Int16.max)`，没有这一级。
4. 诊断边界是本条无法定论的直接原因：完成行固定输出 `transcript_commit=unknown external_capture=unknown` 与 `diagnostic_boundary=transport_and_external_tool_unobservable`。

## 已排除

| 假设 | 排除依据 |
| --- | --- |
| 引擎反复重建打断会话 | 90 次里仅 1 次按下前 2 秒内出现 `AUDIO ENGINE configuration_changed` 或 `AUDIO RELEASE`；中位间隔 145 秒 |
| 投递门槛拒绝写入 | 全会话内仅 2 次 `AUDIO WRITE rejected reason=playback_not_ready`，都在同一重建窗口，不在任何语音会话中 |
| 排空卡死（`Bugs/2026-09-05` 与 PR #358 那一类） | 89 次 `AUDIO DRAIN completed reason=buffers_drained`、1 次 `no_pending`、0 次超时 |
| Fn 映射缺失 | 0 次 `matched=0`，每次 attempt 都带 `voice_mapping_readback=matched` |
| Fn 事件监听缺失 | 4 次 `fn_event_tap_running=false`，那 4 次音频仍完整送达 |
| 削波为主因 | 按 −19.4 dBFS 峰值实测，×3.6 得 12600 不削波；90 次末窗只有 1 次达到 −11.1 dBFS 以上。削波是盲区，但不是已证实的主因 |

## 最小修复

只改诊断，不改音频路径、不改音量规则、不改时序：

- `VirtualAudioPlaybackCounters` 新增 `writtenSamples` / `clippedSamples`，在 `AudioOutput.enqueue` 写入统计；`makeBuffer` 返回统计，测试音用独立统计，不并入语音会话。
- `VirtualAudioOutputDiagnosticSnapshot` 新增 `outputLevelPercent`，由 `diagnosticSnapshot()` 从 `outputLevelPercentSnapshot` 读取。
- `ATVV AUDIO diagnostic phase=completed` 追加 `output_level_percent`、`output_write_gain`、`output_written_samples`、`output_clipped_samples`、`output_clipped_pct`。
- `VirtualAudioOutputLevelPolicy` 新增 `isClipped(sample:scale:)`，与 `clampedSample` 同源判定，避免复制限幅规则。
- `BluetoothVoiceTailDiagnostics` 新增整段累计（样本数、峰值、RMS、五档电平占比），`ATVV STREAM tail` 追加 `session_samples`、`session_peak_dbfs`、`session_rms_dbfs`、`session_level_pct_above`。占比是纯幅度统计，不引入任何语音检测规则，也不记录内容。
- `transcript_commit` 未改动：要把它变成 `inserted / no_change` 需要读目标输入框前后状态，属跨应用边界的独立评审项。

## 验证

公开模式（`SAYALL_PRIVATE_PLATFORM_MODE=public`）：

- `swift build --build-tests --disable-keychain --disable-sandbox`：通过。
- 定向：`--filter 'ATVVAudioDiagnosticsTests|BluetoothVoiceTailDiagnosticsTests'`，34 项 / 2 套件通过；新增 4 条断言覆盖整段累计、reset 清空、360% 削波回执与 100% 基线。
- 全量：1775 项 / 129 套件通过。
- `scripts/verify-repository-governance.sh`（bash）：`repository governance check passed`。
- `scripts/check-repository-boundaries.sh`（zsh）：`REPOSITORY BOUNDARY PASS`。
- 本机未复现现场故障，且现场机器不在手上；本次改动只证明观测量存在与格式稳定，不证明现场问题已被解释。

## 未覆盖

- 未取得 12-01 复现时段的日志：`2026-11-30T18:01Z` 之后的两次启动均为 0 次按键，用户描述「现在十次九次」的那一段没有记录。
- 设备→豆包之间仍然不可观测；`transcript_commit` 保持 `unknown`。
- 未验证削波在现场的实际比例：新字段尚未在报障机上产生过数据。

## 与已有关联记录的关系

| 记录 | 关系 |
| --- | --- |
| [#1200](https://github.com/HD838A/remote-mic-app/issues/1200)（黑苹果 Intel / macOS 14 / 1.9.21） | 同一症状签名。该条已做「系统朗读经同一虚拟设备可正常识别、QuickTime 录音可听清」的对照，说明通道本身可用，问题更可能在远端音频内容而非路由。本条补 macOS 27 + 2.0.x 的现场与诊断能力，不重复其排查 |
| [#1154](https://github.com/HD838A/remote-mic-app/issues/1154) | 同为 `external_tool_no_commit`，但触发条件是 Fn 模式在无内置键盘 Mac 上不可用，与本条不同 |
| [#792](https://github.com/HD838A/remote-mic-app/issues/792) | 更早的同类现象，未定位 |
| [2026-11-30 唤醒后语音键保持原始 F5](./2026-11-30-voice-key-stays-f5-after-system-wake.md) | 那条是系统收不到 Fn；本条映射全程 `matched`，不是同一面 |
| [2026-11-30 macOS 27 语音启动全部被拒](./2026-11-30-macos-27-voice-start-rejected.md) | 那条是软件注入 Fn 被拒（`voice_key_press_failed`）；本条触发路径为 `hardware_mapping`，不产生该 reason |

## 同期发现的独立故障

同一批日志里 `PUBLIC_EVENT ... action=connection phase=failed reason=bridge_failed` 共 30 次，集中在 2026-11-28 15:xx–16:xx UTC。其中 16:xx 整小时 0 次语音流、14 次 `bridge_failed`，且该段 `HID VOICE_USAGE` 为 0——桥没起来时按键连日志都不留。另有 4 次 `BLE RECOVERY phase=skipped reason=budget_paused`、211 次 `HID DEVICE rejected reason=native_mapping_not_verified`。这一段是「完全没反应」，与豆包无关，需单独跟进，不在本条修复范围。

## 2026-12-05 进展：输入框和豆包面板的观察

用户补充了两个事实。出问题时豆包有反应，电平图有波动。文字从未出现，不是出现后消失。触发键送达和麦克风选择因此排除。剩下的可能只有两种：豆包没有识别出文字，或识别后没有提交到输入框。

build 499 在同一台机器上的运行（Apple Silicon，macOS 27，2.0.15）：

| 项目 | 结果 |
| --- | --- |
| 语音会话 | 13 次，音频全部 `completion=normal` |
| 有文字 | 4 次，转录捕获均以 `saved reason=stable` 结束 |
| 无文字 | 7 次。其中 5 次以 `canceled reason=discontinuous_after_finish` 结束，2 次为 `superseded_without_text_change` |
| 输入法 | 13 次均为 `source_prepare ... managed=false`。豆包在会话前已是当前输入法，App 没有切换输入法 |

`discontinuous_after_finish` 表示松开语音键前后，输入框的文字发生了变化，但这个变化不是在原光标位置的正常插入。旧日志不记录变化前后的长度，所以还不能判断变化的内容。

同日 16:42–16:43 UTC 用户连续按 4 次，4 次都有文字。故障没有再次出现。

同日用包含新日志的测试包做了两轮测试：build 500 有 11 次语音，build 501 至少 7 次。每次都有文字到达输入框，故障仍然没有复现。新日志显示三点：

- 文字逐步到达。每次有 6 到 23 次长度变化，在语音开始后 1.2 到 2.3 秒开始，持续 1.2 到 1.7 秒。
- 面板在语音开始后约 0.25 秒出现。它是提示面板，含 1 个 5 字的文本控件。识别结果没有出现在面板的辅助功能信息里。
- build 501 有 3 次会话以 `discontinuous_after_finish` 结束，但输入框里仍有新文字。这 3 次开始时输入框都有 8 个字，光标在最前面。会话中长度先下降 1 次，再上升。用户确认：豆包会在语音过程中动态调整文字，实时改动已输出的内容。这 8 个字和长度下降都来自豆包的调整，不是文字丢失。

豆包面板的只读探测使用辅助功能接口，只取角色、尺寸和文字长度。语音期间，豆包输入法进程 `com.bytedance.inputmethod.doubaoime` 出现一个 `AXSystemDialog` 窗口。6 次是 118×32 的提示面板，含 1 个 5 字的文本控件。1 次在提交后短暂出现 527×64 的窗口，含多个 1 字的文本控件，持续约 0.3 秒。

本次新增的日志：

- `TRANSCRIPT CAPTURE saved` 和 `canceled` 追加输入框文字长度时间线：`text_changes`、`text_decreases`、`text_first_change_ms`、`text_last_change_ms`、`text_initial_characters`、`text_final_characters`、`text_max_characters`、光标位置、焦点变化的采样数和不可读的采样数。按住期间也采样。
- `canceled reason=discontinuous_after_finish` 追加变化前后的长度和光标位置：`text_before_characters`、`text_after_characters`、`selection_before`、`selection_after`。
- `TRANSCRIPT CAPTURE target_ready` 追加 `field_role`。
- `VOICE PANEL OBSERVATION`：每次语音会话一行，记录豆包面板是否出现、出现和消失的时间、窗口数量、是否出现宽窗口、文本控件数量和最长文字长度。
- `VOICE KEY fn_snapshot` 追加 `option_pressed`、`command_pressed`、`shift_pressed`、`control_pressed`。

所有新字段只含长度、数量、布尔值和时间。日志不记录文字内容。

## 下一步

1. 用新包复现。`text_changes=0` 说明文字没有到达输入框。结合输入框时间线和用户可见结果判断；面板观察器已移除，不再读取输入法面板。
2. 出现 `canceled reason=discontinuous_after_finish` 时，先看 `text_before_characters`、`text_after_characters` 和两个光标位置，确定输入框里变化的是什么。
3. 取得现场日志前，不把原因归于 SayAll、豆包或输入框中的任何一方。
4. `bridge_failed` 段单独建记录跟进。

## 2026-12-12 移除输入法面板观察器

- 2026-12-12 现场日志显示，`VoiceToolPanelObserver.start` 在 `isStreaming = true` 之前同步遍历豆包进程 AX 树；豆包设置窗口打开时阻塞约 3 秒，整段音频在松手后才到达虚拟设备，Onboarding 记录 `external_tool_no_commit`。
- 该观察器由 PR #1299 引入，已在本次修复中完整移除；`VOICE PANEL OBSERVATION` 不再产生，也不再读取输入法进程的 AX 树。
- 保留输入框文字长度时间线、`field_role` 和 `fn_snapshot` 修饰键状态；这些字段不轮询第三方进程。
- 后续归因只能使用输入框时间线、音频终态和用户可见结果；不得再把面板结构作为证据。
- 证据与验证见 [2026-12-12 输入法面板观察器阻塞语音启动](./2026-12-12-voice-tool-panel-observer-blocks-voice-start.md)。
