# 移动语音在 Typeless 模式下持续按住 Fn

- 时间：2026-12-16（首次记录并重新实现；原分析见已关闭的 PR #328、#170）
- 状态：候选修复完成，自动化通过；等待真实 iPhone、Apple Watch、微信小程序、Android App 与 Typeless 验收
- 影响范围：开启“语音键模拟 Fn 点按”后，从 iPhone、Apple Watch、微信小程序（云端通道）或 Android App（附近连接）发起的 Mac 端语音
- 功能点：移动语音、Typeless Fn 点按、虚拟音频、尾音排空
- 简单描述：移动音频能够进入虚拟音频设备，但 Mac 在整段会话中持续按住 Fn；Typeless 需要短按一次开始、再短按一次停止。

## 原始记录与证据

- 历史现场分析：[PR #328](https://github.com/HD838A/remote-mic-app/pull/328)（2026-09-01 创建，2026-12-09 关闭，未合入）替代 [PR #170](https://github.com/HD838A/remote-mic-app/pull/170)（作者 Keno0O，2026-08-23 创建，2026-09-10 关闭，未合入）。PR #328 的 `Bugs/2026-09-02-mobile-typeless-fn-hold.md` 记录旧现场日志：
  - `PHONE VOICE FN DOWN` → `MOBILE VOICE started source=iphone` → `MOBILE VOICE audio_summary ... enqueue_failures=0` → `PHONE VOICE FN UP` → `MOBILE VOICE stopped source=iphone`；
  - 音频统计有非零样本且无入队失败，证明采集、传输、解码和虚拟音频链路工作；错误集中在系统 Fn 从开始保持到停止。
- 本轮代码核对（`origin/main` `21d325adae6fe135d15c731264aadb9d899117b1`）：
  - `BridgeAppModel.startPhoneVoice(source:)` 只通过 `updateVoiceKeyState(streaming: true, forceSoftware: true, owner: .mobile)` 按下当前语音键；
  - `stopPhoneVoice` 只在音频排空后释放 `.mobile` owner；
  - `voiceFnTapModeEnabled` 只接入实体遥控器的 `voiceFnTapSession` 和 HID 映射路径，没有进入移动语音 start/receive/stop；
  - `MobileVoiceSource` 中 `.nearbyPhone`（iOS 与 Android App 共用附近连接通道）、`.nearbyWatch`、`.web`（微信小程序使用的云端通道，网页版已下线但旧浏览器协议保留兼容）都会经过同一移动语音入口；`.macMicrophone` 只送音，不应发送语音键事件。
- 证据缺口：本次会话没有新的移动来源 + Typeless 实机运行日志，也没有重新做真机复现；根因由上述历史日志、已关闭 PR 的失败实验和当前主线代码路径确认。自动化在模拟会话中验证事件顺序、pre-roll 和排空。

## 代码根因

移动语音入口把“开始”和“停止”直接映射为当前语音键的按下和释放，未复用 Typeless 所需的成对 Fn 点按状态机。`voiceFnTapModeEnabled` 为真时，实体遥控器路径由 `VoiceFnTapSessionController` 在目标就绪后开始一次 Fn 点按、播放音频、排空尾音后再结束一次 Fn 点按；移动语音没有接入这条路径，因此 Typeless 收到的是整段 Fn 长按，无法按点按语义开始或停止。

## 修复

- 新增 `Sources/RemoteMic/MobileVoiceInputSession.swift`：
  - 每次移动会话开始时快照 Tap/Hold 模式；
  - Fn 点按模式使用独立的 `VoiceFnTapSessionController`：等待 `VoiceInputDestinationCoordinator` 目标就绪、缓存开头音频、短按 Fn 开始、按顺序接收音频、排空尾音后短按 Fn 停止；
  - 移动 Fn 点按排空使用 `maximumDelay: nil` 自然排空，控制器安全上限为 8 秒（覆盖最长约 5 秒 pre-roll）；无排空回答时按 `completion=forced` 完成，迟到的排空回答或旧会话回调不会覆盖新会话结果；
  - 非 Fn 点按模式继续通过 `.mobile` owner 按下并释放当前语音键（Fn、左右 Command、左右 Option）；Hold 停止回调带 generation 校验，App 停止后的迟到排空不会释放新会话；
  - `.macMicrophone` 只送音，不发送任何 Fn 或修饰键；
  - 开始/结束点按失败时清理状态并允许下一次会话；`shutdown()` 释放保持的键并补齐已开始的 Fn 配对，不触发延迟重启的停止完成回调。
- 修改 `Sources/RemoteMic/BridgeAppModel.swift`：
  - 新增 `mobileVoiceInputSession` 接线和 App 停止清理；
  - `startPhoneVoice` 在 `source != .macMicrophone`、Fn/地球键模式且开启“语音键模拟 Fn 点按”时启用 Fn 点按；辅助功能未授权时同步拒绝开始并写 `accessibility_denied`；不要求实体遥控器已连接或其 HID 映射已中和；
  - Fn 点按模式增加单会话门禁：实体遥控器语音或 `voiceFnTapSession` 活动时移动语音返回 busy，移动 Fn 点按活动时实体遥控器语音被拒绝，避免两套 Fn 点按交错；
  - 移动 Fn 点按失败走独立 `handleMobileVoiceFnTapFailure`：不关闭全局 `voiceFnTapModeEnabled`、不改 HID 映射、不影响实体遥控器会话；开口失败时通知移动来源并结束当前会话，结束失败时由既有停止完成回调收尾；目标等待取消时同样通知并结束会话；
  - `stopPhoneVoice` 改为通过移动会话执行停止与排空，并保留 `finishPhoneVoiceStop` 中的会话生命周期、尾音排空、公开诊断和延迟重启语义；App 停止期间不再触发延迟重启；
  - `receivePhoneAudio` 改为经移动会话路由，新增 `enqueueMobileVoiceAudio` 记录实际入队、`route: .virtualAudioViaFnTap` 和 Mac 麦克风采集失败处理；
  - 日志补齐 `operation_id` / `mobile_operation_id`、`session_accepted` 与实际 `enqueued_samples`、`trigger=fn_tap|hold|none`、`MOBILE VOICE FN TAP edge=... phase=... result=... target_response=unknown`、`target_wait_cancelled` 和点按失败原因；不再用移动合成点按覆盖硬件 Fn 状态文案。
- 明确不做：不修改 iPhone、Apple Watch、微信小程序和 Android App 的客户端协议、PCM 格式、增益或来源互斥；不恢复网页版入口；不改变 HID 映射、实体遥控器 Fn 点按路径、设置项或 Mac 界面文案；失败结束沿用现有 `voiceEnded` 通知通道；不宣称未执行的真机验收。

## 自动化验证

- 定向回归：`SAYALL_PRIVATE_PLATFORM_MODE=public swift test --disable-keychain --filter 'MobileVoiceInputSessionTests|VoiceFnTapSessionControllerTests|MobileVoiceLifecycleTests|VirtualAudioConnectionLifecycleTests|WatchBluetoothVoiceJourneyTests|ATVVProtocolTests|OnboardingFlowTests/mobileControlPaths|MacMicrophoneInputTests'`：136 项、8 个 suite 通过。
- 全量回归：`SAYALL_PRIVATE_PLATFORM_MODE=public swift test --disable-keychain`：1831 项、130 个 suite；唯一失败为 `origin/main` 既有的 `LocalizationTests.readmesUseVersionIndependentMacDownloadEntries`（`README.md`、`README.en.md` 与 `LocalizationTests.swift` 均未在本分支修改，失败来自下载章节文案与旧断言不一致）；新增/更新的 `MobileVoiceInputSessionTests` 15 项全部通过。
- 本地构建：`SAYALL_PRIVATE_PLATFORM_MODE=public swift build --disable-keychain` 通过（仅有仓库既有 macOS API 弃用警告）。
- 静态检查：`git diff --check`、`bash scripts/verify-repository-governance.sh`、`zsh scripts/check-repository-boundaries.sh` 通过。

## 真机验证边界

自动化能证明 Mac 端事件顺序、目标延迟就绪、pre-roll、尾音排空、失败清理和会话清理；不能证明 Typeless 最终收到真实 Fn 事件、虚拟音频被实际识别或文字完整上屏。合入或发布前仍需使用官方 Developer ID 签名、公证候选，按 [`Testing/MobileTypelessFnTap.md`](../Testing/MobileTypelessFnTap.md) 覆盖：

1. iPhone、Apple Watch、微信小程序、Android App 各自的正常和极短语音；
2. Typeless 第一次会话成功、首字尾字完整、连续快速重启不交错；
3. 关闭 Fn 点按后豆包、微信输入法等长按工具继续工作；
4. 辅助功能撤销、目标等待取消、断线、断连和 App 退出后 Fn 不残留。
