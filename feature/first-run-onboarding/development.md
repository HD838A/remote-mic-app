# 开发记录

> 开发前必须先阅读跨平台 [`PRODUCT_SPEC.md`](PRODUCT_SPEC.md) 和当前平台附件。本文只记录现有代码接入点与实现历史，不得用实现细节反向覆盖产品规范。

## 精确接入点

- `Sources/RemoteMic/OnboardingFlow.swift`：步骤、阶段、语音工具与控制方式选择、分支权限和下一页门禁。
- `Sources/RemoteMic/AppSettings.swift`：流程版本、当前位置、语音工具、控制方式、完成/重新运行操作及旧安装一次性迁移的持久化。
- `Sources/RemoteMic/RemoteMicRootView.swift`：在向导和既有设置页之间切换，并在进入硬件步骤时启动运行时。
- `Sources/RemoteMic/OnboardingView.swift`：双栏页面、遥控器优先的两层控制选择、权限操作、连接与按键状态、真实语音文字测试和固定底部导航。
- `Sources/RemoteMic/OnboardingInputSourceSwitcher.swift`：查询独立应用的可用状态。
- `Sources/RemoteMic/PreferredInputSourceMonitor.swift`：监听全局 Fn 按下边沿，按 Onboarding 保存的工具选择准备对应输入法。
- `Sources/RemoteMic/OnboardingScreenshotRenderer.swift`：通过离屏 AppKit 窗口渲染生产向导，支持浅色、深色和系统外观，使用隔离偏好域。
- `Sources/RemoteMic/RemoteMicApp.swift`：未完成时强制显示主窗口并延迟完整运行时启动；专用环境变量存在时进入无界面截图模式。
- `Sources/RemoteMic/BridgeAppModel.swift`：公开实体遥控器、Nearby 与网页版的普通按键和当前语音来源/样本计数；允许截图模式注入隔离设置，不保存音频；重连入口在 bridge 尚未创建时可启动蓝牙连接。
- `Sources/RemoteMic/RemoteVoiceFunctionMapper.swift`、`HIDRemoteMonitor.swift`：按 HID Location ID 限定电源键抑制成功的安全设备，部分失败时不再全局关闭普通按键，也不放宽锁屏保护。
- `Sources/RemoteMic/SettingsView.swift`：关于页增加“重新运行设置向导”；设备卡显示完整名称并自适应状态布局，连接页删除重复信息。
- `Resources/*/Localizable.strings`：中英文向导文案。
- `Resources/Onboarding/*.png`：Vokie、系统 Fn 和飞书引导图。
- `Resources/首次安装说明*.md`：同步记录首次激活和蓝牙配对顺序。
- `Tests/RemoteMicTests/OnboardingFlowTests.swift`：步骤、门禁、持久化、完成版本和重新运行测试。
- `scripts/test.sh`：把 Onboarding 流程类型加入项目自检的显式编译文件列表。
- `scripts/build-virtual-mic-driver.sh`：驱动签名前移除调试符号，避免发布安装包包含本机构建路径。

## 关键设计

1. 访问过页面不能代表成功。所选控制方式需要的权限、真实连接、同一来源普通按键、语音输出设备、同一来源真实音频样本、会话停止、文字出现和三个不同按键均使用当前实时状态。
2. 欢迎、语音工具与控制方式选择阶段不启动连接服务和音频，避免页面出现前主动触发系统权限；进入权限页后由根视图一次启动现有运行时。
3. Typeless 分支在权限通过后启用现有 Fn 点按模式；其他工具关闭该模式。音频步骤复用生产设备列表与配置链路，但 Onboarding 只展示并接受 MiRemoteV 2ch 与 BlackHole 2ch；主设置页仍保留普通设备选择。
4. 实体遥控器、iPhone App 和网页版统一要求蓝牙、输入监控和辅助功能全部开启，确保后续切换控制方式、自定义按键和 Fn 输入法切换不因权限缺失而失效。三种分支分别复用 HID、Nearby 和网页 WSS 的生产按键与语音事件，没有新建第二套监听器或模拟成功状态。
5. 关闭窗口不是旁路。未完成时下次启动仍强制显示保存的当前页，主设置页只在写入当前流程版本后出现。
6. 已安装用户可从“关于”页重新运行设置向导；该操作只重置向导完成版本、当前位置、语音工具和控制方式选择，语音输出设备、连接、按键映射及其他应用设置保持不变。
7. 升级首次启动若 HID 普通按键先于 BLE Ready 到达，遥控器页只请求一次连接恢复；`reconnect()` 会在 bridge 尚未创建时补启动蓝牙，避免状态只能通过重启解除。
8. Onboarding 迁移在覆盖 `launch.lastLaunchedBuild` 前读取旧 Build 和 Sparkle 启动证据；只有完全没有向导状态的旧安装才自动完成。迁移版本单独持久化，避免真正全新安装第二次启动时被刚写入的 Build 记录误判。
9. 音频页从生产 `audioDevices` 中精确筛选 MiRemoteV 2ch 与 BlackHole 2ch 并调用现有 `applyAudioSettings`；Beosound、扬声器等普通设备不展示，所选受支持 UID 消失时不能继续，输出是否必须在页面停留期间保持就绪由控制来源的音频生命周期决定（见 23 条）。
10. 从系统蓝牙设置返回遥控器页时刷新 discovery；电源键安全映射按 Location ID 形成允许集合，同一 Location 下任一 service 失败即不监听该设备，缺失 Location 也 fail-closed。
11. 当前页回到前台时只刷新其生产依赖：遥控器页刷新 discovery 与 HID，音频页重新枚举输出。遥控器按键卡显示 `hidStatus` 并提供显式重试，避免所有失败都表现为无限等待。
12. 完成页重新验证当前分支权限、所选控制方式连接和音频输出，但不依赖视图内存中的语音/按键临时标志；前者保证进入主界面时仍可用，后者避免完成页重建后无故卡死。
13. `FirstUseDiagnostics` 将当前失败归一化为稳定失败码，记录进入、阻塞、重试、恢复、通过和完成事件；相同阻塞不会被权限轮询重复写入，复制摘要只包含布尔能力、技术状态 key、阶段耗时和失败码。
14. 每个未通过阶段只突出一个主要修复动作，复用现有权限请求、BLE 重连、HID 重建、设备刷新、音频重配和语音重试；完成页根据当前权限、BLE 和音频状态定向返回受影响页面。
15. 遥控器页把首次连接分成两条静态说明：先长按 TV 键约 2 秒直到底部白灯闪烁，再同时长按 Home + Menu；说明不参与能力门禁，实际连接和普通实体按键仍由生产状态验证。
16. 选择卡片不切换系统输入源。
17. 通用步骤说明语音键和 Fn 快捷键冲突。
18. Vokie 显示引导图，其他工具显示操作说明。
19. 语音会话不管理系统输入源。
20. 控制选择使用两层页面：先并列询问“有遥控器 / 当前没有遥控器”并优先推荐实体遥控器；只有没有遥控器才继续选择推荐 iPhone App 或“没有 iPhone 时使用网页版”。生产模型已确认实体遥控器连接时直接进入实体权限页，不为自动判断提前启动蓝牙 discovery。中途升级根据已保存控制方式推导有无遥控器，主动重跑保持未选择。
21. 普通按键和语音门禁都校验事件来源：实体遥控器只接受蓝牙/HID，iPhone 只接受 Nearby，网页版只接受 WSS；其他同时在线的控制方式不能替所选分支通过。
22. 语音测试输入框不能只依赖父页面切换时的一次 `FocusState` 请求；输入框真正出现、App 回到前台和用户重试时都先复位再在下一次主队列调度重新聚焦。占位符使用与正文一致的 15pt 字号和内容起点，焦点日志只记录布尔状态，不记录用户文字。
23. iPhone/网页语音输出采用按需生命周期：手机语音开始时配置，停止后释放。音频页和完成页要求 MiRemoteV 2ch 或 BlackHole 2ch 已选择且仍存在，真实会话、PCM、停止和文字继续在语音页验证；小米遥控器与 Chromecast 等桥接实体遥控器继续要求生产输出持续 Ready。三种控制方式统一检查蓝牙、输入监控和辅助功能；权限页不伪造无法可靠查询的本地网络授权状态，而是在连接页用 Nearby/WSS 真实会话作为门禁。
24. 语音测试的文字状态不再等同于输入框非空。每次所选来源开始语音时清空旧文字；只有 `keyDown + hidSystemState + sourceUnixProcessID <= 0` 才确认物理手输并阻塞继续，合成/非零 PID/combined/private/缺失或未知事件来源全部 fail-open。视图只传事件类型、state ID 和 PID 给纯策略，诊断只记录布尔状态，不记录 PID、键码、文字或 App。
25. SayAll.app 路径迁移后的私有 Draft 与公开 Pre-release 必须使用正式 Developer ID Team 签名并公证；Push 候选 CI 的 ad-hoc exact-SHA Artifact 只用于验证，不可分发或用于权限连续性验收。权限页的三张状态卡在已授予后仍保持可点击，直接打开对应系统隐私页；点击不改变权限门禁，App 不尝试修改 TCC 数据库，也不自动删除系统权限条目。正式 `Remote Mic.app` 与 `SayAll.app` 保持相同 Bundle ID、可执行文件、Team ID 和 designated requirement 时，文件名与显示名变化原则上延续既有权限。
26. Onboarding 语音工具选择直接同步 Fn 点按偏好：Typeless 为开启，其他工具为关闭；三种控制方式离开权限页时统一应用运行时设置，实体遥控器才额外开启自定义映射。实体遥控器连接页的“已识别”由语音 bridge Ready 或生产 HID 普通按键证明；后者不会替代后续真实语音流门禁，完成页仍要求当前 bridge Ready。
27. 未绑定 HID discovery 不再等待未显式打开的设备自行产生首报告：匹配到通过 Location 安全门且未被其他 monitor 占用的候选后，以非独占模式打开但不绑定；第一份包含已知普通按键的报告提升实际发送设备并关闭其他候选，空闲/未知 usage 不抢占，随后沿用 fingerprint 路由和 Profile 注册。已绑定 monitor、双遥控器隔离及 Power→F20 安全门不变。
28. 权限卡统一使用整卡 plain Button：蓝牙未决定时继续由生产重连触发系统请求，拒绝/受限和已授权时打开 `Privacy_Bluetooth`；输入监控与辅助功能复用现有 `BridgeAppModel` 系统设置入口。已授权蓝牙分支不调用重连，避免仅为排障入口扰动稳定连接。
29. 完成更新后的权限恢复使用独立纯策略，不修改 Onboarding 完成版本：只有已完成用户、当前启动确认为版本更新且三项权限任一缺失时，设置窗口初始页为“权限与隐私”。这复用现有设置页的实时刷新与补授权操作，不引入新的修复向导或持久化状态。
30. HID manager、probe 或设备打开返回 `kIOReturnExclusiveAccess` 时才触发第三方占用提示；通用文案覆盖所有输入工具，Karabiner-Elements 的安装状态只用于补充具体操作，不作为占用根因。Karabiner 指引为“设备”中找到小米蓝牙语音遥控器后关闭 “Modify events” 或设为 “Ignore”。
31. 实体遥控器连接页同时观察生产 HID 普通按键和当前来源的语音会话开始事件。HID 普通按键仍是唯一通过门槛；如果用户误按麦克风/语音键，页面立即显示橙色纠正卡并指出应按圆盘中间确定键或方向键。`FirstUseDiagnostics` 保存两类输入的脱敏计数和最后输入类型，普通按键到达后清除纠正状态；不修改 BLE、HID、ATVV 或音频实时链路。
32. 2026-11-07 起音频门禁按控制来源而非控制方式裁决：Siri Remote 的语音音频同样只在按下语音键时建立（连接遥控器只登记资料与 HID，不启动虚拟音频引擎），音频页与完成页因此只要求受支持设备已选择且仍存在；小米遥控器与 Chromecast 的桥在连接期间保持 Ready，仍要求持续 Ready。诊断的 `audio_gate` 记录本次采用的门禁，现场见 `Bugs/2026-11-07-siri-remote-onboarding-audio-gate.md`。
33. 2026-11-18 起小米遥控器在 Onboarding 拆成 RC003 / RC001 两张卡片。选择结果持久化在 `onboarding.xiaomiRemoteModel`；连接、HID、语音和完成门禁按档案型号校验。选择型号时优先对匹配档案发起定向重连，不依赖“任意小米已连接”。其他已识别型号的按键/语音不得切换选择或满足门禁；未识别档案的第一份普通按键可暂存，但 DIS 确认型号前不能通过。
34. 2026-12-17 起语音测试页顶部操作提示改用 `OnboardingVoicePairingPlan.controlGestureMode`：只支持一种手势的控制来源固定显示该来源手势，支持两种手势的来源跟随配对计划。第一条勾选继续使用 `binding.gestureMode` 确认工具侧设置；只能按住来源配合按一次工具时，同时显示 Fn 点按换算小字。失败恢复提示使用同一控制侧手势来源。
35. 2026-12-17 起已完成并进入过主页面的用户从设置页“重新运行设置向导”或连接页“添加新设备”启动向导时，`AppSettings.restartOnboarding(returnDestination:)` 保存 `OnboardingRerunSnapshot`（向导状态、控制来源、工具和手势、原始 verified Binding、运行时语音键/Fn 点按/Chromecast 模式、音频设备、输出音量、自定义映射开关、返回目标）。向导顶部显示“关闭”；关闭调用 `cancelOnboardingRerun()` 恢复快照与语音配置（包括重跑中已通过语音验证并删除试用快照的情况），同步音量与音频/Chromecast 运行时并返回对应设置或连接页，不记录完成事件。首次用户没有快照，不显示关闭按钮。入口和关闭动作分别写入 `ONBOARDING RERUN` 与 `ONBOARDING NAVIGATION` 日志。
36. 2026-12-17 全路径审计补齐：语音测试继续条件提取为 `OnboardingVoiceTestCompletionPolicy`，Typeless/Vokie/其他工具统一要求 SayAll 自身配置、音频路线、工具运行状态、逐项勾选和一次 `passed` attempt 的非手动文字；手势变化使旧工具侧勾选失效。`OnboardingVoicePairingPlan.resolveForOnboarding` 让当前向导显式选择的手势优先于旧 verified Binding，并在旧 Binding 不兼容时回退文档默认计划，诊断用 `resolve` 仍保持严格语义。工具选择页只显示控制来源与工具都支持的手势。`prepareForStep(.voiceTest)` 在重启恢复后重新暂存配对计划，保证通过后仍能提交 verified Binding。完成页再次核对 SayAll 语音配置，异常时通过 `OnboardingCompletionRecoveryPolicy` 返回语音测试页。
37. 2026-12-18 起 Onboarding 的页面间距、卡片内边距/圆角、选中描边、图标徽标和语音工具列宽统一由 `OnboardingStyle` 定义，左侧识别图标使用 `OnboardingIconBadge`，页头使用 `onboardingPageHeader`。完成态只由右侧绿色勾选表达，左侧图标保持强调色；警告和恢复卡使用橙色。语音工具页四张卡片共用 `380pt` 左对齐列宽（2026-12-25 根据反馈从 `300pt` 调整，页头保持原样），自动切换卡紧贴“语音输入工具”卡片下方；“语音输入法”列表以浮层覆盖下方卡片（最多同屏 6 项，无行间分割线）。`OnboardingWindowRectReader` 记录目标按钮与浮层的窗口坐标，展开期间通过 `NSEvent.addLocalMonitorForEvents` 监听鼠标按下：命中按钮或浮层时放行，其他任意区域先收起列表。音频页与完成页显示独立恢复卡时不再重复渲染摘要卡；`OutputVolumeSlider` 的 Onboarding 调用显式传入当前应用语言的标题，避免切语言后回退到系统语言键。

## 全流程门禁审计结论

| 步骤 | 状态来源 | 恢复方式 | 自动化边界 |
| --- | --- | --- | --- |
| 遥控器状态与控制方式 | 本机持久化的有无遥控器及最终控制来源；已有生产 BLE 连接状态 | 返回第一层改选；只有无遥控器时进入手机方式页；重新运行时重新选择 | 自动判断不主动发现设备，不能替代对应真实设备 |
| 权限 | 三种控制方式统一检查 CoreBluetooth、IOHID Input Monitoring 和 Accessibility | 定时、回到前台、系统要求时重启并恢复原页 | 不能替代真实权限历史 |
| 控制连接 | BLE/HID、Nearby 或网页 WSS 的连接与普通按键 | 按所选分支重新查找、等待或重新生成二维码 | 不能替代真实 RC003、iPhone 或 Safari |
| 音频 | CoreAudio 输出列表与所选 UID；手机 App、网页版与 Siri Remote 在语音开始时按需建立输出，只有桥接保持 Ready 的小米与 Chromecast 还要求持续 Ready | 进入页面、回到前台、手动重新检查 | 不能替代真实驱动安装、手机与 Siri Remote 按需建链及第三方 App |
| 语音 | 所选来源的 STREAM_START、PCM、STREAM_STOP、输入框文字 | 再执行一次完整测试 | 文字上屏必须真机验收 |
| 普通按键 | 所选来源的三个不同普通按键 | 重新进入页面重新测试 | 模拟事件不等于真实设备 |
| 完成 | 当前分支权限、控制连接、音频仍有效 | 进入页刷新；恢复条件后自动解锁 | 不使用临时前序标志，避免重建卡死 |

## 设计、开发与测试复盘

### 设计

1. 先按编号顺序查看参考产品全部页面，提取信息节奏、导航层级和单页任务密度；只复用方法，不逐页照搬布局或文案。
2. 把安装问题拆成可观测的成功条件，而不是“用户看过说明”：权限必须实时有效，所选实体遥控器/iPhone/网页版必须实际连接并发来普通按键，音频设备必须存在并被选择，按需来源不要求在页面停留期间提前输出就绪，语音必须由同一所选来源同时收到会话、PCM、停止和文字。
3. 不显示“共几步”“完成全部才能使用”等压力文案。不可跳过由导航和能力门禁保证，界面只解释当前任务、用途、状态和下一步。
4. 双栏不是简单的白色内容区加深色插画区。浅色和深色分别使用完整的语义色体系，窗口、左栏、右栏、检查卡、按钮和原生控件必须属于同一外观。

### 开发

1. 使用独立的流程模型描述步骤、阶段和能力门禁，用版本化持久化保存完成状态和当前位置；视图只消费状态，不自行推断业务成功。
2. 欢迎、工具和控制方式选择页不启动完整运行时，进入权限阶段后才启动既有服务；连接页只准备用户选择的实体遥控器、Nearby 或网页 WSS。
3. 重新运行向导只重置向导自己的状态，不清除连接、按键映射、语音输出设备、Dock、启动或更新偏好，确保它可以作为普通用户的自助排障入口。
4. 截图入口直接实例化生产 `OnboardingView`，使用隔离 `UserDefaults` 和离屏 AppKit 窗口；不依赖屏幕录制、窗口是否可见或机器是否锁屏。
   完成页截图只向生产视图注入“当前运行时已就绪”的截图夹具，不改变普通启动的最终门禁，避免静态截图把恢复错误态误当成标准完成态。
5. 截图外观必须从 AppKit 窗口根部固定，再让 SwiftUI 环境继承；只修改某个子视图会出现左侧浅色、右侧深色或反向的分裂结果。
6. 输入工具指引截图夹具可以通过 `REMOTE_MIC_ONBOARDING_SCREENSHOT_GUIDE_STEP=0...3` 选择右栏四项状态，并按 `REMOTE_MIC_ONBOARDING_SCREENSHOT_VOICE_TOOL` 覆盖五个工具；Vokie 图片按外观自动选择，不切换用户真实输入法。

### 测试

1. 单元测试覆盖步骤顺序、前后导航、能力门禁、延迟运行时、退出续接、完成版本、重新运行、MiRemoteV/BlackHole 白名单和手动键盘文字拒绝，防止 UI 调整改变流程语义。
2. 静态 UI 验证必须为每种控制方式生成浅色、深色各 9 张真实实现截图并逐张查看；文件存在、尺寸正确或接触表正常都不足以证明页面没有裁切或黑白分栏。
3. 发布验证覆盖 Release 构建、签名、公证、staple、锁屏启动、PKG/ZIP 等价、公开资产摘要和 Sparkle 候选更新发现；预览版必须是普通用户可选择检测的公开 Pre-release。
4. 系统权限弹窗、真实 RC003、iPhone Nearby、手机 Safari 网页版、MiRemoteV 2ch、BlackHole 2ch、Typeless 和其他工具仍属于真实环境验收；自动化只能证明白名单策略，不能替代真实音频输出和文字写入来源判断。

## 影响与回归边界

共享蓝牙协议、HID 报告解析、音频格式、设备选择规则和设置页容器尺寸均未改变。HID 启动安全门增加了设备级 Location 范围：只改变部分 UserKeyMapping 失败时的监听对象，不改变按键 usage、动作或持久化。已完成用户启动时仍按原逻辑启动服务并根据偏好显示窗口；重新运行向导会暂时用向导替换同一主窗口内容。

2026-08-11 的升级恢复修复没有改变全局蓝牙与音频启动顺序，也不会在已连接、未收到实体按键或本页已经请求过恢复时重复重连。真实 Sparkle 升级首次启动和 RC003 仍需按测试手册验收。

2026-08-19 的识别聚合只改变 Onboarding 对既有生产状态的解释：不修改 HID 匹配、报告解析、共享蓝牙协议或音频格式。普通键盘与仅系统蓝牙列表显示连接仍不能通过；真实 Typeless Fn 点按和 RC001 / RC003 的 BLE/HID 异步时序仍需现场验收。

旧安装迁移只改变根视图选择，不修改蓝牙、HID、音频、权限、映射或用户配置。中途向导状态与主动重新运行状态优先，不会因存在更新记录而被自动完成。

## 自动化验证

- `swift test --filter OnboardingFlowTests`：2026-08-19 最新 26 项通过，覆盖两层控制方式选择、Typeless Fn 点按同步、BLE/HID 实体识别、连接恢复、MiRemoteV/BlackHole 白名单、普通音频输出拒绝、手动键盘文字阻塞、输入框重新聚焦、最终运行时重验和迁移边界。
- `swift test --filter SettingsPageRegressionTests`：7 项通过。
- `swift test --filter LocalizationTests`：5 项通过，中英文 key 和格式一致。
- `swift test`：2026-08-15 本轮 220 项、18 个 suite 全部通过，没有失败用例。
- `swift test`：2026-08-17 系统 Fn 截图与首选输入法准备接入后 230 项、20 个 suite 全部通过；`scripts/test.sh` 42 项项目自检通过。
- `swift test`：2026-08-17 两层控制方式接入后 233 项、20 个 suite 全部通过；覆盖分支权限、持久化、按键和语音来源接线，以及实体遥控器 9 页、iPhone/网页版 10 页截图契约。最终提交前重新执行并以最新结果为准。
- `swift test`：2026-08-18 语音测试输入框候选修复后 234 项、20 个 suite 全部通过；`scripts/test.sh` 42 项项目自检通过。
- `swift test --filter OnboardingFlowTests`：2026-08-18 手机按需音频门禁修复后 23 项通过；覆盖 iPhone/网页音频页和完成页、实体遥控器持续 Ready 基线、设备缺失失败和权限说明接线。
- `swift test`：同一修复后 235 项、20 个 suite 全部通过；`scripts/test.sh` 42 项项目自检和 `swift build` 通过。iPhone 与网页分支浅色/深色各 10 张生产视图截图均已逐张检查，无内部滚动、裁切或黑白分栏。
- `codex/v1-9-0-onboarding` 固定基线集成：`swift test --filter OnboardingFlowTests` 23 项、`swift test` 237 项/21 suites、`SKIP_SWIFT_PACKAGE_BUILD=1 ./scripts/test.sh` 42/42 通过；`arm64-apple-macosx14.0` 与 `x86_64-apple-macosx13.0` Release 构建通过。实体遥控器 18 张、iPhone 20 张、网页 20 张生产 Onboarding 截图已逐张检查，无裁切或黑白分栏。
- 2026-08-19 Typeless 与 BLE/HID 识别候选：`swift test` 312 项/31 suites、项目自检 42/42、Apple Silicon App 校验及 `x86_64-apple-macosx13.0` Release 构建通过；实体路径浅色/深色各 9 张生产页面无裁切或黑白分栏。隐藏截图夹具未模拟真实 HID 按键，新识别状态仍需 RC001 / RC003 真机查看。
- 2026-08-20 HID 首报告死锁候选：1.9.3 现场日志确认 157 次设备匹配均被延迟且没有报告或边沿；失败优先测试后改为非独占探测候选，只有包含已知普通按键的真实报告才提升设备，空闲报告不会抢占。Remote buttons 86 项、Onboarding 26 项、完整 Swift 314 项/31 suites、硬件事件回放 21 项、项目自检 42/42 与 Apple Silicon / Intel Release 构建通过；真实 IOHID 回调、双遥控器及电源键仍待真机验收。
- 2026-08-20 权限卡候选：定向源码回归测试先在旧实现产生 5 个 assertion issue，修复后通过；Onboarding 27 项、完整 Swift 313 项/31 suites、项目自检 42/42 通过。权限页浅色/深色生产视图均为 Retina `2040 × 1608`，对应 `1020 × 772` 内容区；三张卡、进入箭头、修复卡和底部导航无裁切、无内部滚动或黑白分栏。签名静态审计确认公开 `v1.9.3` SayAll.app 与旧安装 Remote Mic.app 的 Bundle ID、可执行文件、Team ID 和 designated requirement 一致；真实 TCC 升级和系统设置跳转仍需正式签名包现场验收。
- 2026-08-20 Issue #100 定向恢复候选：旧实现没有升级权限修复策略，定向测试先失败；新增纯策略和设置窗口初始页接线后通过。Onboarding 28 项、完整 Swift 314 项/31 suites、项目自检 42/42 通过；权限页浅色/深色 `800 × 650` 无裁切。公开 1.8.3 与 1.9.3 App 的正式代码身份逐项一致，公开 1.9.3 PKG 已包含旧 App 迁移；真实 TCC 与剩余安装失败仍需现场日志验收。
- 2026-08-20 HID 首报告死锁候选：1.9.3 现场日志确认 157 次设备匹配均被延迟且没有报告或边沿；失败优先测试后改为非独占探测候选，只有包含已知普通按键的真实报告才提升设备，空闲报告不会抢占；并增加独占错误与 Karabiner-Elements 指引分支。Remote buttons 88 项、Onboarding 28 项、完整 Swift 318 项/31 suites、硬件事件回放 21 项、项目自检 42/42 与 Apple Silicon / Intel Release 构建通过；真实 IOHID 回调、双遥控器、第三方 HID 工具及电源键仍待真机验收。
- 同次 800×650 设置页检查中，固定主线基线的“按键映射 / Buttons”页顶部标题与启用开关文案发生严重窄列换行，中英文、浅深色四种组合均复现；Onboarding 七提交未修改该页面或设置容器。本集成不越界修复，但 1.9.0 候选必须在后续组合分支修复并重新执行全部设置入口门禁。
- 私有硬件模拟：16 项通过，覆盖 RC001/RC003 语音、12 个原始按键、36 个手势、连发、异常报告、重连和双设备隔离。
- `swift build -c release`：通过。
- `scripts/build-app.sh`：通过；`codesign --verify --deep --strict` 通过。
- 测试 App：`dist/SayAll.app`。
- 实现截图：已完成。无需屏幕解锁，直接实例化生产 `OnboardingView`，通过离屏 AppKit 窗口缓存生成实体遥控器浅色/深色各 9 张、iPhone 和网页版浅色/深色各 10 张，共 58 张真实实现截图；逐页确认两层选择页、连接分支、底部导航和实时检查区域无裁切，未使用设计稿替代实现证据。

- 2026-08-17 系统 Fn 第 3 项复验：浅色、深色正常状态及浅色冲突状态均使用生产视图生成；原始系统设置截图、实时状态、冲突按钮和底部导航同时完整可见，无内部滚动或裁切。
- 2026-08-18 语音测试输入框复验：实体遥控器路径浅色/深色生产视图均使用 15pt 占位符并与正文起点对齐；页面无内部滚动或裁切。离屏截图不能证明真实 first responder 或第三方输入法文字提交。
- 深色模式右侧改为深蓝语义画布和自适应检查卡，与左侧同属深色体系；浅色继续使用浅蓝画布。两种外观均不存在黑白分栏。
- 连接页生产 `SettingsView` 另以窗口合成方式检查浅色和深色：完整显示“小米蓝牙遥控器 2 / 2 Pro”，连接、电量和供电信息不截断，连接页没有重复名称或状态。
- App 内保留隐藏截图入口：设置 `REMOTE_MIC_ONBOARDING_SCREENSHOT_DIR` 后离屏输出全部页面，可用 `REMOTE_MIC_ONBOARDING_SCREENSHOT_APPEARANCE=light|dark|system` 指定外观；正常启动路径不显示入口。
- 本机 Skill：`~/.codex/skills/remote-mic-onboarding-screenshots/`，默认一次生成并校验浅色和深色两套截图。

## 已知限制

自动化无法证明系统权限弹窗、真实 RC003、iPhone Nearby、手机 Safari 网页版、MiRemoteV 2ch、BlackHole 2ch、其他回环设备、Typeless、macOS 14/15 差异、文字上屏链路或来源判断在用户机器上可用。完成页只有在运行时检测通过后才可到达，但正式验收仍需执行 `Testing/FirstRunOnboarding.md`。

## 最近一次 Onboarding 修改的通用复盘

以下经验适用于后续页面、门禁、截图和本地包修改：

1. **右栏步骤不能默认选中。** 四个步骤初始都应为空，用户必须逐项点击后才能满足继续门禁。离屏截图夹具也要支持空选择状态，不能用默认高亮掩盖流程错误。
2. **门禁失败必须给出可行动提示。** 继续按钮因右栏步骤未完成而不可用时，应提示用户查看右栏；提示只描述当前缺少的动作，不暴露测试、CI 或内部验收术语。
3. **Secure Input 只使用公开布尔 API。** 仅在实体遥控器普通按键等待场景提供“系统安全输入可能影响按键”的诊断和重新检测入口；不得读取 PID、前台进程、IORegistry 或第三方私有状态，也不能把该信号直接当作最终失败原因。
4. **删除文案不能误删能力。** 连接页移除不合适的说明时，必须保留连接状态、音频设备选择、刷新、重试和真实能力门禁，并逐个点击受影响控件确认仍可用。
5. **截图证据和现场验收分开记录。** 生产视图离屏截图只能证明布局、裁切、颜色、文案和静态状态；权限、真实遥控器、音频链路、第三方工具运行状态及最终文字上屏必须单独验收。
6. **交付给用户的是产品 App 包。** SwiftPM 产物中的 `RemoteMic` 只是可执行文件；本地测试交付应使用 `SayAll.app`，并检查资源、签名、启动和实际 Bundle 结构。
