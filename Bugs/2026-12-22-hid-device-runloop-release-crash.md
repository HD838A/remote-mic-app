---
template: doc
theme: auto
title: 蓝牙重连时 HID 设备调度崩溃与会话释放竞争
subtitle: SIGSEGV in CFRunLoopAddSource ← IOHIDDeviceScheduleWithRunLoop
source: 2026-12-22 · 无线麦 SayAll 2.0.22 (561) / macOS 26.6.2
status: 候选修复，待实机验证
---

Lead: 蓝牙遥控器重连时，报告线程正在处理新设备，主线程同时在释放 HID manager。已确认旧实现允许两个操作并发。现场栈没有给出两个 manager 的实例身份，无法单凭地址 `0x8` 确认同一对象发生了释放后访问。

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

## 代码核对

- `cc567f01` 和 `4ec8b813` 的相关生命周期代码相同。旧版 `HIDRemoteMonitor` 在主线程创建和关闭 manager，在报告线程交付接入、移除与报告。主线程在请求线程退出前就能释放 manager。重建时 `BridgeAppModel.stopHIDMonitors()` 随后移除 monitor 的强引用。
- 现场为 macOS 26.6.2，只启用 manager 回调。[Apple 文档](https://developer.apple.com/documentation/iokit/1438409-iohidmanagerschedulewithrunloop)说明 manager 的调度会传播到新枚举的设备。栈中是系统的 device-added 路径。不能据此认定为 #1037 引入的 macOS 27 设备回调导致。
- 历史三次音频队列崩溃的故障栈位于 `AVAudioIOUnit`，本次不处理。

## 复现实验

在 macOS 27.3 上用 `swift -` 运行最小实验。先 signal 一个 RunLoop source，再提交 block。三次都是 block 先运行。提交 block 无法证明所有待处理的 source 已经执行。

旧版 `HIDReportRunLoop` 中，阻塞报告线程再请求停止，第一次零等待返回 false，回调仍被阻塞时第二次返回 true。旧实现清除了退出信号。回归测试 `aTimedOutStopDoesNotLoseTheInFlightCallback` 在旧版失败。这能复现错误的退出确认，不能单独复现现场 SIGSEGV。

在已连接的匹配设备上做了对照实验。manager 和设备均以非独占方式打开。撤销调度后先调用 `IOHIDDeviceClose`，再调用 `IOHIDManagerClose`，后者返回 `kIOReturnNotOpen`（-536870195）。仅调用后者返回 0。[IOHIDManagerClose 的公开契约](https://github.com/apple-oss-distributions/IOKitUser/blob/main/hid.subproj/IOHIDManager.h#L136-L144)包含当前枚举设备的关闭。该实验确认重复关闭，不能据此认定重复关闭导致现场崩溃。

## 修复

1. 每次监听建立独立的 `HIDReportSession`。各会话共用专用报告线程，按顺序创建、注册、调度、打开、移除和关闭 HID 对象。保留原有专用线程启动失败时的主 RunLoop 回退。
2. 主线程按序消费事件值。设备编号只在会话内有效。监视器切换后丢弃旧会话的结果。打开设备时挂起事件消费，保持首个按下和释放的顺序。原生事件提前登记仍在报告线程执行。
3. 取消时立即结束提前登记与事件流。关闭任务持有会话，在报告线程撤销调度、注销回调、由 manager 关闭仍在枚举的设备，随后释放对象。单独移除的设备在移除回调中关闭。最后一个会话完成清理后报告线程才可退出。退出信号使用可重复观察的 DispatchGroup。
4. macOS 27 的设备回调需要运行中重挂。SDK 的 `IOHIDDeviceRegisterInputReportWithTimeStampCallback` 要求使用 DispatchQueue 时在激活前注册，因此保留 RunLoop。设备回调和 manager 回调使用独立上下文。重挂复用原缓冲区。

## 验证

公开模式下执行以下命令。

```sh
export SAYALL_PRIVATE_PLATFORM_MODE=public
swift build --disable-keychain
swift test --disable-keychain --filter 'HIDReportRunLoopTests|HIDReportSessionTests|RemoteButtonsTests|HIDPrearmSessionTests|KeyboardEventSuppressorTests'
swift test --disable-keychain
swift test --disable-keychain --skip releaseControlPlaneFixtureHasExecutableRegressionCoverage
SAYALL_TEST_CONNECTED_HID=1 swift test --disable-keychain --filter HIDReportSessionTests
```

- 自动化使用无目标设备的 manager 检查在途停止、100 次连续重建、失效编号和回调上下文存活。旧实现的退出确认测试由失败变为通过。
- 首轮全量测试发现异步打开完成后再次写入等待状态，会覆盖较新的就绪事件。改为启动时同步写入初始状态。`lateHIDReadyReconcilesAnAlreadyConnectedBLECard` 的两种就绪状态均通过。发布控制面测试已在首轮通过，复跑时单独排除该项。
- macOS 27.3 实机通过 100 轮真实 manager 匹配、非独占设备打开、回调注册及关闭。首次验证发现上文的重复关闭错误。修正后每轮 manager 关闭均返回成功。测试未写按键映射，未要求用户按键。
- 未复现原始 SIGSEGV。上述 100 轮没有主动断开蓝牙。macOS 26、真实热插拔、权限变化、双路径按键投递及语音结果尚未验收。按[重连测试手册](../Testing/HIDIntermittentButtonDiagnostics.md#hid-会话关闭与重建)完成实机验收前，保持候选状态。
