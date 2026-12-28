# 启用备用麦克风后按小米遥控器语音键导致备用麦克风失效

状态：代码修复完成，等待真实小米遥控器和键盘 Fn 验收。

## 现象

- 用户反馈：在连接页选择 MacBook Pro 麦克风作为备用麦克风并点击启用后，下一次按键盘 Fn 可正常使用一段时间；如果下一次按小米蓝牙遥控器的语音键，备用麦克风就不可用。
- 期望：启用备用麦克风后，按遥控器语音键仍使用遥控器自己的麦克风，按键盘 Fn 使用备用麦克风。两种入口都正常，不混音，备用麦克风不因遥控器语音键被禁用。

## 证据

- 用户反馈没有现场日志，尚未在真实小米遥控器和键盘 Fn 上复现；以下为当前代码检查结论。
- [RemoteVoiceFunctionMapper.swift](../Sources/RemoteMic/RemoteVoiceFunctionMapper.swift#L33-L40)：小米 RC001/RC003 语音键是键盘 F5（usage page 7，usage `0x3e`），macOS HID 映射把它转换成 Apple Fn/Globe 键（usage page `0xff`，usage 3）。
- [MacMicrophoneVoiceKeyMonitor.swift](../Sources/RemoteMic/MacMicrophoneVoiceKeyMonitor.swift#L169-L174)：备用麦克风监听只检查 `keyCode=63` 和 `maskSecondaryFn`，只排除 SayAll 合成事件，不区分键盘 Fn 与遥控器语音键映射出的 Fn。
- [BridgeAppModel.swift](../Sources/RemoteMic/BridgeAppModel.swift#L3437-L3452)：启用备用麦克风时启动该监听，并把 Fn 边沿传给 `MacMicrophoneSessionController.handleVoiceKey`。
- [MacMicrophoneSessionController.swift](../Sources/RemoteMic/MacMicrophoneSessionController.swift#L144-L151)：`beginPreparation` 在 `isBusy()` 为真时把 `isEnabled` 置为 false，并把状态改为 `.failed(.busy)`。[BridgeAppModel.swift](../Sources/RemoteMic/BridgeAppModel.swift#L830-L837) 的 `isBusy()` 包含蓝牙语音启动后的 `isStreaming` 和 `pendingBluetoothVoiceStartIdentifier`。
- [BridgeAppModel.swift](../Sources/RemoteMic/BridgeAppModel.swift#L7876-L7904)：`bluetoothBridgeDidStartVoice` 只在 `macMicrophoneState.isActive` 时拒绝蓝牙语音。备用麦克风待命（`.armed`）时 `isActive == false`，所以蓝牙语音会启动，并与随后到达的 Fn 边沿冲突。
- [BridgeAppModel.swift](../Sources/RemoteMic/BridgeAppModel.swift#L3501-L3516)：`startMacMicrophoneCapture` 还要求 `!isStreaming`，否则返回 `.inputUnavailable`，同样会停止并禁用备用麦克风。

## 根因

- 启用备用麦克风后，待命状态会监听 Fn 边沿。
- 按小米遥控器语音键时，系统同时产生两条路径：HID 映射的 Fn 边沿，以及 BLE ATVV 语音会话。
- 若 ATVV 先建立，Fn 边沿到达时 `isBusy()` 为真，备用麦克风被记为 `.failed(.busy)` 并禁用。
- 若 Fn 边沿先到，备用麦克风进入准备或收音，随后蓝牙语音被 `mac_microphone_busy` 拒绝，或 `startMacMicrophoneCapture` 因 `isStreaming` 返回 `.inputUnavailable`。
- 两种顺序都会让“备用麦克风已启用 + 按遥控器语音键”无法正常使用。按键盘 Fn 没有 ATVV 路径，所以不受影响。

## 修复

- 设备语音优先：`bluetoothBridgeDidStartVoice` 发现已启用的备用麦克风正在准备、收音或停止时，把蓝牙语音排入启动队列并让备用麦克风让出当前会话。备用麦克风停止并排空后保持待命，再启动遥控器语音。
- 忙碌时保持待命：已处于待命的备用麦克风收到语音键边沿但当前有其他语音占用时，只忽略本次边沿，不再禁用备用麦克风。用户点击启用时遇到占用仍保持原有的 `.failed(.busy)` 提示。
- 不混音：让出前先停止采集并排空，蓝牙语音在备用麦克风离开活动状态后再启动。
- 日志新增 `MAC MICROPHONE phase=ignored reason=busy entry=voice_key armed=true`、`phase=yielding reason=external_voice` 和 `ATVV STREAM phase=deferred reason=mac_microphone_yield`。
- 同步产品规范、测试手册和 TODO。

## 验证

- 自动化：`SAYALL_PRIVATE_PLATFORM_MODE=public swift test --disable-keychain --filter MacMicrophoneInputTests` → 32 项、1 个 suite 通过，覆盖忙碌时保持待命、让出活动会话并回到待命、策略判断和蓝牙语音优先顺序。
- 完整测试：`SAYALL_PRIVATE_PLATFORM_MODE=public swift test --disable-keychain` → 2006 项、138 个 suite 通过。
- 构建：`SAYALL_PRIVATE_PLATFORM_MODE=public swift build --disable-keychain` → `Build complete!`。
- 项目自检：`SKIP_SWIFT_PACKAGE_BUILD=1 scripts/test.sh` → 50 项通过、0 失败。
- 静态检查：`git diff --check`、`scripts/verify-repository-governance.sh` 通过。
- 真实设备待验收：真实小米遥控器语音键与键盘 Fn 的两种事件顺序、备用麦克风保持待命、不混音、后续 Fn 仍可用、第三方输入工具文字上屏。

## 边界

- 未读取用户现场日志，无法确认用户实际命中的是 `.busy` 还是 `.inputUnavailable`，也未在真实小米遥控器上复现。
- 本次只改变启用备用麦克风时的互斥与让出行为；未启用备用麦克风时，遥控器、手机和网页语音路径保持原样。
- 手机、网页、Apple Remote 等其他来源仍按现有互斥策略处理。
- 单元测试和构建不能替代真实遥控器、Fn 映射和第三方输入工具验收。
