---
title: 语音键软件 Fn 方案与「先聚焦输入框」的前提
template: doc
subtitle: 方案 2 总结，以及新功能为什么需要它
source: 依据 issue #1295、#1294、#1289 与仓库代码
---
方案 2 让语音键不再依赖系统映射。Fn 由 SayAll 在软件层发出。
「先聚焦输入框，再开始语音」的功能需要这个能力。硬件映射会在按键瞬间把 Fn 交给系统，App 来不及先聚焦。
方案 1 保留硬件路径，已单独实现。本页只说明方案 2。

## 一、两条路径

```flow LR
遥控器 -> 系统键盘过滤器: F5 报告
系统键盘过滤器 --> 输入法: 硬件路径，发出 Fn 边沿
系统键盘过滤器 --> SayAll: 映射未生效时，F5 到达会话 tap
SayAll --> 输入法: 软件路径，发出合成 Fn
```

| 对比项 | 硬件路径（当前默认） | 软件路径（方案 2） |
| --- | --- | --- |
| Fn 由谁发出 | 系统键盘过滤器 | SayAll 合成事件 |
| 依赖 `UserKeyMapping` | 是 | 否 |
| 需要辅助功能权限 | 否 | 是 |
| 系统听写能否响应 | 能 | macOS 27 上不能 |
| 第三方输入法能否响应 | 能 | Typeless 已在用，豆包没有实测 |
| 映射失效时的表现 | F5 泄漏，语音不启动 | 不受映射影响 |

软件路径仍会写入 `F5→0` 来丢弃物理键。写入失效时，由会话 tap 拦截漏出的 F5。

## 二、软件路径的时序

```sequence
遥控器 -> SayAll: HID 报告，语音键按下
遥控器 -> SayAll: ATVV 音频开始
SayAll -> 目标App: 聚焦输入框（新功能）
SayAll --> 输入法: 合成 Fn 按下
SayAll -> 虚拟麦克风: 送出缓冲的音频
遥控器 -> SayAll: HID 报告，语音键松开
SayAll --> 输入法: 合成 Fn 松开
```

Fn 按下和松开都由 HID 原始报告决定。这样时序不依赖系统映射。

## 三、仓库里已有的部件

| 部件 | 位置 | 用途 |
| --- | --- | --- |
| Fn 合成事件 | `KeyboardInjector.setVoiceKeyPressed`，KeyboardInjector.swift:520 | 发出 Fn 按下或松开，并带合成标记 |
| 软件路径开关 | `updateVoiceKeyState(forceSoftware:)`，BridgeAppModel.swift:11346 | Fn 模式下参数为真时改走软件注入 |
| Fn 点按模式 | `VoiceFnTapSessionController.swift` | 丢弃物理键，注入一次 Fn，并缓冲按下前的音频 |
| 拦截账本 | `KeyboardEventSuppressor.arm`，KeyboardEventSuppressor.swift:258 | 吞掉按住期间的重复事件和松开事件 |
| 原始按键边沿 | `HID VOICE_USAGE`，HIDRemoteMonitor.swift:1658 | 报告语音键按下和松开 |
| 聚焦输入框 | `KeyboardInjector.captureFocusedAccessibilityTarget`，KeyboardInjector.swift:1656 | 用辅助功能定位目标 App 的输入框 |

## 四、需要新增的部分

1. 收到语音键按下的 HID 报告后，先聚焦，再注入 Fn 按下。
2. 收到松开报告后，注入 Fn 松开。
3. 松开报告丢失时，用遥控器的 60 秒超时结束语音。
4. 映射失效时，F5 会到达会话 tap。账本要吞掉它的按下、重复和松开。
5. 同一时间只允许一条路径发出 Fn。走软件路径时，物理键不能再产生 Fn。
6. 没有辅助功能权限时不能注入。此时退回硬件路径，并提示用户。

## 五、前提与风险

| 项目 | 状态 | 说明 |
| --- | --- | --- |
| 辅助功能权限 | warn | Fn 模式现在不要求该权限，见 VoiceKeyMode.swift:46。软件路径必须先取得。 |
| 豆包接受合成 Fn | warn | 没有实测。同机的右 Option 注入可用。 |
| 系统听写 | no | macOS 27 忽略合成 Fn，见 PR #936。这类用户必须保留硬件路径。 |
| 会话 tap | warn | 只在自定义映射开启时运行，见 HIDRemoteMonitor.swift:654。 |
| 原生事件早到 | warn | 音量键的原生事件比主线程处理报告早 200–250 ms。首次按下可能漏出一个 F5。 |
| 重复触发 | warn | PR #1285 不做软件 Fn，理由是避免与物理 Fn 重复。本方案要先保证物理键不产生 Fn。 |

## 六、「先聚焦输入框」为什么需要软件路径

硬件映射下，系统在物理按键的瞬间发出 Fn 按下。
SayAll 收到 HID 报告的时间与此几乎相同。
聚焦需要时间，具体耗时没有实测，量级估计为几十毫秒到几百毫秒。
Fn 会先到达当时的前台 App。目标输入法不会把它绑定到新的输入框。

软件路径下，SayAll 决定 Fn 何时发出。它先完成聚焦，再注入 Fn。

设计要点：

- 聚焦要有时限。超时后放弃语音，还是照常注入 Fn，需要产品决定。
- 音频要先缓冲。遥控器在按键时就开始送音频。Fn 按下之前的音频要缓冲，聚焦完成后送出。`VoiceFnTapSessionController` 已有同样的缓冲。
- 聚焦完成前按键已松开。此时取消本次语音，不发 Fn。
- 目标 App 没有输入框。按聚焦失败处理。
- 没有辅助功能权限。退回硬件路径，不提供聚焦。

## 七、状态机

```state LR
[*] -> Idle
Idle -> Focusing: 语音键按下
Focusing -> FnHeld: 聚焦完成，注入 Fn 按下
Focusing -> Idle: 聚焦失败，或按键提前松开
FnHeld -> FnHeld: 持续送出音频
FnHeld -> Releasing: 语音键松开，或遥控器超时
Releasing -> Idle: 注入 Fn 松开，排空尾部音频
FnHeld -> Idle: 设备断开或 App 退出，强制注入 Fn 松开
```

每次离开 FnHeld 都必须发出 Fn 松开。否则系统会认为 Fn 一直被按住。

## 八、验证计划

1. 在 Intel、macOS 14、豆包长按模式下，确认合成 Fn 能启动语音。
2. 在 macOS 27 上重复上一步，区分第三方输入法和系统听写。
3. 未授权辅助功能时，确认语音键仍走硬件路径。
4. 映射失效时，在 TextEdit 确认输入框里没有 F5 产生的字符。
5. 连续快按、长按 60 秒、录音中断开遥控器，确认每次 Fn 都能松开。
6. 硬件路径正常时，确认每次按压只出现一次 Fn。

## 九、待定事项

- 软件路径是默认开启，还是只在映射失效时启用。
- 聚焦超时后的行为。
- 聚焦哪个目标：上次的输入框，还是用户指定的 App。
- 是否继续保留 `F5→Fn`，作为硬件路径的默认映射。
