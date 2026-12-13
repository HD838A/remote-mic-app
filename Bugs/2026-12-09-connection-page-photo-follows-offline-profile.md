# 连接页配图跟随离线选中档案

- 时间：2026-12-09
- 状态：代码修复；等待真实界面回归
- 影响范围：连接页当前设备面板、遥控器配图、三行连接状态
- 简单描述：苹果遥控器已连接并显示在线卡片，但下方配图是 Chromecast 遥控器。

## 现象与证据

用户截图显示连接页当前设备卡片为“苹果遥控器 Type-C”，状态“已连接”，电量 98%；卡片下方配图却是 Chromecast 遥控器。

只读核对本机偏好域：

- `selectedRemoteProfileID` 指向离线的 Chromecast 档案。
- 在线的苹果遥控器档案没有被选中。
- `refreshBluetoothPresentation()` 在选中档案是私有适配器且离线时，把 `connectionStatus` 写成“搜索中”。

因此同一面板同时出现“在线苹果卡片”和“Chromecast 配图”，下方三行状态也不显示。

## 根因

`SettingsView.connectionRemotePhoto` 和当前设备状态行直接读取 `settings.selectedRemoteProfile`，但连接页设备选择器只列出在线档案。

选中档案离线时，选择器没有选中项，配图仍读取离线档案。按键页有 5 秒重连窗口并在窗口结束后回退到在线设备；连接页没有对应回退，问题会一直保留。

## 修复

- 新增 `BridgeAppModel.selectConnectedRemoteForConnectionPage()`：
  - 当前选中档案在线时保持不动。
  - 当前选中档案离线时，复用既有 `applyConnectedRemoteFallback(trigger: "connection_page")` 回退到实际在线设备。
- 连接页在 `onAppear` 和 `connectedRemoteProfileIDs` 变化时调用该方法。
- 当前会话存在手动选择或按键页待重连窗口时，不切换选中项。
- 回退只在当前没有选中项时写回偏好；已有历史选择时切换当前活动档案，但不改磁盘偏好。

## 验证

- `xcrun swift test --disable-keychain --filter 'RemoteDeviceNamePolicyTests|ConnectionStatusTests|SettingsPageRegressionTests'`：**125 tests / 3 suites passed**。
- 新增行为回归：选中的离线 Chromecast 档案存在、在线 Xiaomi 档案已连接时，连接页回退选择在线档案，状态改为已连接，磁盘中的选中偏好保持不变。
- 新增行为回归：当前选中在线设备时保持不动；当前会话有手动选择或按键页待重连窗口时保持当前选中项。
- 新增静态回归：连接页必须在出现和在线设备变化时执行回退，回退方法必须检查手动选择、待重连窗口和选中档案在线状态。
- `xcrun swift build --disable-keychain`、`scripts/verify-repository-governance.sh` 和 `scripts/check-repository-boundaries.sh` 通过。
- 带私有 2.22.2 预构件的宿主 Release 构建通过。
- 新增截图夹具 `connection-page-offline-selection`：在线苹果遥控器 + 离线 Chromecast 选中项。离屏生产视图在 `1067 × 760` 下显示苹果卡片、苹果配图、“苹果遥控器已连接”和 Apple 状态行；Chromecast 保留在“连接过的设备”并显示未连接。
- 待执行：安装修复后的本地测试包，确认真实苹果遥控器在线、Chromecast 档案离线时，连接页显示苹果配图和苹果状态，不再显示 Chromecast 配图。

## 边界

- 不修改按键页的 5 秒重连窗口和手动选择代码；连接页在手动选择或待重连窗口存在时保持当前选中项。
- 不改变手动连接行为，不重建其他健康链路。
- 不修改遥控器档案、映射、电量或语音链路。
- 连接页当前选中设备短时断开时，可能切换到另一台在线设备；本次不增加延迟确认，避免引入新的定时状态。
