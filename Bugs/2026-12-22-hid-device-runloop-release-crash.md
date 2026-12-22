---
template: doc
theme: auto
title: HID 设备管理对象释放与设备接入回调竞争导致崩溃
subtitle: SIGSEGV in CFRunLoopAddSource ← IOHIDDeviceScheduleWithRunLoop
source: 2026-12-22 · 无线麦 SayAll 2.0.22 (561) / macOS 26.6.2
status: 设计评审中（待确认后实现）；未改动代码
---

Lead: 用户在蓝牙遥控器断线重连后遇到 `RemoteMic` 进程 `EXC_BAD_ACCESS (SIGSEGV)`。完整崩溃报告与 7 份会话日志证实：主线程在 CoreBluetooth 回调中释放 IOHID 对象，同一时刻 `sayall.hid.reports` 线程上 IOKit 正在处理设备接入并对设备执行 `IOHIDDeviceScheduleWithRunLoop`，`CFRunLoopAddSource` 访问已失效的 run loop source（地址 `0x8`）崩溃。

## 证据

### 崩溃报告

- 报告：`SayAll崩溃-2026-12-22-1303.ips`，Incident `3CE04DCE-19D7-4162-AE09-ECDEE1779491`。
- 版本：`com.hd838a.RemoteMic` 2.0.22 (561)，源码 `cc567f01`，ARM64，macOS 26.6.2 (25G83)，MacBookAir10,1。
- 启动 10:19:22 → 崩溃 13:03:38 +0800，运行 9800 秒。
- 异常：`EXC_BAD_ACCESS (SIGSEGV)`，`KERN_INVALID_ADDRESS at 0x0000000000000008`，`byte read Translation fault`，`far=0x8`。
- Faulting thread：#7 `sayall.hid.reports`（`triggered=true`）。

### Faulting thread #7 逐帧栈

```
0  __CFCheckCFInfoPACSignature +4          ← 读 0x8 崩溃
1  CFRunLoopAddSource +92
2  IOHIDDeviceScheduleWithRunLoop +88
3  __IOHIDManagerDeviceApplier +612
4  __IOHIDManagerDeviceAdded +800
5  IODispatchCalloutFromCFMessage +196
6  __CFMachPortPerform +288
7  __CFRUNLOOP_IS_CALLING_OUT_TO_A_SOURCE1_PERFORM_FUNCTION__ +60
8  __CFRunLoopDoSource1 +504
9  __CFRunLoopRun +2168
10 _CFRunLoopRunSpecificWithOptions +532
11 CFRunLoopRun +64
12 RemoteMic +2429316                      ← HIDReportRunLoop 线程闭包
13 RemoteMic +226560
14 __NSThread__start__ +732
```

### 主线程 #0 同时栈

```
0  _xzm_xzone_malloc_tiny +488
1  _dispatch_continuation_alloc_from_heap +88
2  _dispatch_root_queue_push_override +360
3  _dispatch_dispose +280
4  dispatch_release +152
5  __IOHIDManagerExtRelease +224           ← 正在释放 IOHID 对象
6  _IOHIDObjectRetainCount +208
7  _CFRelease +1328
8  RemoteMic +2311692                      ← BLE 事件回调内的 App 代码
...
17 -[CBPeripheral handleAttributeEvent:...] +208
18 -[CBPeripheral handleCharacteristicEvent:...] +108
19 -[CBPeripheral handleMsg:args:] +664
20 -[CBCentralManager handleMsg:args:] +168
```

### 会话日志

7 份 `.rmlog`（2.0.22 build 561）中只有 `session-EC940592` 被崩溃截断：02:19:22Z 启动 → 05:03:37.561Z 最后一条 seq432，无 `window_close` / `idle_timeout` 收尾，与崩溃时刻吻合。崩溃前 1 秒内：

```
05:03:36.672  HID DISCONNECTED
05:03:36.684  BLE RECOVERY_ATTEMPT started
05:03:36.970  BLE CONNECTED
05:03:37.561  PUBLIC_EVENT connection completed
05:03:37.561  REMOTE PROFILE persisted
05:03:37.561  RUNTIME PERMISSION POLL unsubscribed (subscriber_count=1 timer_stopped=false)
05:03:38.713  崩溃
```

其余 6 份会话均正常退出。日志中反复出现 `bridge_failed`（蓝牙连接失败），是另一个高频问题，不是本次崩溃。

## 崩溃机制（栈层）

崩溃栈 frame 2–5 是 **IOKit 内部**行为：`__IOHIDManagerDeviceAdded` 在 manager 登记的 run loop 收到设备接入消息时，遍历已匹配设备并对每个调用 `IOHIDDeviceScheduleWithRunLoop(device, runLoop, mode)`，后者内部调 `CFRunLoopAddSource`。App 无法在该回调内注入同步。

`CFRunLoopAddSource` 在 `__CFCheckCFInfoPACSignature` 读 `0x8` 崩溃，说明传入的 CFRunLoopSource / run loop 已失效——manager 正被另一线程 `CFRelease` → `__IOHIDManagerExtRelease` 释放，而 report run loop 线程仍在处理该 manager 已排队的 device-added 消息。两条线程对同一 IOHID 对象无同步，构成 use-after-free。

该路径由 `57367e02`（2026-11-14，PR #1037，macOS 27 device callback）一次性引入 `IOHIDDeviceScheduleWithRunLoop`。该提交同时引入了 `retiredDeviceReportBuffers`（报告 buffer 的 UAF 防护）与 `HIDReportRunLoop` 的 generation 隔离，但**没有**保护 manager / run loop 的生命周期竞争。

## 历史尝试调查（用户要求）

在系统里检索了 git 全历史、`Bugs/`、GitHub PR 与 issue，结论：**该修复方案此前从未被尝试过**。

| 调查项 | 结果 |
| --- | --- |
| `IOHIDDeviceScheduleWithRunLoop` 的引入/修改 | 仅 `57367e02`（PR #1037）一次引入；此后无改动 |
| `retiredDeviceReportBuffers`（buffer UAF 防护） | 同在 `57367e02` 引入，只保护报告 buffer，不保护 manager/runloop |
| `HIDReportRunLoop` generation | `5321f526`（2026-11-01）引入，隔离迟到的旧线程与陈旧 prearm 快照，不覆盖 IOKit 内部 device-added 回调 |
| device callback 相关 PR | #1037（引入）、#1070（device 静默保留 manager 兜底）、#1077（路径健康回归）、#1080（重建 profile monitor）——全部是报告投递/诊断，未碰 schedule/unschedule 同步 |
| 同类生命周期方案（不同路径） | `5321f526` 用会话代数 + 同临界区校验修 prearm 跨线程快照；PR #1227 / `Bugs/2026-11-26-event-tap-owner-use-after-free` 用 `passRetained` + 排空后释放修事件 tap UAF。二者是同类思路，但作用对象是 prearm / KeyboardEventSuppressor，**不是 HID device** |
| 直接针对本竞争的 PR / issue | 无。PR 搜索 `HID crash` / `IOHIDManager release` / `device callback runloop` / `EXC_BAD_ACCESS` 均无命中；issue 搜索 `HID 崩溃` / `SIGSEGV` 无命中 |
| `origin/main` 现状 | `IOHIDDeviceScheduleWithRunLoop` 与 teardown 顺序与崩溃版本一字未变，问题仍未修 |

因此下面的方案是**新方案**，仅借鉴既有同类思路，不重复已失败的尝试。

## 根因（架构层）

`HIDReportRunLoop`（`e656ad1e`，2026-10-29）为解决主线程排队 200 ms 导致的原生音量键泄漏，把**报告回调的交付**搬到了专用线程 `sayall.hid.reports`；但 `IOHIDManager` / `IOHIDDevice` 的**创建、匹配、打开、注册回调、schedule / unschedule、关闭、释放**仍留在主线程：

- `start()`：主线程 `IOHIDManagerCreate` / `SetDeviceMatching` / Register / `ScheduleWithRunLoop` / `Open`
- `stop()`：主线程 `IOHIDManagerUnscheduleFromRunLoop` / `IOHIDManagerClose` / `manager = nil`
- `deviceDidMatchOnMain` / `deviceDidRemoveOnMain` / `requestDeviceCallbackRecovery`：主线程 `IOHIDDeviceOpen` / `Close` / `Register` / `ScheduleWithRunLoop` / `UnscheduleFromRunLoop`
- 报告线程：回调里 `handleReport` / `prearmManagedNativeEvents` 也读同一批 device 属性

IOKit 的 HID 对象与其 CFRunLoopSource 是**线程亲和**的：回调在哪个 run loop 上交付，就在哪个线程上执行；同一对象的生命周期操作必须与该 run loop 串行。现状是同一组 IOHID 对象被两个线程无同步共用：

- 报告线程：`__IOHIDManagerDeviceAdded` → `__IOHIDManagerDeviceApplier` → `IOHIDDeviceScheduleWithRunLoop`
- 主线程：BLE 回调链路 → `CFRelease` → `__IOHIDManagerExtRelease`

这是**对象所有权跨线程分裂**（thread-ownership violation），不是 `stop()` 的先后顺序问题。只要主线程还能在任意时刻打开 / 关闭 / 释放这些对象、报告线程还能在同一对象的 run loop 上交付回调，窗口就存在于所有路径（设备热插拔、watchdog 重挂、monitor 重建、deinit），`stop()` 只是本次崩溃命中的一条。

## 设计评审（待确认后实施，尚未改动代码）

本设计基于 `origin/main`（`4ec8b813`，2026-12-22）核对后的最新实现：`HIDRemoteMonitor.swift` 3212 行、`HIDReportRunLoop.swift` 178 行。

### 不变量（实现与评审的验收口径）

- **I1 唯一执行线程**：所有 `IOHIDManager*` / `IOHIDDevice*` API 调用（Create / SetDeviceMatching / Register* / ScheduleWithRunLoop / UnscheduleFromRunLoop / Open / Close / GetProperty）以及回调 buffer 的注册、注销、释放，只发生在报告 run loop 线程（`sayall.hid.reports`）。专用线程启动失败沿用现有回退时，该线程就是主线程。
- **I2 IOHID 引用只在 owner 线程**：`IOHIDManager` / `IOHIDDevice` 的强引用只由报告线程独占的 `HIDReportOwner` 持有；主线程不持有、不 retain、不 release 这些对象。跨线程只传值。
- **I3 回调与 teardown 串行**：teardown 是报告线程上的一个普通任务，排在已排队 / 正在执行的回调之后；不存在「回调执行中，另一线程释放对象」。
- **I4 跨线程方向**：报告线程 → 主线程只允许 `DispatchQueue.main.async`；主线程 → 报告线程用有界的 `performAndWait`，且主线程等待期间不持有报告线程需要的锁。
- **I5 值是唯一跨界数据**：`HIDDeviceDescriptor { token, locationID, fingerprint }` 与结果枚举；`token` 为设备指针位模式（沿用 `deviceReportPointer`）。token 失效（设备已移除 / 已丢弃）时，owner 命令返回 `.unknownDevice`，主线程记日志后忽略。

### 改动 1：`HIDReportRunLoop` 增加任务入口

新增三个 API（不改动现有 start / stop 语义）：

```swift
var isCurrentThread: Bool { get }
@discardableResult
func perform(_ work: @escaping () -> Void) -> Bool          // 异步投递；未运行返回 false
func performAndWait<T>(_ work: @escaping () -> T, timeout: TimeInterval = 2) -> T?  // 同步；未运行/超时返回 nil
```

- 实现：`perform` 用 `CFRunLoopPerformBlock(runLoop, CFRunLoopMode.commonModes.rawValue, work)` + `CFRunLoopWakeUp`；`performAndWait` 用结果盒 + `DispatchSemaphore` 等待。
- 已在报告线程上调用 `performAndWait` 时**内联执行**（避免自锁）；`isCurrentThread` 用已保存的 `thread` 身份比较。
- 超时：返回 `nil` 并给待执行任务置 aborted 标志（未开始则跳过）；若任务已开始执行，它由报告线程自行完成。**超时分支主线程不释放任何 IOHID 对象**，只记日志。
- 回退模式（专用线程起不来、manager 调度到主 run loop）：报告线程 = 主线程，monitor 的调度辅助函数直接内联执行 body；行为与现在一致。

### 改动 2：新增 `Sources/RemoteMic/HIDReportOwner.swift`（报告线程独占）

把现有散落在 `HIDRemoteMonitor` 里的 IOKit 状态与全部 IOKit 调用收进这个类；每个公开方法入口 `assert` 当前在 owner 线程（debug 断言，release 无开销）。不再需要 `deviceReportLock`（owner 线程独占）；`reportDeduplicationCache` / `pathHealth` 本来只在报告线程使用，归入同一线程域。

**owner 持有**：`manager`、`activeDevice`、`probedDevices`、`pendingMatches: [UInt: IOHIDDevice]`（新增：匹配回调到主线程决策之间持有设备引用）、`scheduledReportRunLoop`、`deviceReportCallbackRunLoop`、`deviceReportRegistrations`、`deviceReportPointers`、`retiredDeviceReportBuffers`、`usesDeviceReportCallback`、`logger`。

**owner 方法（均只在 owner 线程调用；主线程经 `performAndWait` 调用）**：

| 方法 | 行为 | 返回 |
| --- | --- | --- |
| `start(context:)` | Create → SetDeviceMatching → 注册 3 个 manager 回调 → Schedule 到 `CFRunLoopGetCurrent()` → Open；失败则块内 Unschedule 并释放 | `IOReturn` |
| `stop()` | unregisterAllDeviceReportCallbacks → 关 probed / active / pending → Unschedule(manager, 当前 run loop) → Close → 全部置 nil → 末尾释放 retired buffers | `StopOutcome(hadActiveDevice: Bool)` |
| `descriptor(for:)` | 读 `locationID` / `fingerprint`（`IOHIDDeviceGetProperty`，owner 线程） | `HIDDeviceDescriptor` |
| `registerPendingMatch(_:)` | `pendingMatches[token] = device`（retain）并返回 descriptor | `HIDDeviceDescriptor` |
| `discardPendingMatch(token:)` | 移除并释放 pending 设备 | `Void` |
| `containsProbedDevice(token:)` | 保留现有 `guard !probedDevices.contains` 顺序 | `Bool` |
| `probeDevice(token:)` | `IOHIDDeviceOpen(monitor)` → 成功后注册 device 回调 + 入 `probedDevices`；消费 pending token | `ProbeOutcome`（`alreadyProbed` / `opened` / `openFailed(IOReturn)` / `unknownDevice`） |
| `promoteProbedDevice(token:)` | 从 probed 移出选中设备 → 注销并关闭其余 probed → 设为 active | `Bool` |
| `activateDevice(token:, allowManagerFallback:)` | `IOHIDDeviceOpen(seize)`；失败再 `IOHIDDeviceOpen(monitor)`；成功按需注册 device 回调并设 active；消费 pending token | `ActivationOutcome`（`seized` / `monitored(seize, monitor)` / `managerReportFallback(seize, monitor)` / `openFailed(seize, monitor)` / `unknownDevice`） |
| `handleRemoval(device:)` | 与 active / probed / pending 比较（token / CFEqual）→ 注销回调 → `IOHIDDeviceClose` → 清 table | `RemovalOutcome`（`activeRemoved` / `probedRemoved` / `ignored`） |
| `hasDeviceReportCallback(token:)` | `deviceReportPointers.contains(token)` | `Bool` |
| `recoverDeviceCallbackIfNeeded()` | watchdog：检查 `usesDeviceReportCallback` / `activeDevice` → 注销 + 重挂 device 回调（在原报告线程内延迟执行） | `RecoveryOutcome` |

所有日志 / `updateStatus` / `deviceFingerprint` / `activeDeviceIsSeized` / `nativeKeysNeutralized` 等主线程状态仍留在 `HIDRemoteMonitor` 主线程侧。

### 调用路径迁移

| 入口 | 现在 | 改后 |
| --- | --- | --- |
| `start()` | 主线程 Create/Register/Schedule/Open | 主线程权限检查、`eventSuppressor.start()` 后调 `onOwnerThread { owner.start(context:) }`；main 按结果写日志 / 状态；失败路径 `reportRunLoop.stop()` + `eventSuppressor.stop()` 保留 |
| `stop()` | 主线程 unregister/close/unschedule/close manager | 主线程先 `prearmSession.end()` 等既有清理并置 `isMonitoring = false` → `onOwnerThread { owner.stop() }`（与回调串行）→ 主线程按 `hadActiveDevice` 清 `deviceFingerprint` / `activeDeviceIsSeized` → `reportRunLoop.stop(waitTimeout:)` join |
| `deviceDidMatch`（回调，报告线程） | `passRetained(device)` + main.async，主线程读属性、open | 报告线程 `owner.registerPendingMatch(device)` 得 descriptor → `DispatchQueue.main.async` 只传 `result + descriptor` |
| `deviceDidMatchOnMain` | 用 `device` 读位置 / 指纹，调 probe / activate | 用 descriptor 的 `locationID` / `fingerprint` 做判定；决定后经 owner 命令 `activate` / `probe`；拒绝时 `discardPendingMatch(token)` |
| `probeDevice` / `activateDevice` / `promoteProbedDevice` | 主线程做 IOKit open / close / 注册 / active 切换 | 主线程先 `prepareNativeKeyMapping()`（主线程状态与 `RemoteNativeKeyMapper` 不动）与 `containsProbedDevice` 预检 → owner 命令执行 IOKit 部分 → 主线程按 outcome 更新状态 / 日志 |
| `deviceDidRemove`（回调，报告线程） | 切主线程比较 / 注销 / Close | 报告线程直接 `owner.handleRemoval(device)` → main.async 只做 `resetInputState()` / 状态 / UI / 日志 |
| `handleReport`（回调，报告线程） | 切主线程时 `passRetained(device)`，主线程再读属性 | 报告线程读一次 descriptor（`prearm` 与主线程处理共用同一份值）→ main.async 传 descriptor，不再把 `IOHIDDevice` 传给主线程 |
| `handleReportOnMain` | 参数 `device: IOHIDDevice`，内部读属性 / promote / activate | 参数改为 descriptor + token；`manager != nil` 改为主线程 `isMonitoring`；其余业务逻辑不动 |
| `requestDeviceCallbackRecovery` | `DispatchQueue.main.async` 到主线程做 unregister/register | 在报告 run loop 上排一个任务（`reportRunLoop.perform`）执行 `owner.recoverDeviceCallbackIfNeeded()`；回退模式用 `DispatchQueue.main.async` |
| `startPermissionMonitor` 的 `manager != nil` | 主线程读 owner 状态 | 主线程 `isMonitoring` 标志 |
| `deinit` | `reportRunLoop.stop` + 释放 buffers | 取局部 `owner`（不捕获 `self`）→ 若在运行 `reportRunLoop.performAndWait { owner.stop() }` → `reportRunLoop.stop(waitTimeout: 0.5)`；回退模式在主线程内联 |

`HIDRemoteMonitor.locationID(for:)` / `fingerprint(for:)` 两个静态读取工具保留签名（`AppleSiriRemoteAdapter`、`RemoteDeviceNameReader` 也在用）；monitor 内部对它们的调用只在 owner 线程（descriptor / prearm），主线程代码不再持有 `IOHIDDevice`，无法再调。

### 并发 / 死锁 / 失败路径

- **死锁**：主线程 `performAndWait` 等待报告线程时，报告线程可能正在回调里，但回调只做 `DispatchQueue.main.async`（不阻塞）→ 不会反向等主线程。源码门禁断言 owner 与报告线程路径不含 `DispatchQueue.main.sync`。
- **锁序**：`deviceReportLock` / `reportDeduplicationLock` 随单线程归属删除；保留的 `prearmSession` 锁只在主线程 `refreshPrearmRouting` 的短暂调用与报告线程 prearm 临界区内使用，主线程等待报告线程时不持有它。
- **`stop()` 超时**：owner 任务 2 s 超时返回 nil 时，主线程不释放任何对象；仍执行既有有界 `reportRunLoop.stop(waitTimeout:)`，失败仅日志说明线程未退出（对象继续归 owner 线程，不产生 UAF）。
- **回退主 run loop 模式**：`reportRunLoop.start()` 返回 nil 时沿用现有回退（manager 调度到 `RunLoop.main`，回调在主线程）；`onOwnerThread` 在该模式直接内联，行为等价于现状。
- **设备被移除后的陈旧命令**：owner 表里查不到 token → `.unknownDevice` → 主线程记录 `HID DEVICE rejected reason=device_gone` 并返回。
- **已有生命周期契约不变**：回调 context 仍是 `Unmanaged.passUnretained(monitor)`，要求调用方在释放 monitor 前先 `stop()`（`BridgeAppModel.stopHIDMonitors()` 现状如此）；本次不扩大 monitor 对象自身的生命周期约定。

### 明确不做 / 不改变

- 不改 HID 报告投递策略、去重 / 路径健康判据、按键映射、BLE / ATVV、音频、UI、`prepareNativeKeyMapping` 与 `RemoteNativeKeyMapper`。
- `RemoteVoiceFunctionMapper` 的 `IOHIDEventSystemClient`、`RemoteDeviceNameReader` / `AppleSiriRemoteAdapter` 自建 manager 的路径是各自调用线程上的局部对象，不属于 monitor 的 manager / device 所有权，本次不动。
- 不引入 IOKit 假后端；行为回归依赖 executor 单测 + 源码门禁 + 现有 simulated 用例 + 实机验收（真实 race 无法在单测中复现）。

### 测试计划

- `HIDReportRunLoopTests` 新增：`performAndWait` 在 `sayall.hid.reports` 上执行并返回值；同线程重入内联不锁死；未启动 / 已停返回 nil；`perform` 异步执行且在后续 `performAndWait` 之前完成；**串行性**（先排一个阻塞中的 `perform` 模拟回调，另一线程 `performAndWait` 必须等它结束后才执行，证明 teardown 等待在途回调）；停止后 `perform` 返回 false。
- 新增源码门禁测试：`HIDRemoteMonitor.swift` 不再出现 `IOHIDManagerCreate/SetDeviceMatching/Register/ScheduleWithRunLoop/UnscheduleFromRunLoop/Open/Close` 与 `IOHIDDeviceOpen/Close/ScheduleWithRunLoop/UnscheduleFromRunLoop/RegisterInputReport`；`HIDReportOwner.swift` 不得出现 `DispatchQueue.main`；`HIDRemoteMonitor.swift` 不再出现 `passRetained(device)` / `takeRetainedValue()`。
- 回归：`HIDRemoteMonitor.stop()` 对未启动 monitor 的幂等调用安全；全量公开测试；governance（bash）与 boundaries（zsh）脚本；反向验证（把任一 IOKit 调用挪回主线程 → 门禁测试变红 → 恢复复跑通过）。
- 实机验收：RC003 反复断线 → 重连 → 切换档案 ≥100 次；用户触发条件是 BLE 断线重连，必须覆盖。

### 待确认

1. 设计方向：报告线程单一所有权 + `HIDReportOwner` 独立类型 + 跨线程只传 descriptor/token + 有界 `performAndWait`。
2. 是否同意随本次删除 `deviceReportLock` / `reportDeduplicationLock`，并把 `retiredDeviceReportBuffers` 的释放收进 owner 线程 teardown（单线程下 unregister 与回调串行，不再需要跨线程延迟释放）。
3. `performAndWait` 默认超时 2 秒是否合适（超时只记日志、不释放对象）。

## 边界

- 本修复只改变 IOHID 对象的线程归属与生命周期执行域，不改变 HID 报告投递、按键映射、BLE / ATVV 语义或 UI。
- 不引入有界泄漏兜底；线程停止失败时按现有 `stop(waitTimeout:)` 语义报告，不释放仍在使用的对象。
- 真实设备与 TCC 权限变化不在自动化覆盖范围。
- 3 份历史崩溃（`RemoteMic-2026-12-16-231743.ips`、`RemoteMic-2026-12-21-124846.ips`、`RemoteMic-2026-12-21-164041.ips`）是另一个 bug：faulting thread 为音频队列线程，栈为 `objc_msgSend` → `AVAudioIOUnit::IOUnitPropertyListener`，异常为指针认证失败（PAC），与本 bug 无关，应单独记录。
- 本次仅设计评审，未改动代码、未提交、未开 PR。

