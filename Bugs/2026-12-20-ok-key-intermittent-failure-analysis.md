# 小米遥控器 OK 键偶发失效或回退默认行为：普通按键链路代码分析

- 时间：2026-12-20
- 状态：已完成代码分析；根因未定案，等待现场完整 `runtime.log`；尚无代码修复
- 影响范围：macOS 27.3；SayAll 2.0.22 / 2.0.23（两版相关代码一致）；小米蓝牙语音遥控器 RC001；语音正常，OK 键映射失效或回退到遥控器默认行为，重启 SayAll 后恢复
- 功能点：RC001 普通按键 HID 上报、原生键中和、事件 tap 拦截、按钮动作解析、`KeyboardInjector` 注入
- 关联 issue：[#1394](https://github.com/HD838A/remote-mic-app/issues/1394)；同类未关闭记录：[#1114](https://github.com/HD838A/remote-mic-app/issues/1114)；2026-12-20 已在 issue 评论请求补充完整日志与现象细节
- 简单描述：用户把 OK 键映射为 `returnKey` 后，语音输入正常，但 OK 键偶发无反应；另有反馈称 OK 键回退到遥控器默认行为、其他按钮正常。重启 SayAll 可恢复，配置未改。

## 现场证据与缺口

issue #1394 的现场信息：

- macOS 27.3，SayAll 2.0.22，RC001；OK 键自定义映射为 `returnKey`，全局自定义按键映射已开启。
- 语音输入正常；测试期间软件按键累计计数正常增加；在普通文本编辑器中 OK 键也无法换行或发送。
- 蓝牙连接正常；未修改配置，完全退出并重启 SayAll 后恢复；触发条件未知。
- 后续反馈：2.0.22 与 2.0.23 都有该问题；OK 键会回退到遥控器默认行为，其他按钮没事。

附件 `SayAll-20261218.txt` 是 `public-events.json` 的 32 行事件摘录，只包含：

- 09:42 遥控器重连、音频配置恢复和连续语音会话（其中两次 `no_samples`）。
- 17:10–17:15 语音会话 `started / accepted`。
- 17:19 `remote connection stopped`、`settings load`、`environment snapshot app_launch`，对应重启 SayAll。

现有摘录没有任何普通按键链路记录：没有 `HID EDGE`、`HID GESTURE`、`HID BUTTON`、`HID ACTION failed`、`HID FILTER`、`HID CONNECTED` 或 `HID NATIVE MAPPING`。因此无法判断失效发生在 HID 上报、原生键拦截、动作解析还是合成事件注入。

“按键累计计数正常增加”发生在 `monitor.onButtonPressed` 回调中，早于动作解析与执行（`BridgeAppModel.swift:6044`，行号基于 `origin/main` `f9181c25`）。它只能证明 HID 报告到达回调，不能证明 Return 已送达前台。如果增加的是设置统计里的 OK 单项计数，可以排除 HID 设备未打开或报告完全丢失；如果只是总按键数，排除力度更弱。

09:42 的重连与约 17:15 的故障相隔约 7 小时，无法直接归因。

## 版本核对

- `v2.0.22`：`cc567f01`；`v2.0.23`：`9907ff85`；当前 `origin/main`：`f9181c25`。
- `RemoteNativeKeyMapper.swift`、`RemoteVoiceFunctionMapper.swift`、`HIDRemoteMonitor.swift`、`KeyboardEventSuppressor.swift`、`KeyboardInjector.swift`、`RemoteButtons.swift` 在 v2.0.22 与 v2.0.23 之间完全相同。
- `BridgeAppModel.swift` 在这两个版本之间有改动，但都位于 Reflections / MCP / 文档相关区域，不涉及 `applyHIDSettings`、`prepareNativeKeys`、唤醒补写或语音映射修复。
- 因此两版同时复现不是 2.0.22 到 2.0.23 的回归。原生中和相关实现（`056c6139`，2026-10-26）早于 2.0.22 就已存在。

## 代码检查

### 1. 普通按键路径与 OK 的默认绑定

- RC001 的 OK 键 HID usage 为 `0x28`（`RemoteButtons.swift:39`），对应的原生键盘事件为 keyCode 36 / Return（`RemoteButtons.swift:114`）。
- SayAll 默认就把 `.ok` 绑定为 `returnKey`（`AppSettings.swift:7219`）。如果用户配置的也是 `returnKey`，“回退到默认行为”和“正常执行”在最终输出上无法区分。
- 语音键走独立的 BLE ATVV 音频链路和 F5→Fn 系统映射。语音正常不能说明普通按键链路正常。

### 2. OK 的原生中和没有事件级兜底

`RemoteNativeKeyMapper.mappings` 会把 OK 等普通键的 usage 写入中和映射（`0x28 → 0`，`RemoteNativeKeyMapper.swift:7-13`）。但 `HIDRemoteMonitor.shouldArmNativeEvent` 的兜底范围不对称（`HIDRemoteMonitor.swift:3104-3128`）：

- TV、音量键：只要 `needsEventLevelArm` 为真，就保留事件 tap 拦截。
- 方向键：在 `directionalNativeFallbackEnabled` 开启时保留事件 tap 拦截；生产构建已默认开启。
- OK、Home、Menu、Power：`nativeKeysNeutralized == true` 时不再登记事件拦截，完全依赖原生映射生效。
- Back 键本来就没有原生键盘事件。

监听器只有在 `prepareNativeKeyMapping()` 返回成功时才把 `nativeKeysNeutralized` 置为 `true`（`HIDRemoteMonitor.swift:3132-3143`）。

因此，一旦原生中和实际失效、但 `nativeKeysNeutralized` 仍为 `true`：

- OK 的原生 Return 会直接投递到前台，表现为回退到遥控器默认行为；
- 方向键、TV、音量仍被事件 tap 拦截，函数正常；
- Back 没有原生事件，函数正常；
- Home、Menu、Power 也有同类风险，但日常使用和自定义映射频率低，不易被注意到。

这正好解释“OK 回退默认行为、其他按钮没事”的反馈。

### 3. 回读不能证明原生投递已停止，且原生中和没有健康修复

- `RemoteNativeKeyMapper.prepare()` 在服务属性回读已经等于目标映射时直接跳过写入（`RemoteNativeKeyMapper.swift:114`）；最终只凭属性回读判定 `verified`（`:117-147`），日志本身写的是 `native_delivery=unobserved`。
- 同仓库 `RemoteVoiceFunctionMapper.swift:279-286` 的注释已记录：macOS 15 及以上可能丢弃包含标点源键（TV `0x35`）的整张表，但服务属性回读仍然一致；语音映射因为先写只含语音键的单条表，所以仍能生效。原生中和表同样包含 `0x35`，没有等价保护。
- `RemoteNativeKeyMapper.isPrepared` 只写不读，没有运行期校验或修复。
- 原生中和只在 HID 设备激活（`BridgeAppModel.swift:5898`）和 `applyHIDSettings`（`:12656`）时准备。
- 唤醒恢复 `applyVoiceFunctionMappingAfterWake()` 只重写语音映射，注释明确不重建原生键中和（`BridgeAppModel.swift:5384-5400`）。
- 语音使用后的健康检查 `performVoiceMappingRepair()` 也只重写语音映射（`BridgeAppModel.swift:5513-5566`），不调用 `remoteNativeKeyMapper.prepare()`。

结果是：在 HID 服务重枚举、外部进程改写 `UserKeyMapping`、或系统丢弃合并表之后，语音映射可以被语音健康检查修好（语音继续正常），但普通键原生中和一直缺失，monitor 的 `nativeKeysNeutralized` 仍为 `true`，OK 不会被事件 tap 拦截。重启 SayAll 会重新激活设备并准备映射，因此恢复。

### 4. 另一条独立的静默注入缺口

- `.returnKey` 走 `keyPoster(36, [])`（`KeyboardInjector.swift:861-862`）。
- `postKey` 在 `CGEventSource` 或任一按键事件创建失败时直接 `return`，没有返回值、日志或重试（`KeyboardInjector.swift:2822-2833`）。
- `send` 最终仍固定返回 `finish(true)`（`KeyboardInjector.swift:1023`），HID 层会照常记录 `HID BUTTON ... action=returnKey` 成功（`HIDRemoteMonitor.swift:2388`）。

这条链路与 issue #1114 描述的问题一致：计数增加、前台收不到、语音正常、重启 App 恢复。它在当前 `origin/main` 仍未修复。

## 待验证假设

| # | 假设 | 对应现象 | 置信度 | 判别证据 |
| --- | --- | --- | --- | --- |
| H1 | OK 原生中和实际失效但 `nativeKeysNeutralized` 仍为 true，原生 Return 泄漏 | OK 回退默认行为；其他键正常；语音正常；重启恢复 | 中 | 故障后没有 `HID FILTER suppressed event=key36`；`HID CONNECTED mode=monitored`；故障前有 `VOICE FN MAPPING health phase=repair` 或 `HID NATIVE MAPPING phase=prepare result=verified written=0`；有 `HID BUTTON button=ok ... action=...` 但前台收到原生 Return |
| H2 | `KeyboardInjector.postKey` 静默失败，或 `send` 因运行期辅助功能检查提前失败 | OK 完全无反应（#1394 文本编辑器不换行） | 中 | 有 `HID BUTTON ... action=returnKey` 但无投递；或出现 `HID ACTION failed ... path=button` |
| H3 | OK 动作在计数之后被跳过（档案/方案覆盖、私有功能占用、手势状态、click-on-OK 或切换器会话） | 无反应或原生默认行为取决于中和状态 | 低 | 有 `HID EDGE pressed=ok`，但没有 `HID BUTTON`，也没有 `HID ACTION failed`；或 `HID BUTTON ... action=disabled` |
| H4 | 运行期映射解析回默认 `returnKey` 或默认档案 | 只有自定义 OK 动作不是 `returnKey` 时才能观察到 | 低 | `HID BUTTON button=ok ... action=returnKey`，但当前档案配置的是其他动作；同时查看档案切换日志 |

补充排除：issue #1270 的 HID 设备 open 被拒通常需要重启整机，重启 App 无效，与“重启 SayAll 恢复”不符，优先级低。

## 需要现场补充的日志

请提供故障前约 5 分钟到重启 SayAll 之前的完整 `runtime.log`（或通过 App 内“发送诊断信息”上传），重点字段：

- `HID CONNECTED mode=monitored|seized`
- `HID NATIVE MAPPING phase=prepare result=verified|failed ... written=... missing=...`
- `VOICE FN MAPPING health phase=check result=mismatched` / `phase=repair result=repaired`
- `HID EDGE pressed=ok`、`HID GESTURE button=ok`
- `HID BUTTON button=ok ... action=...`
- `HID ACTION failed ... path=button`
- `HID PRESS rejected ... awaiting_stable_release`
- `HID FILTER suppressed|passed_through|miss ... event=key36`、`HID FILTER phase=disabled`
- `HID DEVICE OPEN FAILED ...`

同时需要确认：

- OK 实际配置的动作是 `returnKey` 还是其他动作。
- 其他按钮是否配置了非默认动作，故障时是否仍然生效。
- “累计计数增加”指设置统计中的 OK 单项计数，还是总按键次数。
- 故障前后是否有休眠/唤醒、锁屏、蓝牙断开重连或档案切换。
- 是否同时运行 Karabiner 等其他键鼠映射工具，或多份 SayAll / 旧测试包。

## 下一步

1. 等待完整日志，按上表区分 H1–H4。
2. 若确认 H1：修复方向是普通键原生映射的健康核对与自愈，并补 OK 的事件级兜底；需同时评估与实体键盘 Return 同码的吞键窗口。
3. 若确认 H2：补 `postKey` 的失败返回与脱敏日志，并处理与 #1114 重叠的注入失败路径。
4. 在根因确认前不提交代码修复，也不把本记录表述为已修复。
