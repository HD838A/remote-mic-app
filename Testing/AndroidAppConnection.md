# Android App 共享连接入口测试手册

## 适用范围

- 适用版本：包含 `2026-12-11 Android 共享入口` 修改的 Mac 候选分支或已合入版本。
- 平台：macOS 14 及以上；真实 Android 手机。
- 现行能力：Android App 支持按键、触控与语音输入。
- 连接方式：Android 与 iOS 共用 Mac 当前监听周期的动态连接二维码，不新增 Android 专用配对码；Android 也可以在“电脑”页选择这台 Mac。
- 下载入口：设置页移动端第一行的“下载 iOS 或 Android App”胶囊入口和向导下载态二维码/按钮都指向统一的 <https://sayall.app/mobile/>；设置页不显示 App Store、Google Play 或复制按钮。该下载页尚未上线，入口和二维码只用于下载 iOS 和 Android App，不能用于连接。

本手册只验证 Mac 端入口、共享连接协议和 Android 真机用户旅程。Android App 内部页面由 Android 仓库维护；不得读取或依赖其私有文件、数据库或未公开协议。

## 测试前准备

1. 准备一台 Mac、一台真实 Android 手机、一台真实 iPhone 或 Apple Watch，以及可用的 Plus 会员测试账号。
2. 从正式蒲公英页面安装当前 Android 构建，记录 APK 版本、Build、安装时间和手机系统版本。
3. 准备未登录、无 Plus、有效 Plus 三种 Mac 会员状态。不得使用正式用户账号或提交个人数据。
4. 准备同一局域网、断开网络、切换 Wi-Fi、系统睡眠和恢复等网络状态。
5. 记录 Mac App 版本、Build、source revision 和测试时间；清空一次受信任设备，用于首次批准。

## 用例一：设置页入口与布局

1. 在 Mac 打开“连接与语音”，确认移动端仍为三行：无线麦 SayAll App、Apple Watch、无线麦 SayAll 微信小程序。
2. 检查第一行标题、“下载 iOS 或 Android App”入口和帮助文案。预期：iOS 会自动发现这台 Mac；Android 在“电脑”页选择，找不到时再扫描手机 App 连接二维码；Android 支持按键、触控与语音输入，文案不含“不支持语音输入”或旧的仅按键与触控限制；中文文案不含 `/` 斜杠。
3. 点击“下载 iOS 或 Android App”，确认打开 `https://sayall.app/mobile/`；确认行内不存在“打开 App Store”“打开 Google Play”、复制按钮或“复制链接”下拉菜单。
4. 在 `1067 × 760` 生产最小窗口分别检查中文/英文、浅色/深色。

预期：设置页只保留一个可点击的下载页胶囊入口，点击进入 `https://sayall.app/mobile/`；入口完整显示，英文 `Download iOS or Android App` 不得截断，中文最终字号不小于 12pt，状态与连接按钮不得被挤出或重叠。

失败判定：仍显示独立 Android 连接行、仍出现 App Store/Google Play 或复制按钮、入口未打开 `https://sayall.app/mobile/`、英文入口被截断、出现横向溢出或中文小于 12pt，均不通过。

## 用例二：会员门禁与共享动态二维码

1. 在未登录或无 Plus 状态点击手机连接入口。预期：只显示会员入口，不生成可用的手机 App 连接二维码；“下载 iOS 或 Android App”入口仍可操作。
2. 开通或恢复有效 Plus，再次点击“连接”。预期：状态变为“正在等待 App”，设置页在“无线麦 SayAll App”行下方显示当前监听周期的手机 App 连接二维码、中性胶囊徽标“手机 App 连接二维码”和扫码说明；向导中选择手机 App 后右栏显示同一动态二维码和“手机 App 连接二维码”徽标。不出现第二个 Android 专用二维码。
3. 分别用 iOS 和 Android 扫描同一监听周期内的二维码。每次只让一台手机完成配对；需要新手机时重新生成当前邀请。
4. 核对手机与 Mac 显示的校验码，在 Mac 批准首次连接。
5. 停止等待后重新开启，确认旧二维码失效，新二维码可以连接。

预期：iOS 与 Android 使用同一邀请格式和同一配对入口；两位校验码一致；首次批准后设备进入受信任列表。二维码是短时、一次性邀请，不是可重复使用的通用码。

失败判定：Android 需要第二套二维码或固定码、旧码停止后仍可连接、跳过校验码或批准、会员门禁被绕过，或 iOS 与 Android 使用不同连接入口，均不通过。

## 用例三：Android 按键与触控

1. 在 Android“电脑”页选择这台 Mac；如果找不到，再扫描当前动态二维码。
2. 确认连接成功后测试方向、确定、返回、主页、菜单和音量等当前 Android 支持的普通按键。
3. 在 Mac 为其中一个按键配置单击、双击和长按动作，分别从 Android 触发。预期：沿用 Mac 本机映射，不在手机端执行任意脚本或命令。
4. 打开 Android 触控板，验证单指相对移动、单击和长按拖动；断开网络或退出 Android App 时松开按住状态。
5. 保持 iOS 或实体遥控器在线，确认它们的按键不能代替 Android 来源通过 Android 专项验证。

预期：Android 按键与触控进入现有生产链路，没有重复、错位或卡键；断线、退出和页面后台切换后不残留鼠标按下状态。iPhone 触控板细则仍见 [PhoneTrackpad.md](PhoneTrackpad.md)，但 Android 证据必须来自 Android 真机。

失败判定：按键不执行、动作映射错误、触控方向或位移异常、断线后鼠标卡住、Android 按键被错误计为另一来源，均不通过。

## 用例四：等待、断网与恢复

1. 点击连接后不操作手机，点击“取消等待”。预期：二维码立即消失，附近监听和旧邀请失效。
2. 重新开启连接，扫描二维码后在批准前断开手机网络。预期：Mac 回到可理解的等待或失败状态，不残留已连接状态。
3. 已连接时切换 Android Wi-Fi、锁屏、切后台、退出 App，再恢复。预期：按当前 Android 支持范围重新发现或要求重新连接，不要求重启 Mac。
4. 让 Mac 睡眠并唤醒，确认等待资源或已连接按既有生命周期恢复；不得留下假“已连接”或无法取消的监听。

预期：等待、取消、断网和恢复均有明确终态；旧邀请、旧会话和旧按键状态不串入新连接。

失败判定：取消后仍可扫码、断网后永久“正在连接”、假已连接、必须重启 Mac 才能恢复，均不通过。

## 用例五：能力边界与向导

1. 在 Android 连接后检查 Mac 连接页和首次使用向导。预期：页面不出现“不支持语音输入”或 Android 仅支持按键与触控的旧说明，Android 与 iOS、小程序一样按支持语音输入呈现。
2. 使用 Android 完成一次真实语音输入，确认 Mac 收到语音、虚拟麦克风输出和第三方工具文字上屏；按住或按一次模式以当前 Android 构建实际支持为准。
3. 使用 iOS App、Android App 或 Apple Watch 完成同一语音门禁。预期：原语音开始、首字、尾音、停止、文字上屏和完成门禁不变。
4. 检查向导下载态。预期：显示一张“iOS 和 Android 下载二维码”白底黑码二维码，编码 `https://sayall.app/mobile/`，带中性徽标和独立 VoiceOver 标签；二维码下方不显示重复的“此二维码仅用于下载…”说明或旧 Android 能力限制文案，只保留“打开 SayAll iOS 和 Android 下载页”按钮并打开同一页面。用户开启连接后显示“手机 App 连接二维码”徽标和 iOS 与 Android 共用动态二维码，不显示下载二维码。

预期：下载入口、会员门禁和向导文案不写“不支持语音输入”；iOS、Android 和小程序均支持语音输入，但各来源仍需用自身真实连接、音频和文字上屏证据通过对应门禁。

失败判定：Mac 文案仍写“不支持语音输入”或 Android 仅支持按键与触控、下载二维码缺少“iOS 和 Android 下载二维码”标识、未编码 `https://sayall.app/mobile/`、仍显示已删除的说明或能力文案、缺少“打开 SayAll iOS 和 Android 下载页”按钮、下载二维码被当成手机 App 连接二维码，或当前来源未能完成真实语音门禁，均不通过。

## 稳定功能回归

- iOS App Store 正式链接常量、Nearby/Bonjour 自动发现、首次批准、按键、语音和 Watch 直连不变。
- 微信小程序动态码、会员门禁、按键和语音不变。
- 实体遥控器、音频、按键映射和受信任设备清理不变。
- 设置页“下载 iOS 或 Android App”入口打开 `https://sayall.app/mobile/`；停止等待后旧手机 App 连接二维码失效。

## 日志与证据

- Mac 日志：`~/Library/Logs/RemoteMic/runtime.log`。
- 只记录连接阶段、结果、来源类别、错误码和耗时；不得记录或提交二维码原文、邀请 ID、IP、端口、密钥、校验码、设备名称、音频或用户文字。
- 静态截图只证明入口、文案和布局；二维码能否扫码、会员门禁、真实配对、按键、触控和断网恢复必须用真实 Android、Mac 和 iOS/Watch 完成。
- APK 版本与下载渠道需由 Android 构建记录；Mac 日志和截图不能证明 Android 包内实现。

## 自动化与真实验收边界

- 自动化可以覆盖：正式 URL 常量（App Store、Google Play、蒲公英和 `https://sayall.app/mobile/`）、手机 App 下载二维码 payload、连接页三行结构、单一下载页入口、动态二维码唯一路径、Android 语音支持文案且不含旧限制、中文文案不含 `/` 斜杠、向导统一下载二维码与打开下载页按钮。
- 单元测试不能证明：蒲公英页面实际提供的 APK 内容、Android 相机/本地网络权限、二维码解析、配对批准、按键、触控、后台或升级行为。
- 离屏截图不能证明：真实窗口点击、真实扫码、真实 Mac/Android 会话、断网恢复或 iOS/Watch 语音回归。

## 本轮验证记录

2026-12-11：

- `https://www.pgyer.com/sayall-android` 返回 HTTP 200，页面标题为 `SayAll Android 版本 APK 下载 - PGYER.COM`。这只证明下载页可访问，不证明 APK 安装或连接能力。
- 公开 `swift build --disable-keychain` 通过；`OnboardingFlowTests`、`SettingsPageRegressionTests`、`LocalizationTests` 共 237 项定向测试通过；最终完整 `swift test --disable-keychain` 1866 项 / 134 个 suite 通过。
- 带固定私有 `2.22.3` 构件的集成构建通过，仅用于生产视图截图，使用 ad-hoc 签名，不代表可分发候选。设置页 4 张 PNG 为 `2134 × 1520`，向导 40 张 PNG 为 `2040 × 1600`（36 张完整流程加 4 张等待动态二维码状态），覆盖中文/英文、浅色/深色；设置页入口、下载降级态和动态二维码等待态的 `04-remote.png` 已逐张查看。
- 完整 44 张证据的尺寸、SHA-256、附件 URL 和查看边界见 [`Screenshots/2026-12-11-mobile-app-android-entry/manifest.json`](../Screenshots/2026-12-11-mobile-app-android-entry/manifest.json)。等待态使用合成的短时邀请夹具，不能代替真实扫码。
- 截图使用公开/非会员下载降级态；共享动态二维码由唯一源码路径和自动化覆盖，不能替代真实扫码。真实 Android 安装、扫码、会员、批准、按键、触控、断网和升级验收仍待完成。在完成前不得把本项标记为已验收。

2026-12-18（同步最新主线后）：

- 合并 `origin/main` `b5fc545acf0bbfcb41f2e882ee627ef3d3d39e97`（合并提交 `a222c4d1beab1641d12cb1d52be337232a84aeae`），保留主线最新文案与流程，解决本地化、TODO、测试手册、设计 QA 和平台附件冲突。
- Code review 复核生产会员态时发现：设置页第一行同时显示右侧“连接”按钮时，英文 `Copy Link` 菜单会被挤压成纯图标。已将下载/复制操作行移到状态与连接按钮下方；中英文 `1067 × 760` 复验中三枚操作、状态和连接按钮均完整显示，无截断或重叠。
- 公开 `swift build --disable-keychain` 通过；完整 `swift test --disable-keychain` 1850 项 / 130 个 suite 通过；布局修复后定向 `OnboardingFlowTests`、`SettingsPageRegressionTests`、`LocalizationTests` 共 252 项通过；`scripts/verify-localizations.sh`、`plutil -lint`、`git diff --check`、`scripts/verify-repository-governance.sh` 通过。
- 真实 Android 安装、扫码、会员、批准、按键、触控、断网和升级验收仍待完成；本项保持未完成。
