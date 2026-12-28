# Onboarding 语音测试页把工具侧“按一下”显示成小米遥控器操作

## 范围与用户反馈

- 影响版本：2026-10-24 引入语音测试核对卡手势文案后的公开版本。
- 涉及硬件：只能按住说话的小米遥控器（RC001 / RC003）和苹果遥控器。
- 涉及工具：Typeless、Vokie，以及保存过“按一次”绑定的其他语音工具。
- 用户反馈：小米遥控器不支持“按一下开始、再按一下结束”，但语音测试页顶部显示“按一下语音键开始说话，再按一下结束”；下方第一条勾选显示“我已把其他语音工具设为‘按一下开始，再按一下结束’”，并显示“遥控器只能按住，无线麦 SayAll 会换算成一次点按”的小字。
- 证据来源：用户提供的 Onboarding 语音测试页截图。截图显示小米遥控器图、其他语音工具、顶部按一下提示、第一条按一下勾选项、桥接小字，以及“文字已经出现”未完成。截图未包含运行日志或第三方工具内部状态。

## 调查与根因

1. `OnboardingControlSource.supportedGestureModes` 对 `.xiaomiRemote` 和 `.siriRemote` 只有 `[.hold]`（`Sources/RemoteMic/OnboardingFlow.swift`）。
2. 配对计划 `OnboardingVoicePairingPlan` 的 `binding.gestureMode` 描述的是语音工具侧设置。只能按住来源配合按一次工具时会生成 `.toggle` 绑定并启用 `fnTapModeEnabled`。实际遥控器仍是按下开始、松开结束；SayAll 在开始和结束时各注入一次 Fn 点按（`VoiceFnTapSessionController`、`connection.voice_fn_tap.hint`）。
3. `OnboardingView.voiceGestureInstruction` 原先直接使用 `plan.binding.gestureMode`（`Sources/RemoteMic/OnboardingView.swift`），所以桥接场景把工具侧的 `.toggle` 渲染成用户操作提示：
   - `OnboardingVoiceGesturePrompt.text(for: .toggle, ...)` 返回“按一下语音键开始说话，再按一下结束”。
   - 这与同一页面桥接小字“遥控器只能按住”以及小米遥控器实际能力矛盾。
4. 失败恢复提示使用 `effectivePreferredGesture`，与顶部提示不是同一来源，同样存在显示工具侧手势的风险。
5. 现有测试 `voiceTestGestureCheckboxFollowsTheResolvedGesture` 只断言顶部提示和勾选同源于 `binding.gestureMode`，没有覆盖“来源只支持按住时用户操作提示必须为按住”。

根因确认：错误来自展示层把“工具侧手势”当成“控制设备操作手势”，不是小米遥控器能力判断错误，也不是配对计划启用了错误的 Fn 点按转换。

## 修复

- `OnboardingVoicePairingPlan` 新增 `controlGestureMode`：控制来源只支持一种手势时返回该来源手势（小米与苹果遥控器固定 `.hold`），支持两种手势时跟随 `binding.gestureMode`。
- `voiceGestureInstruction` 与失败恢复提示改用 `controlGestureMode`；顶部显示“按住语音键说话，说完松开”。
- 第一条勾选继续使用 `binding.gestureMode` 确认语音工具内部设置；桥接小字继续解释 SayAll 把按住换算为一次点按。这是工具侧要求，不表示遥控器可以按一下开始、再按一下结束。
- 新增回归测试：
  - `holdOnlyRemoteShowsHoldInstructionWhileToolCheckboxStaysToggle`：覆盖小米遥控器 + Typeless、其他工具 + “按一次”偏好、其他工具 + 已验证 Fn toggle 绑定、Web 来源保留按一下。
  - 更新 `voiceTestGestureCheckboxFollowsTheResolvedGesture`：断言顶部提示使用控制侧手势，恢复提示使用同一来源。

## 验证

- `swift build --disable-keychain`：通过。
- `swift test --disable-keychain --filter 'OnboardingFlowTests|OnboardingVoicePairingPlanTests|LocalizationTests'`：164 项、4 个套件通过。
- 生产离屏截图：使用 `REMOTE_MIC_ONBOARDING_SCREENSHOT_VOICE_TOOL=other`、`REMOTE_MIC_ONBOARDING_SCREENSHOT_CONTROL_SOURCE=xiaomi_remote`、`REMOTE_MIC_ONBOARDING_SCREENSHOT_PREFERRED_GESTURE=toggle` 验证截图场景；中文浅色/深色、英文浅色/深色 `07-voice-test.png` 均显示“按住语音键说话，说完松开”或对应英文，不显示“按一下语音键开始说话，再按一下结束”，并保留第一条按一下勾选与桥接小字。截图与哈希记录在 `Testing/FirstRunOnboarding.md`。

## 验证边界

- 自动化与离屏截图不能证明真实小米遥控器按键、Fn 点按注入、第三方语音工具文字上屏或用户实际按住/松开体验。
- 修复后仍要求真机完成一次真实语音测试；第三方工具未收到文字时，需要按页面核对工具内语音键、麦克风和运行状态。
