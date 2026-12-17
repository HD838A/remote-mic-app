# 翻页与翻半页滚动距离过大

- 时间：2026-12-17
- 状态：候选修复完成；待真实遥控器与目标 App 位移验收
- 影响范围：macOS「向上翻页」「向下翻页」「向上翻半页」「向下翻半页」四个动作
- 功能点：滚动区域与翻页动作
- 简单描述：用户反馈四个翻页动作一次移动的距离都过大；翻页和翻半页看起来分别接近多屏和整页。

## 原始记录与证据

- 用户于 2026-12-17 反馈：「向上翻页、向下翻页，向上翻半页、向下翻半页，翻的都太多了。」
- 本轮没有提供现场运行日志或具体目标 App，根因通过代码核对和本地隔离测量实验确认；实验未读取用户内容或使用真实用户数据。
- 本地隔离测量（独立临时 Chrome profile，900×780 窗口内容高度 748）：
  - `CGEvent` 行单位滚轮：1 行 = 36 px，10 行 = 400 px，13 行 = 520 px，20 行 = 748 px（达到视口封顶）。
  - 当前代码对 700 pt 区域整页计算 53 行（20+20+13），实测 `20 + 20 + 13` 三块合计移动 2016 px = 2.7 屏；半页 29 行（20+9）两场合计 1108 px = 1.48 屏。
  - `CGEvent` 像素单位滚轮：100 / 400 / 748 / 1000 px 分别精确移动 100 / 400 / 748 / 1000 px；400+400 px 精确移动 800 px。
- 本地隔离 WKWebView：行单位 5 / 10 / 20 行移动 200 / 400 / 800 px；像素单位 100 / 400 px 精确移动 100 / 400 px。
- 本地隔离 AppKit `NSScrollView`：行单位 1 / 10 / 20 行移动 10 / 100 / 200 pt；像素单位 100 / 400 px 精确移动 100 / 400 pt。
- 既有 `feature/scroll-region-page-actions/README.md` 与提交 `3d779898` 记录：WorkBuddy 实测忽略合成像素滚轮，行单位 10 行约 120 pt，因此行滚轮回退必须以 10 行块投递；提交 `0b21169a` 将块大小改为 20 行并统一按 12 pt/行换算，后续未重新完成跨 App 位移验收。

## 代码根因

`Sources/RemoteMic/ScrollRegionTarget.swift` 与 `ScrollRegionInjector.swift` 对所有非原生翻页 App 统一使用「12 pt/行 + 20 行一块」的行滚轮换算：

1. 12 pt/行只匹配 AppKit 默认的 10 pt/行附近，不匹配 Chromium/WebKit 的 40 px/行，导致目标行数被放大约 3.3 倍。
2. Chromium 对单次 20 行事件按视口高度封顶（约 748 px），而整页 53 行被拆成 3 块，每块都接近一屏，合计约 2.7 屏；半页 29 行拆成 2 块，合计约 1.5 屏。
3. WorkBuddy 的已实测 10 行块被改成 20 行块，损失了原先标定。

## 修复

- 像素滚轮优先：`ScrollRegionRule.pageScrollPixels(regionHeight:step:)` 按区域高度 × 0.9 / 0.5 计算总像素，`ScrollRegionInjector` 以 400 px 为块投递并精确累加，不再依赖 App 行高。Chrome、Safari/WebKit、AppKit 及自定义 App 使用像素滚轮。
- WorkBuddy 行回退：预置规则将 `com.tencent.workbuddy.mac` 标记为 `wheelUnit = .line`，恢复已实测的 12 pt/行与 10 行块换算；其他预置和自定义目标默认像素单位。
- 连发限速：行回退最长 120 行 = 12 块 × 60 ms = 660 ms，`pageRepeatMinimumMilliseconds` 调整为 700 ms，避免按住连发取消上一页最后一块；像素路径通常 1～2 块，保持原节奏。
- 日志：`SCROLL PAGE wheel` 增加 `unit=pixel|line`，按单位输出 `total_pixels` / `pixels_per_chunk` 或 `total_lines` / `lines_per_chunk`；`completed` 同步记录单位和总量。
- 同步 `feature/scroll-region-page-actions/README.md` 与 `Testing/ScrollAreaPageActions.md`。
- 不修改产品规范中的目标距离（整页 0.9 屏、半页 0.5 屏），不修改原生 `AXScrollUpByPage` / `AXScrollDownByPage` 整页路径，不修改行滚动动作。

## 自动化验证

- `SAYALL_PRIVATE_PLATFORM_MODE=public swift build --disable-keychain`：公开模式构建通过。
- 定向 `swift test --disable-keychain --filter ScrollRegionTests`：28 项通过。
- 全量 `SAYALL_PRIVATE_PLATFORM_MODE=public swift test --disable-keychain`：1837 项 / 130 suites 通过。
- `SKIP_SWIFT_PACKAGE_BUILD=1 ./scripts/test.sh`：50 项通过。
- `bash scripts/verify-repository-governance.sh origin/main`、`zsh scripts/check-repository-boundaries.sh`、`zsh scripts/verify-localizations.sh`、`git diff --check`：通过。
- 真实设备/目标 App 验收：Chrome、Safari、WorkBuddy、cmux、企业微信的真实滚轮位移与方向仍需按测试手册测量；自动化与隔离实验不能替代真实 App 位移验收，本修复作为候选进入 PR。
