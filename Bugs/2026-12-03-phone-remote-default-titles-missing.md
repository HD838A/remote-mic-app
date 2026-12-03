# 手机端 TV / 菜单键没有动作标签

- 时间：2026-12-03
- 状态：修复已提交，`RemoteMic` 目标构建通过；真实 iPhone / 小程序 + Mac 逐键复测待执行
- 影响：Mac 手机遥控。局域网 iOS 与云端小程序共用同一份 `buttonTitles`，两端同时受影响
- 关联：iPhone 端 `MiddleControlButton` 没有内置名兜底；Windows 宿主没有出厂默认映射

## 现象

- iPhone 连接 Mac：TV 键只有图标，下方没有动作名；同一屏「上」「主页」却显示「打开微信」「复制」。
- 同一台 iPhone 连接 Windows：TV 显示「→」。
- 小程序连接 Mac：TV 只显示键名「TV」，不是动作名。

## 根因

1. 手机端只渲染宿主下发的 `buttonTitles[command]`。`MiddleControlButton` 只在 `customTitle != nil` 时渲染文字，
   没有内置名兜底；命令名与宿主一致（`.television` → `"tv"`），所以空白只可能来自宿主不下发。
2. Mac 宿主 `updatePhoneRemoteButtonTitles` 发送的是「与出厂默认不同的差集」：

   ```swift
   guard buttonProfileTitle != nil || action != AppSettings.defaultBindings[button] else { continue }
   ```

   `AppSettings.defaultBindings` 里 `.tv` 是 `.appSwitcher`（`.menu` 是 `.contextMenu`）。只要用户没改过单击动作，
   这个键就不进 payload，手机端就是空白——而 TV / 菜单的默认动作恰恰是「图标看不出来」的那一类。
   反过来，TV 在基础映射里被改成非默认动作时，旧代码会照常下发、显示和执行；所以现象只出现在「TV 保持默认」时。
3. Windows 宿主的默认映射是空表（`ButtonMappings::default()` 的 `actions` 为空），每个动作都算用户配置，
   所以 `phoneRemoteButtonTitles` 一定有标签。两端观感差异来自这里，不是协议差异。

## 修复

- 判据改为 `buttonProfileTitle != nil || action != .disabled`：除真正没有动作的键外，一律下发当前生效动作名
  （键位方案标题优先，其次基础映射）。规则集中在 `PhoneRemoteButtonTitlePolicy`，模型只负责取标题。
- **Watch 仍是「只发自定义键」的小字典**：它走 BLE 通知，`WatchBluetoothRemoteServer.send` 单次 `updateValue`
  不分片，手表端对每条通知整帧 `JSONDecoder.decode`，超长截断即 `ble_message_rejected`。全量标题会把 `ready`
  从约 194 B 涨到约 421 B，因此只给手机 / 网页发全量，Watch 维持原口径：只发自定义键，并去掉原先会混进来的
  「未设置」（`.disabled` 且无方案覆盖）——它目前也不渲染标题。
- 禁用键继续不下发，符合 `docs/design/shortcut-naming.md`「禁用 → 手机端不显示」。
- 空标题也不再下发：客户端把「有标题」当作「要渲染文字」，空串会占掉标签位置、把图标挤小却什么都不显示。

## 验证

- `swift build --disable-keychain --target RemoteMic`：通过（2026-12-03）。
- `swift test --disable-keychain --filter PhoneRemoteButtonTitlePolicyTests`：覆盖默认动作下发、禁用跳过、
  方案覆盖、无出厂默认的按键、Watch 只发自定义六种组合。
- 未执行：真实 iPhone / 小程序连 Mac 后逐键核对；Windows 对照；Watch 连接与改键后重连。

## 边界

两层「方案」不要混为一谈：

| 层 | 覆盖范围 | TV |
| --- | --- | --- |
| 遥控器配置方案 / 基础映射（`settings.configuredBaseAction`、`remoteDeviceProfiles`） | 12 键 | **正常配置、正常显示、正常执行** |
| 键位方案（私有组件，按 App 覆盖，`RemoteMicButtonProfileContract`） | 10 键 | 不在范围：行内显示基础映射的动作且不可编辑，执行时回退基础映射 |

所以「TV 绑定能显示、能执行」是成立的：它落在基础映射那一层；键位方案作用域只是不接管 TV。
只有当键位方案文件里**直接携带** TV 绑定时（市场包 / `.sayall` 导入），那条绑定本身会被忽略，
显示与执行仍走基础映射——这是「键位方案不覆盖 TV」的结果，不是 TV 失效。

- 标题只按**单击**动作生成；只配置了双击 / 长按的键仍没有标签。Windows 侧按 single → long → double 取第一个非禁用动作，
  两端在这条边界上仍不一致，本次未统一。
