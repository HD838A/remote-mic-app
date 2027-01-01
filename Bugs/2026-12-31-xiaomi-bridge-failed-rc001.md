# 小米蓝牙遥控器 2（RC001）首次向导反复 `bridge_failed`：现有日志无法区分 GATT 初始化阶段

- 时间：2026-12-31（反馈日期）；2027-01-01 完成日志定位与阶段日志补充
- 状态：调查中；已补充稳定阶段日志，根因未定；本机 RC003 在 2.1.9 未复现，RC001 真机待复验
- 影响范围：macOS 27 arm64；SayAll `2.0.22 (561)` 与 `2.1.6 (712)`；小米蓝牙遥控器 2（RC001）；首次向导「连接遥控器」步骤
- 功能点：小米遥控器首次连接、BLE GATT 初始化、诊断日志
- 简单描述：系统蓝牙显示遥控器已连接且电量可读，但 SayAll 首次向导停在「正在查找 小米蓝牙遥控器 2」，公开诊断反复出现 `reason=bridge_failed`，档案 `model` 始终为 `unknown`。
- 原始记录：[Issue #1503](https://github.com/HD838A/remote-mic-app/issues/1503)（报告者附 7 份加密 `.rmlog` 会话日志）

## 现场证据

已解密报告者附件中的 7 份会话日志（2.0.22 ×2、2.1.6 ×5，macOS 27 arm64，日志时间 2026-12-31 07:19–07:57 UTC）：

| 可确认事实 | 日志依据 |
| --- | --- |
| HID 权限与打开正常 | `HID PERMISSIONS input=true accessibility=true` 41 次；`HID SESSION phase=open result=0`；`HID NATIVE MAPPING phase=prepare result=verified`；无 `HID DEVICE OPEN FAILED` |
| 蓝牙电源正常 | `BLE CENTRAL state=5` 22 次；仅一个短会话（07:49:01–07:49:08）出现一次 `state=3` → `bluetooth_permission_denied`，下一次启动恢复 `state=5` |
| BLE 连接可以建立 | 3 个会话共 4 次 `BLE CONNECTING → BLE CONNECTED`（连接耗时 0.65–0.93 秒）；无 `BLE CONNECT TIMEOUT` / `BLE CONNECT FAILED` |
| 失败发生在 ATVV 能力协商之前 | 无 `ATVV CAPABILITIES requested`、无 `ATVV CAPS`、无 `BLE MODEL` / `BLE BATTERY` 特征值日志 |
| 连上后的失败集中在 GATT 初始化 | 2.0.22：一次连上后 0.65 秒对端断开（`CBErrorDomain error_code=7`，peripheralDisconnected），一次连上后 4.55 秒进入内部失败分支；2.1.6：两次分别连上后 1.16 秒、4.67 秒进入内部失败分支。均无具体阶段日志 |
| 其余 4 个会话从未连上 | `BLE SYSTEM CONNECTED CANDIDATES count=0`、`no_saved_target`，20 秒扫描窗口到期后 `DISCOVERY_WINDOW result=waiting`，对应向导 `remote.not_found` |
| `bridge_failed` 公开事件含噪声 | 19 次公开 `reason=bridge_failed` 中多数来自 20 秒发现窗口到期（`DISCOVERY_WINDOW phase=completed result=waiting`）或恢复预算暂停（`RECOVERY_WINDOW result=paused attempts=3`） |

## 根因判断

- 已确认失败阶段边界：不是蓝牙权限、HID open、BLE 连接超时或 ATVV 握手；失败发生在 `BLE CONNECTED` 之后、`ATVV CAPABILITIES requested` 之前的 GATT 初始化。
- 2.0.22/2.1.6 的 `XiaomiBluetoothBridge.handleDiscoveredServices`、`handleDiscoveredCharacteristics`、`handleNotificationState` 在失败分支只设置 `state = .failed(...)`，没有 `AppLogger` 记录；`bridge_failed` 只是 `.failed` 的通用映射。现有日志无法区分以下分支：
  - `voice_service_discovery_failed`（服务发现报错）
  - `voice_service_missing`（未发现 ATVV 服务）
  - `voice_channel_discovery_failed`（特征发现报错）
  - `voice_channel_incomplete`（transmit/audio/control 特征不完整）
  - `voice_channel_subscription_failed`（通知订阅报错）
  - `voice_channel_subscription_inactive`（通知未生效）
  - `voice_service_timeout`（8 秒初始化超时）
  - `invalid_voice_response`（能力响应解析失败）

## 本次修改（仅诊断）

- `XiaomiBluetoothBridge` 新增 `BLE INIT` 稳定阶段日志，字段仅包含连接 `operation_id`、阶段/结果、稳定原因码、error domain/code、服务/特征数量、布尔状态与 `audio/control` 角色，不含设备名称、标识符、地址、路径或用户内容：
  - `BLE INIT phase=completed|failed stage=service_discovery ...`
  - `BLE INIT phase=completed|failed stage=characteristic_discovery ...`
  - `BLE INIT phase=completed|failed stage=notification_subscription ...`
  - `BLE INIT phase=failed stage=initialization_timeout ...`
  - `BLE INIT phase=failed stage=capabilities ...`
- 新增 `Tests/RemoteMicTests/XiaomiBridgeInitLoggingTests.swift`，用源码接线断言锁定上述日志标记。
- 不改蓝牙连接、GATT 发现、特征订阅、重连预算、公开事件映射或任何用户可见行为。

## 验证

- 定向测试 `swift test --disable-keychain --filter 'XiaomiBridgeInitLoggingTests|BluetoothLifecycleTests|BluetoothReadyLinkGuardTests'`：60 项 / 3 suites 通过。
- 全量公开测试 `SAYALL_PRIVATE_PLATFORM_MODE=public swift test --disable-keychain`：2155 项 / 150 suites 通过。
- 本地 2.1.9 包（Build 748，public 模式，仅含本次日志增量）用 `fmu` 驱动生产界面自动复测：清空偏好后进入首次向导、选择 RC001 并触发连接；真实小米遥控器连接完成后输出 `service_discovery` / `characteristic_discovery` / `notification_subscription` 完成日志并到达 `BLE READY`，`BLE INIT phase=failed` 为 0。本机遥控器 DIS 型号为 `RC003`，选择 RC001 时向导按型号校验显示 `remote.not_found`，属于硬件型号不匹配，不是 `bridge_failed`；改选匹配的「小米蓝牙遥控器 2 Pro」后向导显示已连接。
- 复测同时观察到：即使成功到达 `BLE READY`，2.1.9 仍会在 `DISCOVERY_WINDOW result=cancelled/waiting` 时发出公开 `reason=bridge_failed`；公开事件映射是否同步修正需单独跟踪。

## 验证边界

- 本机没有 RC001 实体遥控器（本机为 RC003），不能确认 #1503 的 RC001 + macOS 27 现场在 2.1.9 是否仍复现。
- 需 RC001 真机或报告者使用包含本日志的 2.1.9 复测；若失败复现，`BLE INIT phase=failed stage=... reason=...` 将直接指出具体 GATT 分支。
- 本次只提供诊断证据，不改变 #1503 的开放状态。
