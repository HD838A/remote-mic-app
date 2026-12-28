---
title: 苹果与小米遥控器按下即说丢首字：宿主语音路径缺少预卷
template: doc
subtitle: 调查记录与修复方案；本 PR 暂不开发
source: 2026-12-28 本机现场日志 · 无线麦 SayAll 2.1.5 (700) · macOS 27.3
---
苹果与小米遥控器都会在按下即说时丢失开头约 1～3 个字。宿主收到的样本、播放计数和回眸录音完整。丢失发生在写入 SayAll 虚拟音频设备之后、豆包输入法打开输入流之前。

- 时间：2026-12-28
- 状态：调查完成；根因方向已确认；修复方案待评审，暂不开发
- 影响范围：macOS 27.3 arm64；无线麦 SayAll 2.1.5（build 700）；Apple Siri Remote A2854 与小米 RC003；豆包输入法；虚拟音频设备 SayAll（UID `MiRemoteV2ch_UID`）
- 功能点：Apple Remote 与 ATVV 语音路径、软件 Fn、虚拟音频投递、首字完整性
- 简单描述：按下即说时，两个遥控器都会把开头 1～3 个字丢在虚拟声卡写入与豆包开读之间。
- 原始记录：2026-12-28 20:15～20:17 CST 本机脱敏 `.rmlog`；解密与离线比对只在本地完成，未入库。

## 结论

苹果与小米链路共用同一段宿主路径：切输入源、固定 120ms 稳定等待、合成 Fn、直接写入 SayAll 虚拟音频设备。两条路径都没有预卷缓冲。只有 Chromecast 路径有 0.5 秒预卷。

SayAll 虚拟音频设备是 BlackHole 类环回设备，没有回放缓冲。豆包输入法从收到语音键到打开输入流需要 0～0.7 秒。开读前写入虚拟声卡的音频直接消失。按下即说的开头语音正好落入这个窗口。

设备和日志显示名为 SayAll。`MiRemoteV2ch` 是驱动与 UID 的兼容标识。日志里的 `route=MiRemoteV_2ch` 与 `device=MiRemoteV_2ch` 是兼容字段。

Apple Remote 在 Fn 后 67～132ms 写入首批音频；小米 RC003 在 Fn 后 15ms 就会写入首批音频。用户等待 0.8～1.4 秒再说话时，归档文本与录音一致。较早开口的会话会丢字。

本问题不是 [2026-11-24 RC003 起始空洞](./2026-11-24-rc003-early-stream-gap-first-word.md)。那条记录描述 ATVV 回调之间的音频空洞。本条中宿主计数和原始录音都完整，预卷也不能补回遥控器没有发送的音频。

## 证据

| 观察 | 结果 |
| --- | --- |
| 苹果 20:16:09 按键到 Fn | 127 ms；输入源切换 + 120 ms settle |
| 苹果 20:16:09 Fn 到首批音频 | 85 ms；先 `capture=started` 再路由首包 |
| 苹果 20:16:09 样本账目 | `received = scheduled = played = 93760`；`enqueue_failures=0`；`interrupted_samples=0` |
| 苹果 20:16:09 录音与文本 | 录音 5860 ms；开头多约 2 个汉字（含标点 3 字符）；最终文本缺失这 3 个字符 |
| 苹果 20:16:09 字段长度 | 最大 `+16`、最终 `+13`、`text_decreases=1` |
| 苹果其余归档会话 | 20:15:37、20:15:43、20:15:49、20:16:02、20:17:08 的文本与录音基本一致 |
| 小米 20:16:51 时间线 | 遥控器发起 51.498；会话 51.586；settle 170 ms；Fn 51.759；首批音频 51.774 |
| 小米 20:16:51 样本账目 | 录音 6195 ms、99120 样本；`dropped_*=0`；`enqueue_failures=0`；`interrupted_samples=0` |
| 小米 20:16:51 文本 | 首次文本变化 4.807 s；字段 8→22；录音前半段未完整上屏 |
| 小米 20:16:51 归档 | `discontinuous_after_finish` 取消；Transcripts 无记录 |
| 小米 20:03:52 | 首次文本变化 1.779 s；字段 8→15；录音识别约 17 字符（含标点）；取消归档 |

录音与文本比对使用本地离线识别，只比较字符数和首尾差异。日志不记录用户语音或输入框内容。

## 日志边界

已确认的事实有三项。宿主接收、播放和录音计数完整。原始录音包含最终文本缺失的开头语音。苹果与小米路径都直接入队，没有预卷。

未确认的有两项。SayAll 日志无法观察豆包何时打开输入流。20:16:09 的字段长度先到 `+16` 再落到 `+13`，只能证明 3 个字符在上屏过程中被移除。日志不能区分「豆包未读到开头」或「豆包读到后改写」。

## 机制

```flow LR
remote_button -> source_switch: 按键 down
source_switch -> fn_down: 切输入源 + 120ms settle
fn_down -> capture_start: 合成 Fn 后调用 beginCapture
capture_start -> virtual_write: 首批音频写入 SayAll 虚拟音频设备
virtual_write -> doubao_open: 豆包打开输入流 0~0.7s
doubao_open -> discard: 开读前的写入被丢弃
discard -> later_audio: 只识别后续语音
```

代码位置：

- `BridgeAppModel.swift:8842`、`:8937`、`:8967`：Apple Remote 先完成输入源切换和合成 Fn，再调用 `beginCapture()`。
- `BridgeAppModel.swift:9840`：`softwareFnSourceSettleMilliseconds = 120`。
- `BridgeAppModel.swift:9256`：`receiveAppleRemoteAudio` 直接调用 `audioOutput.enqueue`。
- `BridgeAppModel.swift:10326`：`routeBluetoothVoiceSamples` 在非 fn_tap 路径直接入队。
- `BridgeAppModel.swift:13686`、`:14353`：Chromecast 路径的 0.5 秒预卷与原因注释。
- 提交 `9a2bb494`：Chromecast 预卷修复，记录豆包开读窗口 0～0.7 秒。

## 修复方案（暂不开发）

### R1 预卷缓冲（首选）

复用 Chromecast 的预卷思路，并覆盖 Apple Remote 与小米 hold 路径。

- 会话开头 0.4～0.6 秒音频先存入宿主内存。
- 窗口到期后，按顺序排入 `AVAudioPlayerNode`。
- 录音资产仍从第一帧写入，保证回眸录音完整。
- 短会话在停止路径先排入预卷，再走自然排空。
- 新会话、取消和断连必须清空预卷，避免旧 generation 串入。
- 新增 `AUDIO PREROLL` 日志，只记录 source、generation、批次、样本数和等待毫秒。

代价是上屏整体晚约 0.5 秒。这与 `Testing/HardwareVoiceAudioContract.md` 的「首字尽快」要求需要产品决策。修复前必须测量首字延迟，并确认延长后的延迟可以接受。

### R2 提前采集（与 R1 配合）

Apple Remote 应在收到 Siri 按键 down 时立即调用 `beginCapture()`。当前实现要等输入源切换、120ms settle 和合成 Fn 完成，耗时 143～305ms。用户按下即说时，最前面约 0.15～0.3 秒连录音里也没有。

小米 RC003 的 ATVV 流可能在语音会话开始前就已到达。应尽早接收并缓冲，再交给预卷。不得丢包、重排或缩短音频。

### R3 自适应放行（可选）

如果 CoreAudio 能可靠观察 `MiRemoteV2ch_UID` 的外部输入流活动，可在读端打开时立即放行预卷。相关思路见 Draft PR #1453。不可用时，回退到固定窗口。此方案先做实验，不纳入首轮修复。

### 明确不做

- 不修改遥控器协议、固件或按键逻辑。
- 不修改 Fn 时序和输入源切换规则。
- 不读取豆包或其他 App 的私有文件与进程状态。
- 不插入静音样本，不伪造音频，不用 flush 丢尾音。
- 不修改 Chromecast 既有预卷行为。
- 不在本 PR 修改代码、测试、版本、Tag 或发布流程。

### 计划修改的文件

| 文件 | 计划 |
| --- | --- |
| `Sources/RemoteMic/BridgeAppModel.swift` | 抽出共享预卷缓冲；接入 Apple Remote 与小米非 fn_tap 路径；提前 Apple 采集 |
| `Tests/RemoteMicTests/` | 新增预卷顺序、generation 隔离、短会话停止、快速重按与取消用例 |
| `Testing/HardwareVoiceAudioContract.md` 相关手册 | 补充预卷后的首字延迟测量与真机验收步骤 |

## 验收计划

| 用例 | 观察 | 通过标准 |
| --- | --- | --- |
| 苹果按下即说 ×10 | 录音与最终文本首字 | 开头不丢字；首字延迟在批准范围内 |
| 苹果等待 1 秒再说 ×10 | 录音与最终文本首字 | 开头不丢字；与修复前一致 |
| 小米按下即说 ×10 | 录音与最终文本首字 | 开头不丢字；首字延迟在批准范围内 |
| 小米等待 1 秒再说 ×10 | 录音与最终文本首字 | 开头不丢字；与修复前一致 |
| 极短会话 <0.3 秒 | 预卷与停止排空 | 不丢首字，不丢尾字 |
| 快速连续两句 | 旧会话排空时再次按下 | 第二段首字完整，无旧 generation 串入 |
| 取消与断连 | 预卷清理 | 不残留，不阻塞下一次会话 |
| fn_tap 与 Chromecast 回归 | 既有预卷与投递 | 行为不变，无重复预卷 |

验收时必须记录 `trigger_down_to_first_pcm_ms`、首次文本变化时间、`AUDIO PREROLL`、`TRANSCRIPT CAPTURE` 与 `RECORDING ASSET`。正常结束必须满足 `completion=normal`、`interrupted_samples=0`、`pending_samples=0`。单元测试、构建与模拟不能替代两只真实遥控器和豆包真机验收。

## 未覆盖边界

- 样本来自一台 Mac、一只 A2854、一只 RC003、无线麦 SayAll 2.1.5（700）和 macOS 27.3。
- 豆包版本和开读时刻不在 SayAll 日志中。
- 20:16:09 不能区分「未读到」与「读到后改写」。
- 小米 20:16:51 因字段不连续取消，没有归档文本。
- 本 PR 只记录调查与方案，不包含修复与修复验证。
