# 小米遥控器 OK 键偶发失效或回退默认行为：代码分析与修复

- 时间：2026-12-20
- 状态：已完成代码分析、状态同步与有限重试修复；自动化验证通过；待核对已上传的诊断与真实设备复测，未关闭 issue #1394
- 影响范围：macOS 27.3；SayAll 2.0.22 / 2.0.23（两版相关代码一致）；小米蓝牙语音遥控器 RC001；语音正常，OK 键映射失效或回退到遥控器默认行为，重启 SayAll 后恢复
- 功能点：RC001 普通按键 HID 上报、原生键中和、事件 tap 拦截、按钮动作解析、`KeyboardInjector` 注入
- 关联 issue：[#1394](https://github.com/HD838A/remote-mic-app/issues/1394)；同类未关闭记录：[#1114](https://github.com/HD838A/remote-mic-app/issues/1114)；2026-12-20 已在 issue 评论请求补充完整日志与现象细节
- 关联 PR：[#918](https://github.com/HD838A/remote-mic-app/pull/918)（普通组合键完整物理序列与失败上报）、[#1423](https://github.com/HD838A/remote-mic-app/pull/1423)（本记录与 HID 映射恢复）；集成分支 `fix/integrate-918-1423-20261220`
- 简单描述：用户把 OK 键映射为 `returnKey` 后，语音输入正常，但 OK 键偶发无反应；另有反馈称 OK 键回退到遥控器默认行为、其他按钮正常。重启 SayAll 可恢复，配置未改。

## 2026-12-22 补充 · 解锁后的映射恢复（#1425）

[用户补充](https://github.com/HD838A/remote-mic-app/issues/1394#issuecomment-7912933502)确认故障前休眠过，OK 执行了原生动作，其他键正常。维护者另收到 2.1.0 锁屏后复现、重启应用恢复的反馈。两次诊断上传已在 issue 中说明，尚未取得原始日志进行时序核对。发布标签 `v2.1.0`（`a967783a`）未包含 #1425。

- 修复前，`VoiceFunctionMappingWakeRecoveryPolicy` 只接受亮屏和可见的系统唤醒。先亮屏且会话仍挂起时，0.5 秒后的首次任务会因 `conditions_changed` 取消，稍后会话激活不会重新排程。仅会话重新激活也会漏掉补写。
- 在同步主线的集成版本上，`mappingRecoveryWaitsForUnlockAfterDisplayWake` 四组通知顺序有三组失败。测试使用生产挂起状态和排程策略，未模拟真实系统通知的产生。
- 现在直接在原策略中检查更新后的挂起状态。亮屏、会话激活或系统唤醒解除最后一个挂起原因时才允许排程，后两者须屏幕已亮。沿用已有任务去重和有限重试，再次挂起时取消待执行的普通键重试。唤醒任务同时检查原始语音键是否按住。
- `firstOKAfterMappingRetryUsesCustomActionAndLeavesKeyboardReturnAlone` 用模拟 HID 报告检查恢复后首次 OK 只分发一次全选，且不拦截键盘 Return。该用例不证明系统已中和遥控器原生 Return。若系统没有发出可观察的恢复通知，或用户在首轮补写前按键，仍需实机确认。
- 定向验证命令为 `SAYALL_PRIVATE_PLATFORM_MODE=public swift test --disable-keychain --disable-sandbox --filter 'BluetoothLifecycleTests|VoiceMappingHealthPolicyTests|KeyboardEventSuppressorTests|RemoteButtonsTests|ShortcutLifecycleTests'`，5 个套件共 374 项通过。移除过滤条件后全量 137 个套件共 1995 项通过，测试前后没有新增测试偏好文件。公开模式下 `swift build --disable-keychain --disable-sandbox` 通过。实机步骤见[锁屏与解锁后首次 OK](../Testing/CustomShortcutLifecycle.md)。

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

### 3. 回读不能证明原生投递已停止，且原生中和此前没有健康修复

- `RemoteNativeKeyMapper.prepare()` 在服务属性回读已经等于目标映射时直接跳过写入（`RemoteNativeKeyMapper.swift:114`）；最终只凭属性回读判定 `verified`（`:117-147`），日志本身写的是 `native_delivery=unobserved`。
- 同仓库 `RemoteVoiceFunctionMapper.swift:279-286` 的注释已记录：macOS 15 及以上可能丢弃包含标点源键（TV `0x35`）的整张表，但服务属性回读仍然一致；语音映射因为先写只含语音键的单条表，所以仍能生效。原生中和表同样包含 `0x35`，没有等价保护。
- `RemoteNativeKeyMapper.isPrepared` 只写不读，没有运行期校验或修复。
- 原生中和只在 HID 设备激活（`BridgeAppModel.swift:5898`）和 `applyHIDSettings`（`:12656`）时准备。
- 修复前，唤醒恢复 `applyVoiceFunctionMappingAfterWake()` 只重写语音映射，注释明确不重建原生键中和（`BridgeAppModel.swift:5384-5400`）。
- 修复前，语音使用后的健康检查 `performVoiceMappingRepair()` 也只重写语音映射（`BridgeAppModel.swift:5513-5566`），不调用 `remoteNativeKeyMapper.prepare()`。

结果是：在 HID 服务重枚举、外部进程改写 `UserKeyMapping` 之后，语音映射可以被语音健康检查修好（语音继续正常），但普通键原生中和一直缺失，monitor 的 `nativeKeysNeutralized` 仍为 `true`，OK 不会被事件 tap 拦截。重启 SayAll 会重新激活设备并准备映射，因此恢复。

### 4. 另一条独立的静默注入缺口

- `.returnKey` 走 `keyPoster(36, [])`（`KeyboardInjector.swift:861-862`）。
- 修复前，`postKey` 在 `CGEventSource` 或任一按键事件创建失败时直接 `return`，没有返回值、日志或重试（`KeyboardInjector.swift:2822-2833`）。
- 修复前，`send` 最终仍固定返回 `finish(true)`（`KeyboardInjector.swift:1023`），HID 层会照常记录 `HID BUTTON ... action=returnKey` 成功（`HIDRemoteMonitor.swift:2388`）。

这条链路与 issue #1114 描述的问题一致：计数增加、前台收不到、语音正常、重启 App 恢复。

## 修复（#918 与 #1423 集成）

本次只修普通按键链路中的完整物理序列、状态同步、有限重试和静默注入缺口；不改事件 tap 的按钮范围，不改变语音、蓝牙、权限、协议或发布流程。

1. **普通组合键完整物理序列与失败如实上报**（`KeyboardInjector.swift`）
   - 来自 #918：普通带修饰键的内置动作通过 `send` 内的局部 `keyPoster` 闭包直接调用 `ShortcutEventSequence.send`（修饰键按下 → 主键按下/松开 → 修饰键逆序松开）；自定义 App 键盘聚焦快捷键与 cmux 终端焦点恢复快捷键直接调用 `ShortcutEventSequence.send`，不保留通用 `postKey` 辅助函数。裸键、`.showDesktop` 与 `.appSwitcher` 保持 flags-only 路径；`.customShortcut` 维持 `main` 既有路径。
   - 来自 #1423：`KeyPoster` 改为返回 `Bool`；`send` 通过局部闭包统一汇总成功、失败与日志，删除独立的 `finishKey` 包装，不再保留旧的通用 `postKey` 辅助函数。
   - flags-only 路径 `postFlagsOnlyKey` 使用 `.hidSystemState` 无法创建完整按下/抬起事件对时，再用 Quartz 默认事件源重试一次；按下与抬起仍全部创建成功后才投递，成功投递后不重发；全部失败返回 `false`。
   - `send` 对所有按键动作返回真实结果；flags-only 失败时记录稳定日志 `KEYBOARD INJECT phase=completed result=failed reason=event_create_failed key_code=<code> user_visible_result=unknown`，HID 层随之记录 `HID ACTION failed`，不再把未提交当成成功。
2. **语音映射恢复时同时恢复普通键原生中和**（`BridgeAppModel.swift`、`HIDRemoteMonitor.swift`、`VoiceMappingHealthPolicy.swift`）
   - `applyVoiceFunctionMappingAfterWake()` 和 `performVoiceMappingRepair()` 请求现有 HID monitor 重新应用映射；实际写入由 `HIDRemoteMonitor` 自己执行。
   - `prepareNativeKeyMapping()` 在同一状态转换中更新 `nativeKeysNeutralized`、event-tap 路由和 prearm 路由，避免映射结果与事件拦截状态分离；恢复路径遍历已有 monitor 并返回状态。
   - 恢复路径复用 monitor 自己的准备逻辑时传入 `notifyOnFailure: false`，不触发设备验收失败回调，避免同一失败同时排起 `applyHIDSettings` 重建链和恢复重试链。
   - 普通键写入失败时按 0.5、1、2 秒有限重试，语音活动期间停止重试；重试挂起期间不重复记录耗尽，耗尽后重置预算，后续新的恢复事件重新获得有限重试。
   - 同一张 `UserKeyMapping` 表被重置或外部改写后，语音映射与普通键中和会一起恢复，避免“语音正常但 OK 回退默认行为”持续到重启。

## 待验证假设

| # | 假设 | 对应现象 | 置信度 | 判别证据 |
| --- | --- | --- | --- | --- |
| H1 | OK 原生中和实际失效但 `nativeKeysNeutralized` 仍为 true，原生 Return 泄漏 | OK 回退默认行为；其他键正常；语音正常；重启恢复 | 中 | 故障后没有 `HID FILTER suppressed event=key36`；`HID CONNECTED mode=monitored`；故障前有 `VOICE FN MAPPING health phase=repair` 或 `HID NATIVE MAPPING phase=prepare result=verified written=0`；有 `HID BUTTON button=ok ... action=...` 但前台收到原生 Return |
| H2 | `KeyboardInjector` flags-only 按键事件构造静默失败，或 `send` 因运行期辅助功能检查提前失败 | OK 完全无反应（#1394 文本编辑器不换行） | 中 | 有 `HID BUTTON ... action=returnKey` 但无投递；或出现 `HID ACTION failed ... path=button` |
| H3 | OK 动作在计数之后被跳过（档案/方案覆盖、私有功能占用、手势状态、click-on-OK 或切换器会话） | 无反应或原生默认行为取决于中和状态 | 低 | 有 `HID EDGE pressed=ok`，但没有 `HID BUTTON`，也没有 `HID ACTION failed`；或 `HID BUTTON ... action=disabled` |
| H4 | 运行期映射解析回默认 `returnKey` 或默认档案 | 只有自定义 OK 动作不是 `returnKey` 时才能观察到 | 低 | `HID BUTTON button=ok ... action=returnKey`，但当前档案配置的是其他动作；同时查看档案切换日志 |

补充排除：issue #1270 的 HID 设备 open 被拒通常需要重启整机，重启 App 无效，与“重启 SayAll 恢复”不符，优先级低。

本次修复覆盖：H2 的静默注入缺口，以及 H1 中由 `UserKeyMapping` 重置/外部改写导致、可从恢复路径自愈的部分。恢复结果现在会同步 HID monitor 状态，普通映射失败会有限重试。事件 tap 未增加 OK 的无差别兜底，避免在正常中和生效时吞掉实体键盘 Return；若系统丢弃合并表但属性回读仍一致，仍需现场日志确认后再单独处理。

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

## 2026-12-20 集成验证

- 定向自动化：`VoiceMappingHealthPolicyTests`、`KeyboardEventSuppressorTests`、`RemoteButtonsTests`、`ShortcutLifecycleTests`，313 项 / 4 个套件通过。合并 #918 的物理组合键回归与 #1423 的状态同步、失败上报和重试策略回归。
- 新增与合并回归：
  - `keyPosterFailureReturnsFalseAndLogsStableReason`：按键提交失败时 `send` 返回失败并记录稳定原因，不再把未提交当成功。
  - `postFlagsOnlyKeyRetriesWithDefaultSourceAfterIncompleteEventPair`：flags-only 路径的首选事件源无法创建完整事件对时改用默认事件源，按下/抬起成对投递。
  - `postFlagsOnlyKeyPostsNothingAndReturnsFalseWhenEverySourceFails`：flags-only 路径所有事件源失败时不投递半对事件并返回 `false`。
  - `ShortcutLifecycleTests`：普通内置组合键走完整物理修饰键序列，保留实体修饰键、过滤伪 Fn、失败清理并如实传播结果；裸键、`.showDesktop`、`.appSwitcher` 保持 flags-only 路径。
  - `mappingRecoveryAlsoRestoresOrdinaryKeyNeutralization`：恢复路径通过 HID monitor 重新应用普通映射并安排失败重试。
  - `nativeMappingRecoverySynchronizesMonitorEventArming`：映射结果变化后，HID monitor 的事件级拦截随状态同步。
  - `nativeMappingRecoveryReapplyDoesNotTriggerDeviceRejectionCallback`：恢复重放只更新 monitor 状态，不触发设备验收失败回调；正常准备失败仍触发原有回调。
  - `nativeMappingRetryPolicyIsFiniteAndBounded`：重试间隔为 0.5、1、2 秒，超过次数停止。
- 全量公开测试：`SAYALL_PRIVATE_PLATFORM_MODE=public swift test --disable-keychain --disable-sandbox`，1966 项 / 136 个套件通过（集成分支 `fix/integrate-918-1423-20261220`，2026-12-20）。
- 真实设备与现场验收：未完成。仍需核对报障用户的完整日志并完成 RC001 / macOS 27.3 真机复测。

## 下一步

1. 使用包含本修复的候选构建复测 issue #1394 与 2.0.22 / 2.0.23 的报障场景，并核对已上传的诊断记录。
2. 若日志确认 H1 的剩余场景（系统丢弃合并表但属性回读仍一致、事件 tap 未登记等），再单独评估 OK 的事件级兜底及实体键盘 Return 同码窗口。
3. 若 H3 或 H4 被日志确认，单独修复对应分支。
4. 在真机与现场确认前不关闭 issue #1394，也不把本记录表述为已最终修复现场问题。
