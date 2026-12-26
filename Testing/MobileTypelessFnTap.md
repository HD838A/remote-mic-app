# 移动语音 Typeless Fn 点按测试手册

## 适用版本与分支

- 开发分支：`fix/mobile-voice-fn-tap-20261216`
- 适用系统：Apple Silicon 使用 macOS 14 或更高版本；Intel 使用 macOS 13 或更高版本。
- 适用入口：附近连接的 iPhone、Apple Watch、微信小程序（云端通道）和 Android App（附近连接）。网页版已经下线，不作为本手册的验收入口。
- 状态：自动化与本地构建通过；真实 iPhone、Apple Watch、微信小程序、Android App、虚拟音频设备和 Typeless 验收待完成。

## 测试前准备

1. 安装官方 Developer ID 签名、公证并 staple 的候选 App，不使用 ad-hoc 或未公证包。
2. 确认虚拟音频设备可用，并让 Typeless 使用同一麦克风。
3. 授予辅助功能、输入监控及所需连接权限。在“语音输入”中选择 Typeless 和 Fn，确认已启用普通听写。
4. 打开 Typeless，让普通可编辑输入框获得焦点。
5. 分别准备已授权的 iPhone、Apple Watch、微信小程序和 Android App 会话，确保每个入口都能单独开始、传输和停止语音。
6. 记录 Mac、四个客户端、Typeless 版本及每个用例的 UTC 开始和结束时间。

## 翻译和问答预设

1. 在 Mac 的“语音输入”中分别选 Typeless 翻译、问任何问题、普通听写。每种移动来源依次启动三次。确认分别发送 Fn + 左 Shift、Fn + 空格、Fn 点按，且目标工具给出对应结果。
2. 首句延迟聚焦，再快速结束。首字和尾字应完整，尾音排空后只点按 Fn 一次，不得重复发送翻译或问答组合键。
3. 模拟发送失败。检查 `MOBILE VOICE FN TAP` 的失败记录，不得回退到普通听写。下一次恢复普通听写时不应残留上一轮的组合键。
4. 复测 Vokie、非 Fn 按住、Mac 麦克风。均不得触发 Typeless 组合键。自动化检查键序和音频边界，实际翻译和问答结果须由目标工具确认。

## 用例零：Onboarding 自动启用 Fn 点按

1. 全新安装或从设置页重新运行 Onboarding，控制来源选择 iPhone / Apple Watch 或微信小程序，输入工具选择 Typeless；对 Vokie 再重复一次。
2. 进入语音测试页后观察语音键提示和设置摘要。
3. 返回并放弃向导，检查原正式语音配置；再选择“其他语音工具”并保持按住模式，检查 Fn 点按状态。
4. 在“按键映射”中选中 Chromecast 档案，再点击语音键卡片；然后切回小米或苹果档案重复检查。

预期：按一次工具自动生成 Fn staged Binding 并开启“语音键模拟 Fn 点按”，语音测试页显示“按一下语音键开始说话，再按一下结束”，不显示“遥控器只能按住”提示；放弃向导后恢复进入前的正式配置；按住式工具保持 Fn 点按关闭。Chromecast 档案下「语音键模拟 Fn 点按」开关仍显示且可操作，下方显示“Chromecast 遥控器自己就能按一次说话，不用这个开关；它按上面的「语音键模式」工作。这个开关只影响 iPhone、Apple Watch、微信小程序，以及其他只能按住的遥控器。”；切回其他档案后说明消失。

失败：需要用户手动打开开关才能通过语音测试、页面仍显示“遥控器只能按住”，或退出向导后残留 Fn 点按开启。

## 用例一：四种移动来源正常语音

分别从 iPhone、Apple Watch、微信小程序和 Android App 开始语音，说 5～10 秒后停止，每种来源执行三次。

预期：每次只短按一次 Fn 启动 Typeless，音频排空后只短按一次 Fn 停止；首字尾字完整并产生一条文字。日志每次包含 `MOBILE VOICE FN TAP edge=down phase=completed result=posted` 与 `MOBILE VOICE FN TAP edge=up phase=completed result=posted`（两组共四个边沿）、`MOBILE VOICE audio_summary` 有非零样本、`enqueued_samples` 等于接收样本且 `enqueue_failures=0`；开始日志包含 `MOBILE VOICE started ... trigger=fn_tap operation_id=...`。微信小程序日志来源为 `source=web`；iPhone 与 Android App 共用附近连接通道，日志来源为 `source=iphone`。

失败：整段保持 Fn、Typeless 未启动、重复启停、首次无效、文字进入错误输入框、首尾缺字或 Fn 卡住。

## 用例二：极短语音和快速重启

1. 开始后约 1 秒立即停止。
2. 停止后立即再次开始，说 3～5 秒后停止。
3. 每种移动来源重复三轮。

预期：极短会话仍完成开始点按、完整音频和停止点按；第二次开始等待前一会话真正结束，不返回长期占用，不把两段音频合并。

失败：短会话丢失、上一段进入下一段、第二段永久 busy、出现多余 Fn 边沿或需要重启 App。

## 用例三：目标准备与取消

分别测试目标已聚焦、目标在后台、目标输入框失焦，以及等待过程中取消或断开移动来源。

预期：目标就绪后才执行第一次 Fn 点按；等待期间音频进入有限 pre-roll；等待被取消或超时后不向旧输入框发送 Fn，Mac 结束当前移动会话并通知移动来源，后续新会话可以正常开始。

失败：首次音频丢失、文字进入旧窗口、取消后仍发送点按、Fn 残留或后续会话一直占用。

## 用例四：关闭 Fn 点按的稳定基线

关闭“语音键模拟 Fn 点按”，分别使用 Fn、左 Command、右 Command、左 Option、右 Option 长按目标完成移动语音。

预期：开始时按下当前语音键，整段会话保持，尾音排空后释放；不会额外执行 Typeless 双点按。客户端协议、PCM、增益和来源互斥不变。Android App 与 iOS 继续使用附近连接通道，微信小程序继续使用云端通道。

失败：关闭后仍执行两次点按、Command 模式被改成 Fn、停止前释放按键或音频未排空。

## 用例五：异常清理

在开始等待、录音中和停止排空期间分别撤销辅助功能权限、断开客户端或退出 App。

预期：已按下的 Fn/Command 最终释放；失败日志包含 `MOBILE VOICE FN TAP phase=failed result=failed reason=...`，不关闭全局“语音键模拟 Fn 点按”设置，也不改动 HID 映射。开口点按失败时 Mac 结束当前移动会话并通知移动来源；结束点按失败时完成停止清理。权限恢复后下一次会话可直接重试，不需要重启 Mac 或重新打开设置。

失败：系统修饰键保持按下、Typeless 长期保持录音、移动来源永久 busy 或迟到停止影响新会话。

## 用例六：非移动路径不回归

1. 开启 Fn 点按后使用 Mac 备用麦克风完成一次语音。
2. 开启 Fn 点按后使用实体 RC001/RC003 完成一次语音。
3. 切换到左/右 Command、左/右 Option 模式后分别用移动来源语音。
4. 保持 Fn 点按开启，在实体遥控器语音进行中发起移动语音，再反向在移动 Fn 点按会话进行中按实体遥控器语音键。

预期：Mac 备用麦克风只送音，不产生 `VOICE FN TAP` 或合成语音键；实体遥控器继续使用原有 Fn 点按路径；修饰键模式保持原有按住/释放语义，不发送 Fn 点按；Fn 点按模式下同一时刻只允许一个语音会话，重叠的实体遥控器语音被拒绝、移动语音返回 busy，不出现两套 Fn 点按交错。

失败：Mac 备用麦克风触发 Fn、实体遥控器出现重复点按、修饰键模式发送 Fn、左右侧别错误，或实体遥控器与移动 Fn 点按重叠时出现额外 Fn 边沿或会话永久占用。

## 稳定功能回归

- 实体 RC001/RC003 的按下/释放语音生命周期和实体 Typeless Fn 点按不变。
- iPhone、Apple Watch、微信小程序和 Android App 的普通按键、授权、来源互斥和断线重连不变。
- 虚拟音频设备保持现有 16 kHz PCM、声道、增益及录音归档行为。
- 关闭 Fn 点按后，豆包、微信输入法等长按工具继续使用既有路径。

## 日志收集

收集 `~/Library/Logs/RemoteMic/runtime.log` 中标记时间段，重点核对：

```text
MOBILE VOICE started source=<iphone|watch|web|mac_microphone> trigger=<fn_tap|hold|none> operation_id=mobile_voice_N
MOBILE VOICE FN TAP edge=down phase=completed result=posted source=... operation_id=mobile_voice_N target_response=unknown
MOBILE VOICE FN TAP edge=up phase=completed result=posted source=... operation_id=mobile_voice_N target_response=unknown
MOBILE VOICE FN TAP drain operation_id=<tap_generation> phase=requested result=pending ... mobile_operation_id=mobile_voice_N
MOBILE VOICE FN TAP drain operation_id=<tap_generation> phase=resolved result=answered|timed_out ... mobile_operation_id=mobile_voice_N
MOBILE VOICE FN TAP drain operation_id=<tap_generation> phase=completed result=session_closed ... mobile_operation_id=mobile_voice_N
MOBILE VOICE FN TAP phase=failed result=failed reason=<start_tap_failed|stop_tap_failed> source=... mobile_operation_id=mobile_voice_N
MOBILE VOICE playback_stop phase=completed source=... operation_id=mobile_voice_N completion=<normal|forced>
MOBILE VOICE target_wait_cancelled source=... operation_id=mobile_voice_N
MOBILE VOICE audio source=... operation_id=mobile_voice_N ... session_accepted=... enqueued_samples=...
MOBILE VOICE audio_summary source=... operation_id=mobile_voice_N ... enqueued_samples=...
MOBILE VOICE stopped source=... operation_id=mobile_voice_N
MOBILE VOICE restart_deferred source=...
MOBILE VOICE restart_completed source=... result=...
```

日志不得包含音频内容、识别文字、账号、地址、校验码或身份指纹。

## 自动化、代理与用户实测边界

- 自动化覆盖 Tap/Hold 选择、`.nearbyPhone` / `.nearbyWatch` / `.web` / `.macMicrophone` 枚举映射（iOS 与 Android App 共用 `.nearbyPhone`）、Mac 麦克风不发键、pre-roll、尾音自然排空、极短会话、开口/结束点按失败、目标等待取消通知、drain 超时按 forced 完成并忽略迟到回答、旧会话迟到 drain 不污染新会话、连续会话、App 退出清理、Fn 点按重叠门禁和 Bridge 接线源码断言。
- 自动化结果与全量测试见对应 PR；本地自动化不能证明 macOS 最终事件投递、Typeless 响应、网络链路或文字质量。
- 真实 iPhone、Apple Watch、微信小程序、Android App、虚拟音频设备、Typeless、系统权限和前后台状态必须使用官方签名、公证候选进行用户实测；未执行前不得标记真机通过。
