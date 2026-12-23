# 无线麦 SayAll

[English](README.en.md)

[官网](https://sayall.app/) · [配置教程](https://sayall.app/tutorial/) · [微博](https://weibo.com/getSayAll)

<p>
  <a href="https://github.com/HD838A/remote-mic-app/stargazers">
    <img src="https://img.shields.io/github/stars/HD838A/remote-mic-app?style=social" alt="GitHub Stars">
  </a>
</p>

<table>
  <tr>
    <td align="center">
      <a href="Screenshots/douyin-sayall.jpg"><img src="Screenshots/douyin-sayall.jpg" alt="无线麦 SayAll App 抖音二维码" width="220"></a><br>
      <strong>抖音 · GetSayAll</strong><br>
      用抖音扫一扫
    </td>
    <td align="center">
      <a href="Screenshots/xhs-sayall.jpg"><img src="Screenshots/xhs-sayall.jpg" alt="无线麦 SayAll App 小红书二维码" width="220"></a><br>
      <strong>小红书</strong><br>
      扫码关注无线麦 SayAll App
    </td>
  </tr>
</table>

## 视频介绍

《可能是我最近用过最不像工具的工具》展示了无线麦 SayAll App 如何把蓝牙语音遥控器变成随手表达、控制 Mac 和与 AI 协作的新入口。

<p align="center">
  <a href="https://www.bilibili.com/video/BV13Pep6BEXe">
    <img src="Screenshots/video-introduction-cover.jpg" alt="《可能是我最近用过最不像工具的工具》视频封面" width="960">
  </a>
</p>

<p align="center"><a href="https://www.bilibili.com/video/BV13Pep6BEXe">点击封面或前往 Bilibili 观看原视频</a></p>

视频作者：[可乐不甜的跑焦日记](https://space.bilibili.com/327214328)

> 同作者制作的小米蓝牙遥控器 2 Pro 3D 打印外壳：[在 MakerWorld 查看](https://makerworld.com.cn/zh/models/2965815-vibegrip-ma-shang-wo-wei-vibe-coding-zuo-de-xiao-m?appSharePlatform=sayall.app)

## Windows 版本

无线麦 SayAll App Windows 版已发布正式版，支持小米蓝牙遥控器 2（RC001）和 2 Pro（RC003）：

- 支持 Typeless、Vokie 和其他语音输入工具；也可以只把遥控器声音传入所选虚拟麦克风；
- “按住说话”快捷键可选 `Ctrl + Win`、右 Alt 或左 Alt；
- 按键可设置单击、双击和长按动作，也可以执行常用快捷键或打开应用。

支持 64 位 Windows 10 1809 或更高版本。Windows 安装包目前没有代码签名，首次运行时可能出现 SmartScreen 提示。请只从官方 GitHub Releases 下载；如出现提示，先核对来源，再按安装指南继续。不要关闭 SmartScreen、杀毒软件或其他安全设置。

[下载 Windows 正式版](https://github.com/GetSayAll/remote-mic-app-windows/releases/)

iOS 正式版：[无线麦 SayAll](https://apps.apple.com/app/%E6%97%A0%E7%BA%BF%E9%BA%A6/id6797208067)

Mac App 继续采用官网下载方式分发，Mac App Store 上架暂时暂停；当前 App Store 上架重点只包含 iOS App。

![无线麦 SayAll App——为 Vibe Coding 而生的语音遥控器](Screenshots/Remote-Mic-Introduce-1.png)

**无线麦 SayAll App，不只听你说。还能替你做，帮你记。**

**开口就输入，一键做更多，说过有回眸。**

无线麦 SayAll App 是一款 macOS 应用，可以把兼容的蓝牙语音遥控器变成 Mac 的无线麦克风。它先让语音输入随手可得，再把常用操作和你主动保存的表达连接起来。

无线麦 SayAll App 使用 SwiftUI 原生开发，常驻运行时 CPU 占用率低于 0.5%，内存占用低于 200 MB，比一个 Chrome 标签页还要轻量。

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="Screenshots/connection-and-voice-dark-zh.png">
  <img alt="连接与语音设置页" src="Screenshots/connection-and-voice-zh.png">
</picture>

## 无线麦 SayAll App，不只听你说

### 开口就输入

按住说，松开停。开会不发言、听歌不暂停，也能把文字送进正在使用的 App。无线麦 SayAll 不会为了语音输入自动修改 Mac 的默认输入或输出设备。

### 一键做更多（新增能力，真实环境验证中）

组合动作可以把多个受支持的本机步骤依次执行，再绑定到遥控器的单击、双击或长按。它面向稳定、重复的工作流，不等于任意脚本、无限自动化或远程执行。

### 说过有回眸（候选能力，等待完整真实语音验收）

主动开启“记录回眸”后，无线麦 SayAll 只保存通过 SayAll 输入并最终稳定出现的文字，按 App 和日期整理在当前 Mac。

- 回眸默认关闭；
- 默认不保存音频；可在回眸页开启“保存原始录音”，录音只保存在本机，可播放、导出和删除；
- 不读取完整聊天、其他人的回复或输入框前后文；
- 不提供云同步或跨设备同步；
- 无线麦 SayAll 不会主动上传回眸记录。

## 使用要求

- Apple Silicon Mac（macOS 14 或更高版本），或 Intel Mac（macOS 13 或更高版本）；
- 小米蓝牙遥控器 2（RC001）或 2 Pro（RC003）；
- 使用语音输入时，需要安装随安装包提供的兼容麦克风，或在 Mac 上已有 BlackHole 2ch 等回环音频设备；
- 需要单独安装语音输入工具，把遥控器送入虚拟麦克风的声音转成文字。

## AI 一键安装（Agent 提示词）

不熟悉 Mac 设置也可以：把下面这段提示词整段复制给AI 助手，它会先确认 Mac 和遥控器是否符合要求，再一步一步带你下载安装、配对遥控器、设置语音输入，最后验证能不能出字。

- 能操作电脑的 AI 可以直接完成检查、下载和安装中能自动完成的部分；只能聊天的 AI 会告诉你每一步点哪里。
- 需要你本人确认的步骤（系统权限弹窗、安装器、蓝牙配对）它会停下来等你。
- 安装包只从官网下载页或官方 GitHub Releases 下载；打不开时用下方「下载与安装」里的百度网盘或夸克网盘备用入口。任何让你关闭系统安全设置或杀毒软件的说法都不要照做。

<details>
<summary><strong>点开复制「SayAll 一键安装」提示词</strong></summary>

```text
你是我的 Mac 安装向导。请用简单的中文，少用术语；必须用时先用一句话解释。一步一步帮我在当前这台 Mac 上安装并配置「无线麦 SayAll」，直到我用遥控器说话能真正打出字。

开始前先说明你的能力：如果你只能聊天，不要假装执行命令，只告诉我点哪里、输入什么，然后等我回复结果；如果你能操作这台电脑，可以先做检查、下载和安装，但每次动手前先说明要做什么，得到我同意再做。

如果无线麦 SayAll 已经安装，并且已经在应用内识别到遥控器，可以优先使用应用自带的本机配置命令。先让我完全退出应用，再运行命令，完成后重新打开应用：
   "/Applications/SayAll.app/Contents/MacOS/RemoteMic" --agent-configure --auto --json
这个命令只读取应用已保存的遥控器档案，不能代替应用建立蓝牙连接。如果应用不在标准位置，不要运行测试副本；先问我安装位置。只使用 --agent-configure、--auto、--json、--verify、--control-source、--voice-tool；不要用 --help、--version、--scope 或其它参数探测。如果返回 not_found / connected_remote，停止自动配置，让我在应用内连接遥控器；不要检查蓝牙地址、HCI、系统权限数据库或系统服务，也不要让我断开系统蓝牙。configured 只表示 staged 配置已准备，不是真实语音验证完成。

产品事实：
- 支持 Apple Silicon Mac（macOS 14 或更高）和 Intel Mac（macOS 13 或更高）。先帮我确认芯片和系统版本。
- 这份提示词按小米蓝牙遥控器 2 和 2 Pro 的流程执行。
- Apple Silicon 从官网下载正式版（https://download.sayall.app/mac/stable/apple）；Intel 从官网下载正式版（https://download.sayall.app/mac/stable/intel）。想安装预览版时，Apple Silicon 使用 https://download.sayall.app/mac/preview/apple，Intel 使用 https://download.sayall.app/mac/preview/intel。
- 安装包按芯片区分，文件名形如 SayAll-版本-编译号-AppleSilicon-install.pkg 或 …-Intel-install.pkg，两者不能混用；文件名带 uninstall 的是卸载包，不要下载。
- 官网地址都打不开时停下来告诉我，我会按项目 README（https://github.com/HD838A/remote-mic-app）里的百度网盘或夸克网盘备用入口下载。
- 正式版安装包已通过 Apple 公证。如果 macOS 提示无法验证或已损坏，先核对是不是从上面的官方入口下载，重新下载再试；不要让我关闭 Gatekeeper 或任何安全设置。
- 这份提示词与官方文档冲突时，以官方 README 和配置教程（https://sayall.app/tutorial/）为准。

请按这个顺序做。每一步先告诉我目的和怎样算完成，再给操作；我确认后再进入下一步：
1. 检查 Mac：芯片类型、macOS 版本、蓝牙是否已打开、遥控器是否在身边且电池有电。
2. 按芯片下载对应的 install.pkg 并运行安装。安装器会先显示隐私政策页，同意后继续；它会装好 /Applications/SayAll.app，并在需要时装好语音用的 SayAll 虚拟麦克风。
3. 配对遥控器：打开“系统设置 → 蓝牙”，同时长按遥控器的“主页 + 菜单”键进入配对状态，连接名称为 MI RC、Xiaomi Bluetooth Remote 2、Xiaomi Bluetooth Remote 2 Pro 或“小米蓝牙语音遥控器”的设备。配对由我本人操作。
4. 打开 SayAll.app，按首次设置向导允许“蓝牙”“输入监控”和“辅助功能”三项权限。输入监控用于读取实体按键并支持语音输入，辅助功能用于执行语音快捷键和自定义按键；不要把它们说成只在自定义按键时才需要。macOS 27.0–27.2 的系统设置把“辅助功能”显示为“设备控制和数据访问”，macOS 27.3 及以后显示为“系统与 App 保护覆盖”；SayAll 的权限页和首次设置向导会按系统版本显示对应名称和授权步骤。授权后完全退出并重新打开应用。
5. 配置语音：打开“连接与语音”，点“刷新音频设备”，选择 SayAll（如果列表里是旧名称 MiRemoteV 2ch，选它也可以，两者是同一个设备）；在要说话打字的应用里把麦克风也选成同一个设备。
6. 验证：点进输入框，按住遥控器语音键说话，松开后看有没有出字。语音键默认长按 Fn/地球键，以应用当前显示为准。系统蓝牙显示已连接不等于 SayAll 已经连接；如果应用内没有识别到遥控器，先在应用里完成连接或重新连接，不要断开系统蓝牙，也不要检查 HCI 或蓝牙地址。找不到 SayAll 或 MiRemoteV 2ch 时，重新运行安装用的 Installer PKG，再点“刷新音频设备”。
7. 基础语音通过后，再问我要不要自定义遥控器按键。

必须遵守：
- 配置只通过无线麦 SayAll 自己的可见界面、应用自带命令和系统设置完成；不要读写其他软件的私有文件、数据库或内部数据。
- 不要读取、记录或发送我的蓝牙地址、设备标识、语音内容、个人路径、HCI 服务状态或系统日志。
- 不要替我做系统权限弹窗、安装器确认和蓝牙配对；这些必须由我本人操作。
- 不要安装来源不明的软件或脚本。
- 最后告诉我：SayAll 版本、遥控器型号、语音设备是否就绪、权限是否给齐、实际出字是否成功，以及还有哪些步骤没完成。
- 做不到的步骤直接说“这一步需要你来做”，给出具体点击位置，不要跳过，也不要假装成功。
```

</details>

手动安装步骤见下方[下载与安装](#下载与安装)与[首次使用](#首次使用)。

## 下载与安装

- 备用下载：[百度网盘](https://pan.baidu.com/s/1yuBRBCDEWnnwfzbxye5rnQ?pwd=9qhx)，提取码：`9qhx`；[夸克网盘](https://pan.quark.cn/s/073337763451)，提取码：`bhMd`。

- 配置教程：[打开官网配置教程](https://sayall.app/tutorial/)。

- 最新正式版：Apple Silicon 使用 [官网下载入口](https://download.sayall.app/mac/stable/apple)，Intel 使用 [官网下载入口](https://download.sayall.app/mac/stable/intel)。
- 最新预览版：Apple Silicon 使用 [官网预览入口](https://download.sayall.app/mac/preview/apple)，Intel 使用 [官网预览入口](https://download.sayall.app/mac/preview/intel)。也可以前往 [GitHub Releases](https://github.com/HD838A/remote-mic-app/releases)，选择最新标记为 **Pre-release** 的 macOS 候选版本。

Release 中的 Apple Silicon 安装包名为 `SayAll-VERSION-BUILD-AppleSilicon-install.pkg`，Intel 安装包名为 `SayAll-VERSION-BUILD-Intel-install.pkg`，两者不能混用。卸载包名分别为 `SayAll-VERSION-BUILD-AppleSilicon-uninstall.pkg` 和 `SayAll-VERSION-BUILD-Intel-uninstall.pkg`。

运行对应的 Installer PKG。安装器会把无线麦 SayAll 安装为 `/Applications/SayAll.app`，并检查现有兼容麦克风（新安装显示为 `SayAll`，旧安装保留 `MiRemoteV 2ch`）：健康且兼容时按原名称保留，缺失或不可用时才安装或更新。安装器在简介之后显示与官网一致的隐私政策；必须完成该页的系统确认才能继续安装。只需要 App、已经使用其他回环音频设备的高级用户，可从同一 Release 下载 App-only ZIP。

自 v1.3.0 起，正式发布包使用 Apple Developer ID 签名并已完成 Apple 公证。请从官网下载入口、本项目 GitHub Releases 或上方网盘备用入口下载，并按 GitHub 资产摘要或 PKG 签名完成核验。

## 首次使用

开发、检查或移植首次设置流程时，请先阅读 [SayAll Onboarding 跨平台产品规范](feature/first-run-onboarding/PRODUCT_SPEC.md)；具体系统差异见 [macOS](feature/first-run-onboarding/platform-macos.md) 与 [Windows](feature/first-run-onboarding/platform-windows.md) 平台附件。

1. 在“系统设置 → 蓝牙”中打开蓝牙。
2. 同时长按遥控器的“主页”和“菜单”键，使遥控器进入配对状态。
3. 在 Mac 上连接名称为 `MI RC`、`Xiaomi Bluetooth Remote 2`、`Xiaomi Bluetooth Remote 2 Pro` 或“小米蓝牙语音遥控器”的设备。
4. 启动 SayAll.app，按首次设置向导依次允许“蓝牙”“输入监控”和“辅助功能”（macOS 27.0–27.2 名为“设备控制和数据访问”，macOS 27.3 及以后名为“系统与 App 保护覆盖”）。
5. 输入监控用于读取实体按键并支持语音输入；辅助功能用于执行语音快捷键和自定义按键。授权后请完全退出并重新打开应用。

“连接与语音”和“按键映射”的设备卡片优先显示系统蓝牙设置中的自定义名称；同名设备从 1 开始编号，未改名设备保留原有型号编号。修改名称后，返回无线麦 SayAll 或重新打开相关页面即可刷新；离线设备保留上次读到的名称。

未连接任何设备时，菜单栏图标呈灰化外观，仍可点击。任一有效连接后恢复正常显示；传输语音时显示活动图标。悬停可查看当前状态，已连接不代表音频或输入权限已就绪。

默认情况下，应用启动后显示 Dock 和菜单栏图标。

- 单击 Dock 图标：打开设置面板；
- 鼠标左键或右键单击菜单栏图标：显示同一个状态菜单；
- 打开菜单即可在连接状态下方查看已连接遥控器的电量。多台同时连接时按设备分行显示；
- 菜单第一项“打开主界面…”用于打开或激活主窗口，下方保留连接状态、重新连接、日志、关于、版本号、检查更新、GitHub 和退出操作。

应用普通启动时默认打开主面板。设置面板侧边栏的“关于”页面提供版本、检查更新、版本历史、术语表、GitHub、语言、Dock 显示和启动行为选项。关闭“启动时自动打开主面板”后，普通启动会在后台运行。更新后重启，或 Dock 和菜单栏图标都已关闭时，仍会打开主面板。关闭“在 Dock 中显示应用图标”后，图标会保留到主窗口关闭。可从菜单栏再次打开主窗口，Dock 图标也会恢复。系统固定的图标由 macOS 保留。

“应用语言”会完整展示“跟随系统”“简体中文”和“English”三个选项。设置窗口、状态、菜单和内置帮助会随选择刷新；系统权限提示和第三方界面仍会在下次打开时按 macOS 自身的语言显示。

应用每天自动检查一次更新，发现新版本后由用户确认是否安装；不会静默下载或自动安装。“关于”页面和右键菜单中的“检查更新…”均可随时手动检查。“关于”页的“检查预发布版本”默认关闭；开启后，自动检查和手动检查都会包含预览通道中的最新候选版本。Sparkle 仅更新应用本体，兼容麦克风驱动仍由独立 Installer PKG 管理；已启用的苹果遥控器会在 Sparkle 更新后的首次启动静默检查系统 helper，需要时请求一次管理员授权完成安装或升级。旧版如果仍安装在 `Remote Mic.app` 或 `无线麦.app` 路径，应用内更新会沿用原路径；要迁移到标准 `SayAll.app` 文件名，请运行一次新版 Installer PKG。

## 使用语音输入

1. 在左侧选择“连接”，找到右侧的“语音设备”卡片。
2. 点击“刷新音频设备”。
3. 选择 `SayAll`（旧安装保留 `MiRemoteV 2ch`，两者是同一个设备），或选择你已经安装的其他回环音频设备。
4. 在需要听写或语音输入的应用中选择同一个设备作为麦克风。
5. 单击目标输入框，按住遥控器语音键说话，松开后结束。

在左侧“语音输入”页选择语音输入工具、Vokie 或 Typeless，并选择语音触发键；页头下方的测试输入框可直接验证文字能否进入。该页还显示当前输入法；选择“语音输入工具”时可开启“自动切换输入法”，在每次语音输入前先切换到所选“语音输入法”，语音结束后按设置恢复原输入法。已完成引导的老用户升级后，会自动开启“自动切换输入法”：旧版本选择过具体输入法时，目标设为升级前选择的输入法；没有旧输入法记录时，目标设为升级时的当前输入法。全新安装保持默认关闭。切换工具或输入法时，页面会显示快捷键检查提示：只有前一个工具或输入法也使用当前触发键时，才需要修改或取消它的快捷键；如果快捷键不同，无需修改。

在“语音输入”页的“语音触发键”区域可以选择触发方式：默认的 Fn/地球键、左 Command 长按、右 Command 长按、左 Option 长按或右 Option 长按；五个按钮均显示对应图标。Fn/地球键保持旧版本行为；修饰键模式需要无线麦 SayAll 的“辅助功能”权限（macOS 27.0–27.2 名为“设备控制和数据访问”，macOS 27.3 及以后名为“系统与 App 保护覆盖”），并会在语音开始时按下所选按键、结束时释放。目标语音应用必须支持对应的单独按键长按；许多应用会把左右同侧按键合并为通用修饰键，需在目标应用中实际测试。长按期间同时按其他键可能触发修饰键快捷键。

默认使用 Fn，是为了直接兼容语音输入工具的 Fn 长按语音入口和 Typeless 的 Fn 点按入口，同时让遥控器“按住采音、松开停止”的生命周期与快捷键一致。技术上可以继续扩展 F18、F19、F20 等低频键，但当前版本不支持任意自定义语音键：目标语音应用也必须配置同一个键，而且所有控制来源、权限与输入源切换都要共享同一套成对按下/释放逻辑。普通遥控器按键仍可单独配置 F1–F20。

语音键不承担短按、双击或长按附加动作，只负责按下即开始、释放即结束的实时语音会话。需要聚焦前台 App 输入框时，请在普通按键的“输入框”中选择“聚焦输入框”；该动作使用 macOS Accessibility，不读取输入内容。

如果想先确认音频链路是否正常，可以点击“发送 1 秒测试音”，或在 QuickTime Player 的“新建音频录制”中观察输入电平。

### Typeless 兼容

Typeless 等点按 Fn 开始、再次点按结束的语音工具，与小米蓝牙遥控器 2 和 2 Pro 默认的 Fn 长按行为不兼容。在“语音输入”页选择 Typeless 且语音键为 Fn 时，无线麦 SayAll 会自动启用 Fn 点按，在语音流开始和排空结束时各发送一次 Fn 点按；页面不再提供独立的 Fn 点按开关。Typeless 和无线麦 SayAll 仍需选择同一个回环设备，并需授予无线麦 SayAll“辅助功能”权限（macOS 27.0–27.2 名为“设备控制和数据访问”，macOS 27.3 及以后名为“系统与 App 保护覆盖”）；缺少权限时页面会显示授权提示，授权后自动启用。

该模式仍然要求**按住小米蓝牙遥控器 2 或 2 Pro 语音键说话、松开结束**；这两款遥控器的固件在松开语音键后都不会继续发送麦克风音频，因此这不是持续录音或免按键模式。权限或遥控器 HID 映射不完整时，模式会自动关闭并恢复默认 Fn 长按映射。

## 自定义遥控器按键

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="Screenshots/key-mapping-dark-zh.png">
  <img alt="按键映射设置页" src="Screenshots/key-mapping-zh.png">
</picture>

打开“按键映射”页面并启用自定义映射后，可以修改方向、确定、返回、主页、菜单、TV、电源和音量键的功能。

每个普通按键都可以设置单击动作，并可额外设置双击和长按动作。动作支持键盘操作、系统音量、播放控制、打开当前 Mac 已安装的常用应用、聚焦前台输入框，以及任意自定义键盘快捷键。自定义快捷键既可以直接选择复制、粘贴、聚焦搜索等常用组合，也可以在页面内的标准键盘选择组合键、主键、F1–F20、导航键、数字键盘或单独的左右修饰键；仍保留真实键盘录入入口。

“打开自定义 APP”可以从本机选择任意 `.app`，并选择只打开应用、激活后发送该应用的聚焦快捷键，或记录一次目标输入框后自动聚焦。目标应用升级后如果输入框结构变化，请重新记录；无线麦 SayAll 不会使用固定屏幕坐标，也不会记录输入框中的文字。

- 没有设置双击或长按时，单击保持原有的即时响应和按住重复；
- 设置双击后，应用默认等待约 0.3 秒区分单击和双击；
- 设置长按后，默认按住约 0.55 秒执行长按动作，并抑制单击；
- 双击等待时间和长按判定时间可在“按键速度”中按遥控器型号学习或调整；
- 默认情况下，设置了双击或长按的实体键不会按住重复，避免多个动作同时触发；遥控器左、右方向键可在按住设置中改为“按住”或“长按后按住”。

语音键始终用于语音输入，不参与普通按键映射；触发方式可在“语音输入”页的“语音触发键”区域选择 Fn/地球键、左 Command、右 Command、左 Option 或右 Option 长按。

## 个人中心与使用统计

“个人中心”页面可以按日、周或全部范围查看遥控器按键次数、语音时长、最长单次语音排行和使用日历。所有统计数据仅保存在本机，不会上传。

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="Screenshots/statistics-dark-zh.png">
  <img alt="无线麦 SayAll 个人中心与使用统计" src="Screenshots/statistics-zh.png">
</picture>

## 权限与隐私

- 蓝牙：连接遥控器并接收语音；
- 输入监控：读取遥控器实体按键，并支持语音输入；
- 辅助功能（macOS 27.0–27.2 名为“设备控制和数据访问”，macOS 27.3 及以后名为“系统与 App 保护覆盖”）：执行语音快捷键和自定义按键动作。

无线麦 SayAll 默认不上传、不保存语音。开启“保存原始录音”后，录音只保存在本机，可在回眸页播放、导出和删除。遥控器语音不会自动修改系统默认输入、输出设备；只有使用 Mac 麦克风备用收音并选择设备时，才会切换 macOS 输入设备。日志不会记录语音内容、蓝牙地址或外设标识。

## 卸载

1. 退出无线麦 SayAll。
2. 打开[卸载器下载入口](https://download.sayall.app/mac/uninstall) 下载并运行卸载包；也可以从同一 GitHub Release 下载文件名包含当前 `VERSION-BUILD` 的对应架构卸载包。

卸载器会核对 Bundle ID，然后把已识别的 `SayAll.app`、历史 `Remote Mic.app` / `无线麦.app` 和 `MiRemoteV 2ch` 移到 macOS 废纸篓，需要时可恢复。它还会清除可选遥控器组件的安装记录，并移除当前用户 Dock 中指向被卸载 App 的固定项。它不会修改 BlackHole、App 本地设置、日志、历史或录音；同名但无法确认归属的内容会保留在原位。

## 遇到问题

请先查看[排障指南](TROUBLESHOOTING.md)。首次安装的完整步骤见[首次安装说明](Resources/首次安装说明.md)。

所有人开发新功能前，包括仓库作者、维护者、外部贡献者和自动化 Agent，都必须阅读并遵守[新功能开发规范](FEATURE_DEVELOPMENT.md)。

开发、构建、协议、测试和发布信息见[技术文档](TECHNICAL.md)；分支与 PR 管理见[分支与提交管理策略](BRANCH_MANAGEMENT.md)；新增或重命名仓库文件前请阅读[文件命名规范](FILE_NAMING.md)。

后续开发计划见 [TODO](TODO.md)。

## ⭐ Star History

<p align="center">
  <a href="https://github.com/HD838A/remote-mic-app/stargazers">
    <img src="https://raw.githubusercontent.com/HD838A/remote-mic-app/star-history/assets/star-history.svg" alt="Star History Chart" width="100%">
  </a>
</p>

## ☕️ 请我买 Token

如果「无线麦 SayAll」对你有帮助，欢迎自愿请我买一点 Token。

这些支持会用于支付 AI 开发工具的 Token 费用，帮助我继续为大家开发新功能、优化已有功能、修复问题，让这个项目能够持续迭代。

赞赏完全自愿，不影响软件使用，也不构成任何服务承诺。金额随意，量力而行；无论是否赞赏，都感谢你的使用、反馈和分享。

谢谢你支持「无线麦 SayAll」继续变得更好。

<table>
  <tr>
    <td align="center">
      <img src="Screenshots/donation-wechat.jpg" alt="微信赞赏码" width="280">
      <br>
      微信
    </td>
  </tr>
</table>

## 特别致谢

无线麦 SayAll App 由 DimAgent 与 Vokie 友情赞助，感谢两位朋友，让好工具被更多人用上。

- **DimAgent**：调度多模型团队，构建你想要的一切 → [dimagent.cn](https://dimagent.cn/?utm_source=sayall.app)
- **Vokie**：首选语音助理，语音输入、闪记、旁听，直接给你可用结果 → [vokie.com](https://vokie.com/?utm_source=sayall.app)

## 许可与来源

本仓库中的 macOS App、驱动及相关软件代码采用 `GPL-3.0-only` 许可。iOS App 已由独立私有仓库维护，并继续通过上方 App Store 入口分发。macOS App 的 Logo 和 App Icon 是需要单独授权的专有品牌资产，详情见 [LOGO-LICENSE.md](LOGO-LICENSE.md)。完整版权和第三方信息见 [COPYRIGHT.md](COPYRIGHT.md) 与 [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md)。

项目最初 fork 自 [nijez/open-voice-bridge](https://github.com/nijez/open-voice-bridge)，现由本仓库独立维护。

`MiRemoteV 2ch` 的设备命名及设备枚举的 USB transport 兼容方案参考自 [VincentKingHsu/MiRemoteVoice](https://github.com/VincentKingHsu/MiRemoteVoice) `v1.0.0-beta.1`（MIT）；该项目的兼容驱动同样基于 BlackHole。本项目不复用 MiRemoteVoice 的二进制替换脚本，而是从 [ExistentialAudio/BlackHole](https://github.com/ExistentialAudio/BlackHole) `v0.7.1`（固定提交 `e2b22aaaba4e507a097131704bf96dabc004d9cf`）源码独立派生构建 `MiRemoteV2ch.driver`，适用 `GPL-3.0`。它使用独立标识，可与已安装的 BlackHole 并存，不覆盖或删除其文件。

## 官网

- 中文官网：[sayall.app](https://sayall.app/)
- English website：[sayall.app/en](https://sayall.app/en/)

## 其他作品

- [Vibe PPT Web Template](https://github.com/GetSayAll/vibe-ppt-web-template)
- [Claude Code Config](https://github.com/HD838A/claude-code-config)
- [DJI 4G Mac](https://github.com/HD838A/dji-4g-mac)

## 开发者文档

开发者、贡献者和自动化 Agent 请从 [项目文档导航](DOCUMENTATION.md) 开始。
