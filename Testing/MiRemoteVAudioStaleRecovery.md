# MiRemoteV 音频通道自动恢复测试

## 适用版本或分支

- 适用版本：当前待验证 PR 或已合入 `main` 的精确 Commit；原功能分支 `codex/fix-miremotev-audio-stale` 只作为历史审计来源
- 平台：macOS 13 Intel 与 macOS 14+ Apple Silicon
- 音频设备：`MiRemoteV 2ch`
- 语音来源：RC001/RC003、iPhone、Apple Watch、Web

## 测试前准备

1. 安装候选 App 和对应架构的 MiRemoteV 2ch，确认系统“音频 MIDI 设置”可见该设备。
2. 在无线麦SayAll.app中选择 MiRemoteV 2ch，并准备系统录音工具及至少一款第三方语音工具。
3. 第三方工具分别测试“跟随系统默认输入”和“明确选择 MiRemoteV 2ch”。
4. 打开 `~/Library/Logs/RemoteMic/runtime.log`，为每个用例记录准确开始、结束时间。
5. RC001/RC003 用例使用真实遥控器；移动端用例分别使用真实 iPhone、Apple Watch 和浏览器。

## 用例 1：连续语音基线

1. 使用 RC003 连续执行 10 次短语音和 1 次至少 2 分钟的长语音。
2. 每次确认文字工具都收到完整输入，松开后尾音没有被截断。
3. 检查每条 `ATVV STREAM summary` 的 `enqueue_failures=0`，并确认最终出现 `AUDIO PLAYBACK drained`。

预期：无需主动 `MIC_OPEN`，`STREAM_START → AUDIO → STREAM_STOP` 每次都可用；没有 `AUDIO HEALTH stale` 或非预期重绑。

失败判定：任一次无声、首字或尾音丢失、缓冲持续不排空、出现 enqueue failure，或需要手动重新选择设备。

## 用例 1A：重启后音频选择丢失时的历史选择恢复

1. 在无线麦SayAll.app中明确选择 `MiRemoteV 2ch`，确认至少完成过一次音频配置或首次设置。
2. 退出并重新启动 App；在启动后的前 10 秒内记录 `AUDIO DEVICES startup`、`AUDIO SELECTION RECOVERY` 和 `AUDIO REBIND` 日志。
3. 不进入设置页重新选择设备，直接执行一次短语音并确认文字完整上屏。
4. 如需复现旧问题，可在测试偏好域中将当前选择置空，但保留历史选择；不要在真实用户偏好域中修改其他设置。

预期：

- 当前选择仍存在时，继续使用当前选择，不产生恢复候选日志。
- 当前选择为空且历史 `MiRemoteV 2ch` 仍被枚举到时，出现 `source=remembered_selection`，随后出现 `phase=completed result=restored`；语音无需手动重选即可工作。
- 没有历史 UID 但只有一个受支持虚拟设备时，出现 `source=unique_historical_candidate` 并成功恢复。
- 同时枚举 `MiRemoteV 2ch` 与 `BlackHole 2ch` 时不自动猜测，出现 `phase=skipped ... reason=multiple_supported_candidates`。
- 历史设备已不存在时不切换到其他设备，出现 `phase=skipped ... reason=remembered_device_unavailable`。

失败判定：启动后仍反复出现 `audio.output.none_selected`，恢复候选配置失败却没有 `phase=failed result=not_restored`，或必须重新进入设置页选择设备才能恢复。

## 用例 1B：运行中空音频选择的手动恢复

1. 保持遥控器已连接且已选择 `MiRemoteV 2ch`，在连接页“音频输出”选择“不输出语音”；确认卡片显示“语音异常”，底部状态行显示“不输出语音”而不是“语音已就绪”。
2. 不重启 App，按一次遥控器语音键：确认不会自动恢复旧设备，卡片仍为“语音异常”，日志出现 `AUDIO RECOVERY ignored ... no_selected_device` 或 `ATVV STREAM ... audio_output_unavailable`。
3. 在卡片点击“恢复语音”：
   - 预期：日志先出现 `REMOTE CARD_ACTION phase=requested action=recover_voice` 与 `AUDIO SELECTION RECOVERY phase=candidate source=remembered_selection|unique_historical_candidate ... trigger=user_recovery`；
   - 候选设备配置成功后出现 `AUDIO SELECTION RECOVERY phase=completed result=restored ... trigger=user_recovery`，无需重启即可完成一次短语音，卡片恢复“已连接”，底部状态行恢复“语音已就绪”。
4. 候选设备不可用或配置失败时（例如点击前设备刚消失）：保留原空选择，日志出现 `AUDIO SELECTION RECOVERY ... result=not_restored` 与具体 `reason=`，不得把选择写成其他设备。
5. 历史 `lastKnownAudioDeviceUID` 为物理扬声器等非虚拟输出时：确认不显示“恢复语音”，不会自动恢复或写回该物理设备；由用户在“音频输出”手动选择虚拟设备。本场景只验证不提供恢复入口（界面隐藏按钮时不一定产生恢复日志，不要求 `remembered_device_unsupported` 日志）。
6. 点击恢复后，在设备枚举返回前立即在“音频输出”选择另一设备（例如 `BlackHole 2ch`），随后再选择“不输出语音”：确认旧恢复请求被取消、不会再次配置或写回候选，日志出现 `AUDIO SELECTION RECOVERY ... result=not_restored reason=selection_changed`；最终保持“不输出语音”。
7. 点击恢复后在候选配置完成前立即在“音频输出”选择另一设备：以用户新选择为准，不写回候选，日志出现 `result=not_restored reason=selection_changed`。
8. 点击“恢复语音”后，在枚举完成、配置尚未完成时立即按遥控器语音键（或让第二台已配对遥控器就绪）：确认语音启动不会以空 UID 发起第二次配置，日志出现 `AUDIO HEALTH waiting_for_user_recovery`；恢复成功后语音复用该配置继续（已缓冲音频排空），恢复与语音都成功。
9. 空选择期间移除并恢复虚拟输出设备（或触发硬件变化）：确认设备列表刷新、恢复按钮同步消失/出现，且期间不会自动改回旧设备。
10. 若此前系统默认输入被应用回退到物理麦克风：点击“恢复语音”成功后确认出现虚拟输入恢复日志，系统默认输入回到虚拟设备。
11. 枚举或配置期间进入屏幕休眠/系统挂起：确认恢复请求被取消、记录 `result=not_restored reason=system_suspended`，不写回选择，迟到配置回调不会重新启动/持有音频；唤醒后保持原选择状态，由用户再次点击恢复或在“音频输出”手动选择。
12. 枚举超时边界（需注入或可控环境复现 CoreAudio 枚举卡死）：约 2 秒（`AudioEngineStartCoordinator.defaultTimeout`）后记录 `reason=device_enumeration_timeout`，恢复状态释放、按钮可再次操作，迟到枚举结果被忽略且不写回。
13. 检查诊断：音频输出选择变更出现 `AUDIO SELECTION phase=changed source=settings_picker changed=... before_empty=... after_empty=... interaction=pointer|keyboard|other|unknown`；显示器配置变化出现 `DISPLAY CHANGE phase=observed source=did_change_screen_parameters`；两者都不含设备 UID 或用户内容。

失败判定：语音键、唤醒或重连自动把空选择改回旧设备；点击“恢复语音”后仍无法恢复或把选择写成错误设备；枚举或配置期间改选设备/停用后仍被旧请求写回或重复配置；恢复配置期间按语音键/第二台遥控器就绪导致恢复与语音同时失败；恢复期间进入休眠后音频仍被重新启动或恢复仍写回；枚举卡死时恢复按钮永久失效；空选择时连接页仍显示“语音已就绪”；日志缺少 Picker 变更或显示器变化记录。

## 用例 2：播放器/路由异常后的自动恢复

1. 保持遥控器已连接，依次切换系统默认输入、默认输出，插拔 USB/蓝牙音频设备，并修改 MiRemoteV 2ch 可用的采样率设置。
2. 每次系统状态稳定后立即开始一次遥控器语音。
3. 检查日志是否先出现 `AUDIO HEALTH stale` 或 `AUDIO ENGINE configuration_changed`，随后出现成功的 `AUDIO REBIND finished`。

预期：首次语音开始前自动恢复，用户不需要进入设置页重新选择 MiRemoteV 2ch；恢复最多影响开始前的短暂等待，不丢弃已经开始的整段语音。

失败判定：日志仍把 `player_playing=false` 记为 healthy、语音缓冲显示 accepted 但工具无声、恢复循环，或必须手动重选设备。

## 用例 3：睡眠与锁屏唤醒

1. 遥控器已连接且语音基线正常时，让 Mac 睡眠至少 1 分钟后唤醒。
2. 重复锁屏、等待 1 分钟、解锁。
3. 每次唤醒或解锁后立即执行一次短语音，再执行一次 30 秒语音。

预期：语音开始门禁检测实时 engine/player/device 状态；如已 stale，先自动重绑再接收语音。全过程无需重新选择设备。

失败判定：唤醒后第一段或后续语音无声、App 显示就绪但 `player_playing=false`、反复重绑，或第三方工具必须重新选择输入。

## 用例 4：多语音来源

1. 断开实体遥控器，依次从 iPhone、Apple Watch、Web 开始和停止语音。
2. 每个来源重复 5 次短语音，并在来源之间完全停止后切换。
3. 制造一次音频路由变化后，再分别启动三个来源。

预期：每个来源开始前执行同一实时健康门禁；异常时成功重绑，来源互斥和停止逻辑保持不变。

失败判定：任一来源因缓存的旧 ready 状态无声、一个来源的恢复污染另一个来源、或停止后仍占用通道。

## 用例 5：第三方 App 缓存边界

1. 同时打开系统录音工具和第三方语音工具，都选择 MiRemoteV 2ch。
2. 触发用例 2 或用例 3 的音频变化，然后开始语音。
3. 比较两个消费者是否同时恢复；再把第三方工具改为系统默认输入复验。

预期：系统录音工具和第三方工具都恢复。如果只有第三方工具无声而系统录音正常，在该工具内重新选择输入并记录工具名称、版本和时间段。

失败判定：所有消费者都无声且宿主没有发现 stale，或宿主恢复后系统录音仍无声。

注意：只有单个第三方 App 持有旧输入流不代表宿主自动恢复失败；macOS 没有通用接口强制其他 App 重开输入流。

## 稳定功能回归

- 蓝牙最后一只遥控器断开后仍按原逻辑释放虚拟音频；另一只遥控器在线时不释放。
- RC001 短语音尾包完整；RC003 普通路径无需前置主动 `MIC_OPEN`。
- 测试音、长录音、Fn 轻触、iPhone/Watch/Web 语音均可开始和停止。
- 无任何语音来源时，硬件变化不会无条件重新占用 MiRemoteV 2ch。
- App 退出后不保留音频 IO；设置中的其他回环设备仍可选择。

## 日志收集

1. 复制 `~/Library/Logs/RemoteMic/runtime.log`，只保留测试时间段也可以。
2. 记录 Mac 型号、芯片、macOS、App 版本/Build、MiRemoteV 版本、遥控器型号和第三方工具版本。
3. 重点搜索：`AUDIO HEALTH`、`AUDIO ENGINE`、`AUDIO REBIND`、`AUDIO WRITE`、`ATVV STREAM summary`、`AUDIO PLAYBACK`。
4. 不提交语音内容；日志本身不应包含用户语音、设备身份凭据或 Token。

## 自动化、代理实测和用户实测边界

- 自动化验证 stopped-player 与错误设备绑定会被判定为不健康，并覆盖原有虚拟音频生命周期策略。
- 代理实测使用真实 AVFoundation 对象证明 `engine=true / player=false` 状态可达，但没有模拟真实 MiRemoteV HAL 或用户反馈机器。
- 睡眠唤醒、真实 CoreAudio 设备变化、RC001/RC003、iPhone、Apple Watch、Web、最终听感和第三方 App 收音必须按本手册进行真实环境验收。
