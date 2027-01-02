# 设置页版本中心与跨版本更新测试手册

## 适用范围

- 适用版本：当前候选及后续版本；历史记录中的 `1.9.21` 等版本号只作当时证据
- 测试目标：验证设置页版本中心、App 图标切换、正式/预发布更新通道、通用硬件公告、本地化更新内容和跨版本 Sparkle 安装。

## 测试前准备

1. 使用本次候选的 Developer ID 签名、公证并从最终 Sparkle ZIP 解压的 App 检查界面。
2. 跨版本用例准备测试时 `releases/latest` 指向的当前稳定版和本次候选之前的预览版；版本号以实际 Tag 为准，且每次放在独立可写目录，避免相互覆盖测试状态。
3. 退出其他 `com.hd838a.RemoteMic` 进程；不要清空用户偏好来改变测试结果。
4. App 内置 stable feed 为 `https://download.sayall.app/mac/channels/stable/appcast.xml`；开启预发布检查后同时解析同架构 stable 与 preview 通道并选择语义版本更高者。真实 UI 候选验收仍只通过本地 `127.0.0.1` feed 注入固定候选字节。UI 测试输出目录必须位于持久目录，不能位于 Git worktree、`/tmp`、`/private/tmp` 或 `$TMPDIR`；完成 Sparkle 首次启动、退出、二次启动和 attestation 前不得清理。

## 用例 1：设置页结构与最小窗口

1. 在真实生产窗口最小尺寸 `1067 × 760` 依次点击连接、按键、统计、设置；另使用截图 harness 在 `800 × 650` 做窄宽压力渲染，不把该尺寸表述为真实窗口验收。
2. 在设置页检查顶部品牌与更新双栏、权限与隐私、通用、诊断与日志、支持区域。
3. 确认设置页末尾和侧边栏均没有分享入口；打开个人中心，在顶部展开/收起二维码。
4. 分别切换跟随系统、简体中文和 English。

预期结果：侧边栏不再显示独立的“权限”入口，页头显示“设置”；内容左右边距为 28pt；顶部不显示“应用与更新”标题，左栏使用放大的 App Logo，并在 Logo 下方完整显示名称和一句话介绍；右栏显示当前版本，唯一的“检查更新”按钮与预发布开关位于同一行，检测到更新时继续显示待更新版本和 Release Notes；内容随后按“权限与隐私 → 通用 → 诊断与日志 → 支持”排列，分享模块已迁至个人中心顶部，设置页和侧边栏不重复提供入口；窗口尺寸不跳变；设置页不显示术语表或退出按钮；三个语言选项始终同时显示，没有下拉框或横向裁切；中文最终字号不小于 12pt。

失败判定：任一入口无法点击、页面或版本内容被裁切、窗口自动改变大小、语言被折叠、出现术语表入口，或控制项与红黄绿按钮重叠。

## 用例 1A：App 图标选择与资源缺失回退

资源基线：`faceted-duck.png` 为 Apple Silicon 与 Intel 共用的 `1024 × 1024` RGBA PNG，SHA-256 `569101880e6c10654fdc9eec208cd104a3f5eefb9ae32d8a3fe981620a84da5a`。构建和验证不得缩放、重新压缩或改写该文件，四角必须保持透明。

1. 在设置页打开“通用 → 应用图标”，检查两个只显示图形、不显示名称文字的选项；使用旁白时应分别读出“经典鸭”和“几何鸭”。
2. 分别构建 Apple Silicon 与 Intel 版本；两种架构都应加载 `Resources/AppIcons/faceted-duck.png`，并在设置中使用同一个稳定标识 `faceted-duck`。
3. 每次选择后检查 Dock、Command-Tab 应用切换器、设置页顶部和侧边栏顶部品牌图标，再退出并重新启动 App。
4. 使用隔离偏好首次启动，确认默认选择 v2“几何鸭”。保存“经典鸭”后重启，确认保留选择。
5. 保存不存在的图标标识后启动，确认回退 v2；移除 v2 资源后启动，确认回退可用的“经典鸭”。
6. 按构建架构检查安装包内 App 的 `AppIcon.icns` 与对应仓库文件逐字节一致；确认包内没有 `Assets.car`、`AppIcon.icon` 或 `CFBundleIconName`；退出 App 后检查 Finder 和 Launchpad，确认默认主图标为 v2，图标不显示通用文件图标或蓝色系统材质。

7. 打开任意原生确认弹窗，例如退出回眸记录或检查更新。浅色和深色下，弹窗使用当前运行时圆角 Logo；切换到另一个图标后再次打开弹窗，弹窗使用新图标。
8. 检查静态 App 包的 Finder 图标。Apple Silicon 保留原静态兼容资源；Intel 候选 ICNS 从公开圆角 PNG 生成。两者都不得出现白色底板或通用文件图标。
9. 在 Intel Mac 上打开生产窗口，点击黄色最小化按钮。分别查看 Dock 左侧应用图标和右侧窗口缩略图的小 Logo。恢复、关闭重开、退出重启后重复检查，并记录 macOS 版本、App Build、候选源码 SHA 和截图。两个位置都必须保留圆角；窗口状态和导航不得改变。

预期结果：页面使用紧凑的页面内图标按钮，不显示“经典鸭”“几何鸭”等可见名称，也不使用下拉框、Popover 或 Sheet；两个选项均显示真实图像并保留无障碍名称，点击后立即更新 Dock、应用切换器和设置页顶部图标，重启后保持选择；Apple Silicon 静态资源保留原字节，Intel 静态资源使用公开透明圆角 Logo；两架构运行时 PNG 使用同一份公开原始字节，并增加一致的透明安全边距；没有保存选择时默认使用 v2；明确保存的旧版选择继续保留；保存标识指向缺失资源时优先回退 v2，v2 缺失时回退经典鸭，App 正常启动。Finder、Launchpad 和 App 包文件默认显示无白色系统底板的 v2 主图标，不把运行时切换误报为修改安装包。

失败判定：出现空白图标、低分辨率缩放或透明边缘异常；选择后 Dock、应用切换器、设置页或侧边栏顶部仍显示旧图标；重启后丢失选择；资源缺失导致崩溃、不可见选项被选中，或运行时修改 App 包文件。

2026-10-13 候选边界：用户在 2.0.0 build 248 确认 Dock 右侧窗口缩略图的小 Logo 仍为方形。资源检查证明旧 Intel ICNS 的四角不透明；当前候选改为透明圆角。原始 Intel 用例、覆盖安装缓存和白底回归尚未验收，不能用构建或应用图标重应用日志代替现场结果。已核对固定私有组件的 `MembershipAppIcon`：正常路径读取宿主当前图标，缺图时保留私有 PNG 回退。用户于 2026-10-13 要求先合入，再自行打包安排 Intel 验收；此安排不改变用例的通过标准。

2026-10-04 验证：图标、打包及设置页相关 85 项自动化测试通过，48 项 Self Test 通过。Apple Silicon Release App 构建和 `scripts/verify-app.sh` 通过，十档 ICNS 图层的透明通道、透明四角及打包图标字节一致性通过。

生产设置视图使用隔离偏好，在 `1020 × 772` 下完成中英文、浅色/深色共 4 张离屏截图。默认 v2 选中态、设置页和个人中心图标已逐张检查。截图为 `2040 × 1544` PNG，保存在 [截图目录](历史截图证据已按仓库清理规则移出)；该结果不替代 Intel Ventura、Finder/Launchpad 缓存、Dock、应用切换器和真实退出重启验收。本轮未生成或发布 Developer ID 公证安装包。

## 用例 1B：固定侧边栏品牌与个人中心图标

1. 在生产最小窗口 `1067 × 760` 打开按键页。侧边栏宽度按当前语言最宽一行测量（区间 `104–136pt`，中英文都约 `129pt`），文字到左缘和右缘均为 `15pt`；顶部 `44 × 44pt` Logo 在左，图片框左缘 `12pt`（图片自带约 `3pt` 透明安全边距，可见方块左缘约 `15pt`，与导航图标列对齐）；`16pt` Oxanium SemiBold 600 的 `SayAll` 与 `12pt` 版本行在右，框间距 `11pt`（可见方块到文字约 `15pt`，与左侧可见留白一致）；文字块按 Logo 可见方块中心垂直居中，标题下伸部到版本顶部约 `4pt`。Logo 距窗口控制区下沿 `16pt`，不与原生窗口按钮重叠。
2. 依次点击全部可见导航入口，包括连接、回眸、设置和个人中心；在页面中滚动，确认顶部品牌区和底部个人中心保持固定。安装包包含较多可选功能时，滚动侧边栏中间导航区并点击全部入口。
3. 确认侧边栏没有独立分享按钮；最后一项个人中心保留原有账号名或“我的”，图标为 `person.crop.circle` 系统个人账户图标。
4. 在设置页切换“经典鸭”和“几何鸭”，确认顶部 Logo 立即同步，底部个人账户图标保持不变；切换页面、退出并重启后仍显示所选图标。资源缺失回退按用例 1A 执行。
5. 分别检查中文、English、浅色和深色；检查红黄绿按钮、顶栏拖动区域、导航选择态、中文字号和窗口尺寸。
6. 在包含键位方案的构建中检查完整 `Button Profiles` 分两行显示；图标与整个文字块垂直居中。用两行、三行和无空格长用户名检查底部账户区：文字完整、按宽度换行，人物图标与文字块居中，区域按需增高。

预期结果：顶部 Logo、品牌与版本号不随所选页面或滚动变化；侧边栏和设置页的 `SayAll` 均使用 Oxanium SemiBold 600，版本和导航仍使用系统字体；版本取自安装包 `CFBundleShortVersionString`，与设置页当前版本一致；分享只在个人中心顶部显示；顶部 Logo 使用与设置页同一图标选择及回退规则，个人中心保持系统个人账户图标，登录状态只影响原有文字；导航图标为 `18pt`，文字为 `13pt`，水平间距 `8pt`，图标左缘为 `15pt`；导航行最小高 `44pt`，账户区最小高 `56pt`，多行时随内容增高。文字左对齐，保留完整名称，不缩小字体、不省略用户名，也不按每 8 个字符插入换行。选中项为圆角淡强调色底，更新圆点在设置行右侧。中间导航空间不足时可纵向滚动，所有入口可访问，顶部品牌区和底部入口不被挤出窗口。

失败判定：品牌只在某一页出现、顶部 Logo 缺失或未同步、品牌字体未生效、版本固定为设计稿示例、侧边栏残留分享按钮、个人中心仍显示 App Logo 或不可点击、账号文字丢失、导航入口无法到达、控件与窗口按钮重叠、窗口几何改变，或中文小于 12pt。

离屏验证：使用生产 App 的 `REMOTE_MIC_SETTINGS_SCREENSHOT_DIR` 入口，并分别设置 `REMOTE_MIC_SETTINGS_SCREENSHOT_APP_ICON=standard`、`faceted-duck` 和不存在的标识；隔离的截图偏好、空历史及空授权目录不会改写用户配置或读取本机录音、转写记录和 Agent 授权。该入口证明生产视图的静态图标、回退与布局，实时切换、导航、个人中心分享与重启仍按上述真实窗口步骤验收。

多入口与换行压力夹具：设置 `REMOTE_MIC_SETTINGS_SCREENSHOT_SIDEBAR_FIXTURE=1`，生产 `SettingsView` 使用合成扩展页元数据和虚构账号，不读取真实会话；`long` 模式使用三行英文名。四种语言/外观组合均需检查。夹具只验证公开宿主的实际导航布局，不证明私有页面内容、权益或真实账号登录。审核设计见[存档第八版 HTML](../Screenshots/design-drafts/sidebar-compact/v8/review.html)。

本次是同步布局变更，无新增请求、取消、超时或重试分支；沿用既有导航与账户状态链路，不为排版写入用户名或高频日志。日志收集方法见 [RuntimeLogging.md](RuntimeLogging.md)。

2026-10-28 定向验证：侧边栏和设置页名称统一为 Oxanium SemiBold 600；字体文件的 OS/2 字重值为 600。Apple Silicon Release 构建、`scripts/verify-app.sh` 和 60 项设置页回归测试通过。使用隔离数据，在 `1020 × 772` 交互窗口依次点击按键、连接、回眸、设置及个人中心，入口均可到达；两种 App 图标均可选择。中文、英文、浅色、深色及经典鸭共 5 张生产视图离屏截图已逐张检查，均为 `2040 × 1544` RGBA PNG。该结果只覆盖公开构建的界面，不代表私有可选页面、Intel 或真实硬件验收。

| 截图 | SHA-256 |
| --- | --- |
| [en-dark](../Screenshots/sidebar-brand-production/en-dark/about-1020x772.png) | `11ec4d3a5f8f4244e3e2687e3e2822d2b6d13396468a4ff351180aa7ad3d6913` |
| [en-light](../Screenshots/sidebar-brand-production/en-light/about-1020x772.png) | `6065a39ec63576d5879d16215d8a3da590b4d53c787268858f0908b8b4393008` |
| [standard-zh-Hans-light](../Screenshots/sidebar-brand-production/standard-zh-Hans-light/about-1020x772.png) | `65843c1e36ad323113b9af5610eaea6d67b6f4a712b962ff9bd7da787e537ccc` |
| [zh-Hans-dark](../Screenshots/sidebar-brand-production/zh-Hans-dark/about-1020x772.png) | `e1f6d5cc3756834f47e33795c8d8ad6fe359cae61871a1bc7cb26b11ebcb0cbd` |
| [zh-Hans-light](../Screenshots/sidebar-brand-production/zh-Hans-light/about-1020x772.png) | `67c7cf9d483dd0e1de00a263f1bfe8c513716c0b4f37cccc792ff26d7d94b50e` |

2026-10-30 第八版设计实现验证：`swift test --disable-keychain --filter SettingsPageRegressionTests` 的 61 项测试通过；Apple Silicon Release 构建、`scripts/verify-app.sh`、仓库治理检查和 `1020 × 772` 实际窗口导航点击通过。生产 `SettingsView` 离屏入口生成中英文浅深色四种组合、键位方案夹具和三行英文账户名夹具；全部 PNG 为 `2040 × 1544`，截图逐张检查，SHA-256 如下：

| 截图 | SHA-256 |
| --- | --- |
| [en-light](../Screenshots/sidebar-compact-production/en-light/about-1020x772.png) | `23ff6e0e4ebdc16f11bfa7e14f310b8dc371ef9587bbf6dfaa7ed6c1d2f3fc32` |
| [en-dark](../Screenshots/sidebar-compact-production/en-dark/about-1020x772.png) | `27acf5e4841372881fa8c8b37343ab1f3778e86ec4c0500808387b99dc139b42` |
| [zh-Hans-light](../Screenshots/sidebar-compact-production/zh-Hans-light/about-1020x772.png) | `ac8987f9e178a079de369cce270f607c81bd111fe5507c568750e36d972049d7` |
| [zh-Hans-dark](../Screenshots/sidebar-compact-production/zh-Hans-dark/about-1020x772.png) | `f462ae5f5eab913ed3b4726581a2bde55f773b3cb6c329e430e9a22799ae258a` |
| [fixture-en-light](../Screenshots/sidebar-compact-production/fixture-en-light/about-1020x772.png) | `e3b7040430495d7c7cfde9cd89a925ad79cf0bc4d423ba196a35ce4f051b04c6` |
| [long-en-light](../Screenshots/sidebar-compact-production/long-en-light/about-1020x772.png) | `cbc3b31e38b82cc4ea80922bd9c731f37d3d540fe5ce3d87c7897438ce2b3af5` |

实际窗口检查覆盖 Buttons、Macros、Button Profiles、Membership、Extra Page、AI Features、Connection、Reflections、Settings 和个人中心十个入口；夹具只证明公开宿主的布局，不证明可选模块行为或真实登录状态。

> 历史证据说明：上面两张表（2026-10-28、2026-10-30）和仓库内 `Screenshots/copy-review/english-copy-20261031/en-light/about-1020x772.png` 使用旧截图夹具，固定显示 `1.9.22`。其中 `2.0.x` 当前版本被提示更新到 `1.9.22` 是夹具数据，不是生产更新逻辑；旧图按历史证据保留，不删除、不重写。

2026-11-15 截图夹具修复验证：`SettingsScreenshotRenderer.seedAvailableUpdate` 改为从当前 `CFBundleShortVersionString` 和 `CFBundleVersion` 生成演示候选，最后一个版本段和 Build 各加 1。使用 Build 320 的公开 Release App，当前版本 `2.0.2 (Build 320)`，演示候选 `2.0.3 (Build 321)`。覆盖英文/中文、浅色/深色、标准图标、`SIDEBAR_FIXTURE=1` 和 `long` 账户名共 12 张 About 页面截图；全部为 `2040 × 1544` PNG，逐张确认显示“当前版本 2.0.2 (Build 320)”“可更新”“2.0.3 更新内容”“更新到 2.0.3”，不含 `1.9.22`。

- 自动化：`swift test --disable-keychain --filter SettingsPageRegressionTests` 通过 83 项；新增用例覆盖补丁版本、两段/四段版本和缺失 Bundle 元数据回退。
- 构建：`SAYALL_PRIVATE_PLATFORM_MODE=public SAYALL_BUILD_CHANNEL=public CODE_SIGN_IDENTITY=- REQUIRE_SIRI_REMOTE_SIGNING=0 CONFIGURATION=release scripts/build-app.sh` 通过。
- 包检查：`scripts/verify-app.sh dist/SayAll.app` 通过（`APP VERIFY PASS`）。
- 截图索引：[manifest.json](../Screenshots/2026-11-15-about-update-fixture/manifest.json)。图片字节保存在仓库外持久目录；该记录使用当时的 `1020 × 772` 截图夹具，真实发布 PR 必须附 GitHub 可访问的实际运行截图。
- 该结果只证明静态截图夹具和 About 页面布局，不替代真实更新检查、Sparkle 安装、真实窗口导航、权限或硬件验收。

2027-01-02 侧边栏品牌区改版验证（方案一 · 光学居中）：Logo 图片框左缘 `12pt`（图片自带约 `3pt` 透明安全边距，可见方块左缘约 `15pt`，与导航图标列对齐），Logo 到文字框间距 `8 → 11pt`（可见方块到文字约 `15pt`，与左侧可见留白一致）；文字块按 Logo 可见方块中心光学居中（文字块顶部内边距 `7.5pt`，标题与版本行距 `0pt`），`SayAll` 下伸部到版本顶部约 `4pt`（原 `0.5pt`）。

- 自动化：`swift test --disable-keychain --filter SettingsPageRegressionTests` 通过 94 项，新增 `sidebarBrandHeaderUsesApprovedOpticalSpacing` 锁定左内边距 `12pt`、框间距 `11pt`、行距、顶距与中文侧边栏宽度 `129pt`。
- 构建：`scripts/package-local-test-app.sh` 公开模式通过（公开 Release 构建、ad-hoc 签名、`LOCALIZATION VERIFY PASS`、`APP VERIFY PASS`，本地测试包 `~/Applications/SayAll.app` 为 `2.1.9 (785)`，来源 `163536e4`）。
- 生产截图：上述公开 Release `SayAll.app` 的 `SettingsScreenshotRenderer` 在 `1067 × 760` 生成中英文浅深色 4 张 About 页面 PNG（`2134 × 1520`），另生成 zh-Hans 浅色全部 11 个 section。像素测量（中英文浅色一致）：中文侧边栏 `129pt`（英文因 `Button Profiles` 行保持 `136pt` 上限）；Logo 可见方块 `x 15.0–53.0`、`y 19.2–56.7`（中心 `y 38.0`），距侧栏左缘 `15.0pt`；`SayAll` 墨迹 `x 67.5–112.5`、`y 24.5–38.5`，距可见方块右缘约 `15pt`（像素盒左右均约 `15.5pt`）；版本墨迹 `y 42.5–51.0`，文字块墨迹中心 `37.75`（与 Logo 中心相差 `0.25pt`）；下伸部到版本顶部 `4.0pt`。10 个可测 section 的侧边栏宽度与页头数值一致，无裁切。截图字节保存在仓库外 `~/SayAllEvidence/sidebar-brand-header-20270102/shots/`，索引见 [manifest.json](../Screenshots/2027-01-02-sidebar-brand-header/manifest.json)。
- 未覆盖边界：未在真实最小窗口内逐项点击全部侧边栏入口和滚动（改由用户在本地测试包中确认）；离屏结果只证明静态布局，不替代真实窗口交互、权限或硬件验收。

| 截图 | SHA-256 |
| --- | --- |
| `zh-Hans-light/about-1067x760.png` | `1a5bccd28f18c99cd351a081b462987ba4f04f1ad9a411c99bab4ec42793330b` |
| `zh-Hans-dark/about-1067x760.png` | `2b4d37691bf9664c75ff1c45eebfd8f254267a12ac4d211016f263cacb391d74` |
| `en-light/about-1067x760.png` | `f96b1e12f9f74c9666a65f7864efc5d2b9758df5754ade0baf7616467b576aa2` |
| `en-dark/about-1067x760.png` | `bd1fed0db99297d0eb3722401a0554d5bbb444b2b06c861c9d6cdacee572f878` |

## 用例 2：无更新与更新信息不可用

1. 使用与当前 feed 相同或更高 Build 的 App 打开设置页。
2. 等待自动信息检查结束，再点击“检查更新”。
3. 在隔离网络环境或 Cloudflare stable、preview 任一通道暂时不可用时开启预发布检查。

预期结果：正式版打开应用或设置页时可以自动检查，预览版启动、定时刷新和其他后台路径均不启动 Sparkle 自动检查；预览版只有在设置页主动点击“检查更新”后才显示候选信息。没有更高版本时，Release Notes 和“更新到”按钮消失，原位置仅显示紧凑的“已是最新版本”状态，后续内容自然上移且不保留大片空白；两个通道都不可用时显示更新信息不可用且不弹额外错误提示；只有一个通道可用时继续检查该通道，但绝不把低于当前版本的项目显示为更新。

失败判定：预览版在启动或后台定时路径弹出更新 UI、预览版进入设置页时自动联网检查、把“没有更新”显示为错误、弹出候选源失败提示、保留上一个通道的旧版本号、显示低于当前版本的“最新版本”，或稳定更新检查被阻止。

> 2026-12-28 起，正式版 appcast 可带 Sparkle 原生 `sparkle:phasedRolloutInterval`（默认每组间隔 24 小时，7 组约 6 天全量）。未命中分组的稳定版客户端在后台自动检查和关于页信息查询中显示“已是最新版本”；手动“检查更新”绕过灰度，可立即显示候选版本。预览版仅手动检查，不受灰度影响。字段、频道和分组验收见 [`SparklePhasedRollout.md`](SparklePhasedRollout.md)。

## 用例 3：发现更新与本地化说明

1. 使用低 Build 版本检查本次候选生成的固定 appcast。
2. 在中文界面查看设置页版本中心，再切换 English。
3. 点击“更新到 <本次候选版本>”，观察 Sparkle 标准更新界面。

预期结果：页面显示当前版本、最新候选版本和对应语言更新内容；待更新版本的 Release Notes 位于版本检查区域右侧，并随语言切换；更新按钮进入标准下载与安装流程。更新说明资产无法下载时仅显示说明不可用，更新按钮仍可使用。

失败判定：显示语义 key、语言不切换、读取错误版本的说明、更新按钮无响应，或说明加载失败阻断更新。

2026-11-22 回归补充：固定 appcast 的 enclosure 使用 `SayAll-<版本>-<Build>.zip` 时，关于页必须加载同目录的 `SayAll-<版本>-<Build>.<语言>.txt`；Intel 的 `-Intel.zip` 必须复用不带 `-Intel` 的说明。检查日志出现 `UPDATE RELEASE_NOTES phase=completed result=loaded`，不得出现 `asset_url_unavailable`、`load_failed` 或 `notes_empty`。该用例覆盖 `download.sayall.app` 域名和 Build 限定资产名；旧 `github.com` 加 `Remote-Mic-<版本>` 命名仍须兼容。

2026-11-22 自动化验证：`swift test --disable-keychain --filter UpdateInformationTests` 17 项通过；`swift test --disable-keychain --skip BuildSigningTests` 1585 项、112 个 suite 通过；`SAYALL_PRIVATE_PLATFORM_MODE=public swift build --disable-keychain -c release` 构建通过；`./scripts/verify-repository-governance.sh origin/main` 与 `git diff --check` 通过。真实签名包升级、Sparkle 弹窗与关于页并排验收仍未执行，发布后按用例 3 和用例 6 复验。

## 用例 4：设置入口新版本红点

1. 使用低于固定候选版本的 App 打开主设置窗口，但先停留在“按键”等其他页面。
2. 等待后台更新检查发现候选版本，观察侧边栏“设置”齿轮图标。
3. 点击“设置”，再切换到其他页面，观察齿轮图标。
4. 退出并重新启动 App，让更新检查再次发现同一个候选版本。
5. 把固定候选替换为更高版本并再次检查。

预期结果：首次发现候选版本后，设置齿轮右上角显示不遮挡图标的红点；点击“设置”后红点立即消失；同一候选版本在重新启动后保持已读，不重复显示；检测到更高版本时红点重新出现。旁白会把红点读作“有新版本可用”。

失败判定：无更新时出现红点、红点出现在其他侧边栏入口、点击设置后不消失、同一候选每次启动都重复出现、较新候选不再提醒，或红点遮挡齿轮/改变侧边栏布局。

## 用例 5：正式与预发布通道切换

1. 在低于最新正式版的 App 中关闭预发布检查并点击“检查更新”。
2. 开启预发布检查，再点击“检查更新”。
3. 再关闭预发布检查并点击“检查更新”。

预期结果：关闭时只访问同架构 stable 通道；开启时同时解析同架构 stable 与 preview 通道，并选择语义版本更高者交给 Sparkle；再次关闭后立即清除候选结果并恢复仅检查 stable，不需要重启 App。stable 版本更高时必须选择正式版；preview 版本更高时必须选择预发布版。使用本次实际 stable/preview Tag 验证，不写死历史版本号。

失败判定：通道切换后仍保留旧版本或旧更新内容、开启预发布后漏掉版本更高的正式版、正式更新查不到、显示低于当前版本的更新，或两个通道都不可用时仍显示旧结果。

## 用例 6：跨版本真实更新

分别执行：

- 上一预览版 → 本次候选版本。
- 当前正式版（`releases/latest`）→ 本次候选版本。

每次使用 Sparkle 官方 CLI，仅为当次调用传入固定候选 appcast，不修改 App 偏好。完成安装后检查：

- 安装后版本和 Build 与本次候选 `Resources/Info.plist` 完全一致，且高于起点版本。
- App 能正常启动、退出并第二次启动。
- 主窗口和更新完成提示位于前台。
- 签名、公证票据、Sparkle Framework 符号链接与五个 helper 的 `0755` 权限正确。
- 没有新增 Remote Mic `.ips` 或 `.crash`。

失败判定：下载、授权、替换或重启任一步失败；安装后版本不正确；helper 失去执行权限；第二次启动退出；出现新崩溃报告。

## 用例 7：新硬件支持公告与手动 PKG

1. 复制 `Announcements/hardware.example.json`，把示例版本替换为已实际发布且可下载的独立安装 PKG，再通过
   `REMOTE_MIC_UI_TEST_MODE=1` 与
   `REMOTE_MIC_UI_TEST_HARDWARE_ANNOUNCEMENTS_URL=http://127.0.0.1:<端口>/hardware.json`
   注入本地测试源。
2. 以 `1067 × 760` 打开设置页，分别切换简体中文和 English。
3. 点击公告中的“下载安装包”/“Download Installer”。
4. 分别测试已过期公告、返回 404 的公告源和超时源。

预期结果：公告卡片显示本地化标题和说明，按钮使用公告返回的直接 PKG URL 打开默认浏览器；过期公告不显示；公告源失败时设置页、Sparkle 检查和 App 启动均不受阻。正式公告源只接受 `download.sayall.app` 或 GitHub Raw 的 HTTPS 地址；本地 HTTP 仅限 UI 测试模式。

失败判定：公告网络请求阻塞 App 启动或 Sparkle、显示过期内容、按钮打开的 URL 与响应不一致、语言切换后文本不更新，或最小窗口出现裁切。

## 稳定功能回归

- [ ] 默认关闭预发布检查时，行为与上一正式版一致。
- [ ] 预发布开关缺失/默认、明确关闭、开启、使用后再关闭四种状态均通过。
- [ ] 预览通道启动和定时刷新不弹出 Sparkle 更新 UI；进入设置页后主动点击检查才显示候选信息。
- [ ] 菜单栏“检查更新”和设置页检查使用同一 Sparkle updater。
- [ ] 配置导入导出和启动窗口开关正常，运行中的 Dock 图标可重新打开主界面。
- [ ] App 图标只展示安装包内真实可用选项，切换、重启恢复和资源缺失回退均通过。
- [ ] 设置页配置导入/导出同一行；登录时自动启动与启动打开主窗口同一行；权限已授权时仍可打开对应系统设置；“复制诊断摘要”只复制脱敏状态。
- [ ] 设置页首屏不显示品牌 Hero、反馈大卡或展开二维码；设置页和侧边栏没有分享入口，个人中心顶部可展开二维码。
- [ ] Sparkle 无更新提示不显示版本历史按钮；设置页直接显示最新版本的本地化更新内容，并兼容旧 `github.com`/`Remote-Mic-<版本>` 命名和当前 `download.sayall.app`/`SayAll-<版本>-<Build>` 命名。
- [ ] 检测到更新时设置齿轮显示红点；点击设置后同一版本保持已读，更高版本会再次提醒。
- [ ] 连接、按键、统计和设置页在最小窗口下无回归；权限与隐私不再有独立侧边栏入口。
- [ ] 公告成功、过期、404、超时和语言切换用例均通过；公告失败不阻塞设置页。

自动化已覆盖：旧权限路由解析到统一设置页；分享入口仅出现在个人中心且位于 KPI 之前；权限缺失时调用请求动作、已授权时使用精确系统设置 URL；诊断摘要只产生固定的脱敏状态字段，并各执行一次剪贴板写入与审计日志写入。自动化不能证明 macOS 接受 `x-apple.systempreferences` URL、真实剪贴板服务可用或页面展开/收起与滚动体验，以上仍保留为人工验收项。

## 日志收集

1. 在设置页打开日志目录，收集本次启动对应的 `.rmlog` 加密会话文件并交给受控支持环境分析，完整方法见 [运行日志测试手册](RuntimeLogging.md)；不要按明文读取或要求 App 解密。支持人员重点检查 `UPDATE CHECK`、`UPDATE RELEASE_NOTES`、`source=cloudflare_channel`、`HARDWARE ANNOUNCEMENT` 与 `APP_ICON CHANGE`；更新说明日志只包含版本稳定 token、语言、说明条数、终态和稳定原因码，不记录 URL、路径或用户内容。图标日志只包含已注册的可用稳定标识或固定 `unavailable`、阶段、结果与稳定原因码，不记录未知导入标识。公开构建缺失构建公钥时回退到脱敏普通 `runtime.log`，不生成 `.rmlog`；内部包在构建或最终验证阶段拒绝缺失公钥。
2. Console：按进程筛选 `RemoteMic`、`Autoupdate`、`Updater` 和 `Installer`。
3. 崩溃报告：`~/Library/Logs/DiagnosticReports/` 中本次测试时间之后的 Remote Mic 报告。
4. Sparkle CLI 使用 `--verbose` 保存完整输出；退出码 `4` 表示没有新版本，不判失败。

## 自动化、代理实测与用户实测边界

自动化可以验证更新策略、stable/preview 与 Apple Silicon/Intel 通道派生、非法 feed 拒绝、更新说明 URL（含 `download.sayall.app`、`SayAll-<版本>-<Build>` 和旧 `Remote-Mic-<版本>` 命名）、语言状态、发布脚本和产物结构；本机代理可以验证最终打包 App 的启动、页面截图、固定 appcast 跨版本安装、签名和公证。Cloudflare 通道只能由生产部署后的 HTTP 与字节比较证明；预览版主动检查和正式版自动提示仍需在最终签名安装包中进行真实 UI 验收。

公告自动化只能验证 JSON 解码、过期过滤、受信任来源和链接传递；无法替代真实后端/CDN 可用性、默认浏览器下载、PKG 签名/公证或用户在升级后重新启动 App 的验收。

App 图标自动化可以验证任意数量选项的过滤、缺失资源回退、稳定标识持久化、设置页结构以及构建脚本按目录打包图标；新增图标的清晰度、透明边缘、Dock 与 Command-Tab 实际刷新、重启后的视觉结果仍需在用户提供最终原始资产后使用真实生产 App 人工验收。


## 更新检查请求预算（2026-11-11）

稳定版自动检查周期继续为 24 小时。“关于”页的成功信息查询在当前进程内复用 6 小时；重启进程不复用该缓存。手动“检查更新”始终绕过结果有效期缓存。

1. 打开“关于”页，等待成功结果，再反复离开并返回，确认 6 小时内不重复检查 feed，原结果和更新提示保留。
2. 在缓存有效期内点击“检查更新”，确认进入真实 Sparkle 检查界面并发起检查。
3. 在信息查询进行中点击“检查更新”，确认信息查询完成后执行一次手动检查；重复点击不重复开启会话。
4. 开启预览版，确认仍比较 stable 和 preview；正式版较新时仍选择正式版。预览版不新增自动关于页查询。
5. 检查进行中切换频道，确认旧频道完成结果不会把新频道缓存标为有效。
6. 断网检查失败后恢复网络，再返回“关于”页，确认失败不被缓存 6 小时；用户可立即重试。
7. 查看脱敏日志，区分 `reason=fresh_information` 与 `reason=check_in_progress`，检查不输出用户或设备标识。

本项仅调整请求调度，不改变页面控件和布局。自动化覆盖缓存边界、并发、手动请求、频道失效和失败恢复；真实 Sparkle 窗口与安装升级结果须单独记录。
