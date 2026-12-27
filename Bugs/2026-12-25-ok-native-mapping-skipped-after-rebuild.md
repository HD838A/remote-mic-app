# 重连或服务重建后原生键中和未重写，导致 OK 自定义动作双发

- 时间：2026-12-25
- 状态：修复已合入 `main`（#1462）；2026-12-26 build 678 小米 RC001 真机复验 OK/TV 正常；锁屏解锁、系统唤醒与 RC003 待补
- 影响范围：macOS；小米 RC001/RC003；自定义映射开启；OK 等依赖 `UserKeyMapping` 源头中和的普通键；内核丢弃含标点源键的整表，或 HID 服务重建、锁屏解锁、系统唤醒后的首次按键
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

## 受影响设备与按键

| 遥控器 | 按键 | 情况 |
| --- | --- | --- |
| 小米 RC001 / RC003 | OK | 已确认报障。现场日志为 RC001；开启自定义映射时，OK 同时触发自定义动作和原生 Return（keyCode 36）。 |
| 小米 RC001 / RC003 | Home、Menu、Power | 同机制潜在风险。这三个键依赖内核中和表，没有事件 tap 兜底；整表被丢弃时会泄漏原生事件。现场未单独报障，本次修复一并覆盖。 |
| 小米 RC001 / RC003 | TV | 不是报障键。TV 源码 `0x35` 是标点源键，是内核整表被丢弃的诱因；TV 有事件 tap 兜底，修复后不再进入内核中和表，继续由事件 tap 拦截。 |
| 小米 RC001 / RC003 | 方向键、音量加/减 | 有事件 tap 兜底；日志中方向键原生事件被成功拦截，未报双发。 |
| 小米 RC001 / RC003 | 返回、语音键 | 返回键没有原生键盘事件；语音键走单独的 F5 → Fn 映射，不在此表。 |
| Apple Siri Remote、Chromecast 遥控器 | 全部 | 不经过这套小米普通键映射表，不受影响。 |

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

## 后续根因确认与修复（2026-12-25）

build 677（source `dd4691e6`，已包含 #1459/#1460）的新日志显示 5 次 `HID NATIVE MAPPING phase=prepare` 全部 `written=1 readback=11`，但 07:07:36 按遥控器左键时仍出现原生 key123 被事件 tap 抑制（`HID FILTER arm` / `HID FILTER suppressed event=key123`）。OK 按键前没有 arm 窗口，泄漏的 key36 不会产生 `HID FILTER miss` 日志。这证明属性写入和回读成功，但内核投递表仍未应用普通键中和。

对照 2.0.24 build 612（2026-12-18，macOS 14 x86_64，source `528a3c92`）日志：同样 `HID NATIVE MAPPING phase=write ... desired=11 readback=11` 和 `HID CONNECTED mode=monitored`，并直接出现 `HID FILTER suppressed event=key125/key126` 与 `HID FILTER miss ... event=key36`。2.0.23 到 2.1.2 的映射表和写入逻辑除 #1459/#1460 外相同，说明该问题不是 2.1.2 新引入；当时 OK 多配置为 `returnKey`，双发不如自定义快捷键明显。

[`2026-12-20-ok-key-intermittent-failure-analysis.md`](./2026-12-20-ok-key-intermittent-failure-analysis.md) 已记录同仓库 `RemoteVoiceFunctionMapper` 的规避：部分 macOS 版本会丢弃含字母或标点源键（TV `0x35`）的整张 `UserKeyMapping` 表，但属性回读仍然一致；语音映射因为先写只含语音键的单条表而保留。现场日志中 `HID PERMISSIONS input=true accessibility=true`，丢弃仍发生，具体触发条件未在真机确认；本次让普通键中和表也避开标点源键。

修复：

- `RemoteNativeKeyMapper` 把 TV 键 `0x35` 从内核中和表中排除：`kernelMappings` 默认包含 10 项且不含 `0x35`。TV 仍记为 owned 源，由现有事件 tap 兜底（`shouldArmNativeEvent` / `prearmsNativeEvent`）处理，并在退出时恢复外部原始映射；内核中和返回失败时回滚也恢复原有 TV 映射。
- `prepare()` 升级迁移时移除旧版本留下的 `0x35 → 0` 中和项，保留并恢复外部原始 TV 映射；普通键中和表写入和回读校验按 10 项执行，不含标点源键。
- 新增 `kernelTableExcludesTVPunctuationAndCleansLegacyNeutralMapping` 与 `readbackFailureRollsBackLegacyTVAndExternalMappings` 回归；更新 legacy 记录用例与测试期望为 `kernelMappings`。

## 验证

- 定向：`SAYALL_PRIVATE_PLATFORM_MODE=public swift test --disable-keychain --filter 'RemoteNativeKeyMapperTests|RemoteVoiceFunctionMapperTests|KeyboardEventSuppressorTests|VoiceMappingHealthPolicyTests|RemoteButtonsTests|BluetoothLifecycleTests|ShortcutLifecycleTests'`：**412 tests / 7 suites passed**。
- 全量公开：`SAYALL_PRIVATE_PLATFORM_MODE=public swift test --disable-keychain`：**2016 tests / 138 suites passed**。
- 公开构建：`SAYALL_PRIVATE_PLATFORM_MODE=public swift build --disable-keychain`：通过。
- 静态检查：`scripts/verify-repository-governance.sh`、`scripts/check-repository-boundaries.sh`、`git diff --check`：通过。

## 真机复验（2026-12-26，build 678）

2026-12-26 会话日志：SayAll `2.1.2 build 678`，连接小米 `RC001`（`BLE MODEL identified=rc001 modelNumber=RC001`）。用户现场操作确认 OK 不再双发、TV 没有泄漏。

- `family=xiaomi` 共 8 次内核中和表写入，全部 `desired=10 readback=10 missing=none`，没有 `desired=11`，确认升级后旧 `0x35 → 0` 中和项已清除。
- 方向键有 52 次 `HID FILTER arm events=key123/key124`（按下和松开均计），没有一条 `HID FILTER suppressed event=key123/124`。对比 build 677 日志中的 `suppressed event=key123`，说明内核中和表已在源头拦截普通键原生事件，而不只是属性回读一致。
- TV 键按下 3 次；每次记录 `HID FILTER arm events=key10+key50`，按下/松开共 6 次 `HID FILTER suppressed event=key50`；每次只启动一次 App Switcher，没有原生标点泄漏。
- OK 键按下 8 次：4 次 `action=screenshot` 各产生一次 `HID BUTTON` 和一次 `ACTION FEEDBACK result=success`；3 次确认 App Switcher 各确认一次；1 次 Onboarding 正常抑制。没有重复动作，没有 `HID FILTER miss`，没有 `key36`。
- 语音会话期间 2 次 `phase=prepare result=verified ... written=0`；语音结束后恢复 `written=1`，符合语音按住期间不额外重写整表的设计。

未覆盖：该会话没有记录锁屏解锁和系统睡眠唤醒；OK 当前配置为 `screenshot`，未覆盖文本编辑器中的任意自定义快捷键；未测试 RC003；日志未包含 macOS 版本字段。

## 合入记录

- PR #1459（合并提交 `0eda2d16`）：每次激活重写普通键原生中和表，移除回读一致时的写入短路。
- PR #1460（合并提交 `671f93a8`）：语音键按住期间回读一致时不额外重写整表。
- PR [#1462](https://github.com/HD838A/remote-mic-app/pull/1462)（合并提交 `0862c1f7`）：普通键内核中和表排除 TV 标点源键 `0x35`，升级时清理旧的 `0x35 → 0` 中和项。

## 真实设备验收边界

- 自动化只证明内核合表排除 `0x35`、升级时清理旧 `0x35 → 0`、外部 TV 映射可恢复，以及服务重建/重连/语音按住路径的写入策略；2026-12-26 build 678 的 RC001 真机日志已补充证明内核表在方向键、OK、TV 上按预期生效。
- 已完成：RC001 在 build 678 冷启动、连接与重连、语音会话前后，以及 OK、TV、方向、返回和电源按键的现场复验。
- 仍需补：RC003 与 macOS 14/27 跨版本矩阵；锁屏解锁和系统睡眠唤醒后按 OK/TV；将 OK 设为文本编辑器中的自定义快捷键（本次为 `screenshot`）；实体键盘 Return、方向键和音量键对照。
- 复验日志应看到正常设备激活/重连/恢复的 `HID NATIVE MAPPING phase=prepare result=verified ... desired=10 readback=10 written=1`（默认无外部映射），并且写入的 `UserKeyMapping` 不含 `0x35`；OK 按下时不再出现 `HID FILTER miss type=10 event=key36 edge=down`。语音键按住期间的设备重新接管若回读一致，允许 `written=0`；语音结束后的激活、重连或恢复仍必须 `written=1`。若正常路径仍出现 `written=0` 或 `key36` miss，应保留日志继续定位。
