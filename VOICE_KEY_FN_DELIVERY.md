# 语音键 Fn 投递路径技术研究

本文整理小米遥控器语音键产生 Fn 的两条路径：系统键盘过滤器的硬件映射，以及 SayAll 的软件注入。内容包括两条路径的差异、软件路径的时序、可以复用的部件、前提和已知边界。本文只描述机制与实现事实，不定义产品行为，也不是已批准的开发计划；实现状态见「当前实现」。

## 结论摘要

- 硬件映射把 `F5→Fn` 写入系统的 `UserKeyMapping`，Fn 由系统在按键瞬间发出。映射被外部改写，或系统没有按映射投递时，目标输入法收不到 Fn，语音不启动。
- 软件路径由 SayAll 发出 Fn。SayAll 把 `F5→0` 写入映射来丢弃物理键，再用合成事件注入 Fn。Fn 能否到达目标，不取决于系统是否按 `F5→Fn` 投递。
- 软件路径的主要部件已经存在。左 Option、右 Option、左 Command、右 Command 四种语音键模式使用的就是这条路径；Fn（软件）模式复用同一条链路，注入 Fn。
- Fn 长按模式下，苹果遥控器、iPhone、Apple Watch、网页版和 Chromecast 的语音已经由软件注入 Fn。
- 系统听写不接受合成 Fn。豆包在 macOS 27 arm64 上有间接实测，Intel 机器没有实测。
- 「先聚焦输入框，再开始语音」是可能的未来需求，不是本文的核心。
- PR #1296 已实现 `fn_software`（界面名称「Fn（软件）」）。默认仍是硬件 Fn。

## 两条路径

| 对比项 | 硬件路径（当前默认） | 软件路径 |
| --- | --- | --- |
| Fn 由谁发出 | 系统键盘过滤器 | SayAll 的合成事件 |
| 写入 `UserKeyMapping` 的内容 | `F5→Fn` | `F5→0` |
| Fn 的投递是否依赖 `F5→Fn` | 是 | 否 |
| 是否依赖映射写入 | 是 | 是。`F5→0` 没有写入全部匹配服务时，语音开始被拒绝，原因是 `voice_key_not_neutralized` |
| 需要辅助功能权限 | 否 | 是 |
| 映射失效时的表现 | F5 泄漏到前台 App，语音不启动 | Fn 照常由 SayAll 发出；漏出的 F5 目前没有拦截，可能在前台 App 触发 F5 动作 |
| 系统听写能否响应 | 能 | macOS 27 上不能 |
| 豆包能否响应 | 能 | macOS 27 arm64 上有间接实测；Intel 机器没有实测 |

## 软件路径的时序

小米遥控器的语音会话由 ATVV 流事件驱动。HID 报告的按键边沿只用于诊断和重连，不驱动会话。

| 顺序 | 事件 | 说明 |
| --- | --- | --- |
| 1 | 遥控器发出 ATVV `STREAM_START`，音频开始到达 | SayAll 在这里开始会话 |
| 2 | SayAll 确认 `F5→0` 已生效 | 判断入口是 `canStartBluetoothVoice` |
| 3 | SayAll 注入 Fn 按下 | 修饰键模式在注入前准备输入源，并把输入源就绪前的音频先缓冲 |
| 4 | SayAll 把音频送到虚拟麦克风 | |
| 5 | 遥控器发出 ATVV `STREAM_STOP` | |
| 6 | SayAll 注入 Fn 松开 | 合成按键必须有配对的松开，否则系统认为 Fn 一直被按住 |

松开事件丢失时，会话在遥控器超时后结束，超时约为 60 秒。

## 仓库里可以复用的部件

| 部件 | 位置 | 作用 |
| --- | --- | --- |
| 注入 Fn 或修饰键 | `KeyboardInjector.swift` 的 `setVoiceKeyPressed`、`postKeyState` | 发出按下或松开。事件带合成标记 `syntheticEventMarker` |
| 软件路径入口 | `BridgeAppModel.swift` 的 `updateVoiceKeyState(forceSoftware:)` | `forceSoftware` 为真，或模式不使用硬件映射时，走软件注入 |
| 丢弃物理键 | `RemoteVoiceFunctionMapper.swift` 的 `neutralRemoteVoiceKey` | 写入 `F5→0`。全部匹配服务写入成功才算中和 |
| 开始会话的门禁 | `BridgeAppModel.swift` 的 `canStartBluetoothVoice` | 硬件 Fn 模式直接放行。其他模式要求物理键已中和 |
| 注入前的准备 | `updateVoiceKeyState` 的修饰键分支 | 准备输入源，并缓冲输入源就绪前的音频 |
| Fn 点按会话 | `VoiceFnTapSessionController.swift` | 注入一次 Fn 点按，并缓冲 Fn 点按之前的音频 |
| 目标就绪等待 | `VoiceInputDestinationCoordinator.swift` | 等目标输入框获得焦点后再开始 Fn 点按，最长等待 5 秒 |
| 原生事件拦截 | `KeyboardEventSuppressor.swift` 的 `arm`、`prearm` | 吞掉预期内的原生按键事件；当前只登记普通按键，不包含语音键 F5 |
| 原始按键边沿 | `HIDRemoteMonitor.swift` 的 `HID VOICE_USAGE` 日志 | 报告语音键的按下和松开 |

## 已经使用软件注入 Fn 的来源

| 来源 | 位置 | 说明 |
| --- | --- | --- |
| 苹果遥控器 | `updateVoiceKeyState`，`owner: .appleRemote` | `forceSoftware` 为真，语音期间注入 Fn 长按 |
| iPhone、Apple Watch、网页版 | `updateVoiceKeyState`，`owner: .mobile` | Fn 长按模式下注入 Fn 长按 |
| Chromecast | `beginChromecastFunctionKeyDrive` | 按配置注入 Fn 长按或 Fn 点按 |
| 小米遥控器的排队重放 | `startBluetoothVoice(replayReleasedVoiceKey:)` | 物理键已经松开时，用软件补发 Fn 的按下和松开 |
| Fn（软件）模式 | `updateVoiceKeyState` | 小米遥控器的 Fn 长按形态；映射中和后注入 Fn |
| 四种修饰键模式 | `updateVoiceKeyState` | 与上面同一条链路，注入的是 Command 或 Option |

## Fn 长按模式与现有软件路径的差别

| 项目 | 现状 |
| --- | --- |
| 映射内容 | Fn 长按模式写 `F5→Fn`。Fn（软件）、修饰键模式和 Fn 点按模式写 `F5→0` |
| 开始会话的门禁 | `canStartBluetoothVoice` 对硬件 Fn 模式直接放行，对其他模式要求物理键已中和 |
| 回退 | 修饰键模式中和失败时回退到 Fn 模式，日志是 `mode_fallback reason=voice_mapping_failed`。辅助功能权限不足时不注入，状态是 `mode_pending_permission_and_mapping` |
| 漏出的 F5 | `F5→0` 没有生效时，F5 会到达会话 tap。会话 tap 只在「自定义映射」开启时运行 |

## 前提与风险

| 项目 | 状态 | 说明 |
| --- | --- | --- |
| 辅助功能权限 | 必须 | Fn 模式现在不要求该权限，见 `VoiceKeyMode.requiresAccessibility`。软件路径必须先取得 |
| 豆包接受合成 Fn | 部分实测 | 见「验证状态」 |
| 系统听写 | 不接受 | macOS 27 忽略合成 Fn，见 PR #936。使用系统听写的用户必须保留硬件路径 |
| 会话 tap | 条件运行 | 只在「自定义映射」开启时启动，见 `HIDRemoteMonitor` 的 `customMappingEnabled` 分支。即使开启，也不登记语音键 F5，不能拦截漏出的 F5 |
| 原生事件早到 | 已有处理 | Intel 上，原生按键事件比主线程处理 HID 报告早 200 到 250 毫秒。`prearm` 在报告线程提前登记 |
| 外部改写映射 | 风险 | 软件路径运行时，外部进程如果把 F5 改回 Fn，物理 Fn 和合成 Fn 会同时出现。这是按机制得出的结论，没有实测。PR #1285 因此没有加入软件 Fn 兜底 |
| 回读不等于投递 | 已知 | `UserKeyMapping` 回读一致，不代表系统按这张表投递。见 PR #982 和 issue #1294 |

## 当前实现

PR #1296 新增 `VoiceKeyMode.functionSoftware`（原始值 `fn_software`，界面名称「Fn（软件）」）。选择后：

- 映射写 `F5→0`。全部匹配服务的写入和回读都成功才允许开始语音；否则拒绝，并记录 `voice_key_not_neutralized`。回读仍不匹配时记录 `voice_key_neutralization_unconfirmed`。
- 语音会话开始时注入带 `maskSecondaryFn` 的合成 Fn 按下，结束时注入配对松开。日志为 `VOICE KEY fn_submit mode=fn_software`。
- 需要辅助功能权限。权限不足时注入失败，本次语音被拒绝。映射中和失败时保留用户选择并等待恢复；只有修饰键模式才按既有策略回退到硬件 Fn。
- Fn 点按与 Fn（软件）互斥；切到 Fn（软件）会关闭 Fn 点按。
- 切换时中和未确认的，选择保留；第一次按压会被拒绝，`STREAM_START` 的重写只对下一次按压生效。日志为 `ATVV STREAM rejected reason=voice_key_neutralization_unconfirmed`。
- 启动同时要求本次按压前已确认、本次启动后的服务复核通过，且两次确认来自同一组 HID 服务。HID 服务重新枚举后旧确认失效；即使本次重写成功，第一次按压仍会被拒绝，下一次按压才使用新服务。队列回放使用每一条入队时保存的按压状态。
- 默认仍为 `fn`。系统听写继续使用硬件 Fn。
- 已知边界：会话 tap 不登记语音键 F5。无论「自定义映射」是否开启，`F5→0` 未生效时 F5 都可能漏到前台 App。外部进程把 F5 写回 Fn 时，物理 Fn 和合成 Fn 可能重复。
- 已知边界：旧版本导入包含 `fn_software` 的配置备份会在 `voiceKeyMode` 解码失败并拒绝整份导入。需要降级的用户应保留升级前的备份。

## 验证状态

| 项目 | 结果 | 依据 |
| --- | --- | --- |
| 右 Option 模式的语音可以使用 | 通过 | 用户 2026-12-05 确认 |
| 豆包接受软件注入的 Fn 长按 | 间接通过 | macOS 27 arm64。同一台机器上苹果遥控器语音正常，见 [`Bugs/2026-12-03-voice-key-mapping-neutralized-externally.md`](Bugs/2026-12-03-voice-key-mapping-neutralized-externally.md)。苹果遥控器走软件 Fn 注入 |
| Typeless 接受合成 Fn 点按 | 在用 | Fn 点按模式 |
| 系统听写接受合成 Fn | 不通过 | macOS 27.0.1，见 PR #936 |
| Fn（软件）键码、注入、日志与权限门禁 | 自动化通过 | `VoiceKeyModeTests`、`RemoteVoiceFunctionMapperTests`、`VoiceMappingHealthPolicyTests`、`SettingsPageRegressionTests` |
| 小米遥控器、Fn 长按模式、合成 Fn、豆包 | 未实测 | Intel 和 Apple Silicon 各需要一次真机验证 |

## 可能的未来需求

「按语音键后，先把焦点放到目标输入框，再开始语音」是一个可能的未来需求。它没有立项，也不是本文的核心。

- 硬件映射下，系统在物理按键的瞬间发出 Fn。SayAll 不能把 Fn 延迟到聚焦之后。
- 软件路径下，Fn 由 SayAll 发出。顺序可以改为先聚焦，再注入 Fn。
- 仓库已有相近的机制。`VoiceInputDestinationCoordinator` 在「打开 App」动作之后等待目标输入框就绪，再开始 Fn 点按会话。等待期间的音频先缓冲，就绪后送出。它目前只接 Fn 点按模式，见 [`feature/voice-input-destination-readiness/README.md`](feature/voice-input-destination-readiness/README.md)。
- 聚焦耗时没有针对语音键的实测。`focusFrontmostComposer` 最多重试 12 次。Electron 应用的辅助功能树建树需要 1 到 2 秒，见 [`Bugs/2026-08-22-electron-composer-focus-needs-manual-accessibility.md`](Bugs/2026-08-22-electron-composer-focus-needs-manual-accessibility.md)。现场记录过「打开 App」到聚焦成功相差 2 到 3 秒，见 [`feature/voice-input-destination-readiness/development.md`](feature/voice-input-destination-readiness/development.md)。
- 现行 [`AGENTS.md`](AGENTS.md#语音键响应与手势边界) 规定，聚焦输入框不得绑定到语音键。这个需求立项前，需要先决定是否修订这条规则。
- 先聚焦会推迟 Fn 按下和首字。[`AGENTS.md`](AGENTS.md#跨硬件语音音频完整性规范) 要求实测并记录从硬件按下到首个有效 PCM 和首字的耗时。

## 相关文档

- 语音键触发方式与 Fn 映射：[`TECHNICAL.md`](TECHNICAL.md#语音键触发方式与-fn-映射)
- macOS Fn 层与修饰键标志位：[`MACOS_FUNCTION_LAYER.md`](MACOS_FUNCTION_LAYER.md)
- 语音键各模式的测试手册：[`Testing/VoiceKeyModes.md`](Testing/VoiceKeyModes.md)
- 注入 Fn 无法驱动系统听写的实测：[PR #936](https://github.com/HD838A/remote-mic-app/pull/936)
- 语音键问题的汇总与调查顺序：[issue #1295](https://github.com/HD838A/remote-mic-app/issues/1295)
- 保留硬件映射的候选修复：[PR #1297](https://github.com/HD838A/remote-mic-app/pull/1297)
