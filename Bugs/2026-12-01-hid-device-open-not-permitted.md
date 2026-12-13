# 遥控器只有语音键可用：HID 设备 open 被系统拒绝（kIOReturnNotPermitted），重启 Mac 才恢复

- 时间：2026-12-01
- 状态：已由重启前后的对照会话确认「同一权限快照、open 结果相反」；根因未定，已补齐诊断日志等待下一次现场
- 影响范围：macOS 27 arm64；SayAll 2.0.8 (404) 与 2.0.15 (491) 同时命中；小米蓝牙遥控器 2 Pro（RC003）
- 功能点：遥控器普通按键映射（HID 设备打开）、遥控器卡片状态、按键故障诊断
- 简单描述：遥控器连接正常、电量可读、语音键全部可用，但所有普通按键无响应，卡片显示红色「按键异常」；同一批日志里 5 次新建进程全部复现，重启整机（非重启 App）后恢复。
- 原始记录：用户上传的 7 份 `.rmlog`（`~/Library/Logs/RemoteMic`），2026-11-23 至 2026-12-01；本文引用其中 11-30、12-01 五份会话。

## 现场证据

同一台机器、同一只遥控器、同一个系统大版本，跨两个 App 版本：

| 会话开始（本地） | 版本 | `HID START` | `HID DEVICE OPEN FAILED` | 结果 |
| --- | --- | --- | --- | --- |
| 11-30 17:35 | 2.0.8 / 404 | 4 次 | 0 | `HID CONNECTED mode=monitored` ×2，按键正常 |
| 12-01 12:12 | 2.0.8 / 404 | 0 | 1 | 按键全程无响应 |
| 12-01 14:23 | 2.0.15 / 491 | 0 | 12 | 23 次 `bridge_failed`，卡片在 not_found / buttons_failed 间跳 |
| 12-01 14:43 | 2.0.15 / 491 | 0 | 2 | 按键无响应 |
| 12-01 15:11 | 2.0.15 / 491 | 0 | 2 | 卡片 `connected=true` + `buttons=failed` + 电量 98 |

失败会话里同一条日志反复出现，两个参数都是同一个错误码：

```text
HID DEVICE OPEN FAILED seize=-536870174 monitor=-536870174
```

- `-536870174` = `0xE00002E2` = `kIOReturnNotPermitted`（已用 SDK 头文件与本地编译核对，非推算）。
- 11-30 成功会话里独占返回的是 `-536870207` = `0xE00002C1` = `kIOReturnNotPrivileged`，旁听那次成功并接管：`HID CONNECTED mode=monitored seize_error_code=-536870207`。即**普通用户独占键盘类设备本来就不被允许，旁听才是正常工作路径**；12-01 起连旁听也被拒。

同一会话里其它链路都好：

```text
VOICE FN MAPPING applied=true ... voice_readback=matched
HID NATIVE MAPPING phase=prepare result=verified reason=mapping_readback services=1
BLE BATTERY level=98 / BLE MODEL identified=rc003 / ATVV CAPS version=256 codec=2
REMOTE CARD_READINESS state=buttons_failed connected=true buttons=failed
    button_reason=button_cache voice=ready voice_reason=bluetooth_bridge_ready
```

## 重启前后的对照（15:24 正常退出 → 15:29 重启后新会话）

用户在应用正常退出 4.5 分钟后重启整机，并回传了同一目录下的新会话。除重启外，App 版本、遥控器、系统设置都没有变化：

| 项 | 重启前（pid 16176，15:11–15:24） | 重启后（pid 715，15:29 起） |
| --- | --- | --- |
| `HID START mode=adaptive` | 0 | 2（`target_bound=true` / `false` 各一次） |
| `HID CONNECTED` | 0 | 3，全部 `mode=monitored seize_error_code=-536870207` |
| `HID DEVICE OPEN FAILED` | 2（15:12:17、15:12:51） | 0 |
| `HID PERMISSIONS` | `input=true accessibility=true` | `input=true accessibility=true` |
| 卡片 | `connected=true` + `buttons=failed` | `connected=true` + `buttons=ready` |

重启前最后一次失败在 15:12:51，此后到 15:24:44 正常退出（`APP STOP`）再没成功过一次；重启后第一次连上就接管，独占仍返回 `kIOReturnNotPrivileged` —— 这正是 11-30 的基线，说明「旁听」才是正常工作路径，独占失败是常态。

## 能确定的事实

1. 失败点在「打开 HID 设备读按键」这一步，且 `seize` 与 `monitor` 两次打开都被拒，一次都没有接管成功（12-01 四个会话 `HID CONNECTED` 计数为 0）。
2. 设备本身没问题：同一个会话里原生映射写入并回读通过（`desired=11 readback=11`），BLE 电量、型号、语音能力全都正常。语音键走 ATVV 独立通道，所以「只有语音键好使」是这条链路的必然结果，不是两个故障。
3. 不是 App 版本回归：出问题当天 2.0.8 与升级后的 2.0.15 表现完全相同；11-30 在 2.0.8 上还是好的。
4. 不是 App 进程内状态：当天 4 次全新进程（pid 1332 / 80951 / 94800 / 16176）全部复现，而重启整机后恢复。进程退出无法清除的状态只可能在系统侧。
5. 不是「被其它输入工具独占」这条既有分支：代码里独占对应 `kIOReturnExclusiveAccess`（`0xE00002C5`）并走 `HID DEVICE OPEN BLOCKED reason=exclusive_access` 日志，本次没有出现。
6. 卡片显示「按键异常」来自被缓存的失败状态（`button_reason=button_cache`），不是实时信号；用户看不到任何可执行的原因。
7. 权限快照在重启前后完全相同（`input=true accessibility=true`），`IOHIDDeviceOpen` 的结果却相反：重启前被拒、重启后成功。用户没有改过授权，是系统内部状态与它自己报告的权限判定不一致。

## 不能确定的部分（假设，均未验证）

1. **系统 HID/TCC 客户端状态被卡住**：`IOHIDDeviceOpen` 在权限判定层被判为「不允许」，但 `IOHIDCheckAccess` 与事件 tap 都显示已授权。这能同时解释「两种 open 同一错误码」「重启 App 无效」「重启整机恢复」。
   验证：下次复现时看新日志里 `HID MANAGER OPEN FAILED ... input=? accessibility=?` 与 `HID DEVICE OPEN FAILED ... permissions=?` 是否仍报 `true`；再在系统设置里把「输入监控」关掉重开，看能否不重启就恢复。
2. **同一遥控器的 HID 服务被另一个客户端持有**：当天 BLE 侧出现 23 次 `bridge_failed` 与反复重连，可能留下陈旧持有。
   验证：复现时用 `ioreg -r -c IOHIDDevice` 比对同一 fingerprint 的服务数量与 location，看是否出现 11-23 记录里的重复虚拟服务；同时确认是否装了多份 App。
3. **BLE 反复重连把 HID 服务推进拒绝态**：12-01 上午起 BLE 侧重连风暴与故障起点时间接近，但日志没有顺序因果。
   验证：新日志里记录 open 失败与最近一次 BLE connect/disconnect 的时间差（本次未加该字段）。
4. **用户侧在此期间做过权限或安装变更**（换安装位置、重新授权、装了按键工具）。
   验证：向用户确认；或在故障会话里对比 `HID PERMISSIONS` 与授权前后的状态。
   **本次对照已削弱这条**：重启前后权限快照完全一致（都报 `input=true accessibility=true`），行为却相反。只有在「用户重启前后恰好都没动授权、但授权记录与运行态脱钩」这个更窄的版本上才仍然成立。

以上四条互相不排斥，现有日志不足以判定其中任何一条。假设 1 与本次对照最吻合（同一份权限判断、两种结果），但「哪个系统组件、因为什么卡住」仍然没有任何日志能指认。

## 处理（本次只补诊断，不改行为）

- `HIDRemoteMonitor.start()` 里 `IOHIDManagerOpen` 的**通用失败分支原先不写日志**，只更新界面状态。管理器打不开时现场只剩设备级失败，无法判断是哪一级被拒。新增 `HID MANAGER OPEN FAILED result=… symbol=… karabiner_installed=… input=… accessibility=…`。
- `HID DEVICE OPEN FAILED` 补 `seize_symbol` / `monitor_symbol` / `has_location` / `permissions` / `karabiner_installed`，不必再手工把十进制码换算成符号名；只记录「有没有 location」这一位布尔，不写指纹值与设备名。
- `HID DEVICE PROBE FAILED` 同样补 `monitor_symbol` / `has_location` / `permissions`。
- 新增 `HIDRemoteMonitor.ioReturnSymbol(_:)`，只映射本次排查与既有文案涉及的 10 个 `IOReturn`；其余一律 `unknown`，不猜。
- 不改动打开策略、重试预算、文案与任何用户可见行为。

## 附带发现（未处理，另开工作项）

同一批日志里共 28 次 `HID START rejected power_suppressed=false`（`5C2AAC60` 20 次、`E417FFEA` 8 次）。该分支只在输入监控与辅助功能都已授权时才会走到——真正挡住启动的是 `HIDPermissionGate.canMonitor` 里的 `powerKeySuppressed`（语音键中和未就绪会让整条按键监视器不启动），但日志文案读起来像权限问题。是否要把「电源键抑制未就绪」与「权限不足」在诊断和文案上分开，需要单独判断。

## 验证

| 范围 | 命令 | 结果 |
| --- | --- | --- |
| 新增错误码映射用例 | `--filter 'RemoteButtonsTests'` | 通过 |
| HID 相关套件 | `--filter 'RemoteButtonsTests\|HIDPermissionRevocationTests\|HIDPrearmSessionTests\|HIDReportRunLoopTests\|HIDMonitorRebuildPolicyTests'` | 218 项 / 6 套件通过 |
| 全量公开测试 | `SAYALL_PRIVATE_PLATFORM_MODE=public swift test --disable-keychain --disable-sandbox` | 1772 项 / 129 套件通过 |
| 治理与边界 | `verify-repository-governance.sh`、`check-repository-boundaries.sh` | 均通过 |
| 重启前后对照 | 用户回传的重启后会话 `2649D9D4`（pid 715） | 接管恢复：`HID CONNECTED mode=monitored` ×3，`HID DEVICE OPEN FAILED` 0 次，卡片 `buttons=ready` |

## 未覆盖

- 没有在故障机上验证任何一条假设的原因侧：重启已把状态清掉，故障现场不可重现；本次对照只能证明「同一权限快照下行为相反」。
- 未修改用户可见文案。目前卡片只说「按键异常」，而实际唯一有效手段是重启整机；是否要给出这条指引（以及是否加有界重试、设置页「重新检测」入口），等下一次现场确认原因后再定。
- 未覆盖其它机型/遥控器是否同样命中。
- 未取得重启后的 `HID MANAGER OPEN FAILED` 是否出现：该字段是本次 PR 才加的，2.0.15 现场版本没有这段日志。

## 下一步

1. 该机下一次复现时重新取日志，先看两行：`HID MANAGER OPEN FAILED`（管理器级）与 `HID DEVICE OPEN FAILED … symbol=`（设备级）。两者能直接区分故障层级。
2. 若仍是 `not_permitted` 且 `input=true accessibility=true`，按假设 1 让用户先试「输入监控」重授权；不行再重启整机。
3. 若出现 `exclusive_access`，转入既有「被其它输入工具占用」处置路径。
4. 复现时补一次 `ioreg -r -c IOHIDDevice` 快照，用于判定假设 2/3（服务数量、location、是否重复虚拟服务）。
5. 原因确认后再决定是否需要产品侧修复（文案指引 / 有界重试 / 设置页恢复入口）。
