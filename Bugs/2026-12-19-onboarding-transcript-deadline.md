# Onboarding 语音测试等待文字窗口过短导致 Typeless 迟到文字仍判失败

## 范围与用户反馈

- 时间：2026-12-19
- 状态：候选修复完成，自动化与离屏截图通过；等待签名候选包真机复测
- 影响版本：最新 `main` `8ac4e6a4` 及此前使用 3 秒文字等待窗口的版本
- 涉及来源：移动来源（iPhone、Apple Watch、微信小程序、Android App）以及其他使用 Onboarding 语音测试的控制来源
- 涉及工具：Typeless 等第三方语音输入工具
- 用户反馈：Typeless 多次测试均在松开语音键超过 3 秒后才出现文字，但最终会出现。截图显示输入框已有“这是一个语音测试，看看声音行不行”，右侧“文字已经出现”仍未勾选，下方状态仍是“已收到声音，正在等待文字出现…”，核对卡同时显示红字“没有收到文字”。
- 证据来源：用户提供的 Onboarding 语音测试页截图和多次复测描述；本次会话没有 `runtime.log`，不能确认 Typeless 的精确出字耗时。

## 调查与根因

1. `Sources/RemoteMic/OnboardingView.swift` 的 `scheduleVoiceTranscriptDeadline` 在松开语音键后固定等待 3 秒。
2. 3 秒到期时，`FirstUseVoiceAttemptPolicy.terminalResultAfterSession`（`Sources/RemoteMic/FirstUseDiagnostics.swift`）在音频已送达、焦点正常但 `transcriptionAppeared == false` 且 `finalObservation == true` 时返回 `.externalToolNoCommit`。
3. `finishVoiceAttempt` 将 `voiceAttempt.phase` 置为 `.failed`、`result` 置为 `.externalToolNoCommit`；红字错误提示由 `voiceAttempt.result == .externalToolNoCommit` 显示。
4. 文字随后出现时，`.onChange(of: transcriptionAppeared)` 会再次调用 `finishVoiceAttempt(result: .passed)`，但 `finishVoiceAttempt` 只接受 `voiceAttempt.phase == .awaitingTranscript`，此时已经是 `.failed`，因此直接返回。
5. 右侧“文字已经出现”使用 `verifiedTranscriptionAppeared`，要求 `attemptPhase == .passed`，所以保持未勾选；状态文字因 `voiceSamplesReceived == true` 继续显示“已收到声音，正在等待文字出现…”。这与截图完全吻合。

移动 Fn 点按的停止流程在 `BridgeAppModel.finishPhoneVoiceStop` 中完成排空和停止点按后才结束语音会话，Onboarding 的等待窗口从之后开始计时。因此本次问题不是移动 Fn 点按或音频排空把 3 秒耗尽，而是 Typeless 自身出字时间超过 3 秒，触发了过短的 Onboarding 等待窗口。

## 修复

- `FirstUseVoiceAttemptPolicy` 新增 `transcriptDeadlineSeconds: TimeInterval = 10`，把松键后等待第三方工具提交文字的上限从 3 秒延长到 10 秒。
- `OnboardingView.scheduleVoiceTranscriptDeadline` 改用 `FirstUseVoiceAttemptPolicy.transcriptDeadlineSeconds`，不再硬编码 3 秒。
- 保持既有规则：终态失败后迟到文字不得重新点亮通过；失败后重试仍开始新的 attempt。未修改界面布局、文案、移动 Fn 点按、音频排空或 HID 路径。
- 新增 `OnboardingFlowTests.voiceTranscriptDeadlineAllowsSlowTypelessTranscription`，断言等待上限不小于 10 秒且 `OnboardingView` 使用该策略常量。
- 同步 `Testing/FirstRunOnboarding.md` 中的等待窗口描述。

## 验证

- 定向回归：`SAYALL_PRIVATE_PLATFORM_MODE=public swift test --disable-keychain --filter 'OnboardingFlowTests|OnboardingVoicePairingPlanTests'`：163 项、2 个套件通过。
- 构建与静态检查：`SAYALL_PRIVATE_PLATFORM_MODE=public swift build --disable-keychain` 通过；`scripts/test.sh` 50 项通过；治理与边界检查通过。
- 离屏截图：使用当前分支生产 `OnboardingView` 离屏入口生成受影响的语音测试页；详见 `Testing/FirstRunOnboarding.md` 和 `Screenshots/2026-12-19-onboarding-transcript-deadline/manifest.json`。

## 真机验证边界

自动化与离屏截图不能证明真实 Typeless 出字耗时、真实移动来源连接、音频链路或文字上屏。需要用官方签名、公证并 staple 的候选包重新执行：

1. 移动来源 + Typeless，确认松开后 3～10 秒内出现文字时“文字已经出现”自动勾选、“继续”可用，不再出现红字“没有收到文字”。
2. 持续超过 10 秒仍没有文字时，确认只出现一次失败原因；随后文字迟到不得重新点亮通过。
3. 真实 iPhone、Apple Watch、微信小程序、Android App 以及既有 Fn 点按、音频排空和普通遥控器路径回归。
