# 苹果遥控器通用硬件接口与 Type-C/Lightning 实机测试手册

## 适用范围

- 日期：2026-09-12；2026-12-17 补充触摸总开关、物理键抑制和慢速滚动回归步骤（新参数待 A2540/A2854 实机复验）。
- 目标硬件：苹果遥控器 Lightning（硬件代号 A2540）与苹果遥控器 Type-C（硬件代号 A2854）。面向用户的界面只显示连接器名称，不显示硬件代号；其他代际不在本手册兼容范围内。
- 当前状态：已实现 A2540/A2854 候选适配器、通用生命周期接线、设备档案、Siri 键即时会话、候选触摸输出，以及由安装包管理的系统 PacketLogger/HCI → Opus → PCM → `MiRemoteV 2ch` 音频桥接。A2540 当前仍为 `awaitingRealHardware`，完成本手册实机矩阵前不得标记为正式兼容。
- 目标：验证候选实现的按键边沿、触摸、断连恢复和现有稳定设备回归。通过本手册前不得对外声明 Apple Remote 已正式受支持。
- 跨型号与跨平台的基础功能、事件生命周期和发布门禁见 [`Testing/HardwareCompatibilityContract.md`](HardwareCompatibilityContract.md)；本手册只增加 A2854 专属能力与实机步骤，不重新定义通用行为。
- 通用语音完整性门槛见 [`Testing/HardwareVoiceAudioContract.md`](HardwareVoiceAudioContract.md)；本手册不得降低“首字尽快、尾字完整、正常路径不 flush”的要求。

## 本地测试包

| 项目 | 值 |
| --- | --- |
| App | `/path/to/user-home/.codex/worktrees/2f42/open-voice-bridge/dist/SayAll.app` |
| 构建时间 | 2026-09-05 19:39（CST） |
| 配置 | Release，Apple Silicon `arm64`，最低 macOS 14.0 |
| 版本 | 1.9.19（172） |
| Bundle ID | `com.hd838a.RemoteMic` |
| 源码基线 | `9e019112fc88` 加当前未提交的 Apple Remote 候选改动 |
| 主程序 SHA-256 | `9647acacaaf29c39d3aeda0bc605b93b6a67a5eac05660173bd007027f84633e` |
| Apple Remote HCI helper SHA-256 | `3aa9e9080242aa605117c56f0be7d0bb554a8af67c0972a9b5af8a47be7a423d` |
| Apple Remote audio helper SHA-256 | `870e36ddea1e196511dd6a96e04efe877c0de57ccea7e1e24902b809e2501eef` |
| 包内 libopus SHA-256 | `964086a9a2b0446b68b342c4cc66accd80b22c19602bede8aae9f75782bedd00`（`arm64`，最低 macOS 14.0） |
| 包体积 | 约 `15 MB` |
| 签名 | Developer ID Application `L3QHLDRPAY`；`codesign --verify --deep --strict` 已通过 |
| 安装器签名 | 本次交付只重建了 App/ZIP；`dist/*.pkg` 未随本次交付重建 |
| 公证/Gatekeeper | Apple 公证已接受；staple、`stapler validate`、`spctl --assess --type execute` 和 `codesign --deep --strict` 均通过 |
| 可分发 ZIP | `/path/to/user-home/.codex/worktrees/2f42/open-voice-bridge/dist/SayAll-apple-remote-alignment-stapled-20260905-1944.zip`，SHA-256 `1d3d3975356513593e1b167d42f36ba5defd0ba5ac17891eab08f0b4162d7125` |

此包只用于本机候选功能测试，不可作为正式发布包分发。Developer ID、Hardened Runtime、公证、staple 和解压后 Gatekeeper 校验已经通过，但这些产物检查不能证明私有 `MultitouchSupport` 的真实回调在目标系统上可用，仍需 A2854 实机验证。

## 本次 `.app` 测试与首次授权

用户不需要安装 PacketLogger、Bluetooth Logging Profile、Homebrew、额外硬件或 Apple Developer 账号。正式安装包应负责安装无线麦SayAll.app、音频 helper、内置 `libopus` 和 root HCI helper；PacketLogger 只作为系统私有 XPC 服务名存在，最终用户不需要下载或打开它。本次交付的 `.app` 只用于已有组件的本机测试。

1. 解压本次 ZIP，或直接双击 `dist/SayAll.app`；也可以先复制到 `/Applications` 再打开。
2. 本次 `.app` 不负责把特权 HCI helper 和 `MiRemoteV 2ch` 写入全新系统。当前测试机已存在并运行这两个组件；全新机器必须使用包含它们的正式安装包后再做 Siri Remote 语音验收。
3. 启动无线麦SayAll.app；如果测试机尚未完成 HCI helper 授权，按系统提示输入管理员密码。

4. 在 SayAll 的“权限”页按提示授予蓝牙、输入监控和辅助功能权限。完成后完全退出并重新打开 App。

5. 连接 A2854，进入 Apple Remote 音频测试；App 会显示 `preparing_hci → authorizing → ready`，不要求用户操作 PacketLogger。
<!-- HCI 配置、授权项和 bluetoothd 恢复均由安装包 helper 管理，用户不需要手工执行命令。 -->

卸载使用 `dist/Uninstall SayAll.pkg`。卸载前后应确认 HCI plist 与 `com.apple.PacketLogger.HCI` right 恢复到安装前状态；如果安装前不存在配置，恢复动作应把 helper 创建的空 plist 移入 macOS Trash，而不是永久删除。

失败判定：缺少 PacketLogger 时日志应为 `unavailable:packetlogger_missing`；跟踪项未完整开启时应为 `unavailable:hci_voice_tracing_disabled`。两种情况都不得自动改用 Mac 麦克风。

上面的 `packetlogger_missing` 仅保留作旧构建日志兼容说明；当前安装包不要求用户安装 PacketLogger。新构建统一使用 `hci_voice_tracing_disabled` 或授权失败码，并且不会回退到 Mac 内置麦克风。

2026-09-05 已在本机确认 `/Applications/PacketLogger.app` 不存在，并运行无 PacketLogger 探针：系统 PacketLogger XPC 可建立连接并收到 HCI 记录，10 秒内 `frames=0 samples=0`，结束后 HCI 配置由 helper 恢复；该结果只证明不依赖 PacketLogger.app 安装包，不证明真实 A2854 音频已通过。随后最新构建已在真实已配对 A2854 上进入 `packet_stream phase=ready result=authorized`，但尚未产生真实 PCM 或语音输入工具转写。

## 最快测试流程（约 15 分钟）

### 1. 配对遥控器

1. 确认遥控器为苹果遥控器 Lightning 或苹果遥控器 Type-C，并在测试记录中注明连接器版本。
2. 打开“系统设置 → 蓝牙”。让遥控器靠近 Mac，同时按住“返回”和“音量加”约 5 秒，等待它出现在蓝牙设备列表并完成连接。
3. 如果遥控器已经配对但没有响应，先按任意键唤醒；仍无响应时断开后重新连接。

预期结果：系统蓝牙列表显示遥控器已连接。失败判定：系统本身无法发现或连接设备，此时先不要继续判断 App 功能。

### 2. 启动本地 App 并授权

1. 直接双击 `dist/SayAll.app`，也可以先复制到 `/Applications` 再打开。App 是菜单栏应用，启动后主要入口在菜单栏，不一定显示 Dock 图标。
2. 如果系统阻止打开，前往“系统设置 → 隐私与安全性”确认打开；本包已公证，不应出现“未公证”拒绝。
3. 在无线麦设置的“权限”页面依次开启蓝牙、输入监控和辅助功能。macOS 要求时，完全退出 App 后重新打开。
4. 打开“自定义按键”，开启“启用自定义按键功能”。

预期结果：连接状态显示苹果遥控器已连接，设备选择区分别显示“苹果遥控器 Type-C”或“苹果遥控器 Lightning”，不出现 A2854/A2540。两款遥控器使用同一张产品图片、比例和锚点。失败判定：授权并重启后仍只显示正在查找、名称含硬件代号、两版本布局不一致，或者按键会操作系统但 App 没有任何响应。

### 3. 快速验证实体键

依次各按 3 次：上、下、左、右、中心、返回、TV、音量加、音量减、播放/暂停、静音、电源。

预期结果：

- 全部 12 个可配置实体键执行当前 A2854 档案为它们配置的动作，每次物理操作只执行一次。
- 播放/暂停、静音、电源和音量键配置为非原生动作时，只执行配置动作，不得同时改变系统媒体、音量或电源状态。
- 在按键页面观察时，Siri、中心、播放/暂停、静音、电源及其他实体键按下期间，对应卡片显示橙黄色活动描边，松开后恢复。

失败判定：一次按键执行两次、松开后仍持续执行、方向键同时带出鼠标动作、自定义动作与系统原生动作同时发生，或任一控制项按下后没有活动描边。

### RC001/RC003 功能对齐矩阵

| 能力 | Siri Remote 当前状态 | 验收要求 |
| --- | --- | --- |
| 设备独立配置 | 已接入独立 profile、映射和统计 | 多遥控器配置不串用，重连后保持 |
| 单击、双击、长按 | 已复用通用手势识别器 | 时序与 RC001/RC003 一致；配置次级手势后单击不连发 |
| 按住连发 | 候选实现已对齐：350 ms 后开始；返回 50 ms，方向/音量 100 ms | 返回键连续删除，方向连续导航，音量连续变化；松键立即停止 |
| 快速连按选项 | 尚未按 RC001/RC003 的 600 ms 稳定释放门禁逐项真机确认 | 开关关闭/开启的行为应与设备档案一致，不能误吞真实快速点击 |
| 键位方案与编辑捕获 | 已接入公开映射与私有键位方案入口 | 编辑页只选键不执行；离开编辑步骤后立即恢复动作 |
| App 切换器完整生命周期 | 已对齐 RC001/RC003：Command 持续按下、TV 继续 Tab、左右 Cmd+导航、中心确认、返回取消、超时/断连清理 | 自动化已覆盖合成键生命周期；仍需 A2854 真机确认系统 App 切换器视觉与前台切换稳定 |
| 断连、权限和配置取消 | 已有设备级取消，连发计时器随之清理 | 不留下按住、重复、Fn、触摸或旧 generation 状态 |
| 语音键生命周期 | 已接入即时按下/释放、遥控器麦克风和无损尾包排空 | 首字快、尾字全、快速再次按下不丢开头 |
| 语音期间触摸屏蔽 | 候选实现已增加 | 从 Siri 按下到尾音排空完成无移动、滚动、点击；新接触随后恢复 |
| 电池/充电状态 | 候选公开读取；系统未提供电量且充电状态也未知时隐藏整个电池区域 | 有真实电量或明确充电/外接供电时才显示；不得显示空电池图标或“—”冒充状态 |
| 物理键能力差异 | 播放/暂停、静音和电源均进入独立 A2854 档案映射；A2854 没有 RC 的 Home/Menu 同构按键 | 自定义映射启用时原生系统副作用被抑制；UI 不展示不存在的 Home/Menu |

快速连按和电池状态仍是后续对齐项；App 切换器生命周期已在本次修复中补齐，但真机视觉验收仍未完成。

### 页面与 App 切换器回归（本次修复）

1. 在连接页分别选择 RC003 与 A2854：两者缩略图必须使用同一外框尺寸，设备切换不能改变右侧面板几何。
2. 在按键页向下滚动到编辑器或页脚，再从 A2854 切换到 RC003（以及反向切换）：新设备页面必须从顶部开始，不得停留在旧页面的下半页。
3. 将 A2854 的 TV 键设为 `Command-Tab`，按 TV 后保持 Command-Tab 界面打开；按左右键只移动选择，不得直接触发普通方向动作；按中心确认，按返回取消。
4. 在未确认或断连场景等待超时：Command 必须释放，日志必须出现 `APPLE REMOTE APP SWITCHER phase=ended`，不得留下卡住的修饰键。

失败判定：连接页仍显示另一型号图片、切换设备后保留旧滚动位置、左右键导致普通动作或选中错误 App、松开/断连后 Command 仍保持按下，或 TV 释放额外产生一次普通动作。

### 4. 快速验证 Siri 语音键与遥控器麦克风

1. 确认首次管理员授权已经完成；不需要安装或打开 PacketLogger。
2. 在 SayAll 音频设置中确认输出设备为 `MiRemoteV 2ch`，并在语音输入工具中把输入设备选择为同一个 `MiRemoteV 2ch`。
3. 如果语音键模式选择左 Command 或右 Command，先在目标输入法中配置同一侧 Command；分别验证一次左侧和右侧，目标输入法必须能区分物理侧别。日志中的 `result=event_submitted target_response=unknown` 只表示系统事件已提交，不代表输入法已经响应。
4. 连续做 10 次很快的“按下后立即松开”。
5. 再做 3 次正常按住 2 至 5 秒后松开，说一小段可识别的话。
6. 最后按住 Siri 键时关闭遥控器连接或退出 App，再重新连接并做一次正常按住。
7. 每次语音按住期间分别移动手指、轻触和转动触摸盘；松键后继续保持当前接触，再抬手并开始一次新触摸。

预期结果：按下立即开始会话，松开后等待尾音自然排空再完成；helper 报告 `capturing`，日志出现遥控器麦克风首批 PCM，并且 `MiRemoteV 2ch` 电平随遥控器说话变化；语音输入工具最终收到遥控器声音。若 HCI/PacketLogger 尚未就绪，输入法仍保持唤醒，日志出现 `audio_capture_not_ready` 和有限重试，随后在就绪后开始捕获；不得在同一按键按住期间立即合成 Fn up。极速短按不丢失，断连或退出后 Fn/语音状态不会卡住，重连后的第一次操作即可成功。语音活动及尾音排空阶段不产生触摸移动、滚动或点击；语音期间已经开始的接触不会在恢复瞬间补发点击，抬手后的下一次新触摸正常工作。

失败判定：需要等到“长按阈值”才开始、尾音排空后仍在录音、日志只有 `audio_source=mac_microphone`、没有 `capturing`/PCM、`MiRemoteV 2ch` 电平始终为零、首次会话失败但第二次才成功、Siri 键触发聚焦输入框等附加动作，或语音期间触摸仍移动指针/滚动/点击。

系统 HCI 语音跟踪不可用时的明确结果：App 必须记录 `APPLE REMOTE AUDIO status=unavailable:hci_voice_tracing_disabled` 或对应授权失败原因，语音会话可以按生命周期开始/结束，但不得回退到 Mac 麦克风，也不得把“收到 Siri 键”当作音频成功。

### 5. 快速验证触摸

1. 在 Safari 长页面和 Finder 列表中分别测试触摸移动、轻触点击和外圈顺/逆时针转动。
2. 测试慢速、正常和快速一圈，观察滚动方向、步幅和是否突跳；在相同方向、相近半径和相近总旋转角度下，快速旋转的页面滚动速度必须明显高于慢速旋转。
3. 按住方向环或中心实体键时移动手指，确认不会同时移动鼠标或点击。
4. 从外圈向中心做 10 次直线滑动，再沿外圈做 10 次圆周滑动；每次滑动期间故意加入轻微抖动。
5. 观察围绕原生鼠标的主题色光环；移动与滚动反馈应使用同一基础大小和同一速度缩放曲线。滚动时右侧缺口显示页面向上/向下箭头，数量随速度在 1～3 个之间变化。把鼠标移到屏幕四角、Dock 区域和菜单栏附近后重复移动与滚动，确认光环仍然可见。
6. 按 TV 键打开 Cmd+Tab App 切换器，不按方向键，分别缓慢和快速顺时针转圈，再逆时针转圈；最后分别用确定键确认、返回键取消，并等待超时自动退出。
6. 把鼠标停在 Safari 链接、Finder 按钮、标准 SwiftUI/AppKit 按钮和 Electron 按钮上；停止移动后等待约 0.3 秒，再在指示器延长显示的 1.2 秒内按中心 OK。

7. 在 Cmd+Tab 界面保持触摸面静止后轻点一次，不按实体确定键；再重复一次旋转后轻点确认，并分别测试返回、超时和断连。
8. 打开按键页，依次点击任意非语音键，确认动作编辑器打开后分类胶囊行始终包含「触摸」，且已配置鼠标移动动作的按键仍可编辑动作；确认「触摸」分类存在时不再显示「鼠标」动作分类。选择「触摸」分类，检查“启用触摸功能”“反转滚动箭头方向”和“显示鼠标反馈”开关。“启用触摸功能”默认开启；关闭后触摸移动、轻触、外圈滚动和 Cmd+Tab 圆周导航不再移动鼠标、滚动或点击，实体按键、手机触控板和鼠标动作保持正常，下方两个视觉开关保留状态并置灰；重新开启后恢复触摸。关闭“显示鼠标反馈”后重复触摸移动、轻触、外圈滚动和 Cmd+Tab 圆周导航：屏幕不再出现光标光环或滚动箭头，但指针、点击、滚动和切换器操作保持正常。在反馈正显示时关闭开关，确认反馈立即消失；重新开启后恢复显示；退出并重启 App，确认各开关状态保留。按住方向环或中心实体键时重复快速按压，确认不会因排队触摸帧产生指针移动、点击或残留鼠标反馈。

预期结果：指针移动稳定且相较旧包明显更快、轻触只点击一次、外圈可以连续滚动且步幅足够；低速滚动可精确控制，正常到快速旋转时页面速度单调增加且不突跳。外圈向中心的径向轨迹锁定为鼠标移动，累计圆周轨迹达到阈值后锁定为滚动，同一次接触不会在两种模式之间切换。移动和滚动反馈围绕原生鼠标且不覆盖点击热点；两种反馈大小一致，并按相同速率随速度放大或缩小；滚动缺口箭头清晰表示页面上下方向，数量随速度从 1 到 3 单调增加。“显示鼠标反馈”关闭时只隐藏屏幕反馈，不改变指针、点击、滚动或 Cmd+Tab 圆周导航，并在重启后保持关闭。鼠标停在公开 Accessibility API 报告自身或最多四层父元素支持 `AXPress` 的目标上时，指示器延长显示，延长期内一次 OK 只触发一次该元素；滚动、触摸点击、超时、断连或 App 停止都会取消待点击目标。Cmd+Tab 显示期间不移动鼠标、不触发普通点击或垂直滚动；顺时针转圈稳定选择右侧/下一项，逆时针选择左侧/上一项；在圆周模式静止轻点应确认当前 App，不发送鼠标点击；退出切换器后下一次触摸恢复普通指针与滚动。触摸结束后不漂移。每轮日志必须具有唯一 `operation_id`，并在确认后的 0/150/500/1000 ms 记录 `phase=visibility_probe`；最终必须且只能出现一个 `phase=terminal`，其中 `visible_target_confirmed` 才能证明目标 App 同时为前台且存在屏幕上的普通窗口。`success=true`、`command_release=true` 或前台 Bundle ID 变化均不得单独判定为用户可见成功。

AppSwitcher 连续使用专项：连续执行至少 10 轮 TV → 圆周顺/逆时针 → 触摸轻点确认，再各执行 5 轮 TV → 实体左右 → 实体确定确认。微信需分别处于未运行、后台有窗口、已隐藏或后台无普通窗口三种可建立的公开状态。每轮检查 `operation_id` 不串轮，聚合计数与实际操作一致，`is_active_after=false`，Command 释放成功，并依据终态判断用户是否应看到目标窗口。任何一轮只有事件提交、没有唯一终态，或终态为 `frontmost_changed_no_visible_window` / `frontmost_unchanged` / `diagnostic_unknown`，均判为失败并保留该 ID 的完整日志。

失败判定：完全没有触摸回调、指示器未出现或覆盖鼠标、两种标识大小/缩放速率不同、滚动箭头不可辨识、点击非语音键后胶囊行缺少「触摸」、关闭“启用触摸功能”后仍出现苹果遥控器触摸移动/滚动/点击或影响实体按键/手机触控板/鼠标动作、关闭“显示鼠标反馈”后仍出现光环或箭头、关闭反馈同时导致指针/点击/滚动失效、开关状态重启后丢失、可点击元素上的延长窗口未出现、OK 重复执行或执行旧目标、App 退出、点击重复、径向滑动触发滚动、圆周滑动移动鼠标、同一次接触反复切换模式、滚动方向相反、快速旋转没有比慢速更快、滚动速度不单调或快速滚动失控、移动或滚动仍明显迟缓、Cmd+Tab 期间触摸导致鼠标移动/轻点确认/页面滚动、转圈方向错误、退出后仍停留在圆周导航模式，或实体按压附带鼠标动作。

### 5.1 Magic Mouse 共存回归

1. 同时连接一只 Magic Mouse 和一只 A2540/A2854，记录启动 App 前的移动与滚动体感。
2. 启动 App，分别操作 Magic Mouse 与 Siri Remote 触摸面；退出并再次启动 App，重复三次。
3. 检查日志只记录稳定遥控器型号，不记录普通鼠标身份。

预期结果：无线麦运行、退出与重启都不得改变 Magic Mouse 的指针或滚动速度；Siri Remote 触摸仍正常。失败判定：App 运行时普通鼠标变慢、卡顿、滚动改变，或触摸桥绑定 Product ID `0x0269`。

### 6. 重连与反馈

1. 断开并重连遥控器两次；每次重连后立即测试方向键和 Siri 键。
2. 记录发生问题的本地时间，然后查看 `~/Library/Logs/RemoteMic/runtime.log` 中同一时间附近、以 `APPLE REMOTE` 开头的完整事件链。
3. 反馈时请附 macOS 版本、A2854 型号确认、复现时间、操作步骤、实际/预期结果和相关日志。不要附输入内容、窗口标题、蓝牙地址、序列号或其他个人信息。

预期结果：无需重启 App，重连后的第一枚按键和第一次语音会话即可工作。多只 Apple Remote 同时连接时，每只设备都能直接触摸，不需要先按实体键；新增或断开设备会刷新触摸源，已有活动 contact 明确取消，剩余设备随后可继续触摸。

## 真实音频链路与接口边界

真实音频路径为：遥控器内置麦克风 → 系统 PacketLogger XPC/HCI 捕获 → A2854 语音通知重组 → Opus 解码 → PCM → `MiRemoteV 2ch` → 语音输入工具。PacketLogger 服务由系统提供并由安装包 helper 管理，用户不需要单独安装；没有系统 HCI 语音跟踪能力时只能验证失败可观测性，不能完成真机音频验收。

### Siri 键释放后的电平尾部回归

每次语音会话都要记录按下、松开和释放后的完整链路。重点查看以下字段：

```text
APPLE REMOTE AUDIO packet_stream phase=capture_stopped ... generation=<n>
APPLE REMOTE AUDIO capture_stop phase=completed result=tail_settled completion=normal ...
APPLE REMOTE AUDIO playback_stop phase=completed result=drained ...
    pending_before_buffers=<n> pending_before_samples=<n>
    pending_after_buffers=0 pending_after_samples=0
    played_buffers=<n> played_samples=<n>
    interrupted_buffers=<n> interrupted_samples=<n>
```

预期：松开后先进入 closing，同一 generation 的在途尾包继续计入 `closing_samples`；随后输出自然排空，`pending_after_buffers=0`、`pending_after_samples=0` 且 `interrupted_samples=0`。失败判定：正常释放出现 `completion=forced`、`stale_generation`、`interrupted_samples > 0`，或 `playback_stop` 缺失、释放后 pending 仍大于 0。

### 4.1 快速再次按下（连续无损边界）

1. 说出第一句话，松开 Siri/语音键；在日志出现 `playback_stop phase=waiting_for_capture_tail` 后，
   立即再次按住并说出第二句话。
2. 重复 5 次，分别让第二次按下发生在：helper stop 尚未确认、已确认但尾包静默窗口内、以及
   `MiRemoteV 2ch` 仍在排空时。

预期结果：日志出现 `APPLE REMOTE VOICE phase=resumed result=continued_session reason=rapid_repress`；
第二句话的首字完整；整个连续会话只在第二次松开后结束。失败判定：出现
`deferred reason=previous_session_draining`、第二段首字缺失、旧 generation 的第二段 PCM 被记录为
`stale_generation`，或 Fn 在两段之间释放。

如果音频链路在 `preparing_hci` 阶段失败，先收集以下成对日志：

```text
APPLE REMOTE HCI XPC phase=connecting client_identifier_matches=<bool> client_team_matches=<bool> client_signature_adhoc=<bool>
APPLE REMOTE HCI XPC phase=failed result=remote_proxy_error error_domain=<domain> error_code=<code>
APPLE_REMOTE_HCI_SERVICE connection_rejected reason=<reason>
```

其中 `team_matches=false` 或 `client_signature_adhoc=true` 表示本地构建没有使用目标 Developer ID，
不应把它误判为 PacketLogger 或蓝牙故障。

带 Siri Remote 语音能力的 Release `.app` 必须使用 Team ID `L3QHLDRPAY` 的 Developer ID Application
签名。`scripts/build-app.sh` 默认拒绝私有 Siri Remote 包的 ad-hoc 构建，`scripts/verify-app.sh` 也会拒绝
ad-hoc 或其他 Team ID 的 Siri Remote App；这是因为已安装的特权 HCI Helper 会按签名身份拒绝该客户端。
ad-hoc 包可以用于不启动 HCI 语音链路的 UI/编译检查，但不能作为语音真机测试包。

连续执行 10 次短按（每次说一个短词）和 5 次持续 5 秒的语音，分别检查：

1. 每次都出现唯一的 `capture_stopped`、`playback_stop` 和语音结束事件。
2. 不出现下一次会话继承上一代 PCM 的情况。
3. 松键后的有效尾包计入原会话的 `closing_samples`；正常结束不得主动丢弃这些样本。

通用接口只负责把设备报告标准化为以下事实：

1. 设备实例、稳定控制项 ID、基于系统 uptime 的时间戳和单调递增的进程内序号；
2. 即时 `began`、`ended` 和带原因的 `cancelled`；
3. 重复按下、无匹配释放和配置切换后迟到释放的稳定忽略原因；
4. 设备级断连取消与多设备隔离；
5. 触摸点和设备专用触摸调优值。

普通按键的双击、长按和动作执行仍由现有宿主组件负责。Siri 键不进入普通手势识别器：按下立即合成当前语音键 down 并开始遥控器麦克风会话，释放或取消立即释放对应 owner；没有 Apple Remote 音频时不得回退到 Mac 麦克风。

当前实体键边界：方向、中心、返回、TV、音量、播放/暂停、静音和电源均复用现有 `RemoteButton` 档案映射；Siri 键保持固定即时语音生命周期。自定义映射启用时，宿主必须抑制同一物理边沿对应的原生键盘或系统媒体事件，不能让配置动作与系统原生动作同时发生。

## A2854 触摸实验初值

以下参数来自 `luobosibing2/codex-siri-remote` 的部分 A2854 实机调优，只作为第一轮实验起点：

| 参数 | 初值 |
| --- | ---: |
| 外圈最小归一化半径 | `0.38` |
| 圆周滚动启动阈值 | `0.28` |
| 每弧度滚动像素 | `48` |
| 滚动平滑系数 | `0.45` |
| 最小加速度倍率 | `1.0` |
| 最大加速度倍率 | `2.6` |
| 初始滚动反向 | `false` |
| 滚动箭头视觉方向 | 默认与页面右侧滚动指示器一致；可设置为相反，不改变实际滚动 |
| 鼠标反馈可见性 | 默认显示；可关闭屏幕上的光标光环和滚动箭头，不改变指针、点击或滚动 |
| 中心轻触确认最大归一化半径 | `0.28` |
| 可点击目标确认窗口 | `2 秒` |

参数存在于 `RemoteHardwareTouchTuning.appleSiriRemoteA2854Experimental`。正式默认值必须以 SayAll 的签名构建、目标 macOS 范围和真实 A2854 测试结果为准。

## 测试前准备

1. 使用包含 Apple Remote 内置适配器的候选构建；记录 App 版本、Build、源码 revision 和签名类型。
2. 准备一只确认型号为 A2854 的 Siri Remote；如果测试多设备隔离，再准备第二只遥控器或一只稳定 RC001/RC003。
3. 覆盖至少一台 macOS 14 Apple Silicon Mac 和一台当前支持的 macOS 26 Apple Silicon Mac。
4. 授予蓝牙、输入监控和辅助功能权限。触摸实现若使用私有 `MultitouchSupport`，必须分别测试本地开发签名和 Developer ID + Hardened Runtime + 公证产物。
5. 准备 Safari 长页面、Finder 列表、一个 Electron 输入应用和无线麦SayAll.app 设置页。
6. 保存测试起始时间。运行日志不得记录遥控器名称、蓝牙地址、序列号、设备 UUID、窗口标题或输入内容。

## 实机覆盖矩阵

| 维度 | 必测组合 | 通过标准 |
| --- | --- | --- |
| 系统 | macOS 14、macOS 26 | 配对、按键和触摸结果一致；差异有明确降级 |
| 构建 | 本地签名、Developer ID + Hardened Runtime、公证安装包 | 触摸回调不导致进程退出，权限可恢复 |
| 设备状态 | 首次配对、已配对启动、睡眠唤醒、断连重连 | 不重启 App 即可恢复，未留下按住状态 |
| 前台应用 | Safari、Finder、Electron、SayAll | 点击和滚动落在预期前台窗口 |
| 显示环境 | 单显示器、双显示器、全屏、Split View | 指针、点击和滚动不落到错误窗口 |
| 设备组合 | 仅 Lightning、仅 Type-C、苹果遥控器 + Magic Mouse、苹果遥控器 + RC001/RC003、两只同版本设备（条件允许时） | 同名控制项按设备实例隔离；普通鼠标性能不变 |
| 权限 | 完整授权、撤销输入监控、撤销辅助功能、恢复授权 | 明确失败和恢复，不崩溃、不误执行 |

### 安装、授权与恢复矩阵

| 场景 | 操作 | 通过标准 |
|---|---|---|
| 首次安装 | 安装 `Install SayAll.pkg`，启动 App，首次进入 Apple Remote 音频 | Siri Remote 组件默认不选；用户主动选中后安装；仅出现一次标准管理员认证，不要求 PacketLogger 或 Apple 账号 |
| 已安装升级 | 在 receipt、HCI Helper 或 LaunchDaemon 已存在时打开新 `Install SayAll.pkg` | Siri Remote 可选组件自动勾选，用户仍可手动取消；`installer -showChoicesXML` 的 `choiceIsSelected=1` |
| Sparkle 更新旧 helper | 已启用且已完成 Onboarding，旧 helper 环境下经真实 Sparkle 更新后首次启动 | 静默复核后只请求一次管理员安装授权；允许后 helper 升级并恢复语音，取消后保留等待状态且重启不自动重复弹窗 |
| 已授权重启 | 退出并再次启动 App，重新开始一次音频会话 | 不重复弹管理员认证；PacketLogger 状态按 `preparing_hci → connecting → ready` 恢复 |
| 等待状态静默复核 | 已启用且 `siriRemoteNeedsUserAction=true`，helper 已更新到当前版本后完全重启 App | 不弹系统窗口；日志出现 `SIRI REMOTE ACTIVATION phase=revalidate`、`packet_stream phase=ready` 与 `phase=recovered result=cleared source=ready`；卡片恢复可用，无需点击启用 |
| 静默复核期间用户操作 | 静默复核进行中点击“重试”或按 Siri 键 | 先记录 `SIRI REMOTE ACTIVATION phase=deferred result=waiting_for_revalidation`；复核未通过后继续出现 `phase=requested source=...`，用户操作不丢失 |
| 等待状态语音键恢复 | Onboarding 完成后，已启用且音频未就绪时按 Siri 键 | 日志出现 `APPLE REMOTE VOICE phase=recovering` 与 `SIRI REMOTE ACTIVATION phase=requested source=voice_key`；助手可用时首按采集成功，缺授权时只请求一次系统授权 |
| 语音采集等待期间就绪 | 语音键仍按住时，状态在固定重试间隔内或预算耗尽后变为 `ready` | 立即采集并记录 `retry_succeeded ... reason=audio_status_ready`；不等待下一次固定重试；已松键时不得再启动采集 |
| App 崩溃/强杀 | 在授权后强制结束 App，再重新启动 | helper 清理租约；全局 right 恢复；重启后第一次会话即可成功 |
| helper 重启 | 重启 `AppleRemoteHCIService`，保持 App 不退出 | App 报告不可用并可重新准备；不遗留旧 HCI 配置或授权项 |
| 安装升级 | 用新 PKG 覆盖旧版本 | 旧配置保留；授权项不会扩大到其他 Bundle ID；新版本可重新建立租约 |
| 卸载 | 运行 `Uninstall SayAll.pkg` | App、helper、driver 移除；HCI plist/right 恢复安装前状态；创建的空 plist 只移入 Trash |

等待状态复核与语音键恢复的详细步骤和日志见 [Siri Remote 组件安装模块](SiriRemoteComponentInstall.md) 用例 7、8、9，以及 [Apple Remote helper 升级验收](AppleRemoteHelperUpgrade.html)。Onboarding 未完成时仍只使用页面显式恢复入口。

## 用例一：识别与配对

1. 分别在系统蓝牙中配对 A2540 与 A2854 并启动候选 App。
2. 检查适配器只接受批准的 Apple Vendor/Product/usage 组合。
3. 连接其他 Apple 蓝牙设备，确认不会被当作遥控器 seize 或路由。

预期结果：A2540/A2854 均显示为候选设备；其他 Apple 设备不进入遥控器事件链路。两型号连接页视觉一致，日志只记录稳定模型分类和进程内设备槽位。

失败判定：错误识别其他设备、需要重启才能发现、记录真实设备标识，或连接导致其他输入设备失效。

## 用例二：全部实体键边沿与重复报告

1. 依次短按方向环、中心、返回、TV、Siri、播放/暂停、音量、静音和电源键；每键重复 20 次。
2. 保持返回键为默认“向后删除”且不配置双击/长按，在文本框中按住 2 秒。
3. 依次按住方向键和音量键 2 秒，再松开并观察是否立即停止。
4. 给返回键增加任意双击或长按动作，再按住 2 秒，确认单击动作不连发且只按配置触发次级手势。

预期结果：每次物理操作只产生一组 `began → ended`；同一物理键跨多个 HID 接口的重复报告被合并。返回键约 350 ms 后开始连续删除，方向键持续导航，音量持续变化；返回键重复间隔为 50 ms，方向和音量为 100 ms，松键后立即停止。存在双击/长按配置时不启动单击连发。全部 12 个可配置实体键执行当前设备档案映射；当播放/暂停、静音、电源或音量配置为非原生动作时，系统原生动作不得同时发生。

失败判定：短按一次执行多次、按住只执行一次、连发开始前明显超过 350 ms、松键后仍继续、配置了双击/长按仍发生单击连发、只有 down 没有 up、自动重复被误判为释放，或系统键被意外接管。

## 用例三：语音键低延迟生命周期

1. 保持现有语音键模式；Siri 键由适配器固定接入即时语音会话，不提供聚焦输入框、双击或长按绑定。
2. 连续执行 20 次极速按下/释放，再执行 10 次正常按住说话。
3. 在语音键按住时分别触发 App 退出、适配器停止、权限撤销和遥控器断连。

预期结果：按下立即产生 `began`，释放立即产生 `ended`；没有双击等待或长按阈值。异常路径产生一次 `cancelled` 并释放所有 Fn、音频和会话 owner 状态。

失败判定：首个响应存在手势等待、短按丢失、释放延迟、断连后 Fn 卡住、第二次或第三次会话才成功。

### 用例三之一：语音键模拟 Fn 点按（Typeless）

1. 语音工具选择 Typeless，确认「语音键模拟 Fn 点按」自动启用，语音键为 Fn。
2. 分别短按（小于 150 ms）和正常按住（约 2 秒）Siri 键，各执行 10 次。
3. 按住 Siri 键期间分别退出 App、停用苹果遥控器和断开遥控器连接。
4. 切回豆包输入法或微信输入法等长按工具，再重复短按和按住。

预期结果：按下时立即出现一次软件 Fn 按下和 `APPLE REMOTE VOICE fn_drive=taps phase=start_tap release_after_ms=120`，约 120 ms 后记录 `phase=start_released` 并松开 Fn；松开遥控器且音频排空完成后出现第二组 Fn 按下 / 松开和 `APPLE REMOTE VOICE fn_drive=taps phase=stop_tap pressed=true`。每次会话恰好两组 Fn 点按，Typeless 开始一次、停止一次，首字和尾字完整。按住期间没有超过 120 ms 的 Fn 长按。退出 App 或停用遥控器时补发一次结束点按，不残留 Fn。长按工具仍是一组持续到音频排空的 Fn 按下 / 松开。

失败判定：按住 Siri 键超过 120 ms 后 Fn 仍保持按下、缺少开始或结束点按、开始点按没有松开、Typeless 不出字或不停下，或长按工具被拆成两次点按。

## 用例四：配置切换与迟到释放

1. 按住普通按键，在不松开的情况下修改或切换该设备映射。
2. 等待配置生效后松开物理按键。
3. 再重新完整按下一次该键。

预期结果：配置切换先发出一次 `cancelled reason=configuration_changed`；随后迟到的旧 release 被抑制，不按新配置产生点击；下一次完整按压正常工作。

失败判定：迟到 release 触发新动作、新按下被永久阻塞，或旧动作保持按住。

## 用例五：断连、睡眠与多设备隔离

1. 同时按住两个不同按键，然后断开 A2854。
2. 重连后执行普通按键和语音会话。
3. 完成五轮睡眠、唤醒和重连。
4. A2854 与 RC001/RC003 同时连接时，让两只设备分别按同名方向键和语音键。

预期结果：断连为该设备的全部活动控制项各产生一次取消；另一设备不受影响。重连后第一枚按键和第一次语音会话即可成功。

失败判定：取消数量不足或重复、另一设备被取消、重连后需要重启、旧 sequence 混入新连接或语音 owner 串线。

## 用例六：触摸、点击、拖拽与滚动

1. 验证单指移动、轻触点击，以及按下方向环或中心键时当前触摸 contact 被抑制，不同时产生鼠标动作。
2. 使用初始参数在 Safari、Finder、Electron 和 SayAll 中沿外圈慢速、正常和快速转动。
3. 分别测试顺时针/逆时针、系统自然滚动开/关、单/双显示器、全屏和 Split View。
4. 让遥控器休眠后直接触摸唤醒并重复操作。
5. 同时连接两只 Siri Remote，分别直接触摸（不先按实体键）、交替触摸，再断开其中一只后继续触摸；确认每只遥控器都能独立产生触摸生命周期。
6. 回放外圈向中心的径向轨迹、外圈圆周轨迹和阈值附近抖动；确认单次 contact 只锁定一种模式。
7. 检查触摸移动时主题色光环完整围绕原生光标主体；原生箭头、I-Beam、链接手型和窗口缩放光标仍由系统正常显示。光环按速度平滑缩放，不在光标旁边出现第二个独立图标。
8. 顺时针和逆时针转动外圈，确认光环右侧缺口只显示页面滚动指示器的向上或向下箭头；慢速为 1 个、正常为 2 个、快速为 3 个。分别选择“与页面滚动指示器一致”和“相反”，确认只反转箭头，不改变页面实际滚动方向、自然滚动设置或 iPod 转盘方向。
9. 在支持 `AXPress` 的标准按钮或链接上停止移动，确认光环延长约 2 秒；期间分别测试实体 OK 和中心区域短促静止轻触，两种方式都只激活目标一次。中心轻触不得执行 OK 的键位映射，也不得额外产生第二次鼠标点击。
10. 在确认窗口内移动光标、开始滚动、等待超时、开始语音、断开遥控器，并分别再次触摸或按 OK，确认旧目标已取消且普通输入恢复。

预期结果：指针稳定，无明显静止漂移；点击只触发一次；实体方向环或中心按压不附带移动或点击；径向轨迹锁定鼠标、圆周轨迹锁定滚动且抖动不切换；原生光标保持可见，主题色光环围绕光标，滚动缺口箭头清晰表示页面滚动指示器方向，数量随速度从 1 到 3 单调增加；视觉反向设置不影响真实滚动。悬停确认窗口只消费一组实体 OK began/ended 或一次中心轻触，二者都不会产生双击。滚动低速可精确控制、快速不突跳。触摸结束和断连不会留下输入状态。

失败判定：Hardened Runtime 下进程退出、触摸无回调、光环仍作为独立图标显示、原生光标被隐藏、光环明显偏离光标主体、箭头不是页面上/下方向、箭头数量超出 1～3 或速度越快反而减少、视觉反向设置改变真实滚动、中心轻触执行键位映射或重复点击、目标超时后仍被误触、径向/圆周误判、同一次接触切换模式、实体按压附带鼠标动作、滚动跨窗口或快速滚动失控。

## 用例七：权限与失败恢复

分别撤销输入监控和辅助功能权限，再恢复授权并重新激活 App。

预期结果：权限缺失时适配器停止相应能力并取消活动控制项，不继续执行动作；恢复后无需清除设备配置即可重新工作。

失败判定：静默失败、权限撤销后仍执行、恢复后必须删除配置，或产生持续权限弹窗。

## 稳定功能回归

- RC001/RC003 的普通按键、按住连发、双击、长按、断连和多设备 profile 不变。
- RC003 无需主动 `MIC_OPEN` 的 `STREAM_START → AUDIO → STREAM_STOP` 仍通过。
- Nearby iPhone、Apple Watch、Web Remote 和 Mac 麦克风入口不受影响。
- 语音键仍遵守即时按下/释放，不增加定位输入框、双击窗口或长按阈值。
- Apple 适配器关闭或缺失时，现有稳定行为与正式版等价，且不会启动无关扫描或请求权限。

## 日志验收

后续适配器接入时，生命周期日志使用稳定字段并聚合高频重复报告，例如：

```text
HARDWARE CONTROL phase=began source=physical_remote adapter=apple_siri_remote control=voice sequence=12
HARDWARE CONTROL phase=ignored reason=duplicate_begin coalesced_events=5
HARDWARE CONTROL phase=cancelled reason=device_disconnected cancelled_controls=2
```

日志必须能区分 received、normalized、routed、cancelled 和 ignored，不能把收到 HID 报告写成功能成功。不得写入真实 `instanceID`、蓝牙地址、序列号、UUID、用户内容或窗口标题。

收集步骤：记录测试开始时间，复现后从“设置”中的诊断入口复制对应时间段日志；若需要直接查看本地日志，只检查 `~/Library/Logs/RemoteMic/runtime.log` 中以 `APPLE REMOTE` 开头的行。提交问题时截取从 `CONNECTION`、`CONTROL` 或 `TOUCH phase=started` 到对应 `completed`、`cancelled` 或 `failed` 的完整链路，不附带其他用户内容。

## 自动化、代理实测与用户实测边界

## Siri Remote 按键设置页面 E2E

适用构建：设置了 `SAYALL_SIRI_REMOTE_PACKAGE_PATH` 的私有功能构建；页面仅对型号为
“苹果遥控器 Type-C”或“苹果遥控器 Lightning”的设备档案显示，RC001/RC003 继续使用原有小米页面；面向用户的名称不得出现 A2854/A2540。

1. 连接 A2854，进入“按键”页面并选择 A2854 档案。
2. 确认页面图片为 A2854 真机图，左/右连接线分别落在返回、播放/暂停、静音、音量和电源等实体键位置。
3. 确认可配置键只有：电源、上、左、选择、右、下、返回、TV、播放/暂停、音量加、静音、音量减；不存在 Home/Menu，Siri 键显示为固定语音卡。
4. 确认左右两列第一个配置项顶部对齐，中心纵坐标均为 `45.6 pt`；相邻卡片中心距与 RC003 一致，为 `85.5 pt`。顶部“电源”键卡片位于左列，“语音”固定卡位于右列，“右”键继续位于右列；两列卡片数量差不超过 1，全部卡片无重叠。
5. 分别点击播放/暂停、静音、电源和音量减的单击设置入口，配置四个容易区分且安全的非原生动作；退出页面再进入，确认配置按 A2854 档案持久化。
6. 依次按下 Siri、中心、播放/暂停、静音、电源，再覆盖其余实体键；按住期间对应卡片应显示橙黄色活动描边，松开后恢复。Siri 只显示状态，不出现普通按键编辑入口。
7. 实机各按一次播放/暂停、静音、电源和音量减，确认只执行配置动作；媒体播放状态、静音状态、系统音量和电源状态不得同时变化。
8. 切换到 RC001/RC003 档案，确认页面恢复原有小米图片和 12 键布局；切回 A2854 后配置仍保持独立。
9. 使用截图 harness 在 `800 × 650` 做窄宽压力检查，并在真实生产窗口最小尺寸 `1067 × 760` 下完成点击验收；两种尺寸都覆盖浅色与深色外观，确认图片、连接线、卡片、语音卡和底部说明无重叠、裁切或中文缩小到 12pt 以下。不得把 `800 × 650` 表述为真实生产窗口尺寸。

通过标准：A2854 页面与小米页面完全隔离；全部 12 个实体键可编辑并持久化；自定义媒体、音量和电源动作不伴随原生副作用；全部物理键活动态准确；Siri 键不可被普通按键映射覆盖；所有受影响控件可点击。

失败判定：A2854 显示小米图片或 Home/Menu、任一配置无法保存、配置动作与系统原生动作同时发生、物理按下没有活动描边、电源键仍位于右列、右键位于左列、左右卡片数量明显失衡、卡片间距明显大于 RC003、Siri 键出现双击/长按编辑、切换档案污染另一档案，或任一窗口尺寸出现遮挡/裁切。

自动化边界：私有 Package 页面控制项集合、固定 Siri 卡和资源加载由 Package 测试覆盖；宿主路由、可配置键集合与 RC 页面隔离由宿主回归测试覆盖。真实窗口点击、系统外观截图和 A2854 物理按键仍需用户在本机完成。

- 已由自动化覆盖：精确 VID/PID/usage page 筛选、实体键 usage 映射、媒体/静音/电源通用映射、原生事件抑制候选、原始 control ID 活动态、电源键左列、右键列、左右列数量平衡、与 RC003 对齐的 `85.5 pt` Siri 卡片间距、任意非零 HID 值保持 pressed、设备实例隔离、即时 down/up、重复 down、无匹配 up、断连取消、配置切换后的迟到 up、确定性取消顺序、单调 sequence、Apple 语音 owner 隔离、设备档案不污染小米蓝牙档案、A2854 中心移动/轻触/外圈径向与圆周分类/模式锁/阈值抖动/物理旋转方向/实体按压抑制/取消复位、原生光标环绕布局、页面上下箭头映射、视觉方向反转、1～3 个速度分级与持久化、中心轻触确认单次消费和回退、防双击、目标超时与光标移走取消、语音活动与尾音排空期间触摸抑制、抑制接触必须抬手后恢复、按住连发策略，以及 PacketLogger 文本解析、pklg ACL 分片重组、IPC 分片解码和 PCM 编解码。
- 尚未由自动化覆盖：真实 IOHID 多接口报告、Hardened Runtime 下的 `MultitouchSupport` 真实回调、系统蓝牙配对、PacketLogger 真正 HCI 输出、Opus 固件帧兼容性、权限 TCC、CGEvent 最终投递和语音输入工具最终转写。Developer ID、公证、staple、解压后深层签名与 Gatekeeper 属于本轮已通过的产物验证，不替代这些实机路径。
- 本轮已启动 Developer ID 候选 App，并验证 HCI helper 授权进入 `packet_stream phase=ready result=authorized`。此前真实 A2854 已产生 PCM 与最终文字；当前改为无主动截尾的 closing/drain 构建仍需重新完成松键尾音和连续会话真机验收。
- 用户实测必须完成用例一至七和稳定功能回归，未完成项应逐项记录，不能用软件测试代替真机验收。
