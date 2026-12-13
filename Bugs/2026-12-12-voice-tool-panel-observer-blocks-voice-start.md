# 输入法面板观察器同步读取 AX 阻塞语音启动

- 时间：2026-12-12
- 状态：候选修复：完整移除 `VoiceToolPanelObserver` 及其调用；本地自动化通过，真实设备复测待完成
- 影响范围：macOS 27 arm64；无线麦 SayAll 2.0.18–2.0.21；小米遥控器 RC001；语音输入法；Onboarding 语音测试
- 功能点：语音会话启动主线程、虚拟音频投递、Onboarding 语音测试
- 简单描述：语音键按下后音频已在遥控器侧开始，但 App 在 `isStreaming = true` 之前同步读取语音工具进程的 AX 树，语音工具设置窗口或输入法菜单打开时阻塞约 3 秒；整段音频在松手后才写入虚拟设备，语音工具已结束收音，最终没有文字。
- 原始记录：用户反馈（2026-12-12）附 5 份 `.rmlog` 和运行中截图

## 现场证据

2.0.21 Build 550 的 14 次语音测试全部失败；2.0.20 Build 537 的 18 次尝试只有第 17、18 次通过。失败集中在 `external_tool_no_commit`，不是音频丢失：

| 字段 | 失败会话 |
| --- | --- |
| `first_callback_offset_ms` | 普遍 3000–3031 |
| `duration_ms` | 约 3010–3031 |
| `ONBOARDING VOICE_ATTEMPT session_duration_ms` | 多为 4–8 |
| `audio_received_samples` / `scheduled_samples` / `played_samples` | 三者相等 |
| `audio_interrupted_samples` / `enqueue_failures` | 0 / 0 |
| `output_bound` | true，`audio_result=delivered_to_selected_device` |

一次典型失败（2026-12-12T07:48:10Z–07:48:13Z）：

1. `07:48:10.353`：`ATVV STREAM accepted`，遥控器语音流开始。
2. `07:48:10.365`：最后一条启动日志，随后主线程约 3 秒无日志。
3. `07:48:13.359`：`ONBOARDING VOICE_ATTEMPT started`，此时才认为测试开始。
4. `07:48:13.361`：`stream_start_to_first_pcm_ms=3010`。
5. `07:48:13.365`：`STREAM STOP`；用户已松手。
6. 稍后：`result=external_tool_no_commit`。

成功会话（Build 537 第 17 次）`first_callback_offset_ms=5`，`VOICE PANEL OBSERVATION panel_samples=16`、`panel_first_seen_ms=257`；失败会话多为 `panel_samples=7`、`panel_seen=false`，说明观察器在会话结束前才真正开始轮询。

## 根因

- PR [#1299](https://github.com/HD838A/remote-mic-app/pull/1299) 引入 `VoiceToolPanelObserver`，目的是补充“有声音但没有文字”的诊断。
- `BridgeAppModel.beginVoiceSessionIfNeeded` 在 `isStreaming = true` 之前调用 `voiceToolPanelObserver.start(...)`。
- `VoiceToolPanelObserver.start` 先同步调用 `read(bundleIdentifier)`；`readPanel` 同步遍历输入法进程的 AX 窗口树，最多 120 个元素、6 层深度，且没有设置 `AXUIElementSetMessagingTimeout`。
- 语音工具设置窗口或输入法菜单打开时，AX 调用阻塞约 3 秒。阻塞期间 `isStreaming` 没有发布，CoreBluetooth 音频回调在主线程排队，虚拟音频设备没有及时收到音频。
- 用户松手后，整段音频才一次性写入 `SayAll` 虚拟设备；语音工具已经结束本次 Fn 按住收音，因此没有转写提交。

音频路径本身没有丢样本。问题在诊断调用进入了语音启动的关键路径，改变了时序。

## 修复

- 删除 `Sources/RemoteMic/VoiceToolPanelObserver.swift`。
- 删除 `BridgeAppModel` 中观察器的属性、启动、收尾和退出取消调用。
- 删除 `Tests/RemoteMicTests/VoiceToolPanelObserverTests.swift`。
- 更新 `Testing/RuntimeLogging.md`：用例 12 只保留输入框文字长度时间线、`field_role` 和 `fn_snapshot` 修饰键状态，不再要求 `VOICE PANEL OBSERVATION`。
- 保留 `TranscriptLengthTimeline`、`field_role` 和 `fn_snapshot` 修饰键状态；这些字段不轮询第三方进程，也不进入语音启动的关键路径。

## 验证

- `SAYALL_PRIVATE_PLATFORM_MODE=public swift test --disable-keychain --filter 'TranscriptCaptureCoordinatorTests|FnKeyDiagnosticsTests'`：21 项 / 2 个套件通过。
- `SAYALL_PRIVATE_PLATFORM_MODE=public swift test --disable-keychain --skip BuildSigningTests`：1826 项 / 132 个套件通过。
- `SAYALL_PRIVATE_PLATFORM_MODE=public swift build --disable-keychain`：通过。
- `SAYALL_PRIVATE_PLATFORM_MODE=public zsh scripts/test.sh`：SelfTest 50 项通过，随后的 `swift build --disable-keychain` 通过。
- `bash scripts/verify-repository-governance.sh`：`repository governance check passed`。
- `zsh scripts/check-repository-boundaries.sh`：`REPOSITORY BOUNDARY PASS`。
- `rg -n 'VoiceToolPanelObserver|voiceToolPanelObserver|VOICE PANEL OBSERVATION' Sources Tests`：无结果；`Testing/` 与 `Bugs/` 只保留说明已移除或禁止再次出现的文字。

## 验证边界

- 模拟器和自动化只能证明观察器已移除、相关测试不再引用它，不能证明语音工具真实输入法会提交文字。
- 未在本次工作区连接真实遥控器、语音输入法和 macOS 27 环境复测；修复后仍需用户提供新的 `.rmlog`，确认 `first_callback_offset_ms` 恢复到正常范围且 Onboarding 语音测试稳定通过。
- 不读取、不解析、不依赖语音工具私有文件、数据库、沙盒或未公开协议；移除后也不再读取其 AX 面板结构。

## 与已有关联记录的关系

- [2026-12-01 遥控器音频已送达虚拟设备，语音工具有波形但不出字](./2026-12-01-no-transcript-with-delivered-audio.md)：那条记录发生在观察器加入之前，描述的是更早的“有声音但不出字”现场；本记录描述的是观察器加入后新引入的启动阻塞，两者不能互相替代。
- PR [#1299](https://github.com/HD838A/remote-mic-app/pull/1299)：引入观察器并合入 `main`，之后进入 v2.0.18、v2.0.20 和 v2.0.21。
