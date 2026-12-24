# 默认输出设备重连后虚拟音频复用旧引擎并播放到蓝牙耳机

## 状态

已由 2.1.1 build 674 现场日志确认根因并完成代码修复，等待带修复版本在真实蓝牙耳机重连场景复验；关联 Issue [#1454](https://github.com/HD838A/remote-mic-app/issues/1454)。

## 现场与证据

- 环境：macOS 27（arm64）、公开版无线麦 SayAll `2.1.1 build 674`、源码 `bd7351a2`、私有平台 `2.28.0`；现场来自另一台 Mac。
- 日志已包含 [#1393](https://github.com/HD838A/remote-mic-app/pull/1393) 合入的 `AUDIO ROUTE IO`。以下时间为北京时间 2026-12-24：
  - 16:01:55：`AVAudioEngine` 配置完成，`selected=SayAll`、`actual_output=SayAll`、`bound_to_selected=true`，`process_outputs={sayall_virtual}`。
  - 16:03:34：蓝牙耳机断开，系统默认输出回落到内置扬声器。
  - 16:04:06：蓝牙耳机重新连接，系统默认输出切回耳机；应用收到 `hardware_change` 的 `properties=default_output`、`properties=devices`、`properties=default_system_output`，但因空闲分别记录为 `explicit_output_healthy=true` / `virtual_audio_inactive` 并忽略，没有释放或重建已分配的引擎。
  - 16:04:22：Chromecast 语音会话复用同一引擎，`AUDIO HEALTH ready`。
  - 16:04:45—16:04:50：苹果遥控器语音会话。`selected=SayAll`、`actual_output=SayAll`、`bound_to_selected=true`、`output_unit_running=true`，但 `process_outputs={bluetooth}`，`own_aggregates` 中私有聚合空闲，`other_output_process_count=0`。App 报告 76,800 个样本已调度并播放完；目标文字捕获 8 秒后超时且 `text_changes=0`。
  - 16:05:14—16:05:20：`AVAudioEngineConfigurationChange` 触发，引擎停止，`actual_output` 变为蓝牙输出且 `bound_to_selected=false`。
  - 16:05:21：再次按住语音键触发 `AUDIO HEALTH stale` 与 `AUDIO REBIND`；重建后的 `engine_ready` 记录 `process_outputs={sayall_virtual}`，随后会话捕获到文字变化。
- 证据边界：日志无法直接记录用户主观听到声音的时刻；但 CoreAudio 进程对象证明该语音会话期间 App 进程的实际输出只有蓝牙设备，且同一次完整引擎重建后路由恢复。

## 根因与验证

- `VirtualAudioOutput` 在空闲期最多保留 600 秒已分配引擎。`scheduleAudioRecovery` 在无活跃语音时忽略 `hardware_change`，而健康缓存 `isReadyForTestTone` 只依据所选设备、引擎、播放器和 `kAudioOutputUnitProperty_CurrentDevice` 绑定判断。
- 默认输出设备断开重连后，`AVAudioEngine` 的实际 IO 可以落到新的默认蓝牙输出，同时 `CurrentDevice` 仍读回所选虚拟设备；缓存状态因此保持“健康”。
- 下一次语音开始前只读取缓存状态，直接复用旧引擎；音频从耳机播放，虚拟麦克风未收到音频。16:05:21 的完整重建立即恢复正确路由，与上述解释一致。
- 可重复验证：在 `VirtualAudioConnectionLifecycleTests` 中确认 `default_output` 变化会命中失效判定，单独的 `devices` / `default_input` / `default_system_output` 不会命中；在 `AudioConfigurationChangeRecoveryTests` 中确认路由失效后即使 `CurrentDevice` 仍等于所选设备，配置健康也必须保持 `false`，直到重新配置。

## 影响范围

根因位于共享的 `VirtualAudioOutput` 与硬件恢复策略，不是苹果遥控器或其蓝牙协议独有。苹果遥控器、小米/ATVV 蓝牙遥控器、Chromecast、iPhone/Android 远程、Web 远程和 Mac 麦克风都复用同一条虚拟输出链路；任何语音来源在默认输出设备重连后成为第一个语音会话，都有相同风险。现场 16:04:22 的 Chromecast 会话也运行在同一份旧引擎状态下。

## 修复

- `Sources/RemoteMic/AudioOutput.swift`：
  - 为已分配输出增加 `routeInvalidated` 状态；`invalidateReadinessForHardwareRouteChange()` 清除缓存就绪与 `actualDevice`，使后续配置变化通知不能仅凭陈旧的 `CurrentDevice` 读回重新判定健康；`configureAsync` 成功建图后清除该标记。
  - `VirtualAudioHealthPolicy.isConfigurationHealthy` 纳入 `routeInvalidated`，防止旧路由通过健康门禁。
  - `VirtualAudioRecoveryPolicy.invalidatesAllocatedOutput(details:)` 只识别 `default_output` 变化，避免无关设备列表变化触发空闲引擎释放。
- `Sources/RemoteMic/BridgeAppModel.swift`：空闲状态下收到 `default_output` 硬件变化、仍有已分配输出且没有活跃语音（`isStreaming` 为 `false`，Chromecast 语音不在活动、排空或待启动状态）时，先失效缓存健康并调用 `releaseVirtualAudioOutputIfUnused(reason: "hardware_route_change")` 释放引擎；下一次语音会通过现有异步配置及 PCM 缓存路径重新建图。活跃语音继续使用原有恢复重绑路径。空闲失效条件集中到 `VirtualAudioRecoveryPolicy.shouldInvalidateIdleAllocatedOutput`，便于覆盖全部组合。
- 日志新增 `AUDIO RECOVERY invalidated reason=hardware_change detail=… action=release_idle_output` 与现有 `AUDIO RELEASE requested/completed reason=hardware_route_change`；`reason` / `detail` / `action` 仅含稳定原因码，`state` 沿用现有诊断字段，不含 UID、音频或用户内容。

## 验证

- `swift build --disable-keychain`：通过。
- `swift test --disable-keychain --filter 'VirtualAudioConnectionLifecycleTests|AudioConfigurationChangeRecoveryTests'`：77 项测试、2 个 Suite 通过。
- `SAYALL_TEST_VIRTUAL_AUDIO_CONFIGURATION=1 SAYALL_TEST_SWITCH_DEFAULT_OUTPUT=1 swift test --disable-keychain --filter 'VirtualAudioConnectionLifecycleTests|AudioConfigurationChangeRecoveryTests'`：77 项测试、2 个 Suite 通过。
- `swift test --disable-keychain --skip BuildSigningTests`：1980 项测试、137 个 Suite 通过。
- `SAYALL_TEST_VIRTUAL_AUDIO_CONFIGURATION=1 swift test --disable-keychain --filter VirtualAudioConnectionLifecycleTests`：65 项测试、1 个 Suite 通过。
- `SKIP_SWIFT_PACKAGE_BUILD=1 ./scripts/test.sh`：50 passed / 0 failed。
- `./scripts/check-repository-boundaries.sh`、`./scripts/verify-localizations.sh`、`git diff --check`：通过。

## 自动化与真机边界

- 自动化覆盖：硬件变化判定、空闲失效条件全部布尔组合、路由失效后的健康门禁、源码接线、失效后拒绝音频入队且虚拟回环无信号、重新配置后恢复写入、重复失效/停止/配置失败后恢复、完整 Swift 测试与公开自测。
- 额外实机自动化（显式设置 `SAYALL_TEST_SWITCH_DEFAULT_OUTPUT=1` 时运行）：临时把系统默认输出切到另一个可用硬件输出，验证 CoreAudio 发出 `default_output` 属性通知；失效并重新配置后，`AUDIO ROUTE IO` 的 `process_outputs` 恢复为虚拟设备。测试结束时恢复原默认输出；不模拟真实蓝牙断开重连。
- 已完成本机 SayAll 虚拟设备实机验证：正常配置、路由诊断、路由失效后重新配置恢复、播放器重启后连续播放与自然排空。
- 未完成：真实蓝牙耳机/扬声器断开重连后分别用苹果遥控器、小米遥控器和 Chromecast 触发首次语音，确认声音不进入耳机且目标工具上屏。需按 [`Testing/AudioConfigurationChangeRecovery.md`](../Testing/AudioConfigurationChangeRecovery.md) 的 AC-02a 执行真机复验。
- 活跃语音期间发生默认输出变化时仍沿用现有 1 秒去抖重绑路径；本次修复不修改活跃语音恢复时序，也未声称已覆盖该并发场景的真机声学验收。
