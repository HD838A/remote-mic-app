# 状态栏连接外观测试手册

## 适用范围与准备

- 适用分支：`fix/status-item-tooltip-macos27-20261208`；验收时记录精确 Commit、App 版本和 Build。本手册覆盖状态栏连接外观与 macOS 27 tooltip 规避。
- 重点系统为 macOS 27（tooltip 残留回归）和 macOS 15；兼顾 Apple Silicon 最低 macOS 14 和 Intel 最低 macOS 13。
- 使用对应 Commit 的生产 App，退出其他实例。记录系统版本、语言、外观及每个用例的时间段。
- 分别准备小米遥控器、Siri Remote、iPhone、Apple Watch 和手机网页版；移动来源与 Siri Remote 需要具备相应组件的集成构建。公开兼容层无法代替这些来源的真实连接。
- macOS 27 及以后不设置可见悬停提示，避免系统 tooltip 残留；macOS 26 及更早仍应显示包含产品名及当前状态的悬停文字。所有系统都必须保留包含产品名及当前状态的无障碍标签。图标只表达连接与语音活动，不证明音频设备、输入权限或第三方文字输入已可用。



## 用例 1：无设备启动与入口可用性

1. 断开所有来源，启动 App，保持菜单关闭。
2. 观察图标。macOS 27 及以后悬停时不得出现任何浮层；macOS 26 及更早悬停时应显示“未连接设备”。再用 VoiceOver 检查状态说明。
3. 分别用鼠标左键、右键点击图标打开状态菜单，并从第一项“打开主界面…”打开窗口。

预期：首次显示即为普通图标的系统灰化外观；macOS 26 及更早的悬停文字和无障碍说明为“未连接设备”，macOS 27 及以后只保留无障碍说明；左键、右键、菜单操作均可用，灰化不等于按钮禁用。

失败判定：启动时持续正常显示、必须打开菜单才灰化、按钮无法点击、图标消失、错误显示某个硬件型号，或 macOS 27 及以后悬停后出现残留浮层。



## 用例 2：逐个来源连接、失败与重连

分别对小米遥控器、Siri Remote、iPhone、Apple Watch 和网页版独立执行，其他来源保持断开：

1. 开始扫描或等待连接，暂不建立有效会话。
2. iPhone、Watch 和网页版停留在等待授权；网页版另覆盖等待扫码、中继连接中、失败及重试。
3. 完成有效连接，保持菜单关闭并观察图标。
4. 主动断开或取消连接，再建立连接；另覆盖设备失联和休眠唤醒后的恢复。

预期：扫描、仅开启监听、等待扫码或授权仍灰化；有效连接自动恢复普通图标，无障碍说明为“设备已连接”，macOS 26 及更早的悬停文字相同，macOS 27 及以后不得出现可见悬停浮层；最后一台设备断开自动灰化；重连无需重启或打开菜单。音频未配置或输入权限不足不会将有效连接伪装为断开。

失败判定：等待状态被当作在线、真实连接后仍灰化、取消或失败后状态残留、一个来源更新只能靠另一个来源事件触发，或 macOS 27 及以后出现残留悬停浮层。



## 用例 3：多来源与多实体设备

1. 两只实体遥控器同时连接，逐只断开。
2. 实体遥控器与一个移动来源同时连接，分别交换断开顺序；再覆盖移动来源与网页版并存。
3. 保留离线历史设备档案并断开全部来源。

预期：仅在最后一个有效连接结束后灰化；当前选中设备和离线历史档案不影响结果。每只在线设备的按键和配置保持独立。

失败判定：断开一台就灰化、历史档案令图标永久正常显示，或图标逻辑改变连接与设备选择。



## 用例 4：语音优先级与稳定路径

1. 在有效连接上开始语音，观察活动图标和无障碍说明“正在传输语音”；macOS 26 及更早另确认悬停文字相同，macOS 27 及以后悬停不得出现浮层。
2. 正常松键，确认语音结束后恢复已连接普通图标。
3. 收音中断开最后一个来源，观察会话结束后的灰化；快速连续开始和结束两次语音。
4. 分别在实体遥控器与移动来源执行普通按键和一次完整短句输入。

预期：模型仍报告语音活动时优先显示活动图标，结束后按当前连接状态恢复。图标更新不引入语音等待、不清空音频、不改变按键和权限流程。

失败判定：正常收音期间错误灰化、结束后残留活动图标、首次按键或语音失效、尾音丢失、macOS 27 及以后出现残留悬停浮层。音频验收继续遵守 [通用硬件语音音频合同](HardwareVoiceAudioContract.md)。

对于 RC001 和 RC003 追加以下步骤：

1. 连续保持一次语音会话，观察达到约 53 秒时活动图标变为黄色，并听到一次 macOS 系统提示音。
2. 继续保持同一会话，观察达到约 57 秒时活动图标变为红色。
3. 松开语音键或让遥控器结束会话，确认图标恢复为当前连接状态。
4. 重新开始下一次会话，确认从普通活动图标开始。

预期：颜色只表示当前 RC001/RC003 语音会话接近遥控器时限。黄色开始时只播放一次 macOS 系统提示音。不新增本地 60 秒限制，也不改变会话停止方式。

失败判定：其他型号出现黄色或红色、RC001/RC003 未达到阈值就变色、黄色开始没有提示音或重复提示音、停止后颜色残留，或颜色状态改变正常语音生命周期。

### 语音时长倒计时浮层

菜单栏颜色之外，RC001/RC003 会在会话剩余 10 秒起显示独立的倒计时浮层。该浮层的单独用例见 [`VoiceLimitCountdown.md`](VoiceLimitCountdown.md)，本手册只要求确认它与菜单栏颜色、提示音同时存在且互不干扰：53 秒黄闪发生时浮层应同时显示剩余秒数；会话结束后浮层与颜色都应消失。



## 用例 5：外观、语言与菜单回归

1. 中文浅色、中文深色分别检查未连接、已连接、普通收音、RC001/RC003 黄色收音和红色收音五个状态及右键菜单选中外观。
2. 在每个状态切换为英文再切回中文，检查无障碍文字立即更新；macOS 26 及更早另检查悬停文字。
3. 开启增强对比度、降低透明度，重复观察和点击检查；恢复测试前设置。
4. 确认 Dock 偏好、关闭窗口、重新打开窗口、菜单重连与日志入口行为不变。

预期：图案与大小保持原样，灰化由系统处理；深浅色与选中态可辨，语言切换不会恢复错误外观、重复挂载菜单或改变状态；macOS 27 及以后任何状态都不出现悬停浮层。

PR 截图必须来自该 Commit 的生产 App，记录系统、版本、Build、外观和生成方式，提供 GitHub 可访问的持久证据。隔离按钮测试或设计图不代替实际菜单栏截图。



## 日志收集与判定

通过右键菜单“显示日志”收集对应时间段，查找 `UI STATUS_ITEM`：

```text
UI STATUS_ITEM operation_id=1 phase=completed result=applied from=none to=disconnected rendering=image tooltip=disabled
```

- 首次应用及展示状态变化各记录一次；重复连接通知、无状态变化的菜单打开或语言切换不重复记录。
- `from` / `to` 使用 `none`、`disconnected`、`connected`、`streaming`、`streaming_warning`、`streaming_critical`；`rendering` 区分图片与文字回退。
- `tooltip` 为 `disabled` 表示当前系统不设置可见悬停提示，`enabled` 表示仍设置。macOS 27 及以后应为 `disabled`；macOS 26 及更早应为 `enabled`。
- 操作编号只在当前进程内递增。日志不得包含设备名称、标识、授权码、URL、音频或输入内容。
- `result=applied` 仅表示已设置按钮属性，不能证明实际屏幕像素、硬件完整可用或第三方语音成功。
- 真机断连、拒绝、取消、失败和恢复应结合原有连接日志核对，不增加或改变底层连接事件。



## 自动化与验收边界

定向命令：

```bash
swift test --disable-keychain --filter StatusItemPresentationTests
swift test --disable-keychain --filter LocalizationTests
git diff --check
```

- 自动化覆盖各来源独立变化、Web 非连接状态、部分断开、收音优先、RC001/RC003 的 53 秒和 57 秒阈值、其他型号不变色、会话结束复位、重复事件去重、初始快照、发布值早于属性写入、原生按钮属性、macOS 27 tooltip 开关及双语资源。
- 按钮属性测试不能证明真实状态栏左右键路由、系统菜单选中态或最终像素；这些必须按上述步骤实测。
- macOS 27 的修复验证必须检查悬停、打开/关闭菜单、移动指针后不再出现残留浮层；仅运行按钮属性测试不能证明系统 tooltip 已消除。
- 自动化测试不能证明 RC001/RC003 固件在 60 秒时的实际行为，也不能证明语音输入工具最终提交文字；必须用真实遥控器和目标输入法执行长会话用例。
- 本地依赖由用户准备，不自动安装；按当前任务约束不额外运行构建脚本。
- 历史验证（2026-09-15）在 macOS 26 及更早完成过菜单栏与 Tooltip 截图，覆盖中文浅色下的未连接、已连接和语音活动三态；这些证据不证明 macOS 27 的悬停行为。
- 英文、深色、VoiceOver、增强对比度、全部真实来源连接和完整语音流程仍需后续矩阵验收；这些是发布级完整性检查，不改变本 PR 已完成的局部实测结论。
- 若 PR #379 已合入，追加隐藏图标、连接状态变化、重新显示后的状态检查；若 PR #150 已合入，追加鼠标模式活动提示与语音优先级回归。



## 本次验证记录

- 日期：2026-09-15；基线：`41073ea89a7ee9f7d73972b69a846438c25cba05`。
- `swift test --disable-keychain --disable-automatic-resolution --filter 'StatusItemPresentationTests|LocalizationTests'`：14 个测试、2 个 suite 通过，其中来源切换测试包含 4 个参数用例。
- Swift 语法解析、两份 `.strings` 的 `plutil -lint`、变更 Markdown 相对链接检查和 `git diff --check` 通过。
- 已完成用户提供的 Apple Silicon 本地 Debug 构建实际截图（菜单栏、Tooltip，中文浅色）；未运行额外 App 构建脚本，未生成或分发安装包。真实左右键交互、各系统外观矩阵与全部真实设备验收仍未完成，本记录不将局部截图表述为完整发布级真机验收。

### Build 248 RC003 真机长会话

- 日期：2026-10-18；设备：真实 RC003；App：本地 Build 248；日志：无加密公钥配置时写入 `~/Library/Logs/RemoteMic/runtime.log`。
- 会话：`operation_id=8`、`session=37`。`STREAM START` 为 `01:16:54.773 +0800`；首个 PCM 延迟 `10 ms`。
- 53 秒：`01:17:47.756` 记录 `result=system_alert_sound level=warning`，随后 `01:17:47.757` 记录 `result=applied level=warning`。真机观察到黄色活动图标开始闪烁，并听到一次系统提示音。
- 57 秒：`01:17:51.759` 记录 `result=applied level=critical`。真机观察到活动图标变红并继续闪烁。
- 约 60 秒：`01:17:54.805` 记录 `reason=remote_stop`，`01:17:54.807` 收到一次 `ATVV STREAM STOP session=37`。本次没有 `MIC_CLOSE`，符合“遥控器发送 `STREAM_STOP`，Mac 不替代发送”的协议边界。
- 音频收尾：`01:17:55.025` 保存录音资产，`duration_ms=60063`、`audio_samples=924960`、`writer_failures=0`；`01:17:55.167` 完成播放，`completion=normal`、`callbacks_after_stop=0`、`bytes_after_stop=0`、`enqueue_failures=0`、`dropped_samples=0`、`pending_samples=0`、`receive_stalled_at_stop=false`、`host_close_requests=0`。
- 结论：本次日志包含完整的开始、首包、53 秒提示音、53/57 秒状态变化、遥控器停止和本地音频收尾信号。日志不能证明语音输入工具内部最终文字提交，因此该项保持未知。样本音频时长约为会话时长的 96.2%，与其他 RC003 长会话样本的观察范围相同；本记录不把该比例直接判定为无线丢包或产品失败。

### 2026-12-08 macOS 27 状态栏 tooltip 残留

- 现象：用户截图显示“无线麦 SayAll：设备已连接”深色气泡残留在屏幕底部；该文字来自菜单栏状态项的 tooltip，不是通知。
- 修复：macOS 27 及以后不再设置可见 `button.toolTip`，保留 `setAccessibilityLabel`；macOS 26 及更早保持悬停文字。
- 自动化：`swift test --disable-keychain --filter StatusItemPresentationTests` 通过 12 tests / 1 suite；`swift test --disable-keychain --filter LocalizationTests` 通过 15 tests / 2 suites；`swift test --disable-keychain -j 4` 通过 1857 tests / 134 suites；`git diff --check` 通过。
- 真实界面：Build 527（public 本地测试包，ad-hoc 签名，source `171f700c`，`dirty=false`）在 macOS 27.0.1 上完成“悬停 2.2 秒 → 点击打开菜单 → Esc → 移开指针 2.2 秒”；`CGWindowListCopyWindowInfo` 未发现 SayAll 或 layer 103 的残留窗口；辅助功能读取 `desc=无线麦 SayAll：设备已连接`、`help=` 为空；运行日志记录 `tooltip=disabled`。
- 截图：`/tmp/sayall-status-hover-icon-only.png`（本次运行，未入库），PR 附件使用同一文件。
- 未覆盖：macOS 26 及更早的悬停文字未在本机实测；由 `supportsHoverTooltip(on:)` 单测覆盖版本分支。
- 当前已卡住的气泡必须退出并重启 App 才会清除。
