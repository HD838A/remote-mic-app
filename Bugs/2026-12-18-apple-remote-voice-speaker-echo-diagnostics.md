# 苹果遥控器语音从 Mac 扬声器回放，现有日志无法定位实际输出方

## 状态

已完成现有日志复核和诊断增强。2026-12-24 另一台 Mac 的 `2.1.1 build 674` 日志已通过 `AUDIO ROUTE IO` 抓到实际蓝牙输出与 `CurrentDevice=SayAll` 不一致，根因与修复见 [默认输出设备重连后虚拟音频复用旧引擎](./2026-12-24-virtual-audio-follows-default-output.md)。

## 复现条件

1. macOS 27（arm64），无线麦 SayAll 2.0.22 build 561。
2. 连接苹果遥控器并按住语音键说话。
3. 用户确认没有其他物理扬声器，Mac 内置扬声器播放了用户自己的说话声。

用户现场日志的语音主链路正常：52 次苹果遥控器语音会话中 47 次正常完成，5 次在设备变化中中断；全部会话的 `selected` 与 `actual_output` 都是 `SayAll` 且 `bound_to_selected=true`。日志中没有测试音、录音回放或系统提示音播放记录。输出音量设置为 300%，写点会削波，但削波本身不能解释物理扬声器回放。

## 现有日志无法定位的原因

- `actual_output` 只读取 `AVAudioEngine` 输出单元的 `kAudioOutputUnitProperty_CurrentDevice`，只能证明属性指向 `SayAll`，不能证明实际渲染目标或是否存在其他渲染路径。
- 现有日志没有记录当前进程在 CoreAudio 中实际运行的输出设备，也没有记录其他进程是否有输出。
- 现有日志没有记录 `AVAudioEngine` 可能创建的进程私有默认聚合设备（`CADefaultDeviceAggregate-<pid>-<n>`）及其子设备和运行状态。
- 本机 macOS 27 最小探针确认：`AVAudioEngine` 在绑定输出设备前会创建包含默认输入和默认输出（内置麦克风与内置扬声器）的私有聚合；正常绑定到 `SayAll` 后，`SayAll` 运行而私有聚合空闲。现场日志没有记录这些状态，因此无法区分正常路径与异常回退。

## 待验证假设

1. `AVAudioEngine` 在设备变化、重建或启动时序中回退或额外渲染到默认输出/私有聚合，即使 `CurrentDevice` 仍读回 `SayAll`。
2. 语音工具或其他进程把 `SayAll` 虚拟麦克风音频回放到 Mac 扬声器；无线麦日志此前看不到其他进程的 CoreAudio 输出。
3. 苹果遥控器内置扬声器回放：当前实现只向遥控器写入 `0x98` 麦克风开关特性报告，没有发送音频、Find My 或扬声器指令，暂不作为主要假设。

## 诊断改动

新增本地加密运行日志事件 `AUDIO ROUTE IO`，包含：

- 引擎输出单元运行状态（`output_unit_running`）。
- 当前进程在 CoreAudio 中的输出运行状态与输出设备（`process_io`、`process_output_running`、`process_outputs`）。
- 当前进程私有聚合及其子设备分类和运行状态（`own_aggregates`）。子设备分类不包含设备名称或 UID。
- 其他正在输出到非虚拟设备的进程及其输出设备分类（`other_output_process_count`、`other_output_processes`，仅记录公开 CoreAudio 进程对象提供的 bundle ID，不记录 PID、窗口、用户内容或第三方内部状态）。
- 默认输出与系统提示音输出设备的分类（`default_output_kind`、`default_system_output_kind`）。

记录时机：

- 引擎配置完成（`reason=engine_ready`）。
- `AVAudioEngineConfigurationChange` 观察后（`reason=engine_configuration_changed`）。
- 苹果遥控器语音开始（`reason=apple_remote_voice_start`）。
- 当前语音会话首包音频写入后（`reason=apple_remote_audio_first_batch`）。
- 苹果遥控器语音结束并完成排空后（`reason=apple_remote_voice_stopped`）。

事件只写入本地加密 `.rmlog`，不进入 `PUBLIC_EVENT` 或 Sentry。

## 验证

- `swift build --disable-keychain` 通过。
- 新增 `AudioRouteIODiagnosticsTests` 覆盖设备分类、当前进程与其他进程输出区分、空列表及进程对象不可用格式。
- 新增源码接线回归，确认引擎就绪、配置变化、苹果遥控器开始/首包/结束均记录路由诊断。
- `SAYALL_TEST_VIRTUAL_AUDIO_CONFIGURATION=1` 实机 SayAll 测试通过，确认 `AUDIO ROUTE IO` 记录 `output_unit_running=true`、`process_io=available`、`process_output_running=true` 和 `process_outputs={sayall_virtual#97}`，私有聚合和默认输出分类字段存在。
- `swift test --disable-keychain`（基于最新 `origin/main` `bfd578bb` 重跑）：1891 项测试、133 个 Suite 全部通过。
- `scripts/check-repository-boundaries.sh`、`scripts/verify-localizations.sh`、`scripts/verify-repository-governance.sh origin/main` 通过；`SKIP_SWIFT_PACKAGE_BUILD=1 ./scripts/test.sh` 为 50 passed / 0 failed。
- 未修改音频输出路径，也未宣称修复根因。

## 下一次现场判读

- `process_outputs` 含 `built_in_speaker` 或 `own_aggregates` 中当前聚合 `process_running=true`：指向无线麦进程内的 `AVAudioEngine` 路由异常。
- `process_outputs` 仅为 `sayall_virtual`，而 `other_output_processes` 中出现语音工具或其他进程输出到 `built_in_speaker`：指向第三方工具或其他进程回放。
- 两者均未出现：继续检查遥控器硬件/系统音频路由，并要求提供新日志对应时间点。
