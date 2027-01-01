# Onboarding 小米遥控器停在“正在识别”且普通按键被持续抑制

- 时间：2026-12-19
- 状态：候选修复；自动化与构建通过，真实 RC001 / RC003 首次配对现场复验待完成
- 影响范围：macOS；Onboarding 连接小米遥控器步骤；首次 HID-only 档案尚未识别 DIS 型号、且 BLE 自动恢复预算已暂停的现场
- 功能点：Onboarding 小米遥控器型号识别、BLE 有限恢复、普通按键确认
- 简单描述：用户按普通键后页面进入“正在识别 小米蓝牙遥控器 2 Pro / 请再按一次所选遥控器的普通键，确认型号后继续”，之后所有普通键都只记录 `pending_model_identity` 并被抑制，无法继续下一步。

## 现场证据

用户提供 1 张现场界面截图和 2 份由 App 生成的加密 `.rmlog` 会话日志；日志使用内部支持工具在仓库外目录解密，仅保留稳定字段。

- App：2.0.22，Build 561，公开发布构建，source revision `cc567f01ad4f50051e61ae55b81c18e847bbf806`，macOS 26，arm64。
- 初始会话在权限页退出；第二会话从 `05:10:13Z` 运行到 `06:01:14Z`，期间权限最终为 `HID PERMISSIONS input=true accessibility=true`。

### 时间线（UTC）

| 时间 | 日志事实 |
| --- | --- |
| 05:10:14–05:10:54 | 扫描发现已选型号的广播后，目标桥连续 3 次 `BLE CONNECTING` 均以 `BLE CONNECT TIMEOUT` 结束（每次约 8 秒）；`05:10:54` 输出 `BLE RECOVERY_WINDOW ... result=paused attempts=3` |
| 05:12:23–05:42:38 | 之后每次发现、重进页面或状态刷新都只产生 `BLE RECOVERY phase=skipped trigger=automatic reason=budget_paused source=bridge_start`，共 1023 次；期间没有任何新的目标桥连接尝试 |
| 05:13:18 | 用户按遥控器普通键，HID 链路正常收到报告；此时 HID-only 档案型号为 `unknown`，首个按键输出 `ONBOARDING XIAOMI_MODEL result=pending_model_identity`、`ONBOARDING REMOTE_INPUT observed=pending_identity`、`ONBOARDING CONTROLS button=ok action=suppressed` |
| 05:13:46 | 系统已连接的 BLE 候选出现，HID 指纹唯一匹配并绑定 BLE identifier：`SETTINGS REMOTE_IDENTITY phase=completed result=linked reason=hid_fingerprint_match`、`BLE IDENTITY ... model=unknown`、`REMOTE PROFILE ... created=false`；随后仍只出现 `budget_paused` 和 `BLE DISCOVERY ... source=connected_peripheral result=not_adopted` |
| 05:13:18–05:39:37 | 用户依次按过 ok、音量、主页、返回、方向、TV、菜单等键；HID 共 269 次 `HID EDGE`，其中 137 次进入 `pending_model_identity` 并被抑制（`ONBOARDING REMOTE_INPUT observed=pending_identity` 137 次） |
| 05:14–06:00 | 用户多次返回上一步、重进遥控器步骤，日志反复输出 `ONBOARDING XIAOMI_CONNECT model=rc003 result=discovery_started` 与新的 20 秒发现窗口；目标桥始终没有新的 `BLE CONNECTING` |
| 05:55:29–05:55:38 | 屏幕唤醒触发一次 `screen_wake` 辅助恢复，产生一次 `BLE CONNECTING`，8 秒后超时；随后再次 `paused` |

### 关键缺口

- 整个第二会话 `BLE MODEL` 为 0、`BLE READY` / `ATVV` 为 0；只有 4 次 `BLE CONNECTING`（前三次在本次按键之前，第四次由屏幕唤醒触发）。
- 普通按键通过 HID 正常到达；`HID REPORT rejected reason=excluded_fingerprint` 是发现监听器让位给正式监听器，不是按键故障。
- 失败不是权限、遥控器型号不支持或音频问题：型号识别依赖 BLE GATT DIS Model Number（`0x180A/0x2A24`，`XiaomiBluetoothBridge.swift:2268-2290`），但 BLE GATT 链路从未成功建立。

## 根因

1. **自动恢复预算耗尽后成为终态。** 遥控器尚不可达时的 3 次自动握手超时耗尽 60 秒预算，`RemoteConnectionRecovery.finish` 将状态置为 `.paused`；`.automatic` 触发只接受 `.waiting`，后续自动 `start()` 一律返回 `budget_paused`（修复前 `main` `RemoteConnectionRecovery.swift:94-100, 290`；`XiaomiBluetoothBridge.swift:343-367`）。
2. **身份绑定与已连接候选没有解除暂停。** HID 先建立未知型号档案，随后系统 HID 连通并暴露已连接 BLE 候选；`adopt()` 命中 HID 指纹后改走 `discoveredCandidate` → `connectBluetoothIdentifier(manual: false)`，已有桥仍调用自动 `bridge.start()`，继续被 `budget_paused` 拒绝并返回 `not_adopted`（修复前 `main` `XiaomiBluetoothBridge.swift:1017-1035`；`BridgeAppModel.swift:6345-6363`）。
3. **Onboarding 的 pendingIdentity 路径不触发任何恢复。** 型号为 `unknown` 时 `OnboardingXiaomiEventPolicy.disposition` 固定返回 `.pendingIdentity`（修复前 `main` `OnboardingFlow.swift:615-627`；本 PR 在 `OnboardingXiaomiEventPolicy` 前新增 `OnboardingXiaomiIdentityRecoveryPolicy`）；`handleXiaomiRemoteButton` 只暂存按键并抑制动作，不请求重连（修复前 `main` `OnboardingView.swift:5760-5772`）；`prepareSelectedXiaomiRemoteConnection` 只查找 `model == rc003` 的档案，`unknown` 档案永远走 `discovery_started` 分支，不调用会使用 `manual: true` 的 `connectRemoteProfile`（修复前 `main` `OnboardingView.swift:5852-5875`）。因此形成闭环：型号读不到 → 不触发 BLE 连接 → 型号永远读不到。

与开放 Draft PR #1217 的关系：该 PR 解决稳态已绑定档案（已有 `bluetoothIdentifier`）的 HID 重连暂停恢复；本现场的 HID 首次连接发生在 BLE identifier 绑定之前，绑定后没有新的 HID 状态边沿，且 Onboarding `pendingIdentity` 不调用恢复，因此仍会卡住。本修复不改恢复预算核心，只在 Onboarding 的显式按键/身份绑定/重进步骤证据下使用既有 `manual` 一次性重连。

## 修复

- 新增纯策略 `OnboardingXiaomiIdentityRecoveryPolicy`：仅当档案型号为 `.unknown`、已有 BLE identifier、未连接、无进行中连接、非语音会话、且不在手动恢复冷却期内时允许请求一次手动重连。
- `BridgeAppModel.recoverOnboardingXiaomiModelIdentity(for:)`：对符合策略的档案调用现有 `connectBluetoothIdentifier(identifier, manual: true)`；`manual` 是一次有界握手，可越过 `.paused` 自动预算但不重置失败历史。仅在 `started`、无蓝牙语音会话/等待启动时执行。日志只写稳定字段：`ONBOARDING XIAOMI_IDENTITY recovery=requested reason=pending_model_identity`。
- `OnboardingView` 三处调用：
  - `handleXiaomiRemoteButton` 的 `.pendingIdentity` 分支在记录按键后请求恢复；
  - `reconcilePendingRemoteButtons` 在 `.pendingIdentity` 分支（例如 BLE identifier 刚绑定、`remoteDeviceProfiles` 变化）请求恢复；
  - `prepareSelectedXiaomiRemoteConnection` 的 `discovery_started` 分支在重进遥控器步骤时对当前选中未知档案请求恢复。
- 当 BLE 连接成功并读到 DIS 型号后，现有 `updateRemoteProfileModel` 触发视图的 `onChange(of: settings.remoteDeviceProfiles)` → `reconcilePendingRemoteButtons` 将暂存按键按 `.accept` 结算，无需新增通过路径。

## 验证

- 自动化：`DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer SAYALL_PRIVATE_PLATFORM_MODE=public swift test --disable-keychain --disable-sandbox --filter OnboardingFlowTests` 154 项通过；完整 `swift test`（同上参数，无 filter）1945 项 / 135 个 suite 全部通过。
- 策略与接线用例：`onboardingXiaomiIdentityRecoveryRequestsOnlyABoundedManualConnect` 覆盖 `.unknown`、已连接、忙碌、冷却前/后、缺 BLE identifier、语音会话中、非 unknown 和空型号；`onboardingXiaomiIdentityRecoveryIsWiredToPendingButtonAndStepEntry` 锁定三处 Onboarding 调用、`connectBluetoothIdentifier(identifier, manual: true)` 和稳定日志 token。
- 反向验证：临时移除 `handleXiaomiRemoteButton` 中的 `model.recoverOnboardingXiaomiModelIdentity(for: profileID)` 后，接线用例 1 项断言失败；恢复后通过。
- 静态检查：`git diff --check`、`scripts/verify-repository-governance.sh origin/main`、`scripts/check-repository-boundaries.sh` 全部通过。
- 现场边界：未在本机复现真实 CoreBluetooth 超时与实体遥控器首次配对；真实 RC001 / RC003、重启/忽略设备后重配对、系统蓝牙连接顺序与第三方文字上屏仍待现场验收。

## 防复发

- 固定策略与接线回归，避免后续把 `pendingIdentity` 改回只暂存按键、或在 Onboarding 中仅依赖自动恢复。
- 诊断日志保留 `ONBOARDING XIAOMI_IDENTITY recovery=requested` 与既有 `BLE RECOVERY_WINDOW manual=true` / `BLE MODEL identified`，现场可区分“未触发恢复”“触发后仍连接失败”和“DIS 未返回型号”。
- 未修改恢复预算、ATVV 音频、HID 映射、Apple/Chromecast 适配器、持久化或发布流程。
