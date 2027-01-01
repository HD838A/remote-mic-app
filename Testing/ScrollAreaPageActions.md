# 滚动区域与翻页动作测试手册

## 适用范围

- 分支：`fix/page-scroll-distance-20261217`（基线 `origin/main` = `b8ee05841475b1ef73acd24c6b69e2b18458174a`）
- 平台：macOS；RC001 / RC003 通过蓝牙连接
- 目标：确认「向上/向下翻页」「向上/向下翻半页」滚动的是**正确的区域**，并且不移动焦点、不移动指针、不误翻侧栏

## 测试前准备

1. 安装本次测试包并启动 App，授予辅助功能与输入监控权限。
2. 第一轮在「按键映射」页把方向上设为「向上翻页」、方向下设为「向下翻页」，其余按键保持默认。
3. 第二轮把方向上设为「向上翻半页」、方向下设为「向下翻半页」，其余配置不变，便于比较同一 App 的整页与半页距离。
4. 准备内容长于一屏的样本：cmux 终端、WorkBuddy 或 Claude 的对话、Chrome 长网页、企业微信会话列表。
5. 记录测试开始时间，保留 `~/Library/Logs/RemoteMic/runtime.log`。

## 用例 1：预置区域（原生 App，cmux）

1. 把 cmux 切到前台，光标停在终端内容区，先滚到最底部。
2. 单击方向上键，再单击方向下键；随后按住方向上键 2 秒。

预期：内容按页移动，接近一屏；指针不在 cmux 上时也仍然滚动 cmux；侧栏与标签条不动；按住行为由连发策略决定，本次不做通过条件。

失败：内容不动、只动侧栏、指针所在窗口被滚动、方向相反。

## 用例 1b：半页距离（行高不同的两个 App）

1. 用第二轮配置，在 cmux 和 WorkBuddy 中各把内容滚到中间位置。
2. 单击方向上键，记录内容移动距离；再单击方向下键，确认回到接近原位置。
3. 在同一窗口高度下切换整页配置重复一次，比较整页和半页。
4. 按住方向上键约 1 秒后松开，确认每次重复都是半页距离，松手立即停止。

预期：半页明显小于整页，约为可视内容区高度的一半；同一 App 的半页落在 `0.35～0.65` 屏；按住连发不把单次半页放大成整页。

失败：半页接近或等于整页、半页超过 `0.75` 屏、半页只移动 3 行、方向相反、松手后继续翻页。

## 用例 1c：原生翻页 App 的半页回退

1. 在 cmux 或企业微信中把内容滚到中间位置。
2. 使用第二轮半页配置，单击向上/向下各一次。
3. 检查日志中的 `SCROLL PAGE` 和 `SCROLL PAGE wheel`。

预期：半页不走 `AXScrollUpByPage` / `AXScrollDownByPage`，而是走滚轮路径；如果该 App 接受合成滚轮，内容移动约半屏；如果不接受，明确记录为不支持或未验证。

失败：静默退回整页、把 `state=queued` 当作成功、半页没有移动却记录为通过。

## 用例 2：Electron 应用（WorkBuddy / Claude / Codex）

1. 同一按键在 WorkBuddy 对话页执行一次向上、一次向下。
2. 在 Claude 与 Codex 上重复。

预期：所有预置 App 不学习也能翻页。cmux / Chrome 走内容容器；WorkBuddy 及未标定 App 以窗口中心为准，整页约移动一屏，半页约移动半屏。只有自定义 App 显示「需学习」。

失败：翻错区域、翻到右侧面板、什么都不发生却没有提示。

## 用例 2b：未实测 App 的默认策略（Safari / Xcode / Zed / 微信 / 网易云音乐）

1. 分别把 Safari 长网页、Xcode 编辑器、微信聊天记录切到前台，先滚到中间位置。
2. 点一次向下翻页，再点一次向上翻页。

预期：显示「预置可用」，不需要学习；按 `windowRect` 在窗口中心投递，内容通常能滚动。


判定：如果窗口中心落在侧栏、编辑器预览或非内容区，导致“有滚动但滚错块”，记录为**未通过**，写进本手册的验收记录，并提示用户学习区域；不得把该 App 标为已验证。

## 用例 2c：内置记录的 App（DimAgent）

DimAgent 的滚动区域是按真机学习记录内化的预置：记录本身落在整窗矩形上，命中方式与窗口矩形一致，所以用户不需要再学一次。

1. 用「打开 App → DimAgent」把 DimAgent 带到前台，切到含长对话的会话；翻页仍用已映射的翻页按键。
2. 点一次向下翻页，再点一次向上翻页；再各点一次滚动和「翻到底部」。

预期：不出现「需学习」；一次翻页约移动一屏，方向与按键一致；「翻到底部」直接到内容末端。

判定：出现「需学习」或「没有识别到可滚动区域」即为未通过；滚动发生在侧栏或输入框上同样判为未通过。

## 用例 3：学习滚动区域

1. 在按键映射页选择 WorkBuddy 的自定义 App 配置，点「学习滚动区域」（用来覆盖预置）。
2. 倒计时内点一下对话消息区；观察卡片状态与提示。
3. 点「测试向下翻页」。
4. 点「恢复预置」，再观察状态。

预期：学习后显示「已学习」；测试按钮报告已发送或已检测到结构位移；恢复预置后回到「预置可用」（仅验证过的 App 有预置）；全过程不读取任何文本内容。

失败：学习成功但测试不动、把侧栏记成区域、恢复预置后仍按旧记录翻页。

## 用例 4：指针没落在可滚动区域

1. 对一个自定义 App（不在预置列表）执行学习，指针停在标题栏。
2. 让一个自定义 App 学习时点在空白处。

预期：明确显示「没有识别到可滚动区域」，不写入记录、不改成「已学习」；预置 App 不受影响，仍按预置翻页。

失败：静默成功、写入空区域、之后翻页报权限错误。

## 用例 5：输入框聚焦时翻页

1. 在 WorkBuddy 输入框里输入一段文字，保持光标在输入框。
2. 单击方向上 / 下键。

预期：对话区滚动，输入框内光标位置与文字不变。

失败：光标在输入框内上下移动、输入框内容被改动。

## 用例 6：权限与异常

1. 撤销辅助功能权限后触发翻页。
2. 恢复权限，再触发。
3. 按住翻页键期间断开遥控器。

预期：权限缺失时不执行且不崩溃，恢复后立即可用；断连后不再有翻页事件。

失败：崩溃、恢复后需要重启、断连后继续翻页。

## 用例 7：窗口与显示器

依次在最大化、四分之一窗口、全屏、分屏、副屏下重复用例 1 的一上一下。

预期：每次都在当前前台窗口内翻页，不落到后台窗口。

失败：翻到别的显示器或后台窗口、全屏下无反应。

## 用例 8：自然滚动

在「系统设置 → 鼠标 / 触控板」分别开启和关闭「自然滚动」，各重复用例 1。

预期：开与关都表现为「向上翻页看更早内容」。

失败：任一设置下方向相反（记录设置状态与机型）。

## 稳定功能回归

- 方向上 / 下仍映射原方向动作时行为不变，包括按住连发。
- 「向上滚动 / 向下滚动」仍按行滚动、仍在窗口中心。
- 语音键按下开始、释放结束，首字与尾字不受影响。
- 打开 App、聚焦输入框、自定义快捷键、组合动作不受影响。
- 按键映射页新增的整页与半页动作显示中英文名称，最小窗口 `1067 × 760` 不裁切。
- 半页失败不会改变整页、滚动和翻到边缘的既有行为。

## 日志

重点查 `SCROLL PAGE`：`bundle`、`direction`、`step=full|half`、`strategy`、`result`、`verified`、`elapsed_ms`，以及 `SCROLL PAGE wheel` 的 `unit=pixel|line`、`total_pixels` 或 `total_lines`、`chunks`、`pixels_per_chunk` 或 `lines_per_chunk`、`state=queued` / `completed` / `aborted reason=target_changed|superseded`。`result=needsCalibration` 表示该 App 没有预置区域；`result=regionMismatch` 表示记录失效。

半页验收必须同时核对 `step=half`、`total_pixels`（WorkBuddy 核对 `total_lines`）和实际位移；只有 `queued` 不能算成功。Chrome、Safari 或 WebKit 页面应记录 `unit=pixel`；WorkBuddy 应记录 `unit=line` 且 `lines_per_chunk=10`。按住翻页连发下限：像素路径和原生翻页保持 320 ms；WorkBuddy 行回退为 700 ms，覆盖 120 行拆成 12 块、每块间隔 60 ms 的最长队列。

## 验证边界

- 自动化只覆盖纯逻辑：像素/行回退换算、末块余数、方向、预置单位选择、预置筛选、匹配与歧义、配置兼容、动作分组与连发白名单。
- 不能由自动化证明：原生翻页动作是否真的滚动、Electron 是否接受合成滚轮、半页在原生翻页 App 上是否可用、自然滚动下的方向、全屏与多显示器行为。
- 以上用例必须在真实遥控器与真实目标 App 上执行，单元测试与构建通过不能替代。本 PR 未完成真机半页位移测量时，只能标记为候选。

## 自动化与构建记录

2026-11-20：

- 公开模式 `swift build --disable-keychain` 通过。
- 公开模式 `swift test --disable-keychain` 通过：1572 项 / 113 suites。
- 滚动区域定向测试 27 项通过。
- `SKIP_SWIFT_PACKAGE_BUILD=1 ./scripts/test.sh` 通过：48 项。
- `scripts/verify-localizations.sh`、`scripts/verify-repository-governance.sh`、`git diff --check` 通过。
- 生产 `SettingsView` 离屏截图覆盖中文/英文、浅色/深色和 `1067 × 760`，确认四个动作名称可见且未裁切。

以上只证明静态 UI、自动化逻辑与构建边界；真实滚轮位移和第三方 App 行为仍未验证。

2026-12-17（翻页距离修复，分支 `fix/page-scroll-distance-20261217`）：

- 隔离实验（独立 Chrome profile、本地测试页；WKWebView 与 AppKit 本地测试）：像素单位 100 / 400 px 在三者中均精确移动 100 / 400 px（Chrome 另验证 748 / 1000 px 精确）；Chrome 行单位 10 / 13 / 20 行分别约 400 / 520 / 748 px，20 行封顶约一屏。
- `SAYALL_PRIVATE_PLATFORM_MODE=public swift build --disable-keychain` 通过。
- 定向 `swift test --disable-keychain --filter ScrollRegionTests` 通过：28 项。
- 全量 `SAYALL_PRIVATE_PLATFORM_MODE=public swift test --disable-keychain` 通过：1837 项 / 130 suites。
- `SKIP_SWIFT_PACKAGE_BUILD=1 ./scripts/test.sh` 通过：50 项。
- `bash scripts/verify-repository-governance.sh origin/main`、`zsh scripts/check-repository-boundaries.sh`、`zsh scripts/verify-localizations.sh`、`git diff --check` 通过。
- 未直接运行 WorkBuddy 做本轮真机复测；WorkBuddy 行回退参数来自仓库既有实测记录，真实滚轮位移仍需按上述用例在真实遥控器与目标 App 上复测。
