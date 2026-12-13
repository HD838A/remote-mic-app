# macOS 27 状态栏悬停提示残留在屏幕底部

- 时间：2026-12-08
- 状态：已修复并在 macOS 27.0.1 本机验证；等待 PR CI 与 macOS 26 悬停基线验收
- 影响范围：macOS 27 及以后菜单栏 SayAll 图标的悬停提示；macOS 26 及更早不受影响
- 简单描述：鼠标移开菜单栏图标后，“无线麦 SayAll：设备已连接”气泡仍留在屏幕上，位置可漂到屏幕底部；退出 App 后消失。

## 现象与证据

用户现场截图：340 × 74 px（Retina 下 170 × 37 pt）的深色圆角气泡，文字为：

```text
无线麦 SayAll：设备已连接
```

该文字只来自状态栏按钮的 `toolTip` 和无障碍标签，不是通知，也不是菜单栏标题。

本机环境：

- macOS 27.0.1（26A434）。
- 已安装 SayAll 2.0.18（Build 526）。
- 2026-12-08 09:02:39 和 11:17:10 的 `UI STATUS_ITEM` 日志均为 `rendering=image`，说明菜单栏按钮使用 18 × 18 图标渲染。宽约 170 pt 的文字气泡不可能是按钮本身。
- 当日会话中 `UI STATUS_ITEM` 只在启动和连接状态变化时各记录一次，没有连续刷新。

## 根因

`StatusItemPresentation.apply(to:description:)` 无条件设置：

```swift
button.toolTip = description
button.setAccessibilityLabel(description)
```

`RemoteMicApp.refreshStatusItemPresentation()` 用产品名和连接状态拼出提示文字。macOS 27 的 AppKit `NSToolTipManager` 存在回归：菜单栏状态项的 tooltip 可能在指针离开后不收起，窗口留在屏幕上。公开证据：

- [Apple Developer Forums 856187：macOS 27.2 NSStatusItem tooltip stays on screen](https://developer.apple.com/forums/thread/856187)。
- [EasyTier #2918：macOS 27 上托盘悬停提示卡在屏幕上不消失](https://github.com/EasyTier/EasyTier/issues/2918)，窗口取证为 `layer=103`、`alpha=1.0`、属主为应用进程。
- [Fleet Desktop #57432：menu bar tooltip gets stuck on screen on macOS 27.2](https://github.com/fleetdm/fleet/issues/57432)。

公开报告集中在 macOS 27.2.x。本机为 27.0.1，无法仅凭现有截图证明同一回归；但现象、文字来源和窗口行为一致。

## 修复

- 在 macOS 27 及以后不设置可见的 `button.toolTip`，避免 AppKit 创建可残留的 tooltip 窗口。
- 继续设置 `setAccessibilityLabel`，VoiceOver 仍能读出“无线麦 SayAll：设备已连接”等状态。
- 菜单中的连接状态项不变，用户仍可从状态菜单查看当前状态。
- macOS 26 及更早继续设置悬停提示，不改变既有行为。
- `UI STATUS_ITEM` 日志新增 `tooltip=disabled|enabled`，用于确认规避是否生效。

版本判断为纯函数 `StatusItemPresentation.supportsHoverTooltip(on:)`，测试可直接覆盖 macOS 26、27 和 28。

## 验证

- 定向测试：`swift test --disable-keychain --filter StatusItemPresentationTests`，12 tests / 1 suite passed，构建 108.47 秒。
- 本地化回归：`swift test --disable-keychain --filter LocalizationTests`，15 tests / 2 suites passed。
- 全量测试：`swift test --disable-keychain -j 4`，1857 tests / 134 suites passed，157.44 秒。
- `git diff --check`：通过。
- 真实界面：已安装 Build 527（public 本地测试包，ad-hoc 签名，source `171f700c`，`dirty=false`），在 macOS 27.0.1 上执行“悬停 2.2 秒 → 点击打开菜单 → Esc → 移开指针 2.2 秒”。`CGWindowListCopyWindowInfo` 未发现 SayAll 或 layer 103 的残留窗口；菜单栏状态项可通过辅助功能读取 `desc=无线麦 SayAll：设备已连接`、`help=` 为空。
- 运行日志：Build 527 启动和连接时均记录 `UI STATUS_ITEM ... rendering=image tooltip=disabled`。
- 截图：`/tmp/sayall-status-hover-icon-only.png`（本次运行，未入库），显示悬停后菜单栏无 tooltip。PR 附件使用同一文件。
- 未覆盖：macOS 26 及更早的悬停文字未在本机实测；由 `supportsHoverTooltip(on:)` 的单测覆盖版本分支。
- 当前已卡住的 tooltip 不会因为源码修改而消失；必须退出并重新启动使用新构建的 SayAll。

## 边界与已知限制

- 这是 macOS 27 AppKit 回归的应用侧规避，不是系统修复。Apple 修复后可以重新评估是否恢复悬停提示。
- 单元测试只能证明按钮不再设置 `toolTip`，不能证明 AppKit 不再绘制残留窗口；最终判定需要真实 macOS 27 界面验收。
- 旧系统仍显示悬停提示。如果产品决定在所有系统去掉悬停提示，需要另做产品决策并更新测试手册。
