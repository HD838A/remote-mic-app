# HID-only 档案未绑定 BLE identifier，小米遥控器语音键没有音频

- 时间：2026-11-29
- 状态：代码修复与自动化完成；RC001 兼容变体和 RC003 的端到端发送、跨设备交替与短句完整性均通过用户实测；其余真机边界待验证
- 影响范围：macOS；小米 RC001 / RC003 兼容变体；HID-only 档案与 BLE identifier 的首次绑定
- 功能点：遥控器档案身份、BLE 语音连接、已连接设备卡、Fn 语音键
- 简单描述：遥控器普通按键可用，但设置页没有对应卡片，按语音键没有音频；在线 BLE 设备与已选中的 HID-only 档案没有绑定。

## 现场证据

- 当前 Mac 上两台小米遥控器均通过 ATVV 连接，DIS Model Number 分别为 `RC001` 和 `RC003`。
- 两台设备的 GATT 服务、HID Report Descriptor 和 `F5 → Fn` UserKeyMapping 一致；语音键差异不是协议或按键映射差异。
- 当前偏好域中，选中档案的型号为 `unknown`、只有 HID 指纹、没有 BLE identifier；该 HID 指纹与在线 RC001 的 `PhysicalDeviceUniqueID` 摘要一致。
- 在线 RC001 的 BLE identifier 没有被任何档案保存；在线 RC003 同时有 HID 指纹、BLE identifier 和卡片。
- 按 RC001 语音键时没有语音电平，按 RC003 语音键正常。普通按键仍可执行，因为 HID 链路独立于 BLE 档案。
- 本记录不保存设备名称、identifier、序列号和外壳变体型号。

## 根因

1. HID 协议不携带遥控器型号，HID-only 档案在 BLE 识别前保持 `.unknown`。
2. `RemoteIdentityReconciliationPolicy` 只把 `rc001` / `rc003` 纳入旧 identifier 替换；`.unknown` 的 HID-only 档案没有资格参与。
3. 发现流程只处理“已有旧 BLE identifier”的替换，没有处理“HID-only 档案还没有 BLE identifier”的首次绑定。
4. 因此在线 RC001 无法把 BLE identifier 写回已选中的 HID-only 档案，也不会生成可用的 BLE 语音桥；卡片和语音同时缺失。
5. DIS 型号仍是 `RC001`，现有目录已经能识别；不需要新增型号，也不能用外壳标识参与协议判定。

## 修复

- 新增 `RemoteIdentityReconciliationPolicy.linkCandidate`：只在当前 identifier 未被占用、HID 指纹唯一命中、档案没有 BLE identifier 时返回可绑定档案；Apple / Chromecast 私有适配器排除。
- 旧 identifier 替换策略保持只对已验证的 `rc001` / `rc003` 使用；首次绑定的未知型号资格单独计算，不扩大旧值替换的适用面。
- 新增 `AppSettings.linkBluetoothIdentifier`：只写入 BLE identifier，保留档案 ID、HID 指纹、型号、名称、选中状态和全部按键映射；写入前再次用 HID 指纹验证当前 identifier，并保存合并前恢复快照。
- `BridgeAppModel.reconcileStaleRemoteIdentity` 在发现阶段先尝试首次绑定，再尝试旧 identifier 替换；日志只记录 `result=linked` / `result=replaced`、型号和结果，不记录 identifier 或名称。
- 准入前探测只允许修复已有旧 identifier（`allowLink=false`），不把尚未准入的外来设备绑定到未知 HID 档案；通过准入的连接路径才允许首次绑定。
- 不新增外壳变体型号、目录条目或 ATVV 分支；支持路径继续以设备上报的 DIS `RC001` / `RC003` 和现有语音协议为准。
- 语音进行中或首个语音启动等待中不绑定，避免中断当前收音。

## 影响范围

### 会受影响

- 首次连接后先建立 HID-only 档案、随后才收到 BLE 身份的小米遥控器。
- 已选中 HID-only 档案但 BLE identifier 未写回的历史分裂状态。
- 旧 identifier 替换仍只对已验证的 `rc001` / `rc003` 生效；本次没有扩大该路径。

### 不受影响

- Apple 遥控器和 Chromecast：使用私有适配器，明确排除。
- 没有 HID 指纹的新设备：仍按原逻辑创建 BLE-only 档案。
- 已有完整 HID + BLE 档案：不会被替换或重复绑定。
- 按键映射、自定义名称、选中状态、音频编解码、ATVV 命令和 HID 映射未修改。
- 全新设备的正常 BLE 注册路径未改变；不需要为该路径新增型号白名单。

## 验证

自动化：

- `swift test --disable-keychain --filter 'BluetoothLifecycleTests|RemoteProfilePersistenceTests'`：103 项通过。
- `swift test --disable-keychain`：1765 项、128 个 suite 通过。
- `./scripts/test.sh`：50 项项目自检通过；构建通过。
- `./scripts/verify-repository-governance.sh`：通过。

覆盖：

- `RemoteIdentityReconciliationPolicy.linkCandidate`：唯一命中、identifier 占用、重复 HID 指纹、已有 BLE 字段、Apple / Chromecast 排除。
- `RemoteIdentityReconciliationPolicy.replacement`：已验证的小米型号仍可修复，私有适配器和未知型号仍拒绝，旧值替换范围不变。
- `AppSettings.linkBluetoothIdentifier`：只写 BLE 字段，保留选中档案、HID 指纹、型号和按键映射；重复绑定和跨档案抢占拒绝。
- 发现桥接线：先尝试首次绑定，再尝试旧 identifier 替换；日志包含 `result=linked`。

真实设备验证：

- [x] 2026-11-29：在本地 public 测试包 build 473（源码 `0e8f5b31`）上，RC001 兼容变体首次绑定后卡片出现。选中该卡片后按语音键，日志出现 `ATVV STREAM accepted model=rc001`，完成 5.0 秒、319 批音频采集，在 11:07:20 保存 16 字转写，11:07:21 的 OK 键触发 `returnKey` 成功发送。用户确认该条消息由 RC001 兼容变体发送。
- [x] 2026-11-29：同一机器上的 RC003 语音仍正常；日志出现 `model=rc003` 的 8.4 秒音频流，随后 OK 键发送成功。用户确认最近一条消息由 RC003 发送。
- [x] 2026-11-29：用户交替使用 RC001 兼容变体和 RC003 连续发送多条消息；日志 trace 4–9 交替出现 `model=rc003` / `model=rc001`，每段 2.6–5.3 秒，均产生独立转写（12、12、17、9 字等），最后 OK 键发送成功。用户确认每一句都完整，跨设备交替和短句完整性通过。
- 全新 RC001 / RC003 首次连接仍能建立单一 HID + BLE 档案。
- 系统重新配对导致 identifier 变化后，选中档案仍能恢复语音。
- 连续语音、极速按下/释放、尾字完整和第三方语音工具文字上屏按硬件语音合同验收。

## 验证边界

- 自动化不能证明 CoreBluetooth 实际投递通知或真实语音工具收到文字；仍需实体遥控器和目标语音工具验收。
- 本修复只恢复档案身份绑定，不改变 ATVV 音频路径；若设备本身不发送 `STREAM_START` / `AUDIO`，仍会表现为无音频，需要单独按设备日志排查。
- 外壳标识不进入型号目录；支持判定以设备 DIS Model Number 和现有 ATVV 能力为准。

## 防复发

- 身份路径拆成两条：`linkCandidate` 只处理“HID-only 且没有 BLE 字段”的首次绑定；`replacement` 只处理已验证型号的旧 identifier 替换。未知型号不会扩大旧值替换范围。
- 绑定在变更边界再次用 HID 指纹验证当前 identifier，调用方策略之外再加一道检查；重复指纹、identifier 冲突、已有 BLE 字段和私有适配器都拒绝。
- 已存在的 bridge 也必须先尝试绑定，再执行重连；绑定后补一次 `registerBluetoothBridgeIfNeeded` 和 `refreshBluetoothPresentation`，避免“bridge 已就绪但卡片和型号停在旧状态”。
- Ready 时如果仍然拿不到档案，记录 `REMOTE PROFILE ... result=missing reason=ready_bridge_without_identifier`，让同类问题在现场日志里直接暴露，而不是表现成无声缺卡。
- 回归矩阵覆盖：HID 先到、BLE 先到、已选中 HID-only 档案、已存在 bridge、identifier 冲突、重复指纹、私有适配器、全新设备。测试手册增加首次绑定用例，发布前用干净偏好域做真机首次连接，而不是只测已配对设备。
- 支持判定固定为设备 DIS 型号和 ATVV 能力；外壳、销售名和变体标识不进入身份或型号逻辑，避免再出现“标签支持了，但身份链路没接上”。

## 关联

- 2026-11-21 的旧 identifier 替换记录只覆盖已有旧值的小米档案；本记录补充 HID-only 档案还没有 BLE identifier 的首次绑定，旧值替换范围保持不变。见 [`2026-11-21-stale-bluetooth-identity-after-repair.md`](./2026-11-21-stale-bluetooth-identity-after-repair.md)。
