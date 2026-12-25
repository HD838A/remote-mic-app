# 重连或服务重建后原生键中和未重写，导致 OK 自定义动作双发

- 时间：2026-12-25
- 状态：候选修复，自动化通过；评审补充已限制语音键按住期间的额外重写；真实遥控器与 macOS 14/27 现场待验收
- 影响范围：macOS；小米 RC001/RC003；自定义映射开启；OK 等依赖 `UserKeyMapping` 源头中和的普通键；BLE 重连、HID 服务重建、锁屏解锁或系统唤醒后的首次按键
- 功能点：`RemoteNativeKeyMapper`、`HIDRemoteMonitor` 普通键原生中和、OK 键自定义动作执行
- 关联记录：[`2026-12-20-ok-key-intermittent-failure-analysis.md`](./2026-12-20-ok-key-intermittent-failure-analysis.md)（#1394 / #1425）

## 现象

用户提供另一台 Mac 的会话日志（SayAll `2.1.0 build 625`，源码 `4ba807f3`，macOS 14 x86_64）：启动时只写入一次普通键原生中和表（`HID NATIVE MAPPING phase=write ... desired=11 readback=11`，`written=1`），随后 BLE 重连并重建监听时全部变成 `HID NATIVE MAPPING phase=prepare result=verified ... written=0`。用户描述该机 OK 键会执行两次（原生回车 + 自定义动作）。

同一批现场会话（2.0.20 / 2.0.21 / 2.0.22 / 2.0.24，macOS 14 x86_64 与 macOS 27 arm64）直接记录了双发链路：

```text
HID REPORT accepted ... buttons=ok
HID EDGE pressed=ok
HID FILTER miss type=10 event=key36 edge=down armed=false pending=0
HID GESTURE button=ok path=raw mode=once
HID BUTTON button=ok trigger=singleClick action=returnKey
```

`HID FILTER miss ... event=key36` 表示遥控器 OK 的原生 Return 已到达事件 tap，但没有被拦截，随后系统原生 Return 和 App 注入的配置动作各执行一次。对照同一会话较早的 OK 按键：重连/重建前没有 `key36` 泄漏，重建后出现；期间 `HID PERMISSIONS input=true accessibility=true` 未变化，`HID NATIVE MAPPING phase=prepare` 均报 `verified` 但 `written=0`。

证据缺口：用户本次提供的 2026-12-25 会话日志本身没有 OK 按键记录，只能证明重连后 `prepare` 跳过写入；双发的直接按键证据来自同批其他现场会话。该机当前构建仍需实机复验。

## 根因

### 1. 回读一致被误当成内核投递表已生效

`RemoteNativeKeyMapper.prepare()` 在写入前有短路：

```swift
if matches(nativeMappings(in: current), desiredMappings) { continue }
```

`UserKeyMapping` 回读读取的是 HID 服务上保存的属性，不是内核 `IOHIDKeyboardFilter` 的内存投递表。HID 服务重建、BLE 重连或唤醒后，内存投递表从空开始，而属性回读仍可能保留旧值。此时跳过写入会让 `prepare()` 返回 `verified`、`written=0`，但普通键的原生事件并未被中和。

`HIDRemoteMonitor.shouldArmNativeEvent(for:)` 对 OK/Home/Menu/Power 只在 `nativeKeysNeutralized == false` 时登记事件 tap 拦截。`prepareNativeKeyMapping()` 根据回读把 `nativeKeysNeutralized` 置为 `true`，于是事件 tap 不拦截 OK 的原生 keyCode 36；原生 Return 直接投递，同时 App 执行 OK 的自定义动作，形成双发。

### 2. 之前的 #1425 修复为什么没有修好

#1425 增加了唤醒/语音修复时调用 `reapplyNativeKeyMappings()`、失败重试和 `nativeKeysNeutralized` 状态同步，但这些路径最终仍调用 `RemoteNativeKeyMapper.prepare()`。由于上述短路，服务重建后回读一致时 `prepare()` 仍然跳过写入并返回 `verified`，恢复链实际是空操作（现场日志中对应 `written=0`）。

### 3. 测试为什么仍然通过

- `RemoteNativeKeyMapperTests.neutralizesOrdinaryRemoteKeysBeforeAnyReportAndIsIdempotent` 明确断言第二次 `prepare()` 后 `device.writes == 1`，把“回读一致就跳过写入”当成正确行为锁定。
- `KeyboardEventSuppressorTests.nativeMappingRecoverySynchronizesMonitorEventArming`、`firstOKAfterMappingRetryUsesCustomActionAndLeavesKeyboardReturnAlone`、`nativeMappingRecoveryReapplyDoesNotTriggerDeviceRejectionCallback` 注入的是返回 `Bool` 的 `prepareNativeKeys` 闭包，不执行真实的 `RemoteNativeKeyMapper.prepare()`，也不模拟内核投递表清空。
- `RemoteNativeKeyMapperTests.everyActivationRequiresFreshVerifiedMappings` 使用真实 mapper，但测试服务只模拟属性读写，不区分“属性回读”和“内核投递表”；连接模拟设备不经过真实 `IOHIDKeyboardFilter`。
- 模拟 HID 报告直接进入 `handleSimulatedReport`，不会产生真实系统原生 Return 事件，因此无法暴露双发。

## 修复

- `Sources/RemoteMic/RemoteNativeKeyMapper.swift`：删除 `prepare()` 中“回读一致就跳过写入”的短路，默认每次 `prepare()` 都向每个目标服务重新写入完整普通键中和表。写入仍保留语音键、电源键和外部映射；仍按回读校验，失败时回滚已写入服务；恢复记录与外部映射保留逻辑不变。这样每次设备激活、重连、服务重建和唤醒恢复都会重新建立内核投递表。
- `Sources/RemoteMic/BridgeAppModel.swift`：`prepareNativeKeys` 闭包与 `applyVoiceFunctionMapping` 在语音键按住期间（`VoiceMappingHealthPolicy.voiceKeyIsActive`）向 `prepare` 传入 `rewriteMatchingMappings: false`，回读一致时不再额外重写整张 `UserKeyMapping` 表，避免打断已按住的键；回读不一致时仍写入。
- `Tests/RemoteMicTests/RemoteNativeKeyMapperTests.swift`：
  - 更新原幂等用例，断言第二次 `prepare()` 仍重新写入。
  - 新增 `serviceRebuildClearsDeliveryMapAndPrepareRewritesWhenReadbackStillMatches`：模拟服务重建后内核投递表为空、属性回读仍一致，`prepare()` 必须重新写入并恢复投递表。
  - 新增 `activationAfterServiceRebuildRewritesNativeMappings`：通过 `HIDRemoteMonitor.connectSimulatedDevice` 模拟重连激活，确认重连时再次写入。
  - 新增 `activeVoiceCanSkipOnlyMatchingRewriteAndStillWritesMismatch`：语音键按住期间回读一致时跳过额外写入，回读不一致时仍写入。
- `Tests/RemoteMicTests/VoiceMappingHealthPolicyTests.swift`：更新设备激活接线断言，锁定语音键按住期间只按需写入、不额外重写整表。

## 评审补充（2026-12-25）

Review 发现第一版无条件每次 `prepare()` 重写整表会让语音键按住期间的设备重新接管也写入 `UserKeyMapping`。该表包含语音键映射，而 `VoiceMappingHealthPolicy` 与 #1294 的现场结论已说明，语音进行中多写映射可能打断已按住的键。

- 修正为 `prepare(additionalSources:rewriteMatchingMappings:)`：默认 `true`，保持正常激活、重连、服务重建和恢复时强制重写；仅在语音键按住期间由 `BridgeAppModel` 传入 `false`，回读一致时保持既有投递状态，回读不一致时仍写入。
- 残余边界：若 HID 服务恰在语音键按住期间重建且属性回读仍一致，本次会跳过重写；语音结束后的下一次激活、重连或恢复仍会强制重写。该窗口与 #1294 保持原有行为，需真机日志确认。

## 验证

- 定向：`SAYALL_PRIVATE_PLATFORM_MODE=public swift test --disable-keychain --filter 'RemoteNativeKeyMapperTests|RemoteVoiceFunctionMapperTests|KeyboardEventSuppressorTests|VoiceMappingHealthPolicyTests|RemoteButtonsTests|BluetoothLifecycleTests|ShortcutLifecycleTests'`：**410 tests / 7 suites passed**。
- 全量公开：`SAYALL_PRIVATE_PLATFORM_MODE=public swift test --disable-keychain`：**2014 tests / 138 suites passed**。
- 公开构建：`SAYALL_PRIVATE_PLATFORM_MODE=public swift build --disable-keychain`：通过。
- 静态检查：`scripts/verify-repository-governance.sh`、`scripts/check-repository-boundaries.sh`、`git diff --check`：通过。

## 真实设备验收边界

- 自动化只证明 `prepare()` 在正常激活/重连/恢复时会重写、语音键按住期间回读一致时不额外重写，以及重连激活路径会触发重写；不能证明目标 Mac 的 `IOHIDKeyboardFilter` 已实际停止投递原生 Return。
- 仍需在 RC001/RC003 与 macOS 14/27 真机执行：开启自定义映射，将 OK 设为非 `returnKey` 的动作（例如全选或自定义快捷键），经过 BLE 断开重连、锁屏解锁、系统唤醒和重启 App 后各按一次 OK，确认只执行一次配置动作、没有额外 Return，实体键盘 Return 仍可用。
- 复验日志应看到正常设备激活/重连/恢复的 `HID NATIVE MAPPING phase=prepare result=verified ... written=1`，并且 OK 按下时不再出现 `HID FILTER miss type=10 event=key36 edge=down`。语音键按住期间的设备重新接管若回读一致，允许 `written=0`；语音结束后的激活、重连或恢复仍必须 `written=1`。若正常路径仍出现 `written=0` 或 `key36` miss，应保留日志继续定位。
