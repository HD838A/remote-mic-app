# iPhone 打开 App 自动连接 Mac

## 状态

- 方案提案，未开发。
- 本文记录公开行为、兼容边界和验证计划，不改变当前产品行为。
- 当前行为仍是：Mac App 每次启动后，用户需要主动点击“连接手机”或“连接 Apple Watch”。

## 结论

可以做到，而且不需要重写连接协议。

当前卡点不是 iOS 发现，也不是首次授权，而是 **Mac 端“允许手机连接”的状态没有跨启动保存**。

- iOS 打开遥控页后，已经会自动浏览 `_remotemic._tcp`，发现 Mac 后直接连接。
- Mac 已经会记住首次批准的 iPhone 身份；受信任设备再次连接时静默批准，不再弹授权框。
- 但 Mac 的 `isPhoneRemoteConnectionEnabled` 每次启动都是 `false`，退出时也会重置；监听器只在用户点击“连接手机”后启动。

因此，基础零点击方案很小：持久化“用户开启过”，并在 App 启动或唤醒时恢复监听。

要把它做到“极致”，还必须补充两点：

1. 验证 Mac 的身份，避免 iPhone 在局域网内连到冒充的电脑。
2. 处理睡眠、多 Mac 和服务改名后的恢复，避免出现“多数时候能连、偶尔连不上或连错电脑”。

## 用户问题

用户已经完成首次连接和授权。之后每次打开 iOS App，用户希望直接连上这台 Mac。

现在的实际流程是：

```text
Mac App 启动
→ 附近连接默认关闭
→ 用户打开连接页
→ 用户点击“连接手机”
→ iOS 才能发现 Mac
```

这个步骤没有提供新的安全价值，只增加了重复操作。

## 当前行为与根因

### iOS 已经自动连接

iOS 客户端在遥控页出现时启动 Bonjour 浏览。发现服务后，客户端直接发起连接，不需要用户选择设备。首次连接仍显示两位校验码，并要求用户在 Mac 上批准。首次批准后，iOS 安装身份保存到钥匙串。

### Mac 已经静默信任已知 iPhone

Mac 保存受信任 iPhone 的身份指纹。受信任设备再次连接时，Mac 完成身份校验后直接发送 `ready`，不弹授权框。

相关公开代码：

- [BridgeAppModel.swift](../../Sources/RemoteMic/BridgeAppModel.swift#L1687)：`isIdentityTrusted` 只对受信任指纹返回 `true`。
- [BridgeAppModel.swift](../../Sources/RemoteMic/BridgeAppModel.swift#L9728)：首次批准后写入受信任指纹。
- [AppSettings.swift](../../Sources/RemoteMic/AppSettings.swift#L3580)：受信任指纹持久化在本地设置。

### Mac 监听器没有自动恢复

- [BridgeAppModel.swift](../../Sources/RemoteMic/BridgeAppModel.swift#L865)：`isPhoneRemoteConnectionEnabled` 初始值为 `false`。
- [BridgeAppModel.swift](../../Sources/RemoteMic/BridgeAppModel.swift#L2154)：App 停止时重置为 `false`。
- [BridgeAppModel.swift](../../Sources/RemoteMic/BridgeAppModel.swift#L2824)：只有用户入口会开启附近监听。

当前产品文案和回归测试也明确要求每次启动手动开启：

- [Localizable.strings](../../Resources/zh-Hans.lproj/Localizable.strings#L440)：受信任设备说明写明“每次启动后需主动点击对应连接入口”。
- [SettingsPageRegressionTests.swift](../../Tests/RemoteMicTests/SettingsPageRegressionTests.swift#L661)：测试断言启动代码不得直接启动手机或 Watch 监听。
- [TODO.md](../../TODO.md) 第 149 条记录了“Mac App 启动时不自动开启附近连接服务”的现行行为。
- [NearbyMobileWaitingCancellation.md](../../Testing/NearbyMobileWaitingCancellation.md) 用例一要求启动后保持关闭。

因此，本方案不是补一个协议字段，而是改变一项明确的产品行为。实现时必须同步更新产品规范、测试手册和回归测试。

## 目标

- 首次连接并批准后，用户打开 iOS App 即可自动连接这台 Mac。
- Mac App 正常退出、更新或崩溃重启后，自动连接仍然有效。
- Mac 系统重启后，如果用户已开启“登录时启动”，自动连接仍然有效。
- 受信任设备静默连接；未知设备仍需用户明确批准。
- 不改变按键、语音、音频、虚拟麦克风和会员门禁的现有语义。
- 自动连接不自动开启麦克风。麦克风仍只在用户按下语音键或点按语音按钮时启动。

## 非目标

- 不在 Mac App 完全退出时保持监听。那需要常驻 Helper 或 LaunchAgent，本次不采用。
- 不由 iPhone 唤醒睡眠中的 Mac。那需要 Sleep Proxy、网络唤醒或常驻服务，本次不采用。
- 不承诺 iOS App 在后台被系统挂起时保持连接。
- 不为全新手机提供零点击首次连接。首次连接仍必须在 Mac 上批准。
- 不在本方案中实现跨互联网连接。
- 不在本方案中改变 Windows 宿主行为；如果要保持跨平台一致，需要单独协调。

## 方案 A：零点击自动连接

### A1. 持久化开启意图

新增一个本地设置，例如 `phoneRemote.autoConnectEnabled`。

- 用户首次从连接页或 Onboarding 开启手机连接时写入 `true`。
- 用户明确点击“取消连接”或“停止等待”时写入 `false`。
- App 正常退出、崩溃、更新重启不得改写该设置。
- 该设置只表示“用户允许已受信任设备自动连接”，不表示“当前一定有连接”。

推荐迁移：已有用户在 `trustedPhoneIdentityFingerprints` 非空时可以默认视为开启；新用户仍从首次批准后开启。迁移属于行为变化，连接页应显示“已开启自动连接”，并提供明确关闭入口。

### A2. 启动时恢复监听

在 `startIfNeeded()` 之后增加恢复入口。恢复必须同时满足：

- Onboarding 已完成。
- 自动连接意图为 `true`。
- 至少有一台受信任设备。
- 会员权益允许启动伴侣连接。
- 当前不是截图、测试或公开兼容包环境。

任一条件不满足时不启动监听，避免无意义广播和授权弹窗。会员状态在启动时可能尚未加载完成；恢复入口应复用现有的一次性会员重试机制，在权益变为可用后自动重试。

### A3. 区分用户关闭和系统关闭

当前 `disablePhoneRemoteConnection()` 同时被用户操作、会员失效、账号退出、命令失败和状态兜底调用。如果直接在这个方法里持久化关闭，会员临时离线会把自动连接永久关闭。

建议增加关闭来源参数：

- **用户关闭**：停止监听，并写入 `autoConnectEnabled=false`。
- **系统关闭**：只停止当前监听，不改变自动连接意图。

会员恢复后，系统关闭的路径应允许自动重新启动。

### A4. 睡眠与暗唤醒

当前 `NearbyRemoteLifecycle` 在 `systemDidWake` 时恢复监听。现场日志表明，macOS 睡眠期间约每 40 秒会出现一次维护性暗唤醒。

自动连接常驻后，这会导致整夜反复启动和停止监听，增加 mDNS 广播和不必要的唤醒。

建议：

- `screenDidWake`、用户回到电脑、App 激活时恢复监听。
- 维护性暗唤醒不启动监听。
- 如果系统唤醒时屏幕已经点亮，例如合盖接外显，可以按屏幕状态放行。
- 语音排空期间保持现有“不截断尾音”的规则。

这部分必须同步修改 `NearbyRemoteLifecycle` 的测试和 `Testing/NearbyMobileWaitingCancellation.md`。

### A5. UI 与登录项

连接页建议显示“自动连接已开启 / 等待已信任的 iPhone / 已连接 / 自动连接已关闭”。

用户点击停止后，文案必须明确这是“停止自动连接”，而不只是“断开本次连接”，避免下次启动又自动恢复造成误解。

Mac 系统重启后要自动连接，需要用户开启“登录时启动”。现有 `LoginItemService` 已具备该能力，但不应静默替用户注册登录项。连接页可以显示提示和跳转入口。

### A6. iPhone 与 Watch 的共用状态

当前 iPhone 和 Apple Watch 共用同一个开启状态。自动恢复会同时开启 Watch 监听。

如果产品只希望 iPhone 自动连接，需要拆分两个状态；否则必须把 Watch 纳入回归矩阵，并确认 BLE 广播的功耗。

## 方案 B：极致加固

### B1. 验证 Mac 身份

当前握手只验证 iPhone 的身份，不验证 Mac 的身份。

局域网内的冒充设备可以广播 `_remotemic._tcp`，让 iPhone 连接到它，并接收按键和麦克风音频。这个问题现在存在，但自动连接会让它更快、更安静地发生。

建议：

- Mac 生成长期 P-256 身份密钥，存入钥匙串。
- Mac 在现有握手回复中附带身份公钥和对双方临时密钥的签名。
- iPhone 首次连接后固定 Mac 指纹；后续自动连接必须校验，不匹配时断开并提示“电脑身份已变化”。
- 校验失败不得静默降级为未验证连接。
- 协议字段保持可选：新 Mac 发送身份字段，旧 iOS 忽略；新 iOS 校验身份，旧 Mac 缺少字段时仍可手动连接，但不能静默自动连接。
- 首次升级可能需要一次重新确认，以便 iPhone 固定新的 Mac 身份。

### B2. 记住上次的 Mac

iOS 冷启动目前会连接第一个发现的 SayAll 电脑。只有“电脑主动结束连接”后，才会按上次电脑名过滤。

办公室或家庭有多台 Mac 时，自动连接可能连到另一台。

建议：

- iOS 持久化上次成功连接的电脑服务名和身份指纹。
- 启动时优先尝试上次电脑；未找到时再放宽到其他发现结果。
- 连接前校验电脑身份，避免连错。

### B3. 处理 Bonjour 实例名变化

Mac 崩溃、快速重启或改名后，Bonjour 服务名可能变成 `Mac (2)` 或其他后缀。

iOS 当前按上次名称过滤，找不到时不会自动放宽，可能一直停在“未连接”。

建议先找上次电脑；设置 2 到 3 秒短超时；超时后尝试其他发现结果，并用电脑身份验证确认目标。

### B4. 自动模式只接受已受信任设备

建议自动模式只接受已受信任设备：

- 新手机仍需用户在 Mac 上点击“连接”并批准。
- 用户点击“连接”时进入可配对窗口。
- 配对完成后回到“只接受已受信任设备”。

这样可以避免常驻监听在办公室频繁弹授权框，也降低攻击面。

### B5. 二维码按需生成

当前监听器启动后会每 10 分钟重新生成二维码邀请。常驻自动连接后，即使连接页没有打开，这个定时器也会一直运行。

建议二维码只在连接页或 Onboarding 可见时生成，或改为打开页面时按需请求。

### B6. 可选快路径与设备管理

如果实测冷启动发现超过 1.5 秒，可以评估“上次 Bonjour 服务直连 + 正常浏览”并行尝试，先达到 `ready` 且身份校验通过者胜出。不要用固定 IP 或固定端口作为主路径。

当前设置页只显示受信任设备数量，并支持清空全部。建议至少保留“清空全部”作为撤销入口；若要支持丢失手机的场景，再增加逐台撤销和最后连接时间。设备名称和指纹只保存在本地，不写入日志。

## 性能与功耗

| 项目 | 预计影响 | 说明 |
| --- | --- | --- |
| Mac 空闲 CPU | 接近 0 | `NWListener` 事件驱动，没有持续轮询 |
| Mac 内存 | 可忽略 | 不新增音频缓冲或持续采集 |
| Mac 网络 | 少量 mDNS | 局域网服务广播，没有云端往返 |
| Mac 唤醒 | 需要优化 | 暗唤醒反复启动是主要隐患 |
| Mac 电量 | 待实测 | P2P/AWDL 常驻可能有成本 |
| iPhone CPU/电量 | 无新增后台 | 只在打开 App 时浏览，不新增定时扫描 |
| 连接延迟 | 亚秒到数秒 | 同网段 Bonjour 较快；P2P 兜底从 3 秒后开始 |
| 音频与按键 | 无变化 | 自动连接不自动开麦，不改变语音链路 |

两个隐藏成本必须先处理：

1. **暗唤醒重启监听**：不处理，常驻会变成“常驻 + 每 40 秒启停”。
2. **二维码 10 分钟定时刷新**：不处理，连接页未打开也会周期性工作。

建议实测：

- 空闲 30 分钟：监听开/关的 CPU、Energy Impact、唤醒次数。
- 整夜睡眠 8 小时：统计 `system_did_wake` 与 `listener_ready`，确认没有暗唤醒启动。
- 20 次 iOS 冷启动：统计打开 App 到 `connected` 的中位数和 P95。
- 电池模式：对比普通 Bonjour 与 P2P/AWDL 常驻的功耗。

建议体验目标：同网段冷启动连接中位数不超过 1.5 秒，P95 不超过 3 秒；空闲监听的 CPU 和功耗与关闭监听时没有可见差异；整夜睡眠不出现周期性监听启停。

## 兼容与边界

- **Mac App 必须运行**。App 完全退出时，iPhone 不能连接。
- **Mac 系统重启**需要用户开启“登录时启动”，否则需要手动启动 App。
- **Mac 睡眠时不能连接**。唤醒后恢复监听，不承诺由 iPhone 唤醒 Mac。
- **iOS App 必须打开或回到前台**。后台被系统挂起时不保证保持连接。
- **同一局域网或可用的点对点链路**。访客 Wi-Fi、客户端隔离、防火墙、VPN 可能阻断发现。
- **本地网络权限必须允许**。iOS 和 macOS 的系统权限都不能由 App 绕过。
- **会员权益必须有效**。权益失效时监听停止，恢复后按自动连接意图重试。
- **iOS 重装或更换手机**会产生新身份，必须重新批准。
- **旧版 iOS 没有长期身份签名**时，Mac 无法静默信任，仍需手动批准。
- **旧版 Mac 没有电脑身份字段**时，新版 iOS 不能安全地静默自动连接。
- **公开兼容包没有手机连接能力**。本方案只适用于完整集成包。
- **多台 Mac**需要上次电脑记忆和电脑身份校验，否则可能连错。
- **iPhone 与 Watch 共用状态**时，两者会一起自动开启；如只想要 iPhone，需要拆分。
- **自动连接不等于自动开麦**。麦克风仍由用户动作触发。

## 验证计划

### 自动化

- 自动连接设置的持久化、迁移和清除。
- 启动恢复的完整条件矩阵：Onboarding、会员、受信任设备、自动连接意图。
- 用户关闭与系统关闭的分支；会员恢复后的自动重试。
- 睡眠、暗唤醒、屏幕唤醒和 App 激活的生命周期。
- 受信任设备静默批准；未知设备仍需批准。
- Mac 身份签名、验证、固定和身份变化拒绝。
- 上次电脑优先、超时放宽和服务名变化。
- 旧客户端和新客户端的协议兼容。

### 真实设备

- Mac App 重启后，打开 iOS App 自动连接。
- Mac 系统重启且登录项开启后，打开 iOS App 自动连接。
- iOS 冷启动、后台返回、切 Wi-Fi、Mac 睡眠唤醒。
- Mac 崩溃或快速重启导致 Bonjour 服务名变化。
- 两台 Mac 在同一局域网，确认连接上次电脑。
- 首次升级后的重新确认。
- 清除受信任设备、iOS 重装、旧版客户端。
- 会员过期、恢复和账号切换。
- iPhone 与 Watch 同时开启时的连接隔离。
- 自动连接后，按键、语音、尾音和文字上屏保持现有结果。

### 性能与文档

- 按上文实测项记录设备型号、macOS 版本、电源状态、网络环境和采样命令。
- 新增或更新 `Testing/` 自动连接测试手册。
- 更新 `Testing/NearbyMobileWaitingCancellation.md` 中“启动时不自动等待”的用例。
- 更新连接页文案和受信任设备说明。
- 更新 `TODO.md` 的现行行为说明和候选状态。
- 如修改 Onboarding 文案或状态，按 Onboarding 门禁更新截图和测试手册。

## 跨仓拆分

- **本仓库**：`AppSettings` 保存自动连接意图和迁移；`BridgeAppModel` 负责启动恢复、用户/系统关闭分流和会员重试；`NearbyRemoteLifecycle` 负责睡眠和暗唤醒策略；`SettingsView` 负责状态、停止入口和登录项提示。
- **私有 Mac 组件**：Mac 长期身份密钥和签名、自动模式只接受受信任设备、二维码按需生成。
- **iOS 私有仓库**：Mac 身份固定和校验、上次电脑持久化、身份不匹配和多 Mac 的界面提示。
- **Windows 私有宿主**：如果产品要求跨平台一致，需要实现同等的电脑身份验证和自动连接策略；否则必须明确 Windows 仍为手动连接。

协议字段必须保持可选和向后兼容。共享协议改动要在 Mac、iOS 和 Windows 分别测试旧版本组合。

## 开放决策

实现前需要确认以下产品决策：

1. 已有受信任设备的用户，升级后是否默认开启自动连接。
2. 自动模式是否只接受已受信任设备，还是允许未知设备触发授权弹窗。
3. iPhone 与 Watch 是共用自动连接状态，还是拆分。
4. 电脑身份验证是否与零点击自动连接同版本交付。
5. Mac 重启系统后，是否提示用户开启“登录时启动”，还是只提供入口。
6. 用户点击“取消连接”时，是停止本次会话，还是同时关闭自动连接。

推荐默认：

- 已有受信任设备时迁移为开启，并显示明确状态。
- 自动模式只接受已受信任设备。
- 电脑身份验证与零点击同版本交付。
- 登录项只提示，不静默注册。
- “取消连接”同时关闭自动连接，避免下次启动又自动恢复。

## 代码证据

公开仓库内可直接核对的入口：

- [BridgeAppModel.swift](../../Sources/RemoteMic/BridgeAppModel.swift#L865)：手机连接开启状态。
- [BridgeAppModel.swift](../../Sources/RemoteMic/BridgeAppModel.swift#L2154)：App 停止时重置。
- [BridgeAppModel.swift](../../Sources/RemoteMic/BridgeAppModel.swift#L2824)：用户入口开启监听。
- [BridgeAppModel.swift](../../Sources/RemoteMic/BridgeAppModel.swift#L1687)：受信任设备判定。
- [AppSettings.swift](../../Sources/RemoteMic/AppSettings.swift#L3580)：受信任指纹存储。
- [NearbyRemoteLifecycle.swift](../../Sources/RemoteMic/NearbyRemoteLifecycle.swift#L72)：睡眠与唤醒生命周期。
- [SettingsPageRegressionTests.swift](../../Tests/RemoteMicTests/SettingsPageRegressionTests.swift#L661)：现行“启动不自动监听”回归。
- [Localizable.strings](../../Resources/zh-Hans.lproj/Localizable.strings#L440)：现行“每次启动手动点击”文案。
- [NearbyMobileWaitingCancellation.md](../../Testing/NearbyMobileWaitingCancellation.md)：现行启动关闭用例。
- [remote-connection-lifecycle/PRODUCT_SPEC.md](../remote-connection-lifecycle/PRODUCT_SPEC.md)：附近连接与恢复的现行产品边界。

iOS 客户端和 Mac 私有监听组件分别位于独立私有仓库。本文只记录公开行为、兼容边界和验证要求，不复制私有实现。

## 交付状态

本提案不包含以下改动：

- 不修改业务代码。
- 不新增或修改测试。
- 不修改配置、依赖、发布资产或用户可观察行为。
- 不改变当前“每次启动后手动连接”的行为。

下一步：

1. 评审本方案的 A/B 范围和开放决策。
2. 确认产品规范、测试手册和跨仓依赖。
3. 从最新 `origin/main` 创建实现分支，先完成方案 A，再按决定加入方案 B。
4. 完成自动化、真机、性能和回归验证后再交付。
