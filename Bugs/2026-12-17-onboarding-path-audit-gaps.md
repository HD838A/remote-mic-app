# Onboarding 全路径审计：语音测试门禁、手势选择与重启恢复缺口

## 范围与证据

- 审计对象：`fix/onboarding-gesture-close-20261217` 分支上的完整 Onboarding 路径，包括欢迎、控制来源、权限、连接、音频、语音工具、语音测试、普通按键、完成与重跑关闭。
- 产品依据：[`PRODUCT_SPEC.md`](../feature/first-run-onboarding/PRODUCT_SPEC.md) 的“配对计划与配置事务”“配置核对与真实语音文字测试”和“普通按键体验”。
- 证据来源：代码走查、`OnboardingFlowTests` 离屏生产视图、现有 `FirstRunOnboarding.md` 现场用例，以及 2026-12-17 同一分支的自动化运行结果。缺少真实遥控器、真实第三方文字上屏和真实窗口切换现场证据。

## 已确认的缺陷与修复

### 1. 非“其他语音工具”不要求确认核对卡即可继续

- 现象：`externalToolConfigurationConfirmed` 计算了 SayAll 自身配置、音频、语音键勾选和麦克风勾选，但 `canContinue` 只在 `.other` 分支检查了部分确认；Typeless 与 Vokie 用户不勾选核对卡也能继续。
- 根因：`externalToolConfigurationConfirmed` 没有被 `.voiceTest` 门禁引用，且 `.other` 分支只检查了三个原始勾选，绕过了 SayAll 自身配置和音频路线状态。
- 修复：提取 `OnboardingVoiceTestCompletionPolicy.canContinue`，统一要求 `externalToolConfigurationConfirmed`、其他工具的输入法确认、已验证文字、工具运行状态和流程能力门禁全部成立。

### 2. 失败后发现迟到文字或音频排空时，文字检查亮起但单次 attempt 未进入 `passed`

- 现象：语音超时已被记为 `voice.external_tool_no_commit` 后，迟到文字仍可使用“文字已经出现”为真并启用继续；文字先于松键出现而音频仍在排空时，attempt 要等满三秒才会变成 `passed`。
- 根因：`verifiedTranscriptionAppeared` 只检查输入框文字和手动输入标记，不检查 `voiceAttempt.phase`；`endVoiceAttempt` 只在失败类型时立即结束 attempt，`passed` 仍等待截止计时器，且未在结束时调度音频排空观察。
- 修复：新增 `OnboardingVoiceTranscriptVerificationPolicy`，只有 `transcriptionAppeared && !manualInputObserved && attemptPhase == .passed` 才点亮文字检查；`endVoiceAttempt` 对已满足的 `passed` 立即提交终态，其余情况调度观察，音频排空后立即通过，仍由三秒截止兜底。

### 3. 手势改变后旧核对勾选仍然有效

- 现象：在语音测试页勾选“工具侧已按按住/按一下设置”后，返回工具页改变手势或切换来源使解析手势变化，再回到语音测试页，旧勾选仍显示为已选但文案已改变。
- 根因：现有重置只监听语音工具、音频设备变化；没有监听解析后的 `binding.gestureMode`。
- 修复：监听 `resolvedVoiceGestureMode` 变化，自动清除语音键确认并记录脱敏重置原因。

### 4. 工具选择页显示当前工具或来源无法实现的配对选项

- 现象：iPhone/网页来源配 Typeless 时仍显示“按住说话”和“按一次”两个按钮，但 Typeless 只能按一次；未选择来源时也会显示无意义选项。
- 根因：`gestureModeChoice` 和按钮列表只看控制来源的 `supportedGestureModes`，没有与工具 `VoiceToolAdapterProfile.supportedModes` 求交集。
- 修复：新增 `selectableGestureModes` 交集；只有可选手势超过一个才显示选择，列表按交集过滤，`selectPreferredGesture` 拒绝交集外手势。

### 5. 已保存绑定与当前选择冲突时计划为空或忽略显式手势

- 现象：旧版本或不同来源留下的不兼容 verified Binding（例如 Typeless + 按住）让 `proposedPairingPlan` 返回空；而兼容的旧 verified Binding 又会压过用户在当前向导里重新点击的手势，页面高亮已改变但计划仍沿用旧手势。
- 根因：`OnboardingVoicePairingPlan.resolve` 总是优先 `userBinding` 且不提供回退；`OnboardingView` 直接调用严格 `resolve`。`resolve` 还被诊断严格校验复用，不能全局放宽。
- 修复：新增 `OnboardingVoicePairingPlan.resolveForOnboarding`：当前向导显式选择且双方都支持的手势优先于旧 Binding；旧 Binding 不兼容或缺失时回退当前工具与来源的文档默认计划；底层 `resolve` 的严格语义保持不变。

### 6. 启动中断恢复或返回语音测试页后没有可提交的 staged Binding

- 现象：退出重启时 `restoreInterruptedOnboardingTrial` 会恢复正式配置并删除 staged Binding；即使正式配置恰好与当前计划相同，`prepareForStep(.voiceTest)` 也不会重新暂存，真实测试通过后 `verifyOnboardingVoiceBinding()` 无 Binding 可提交，流程可能完成后缺少 verified Binding；正式配置不匹配时则直接卡在语音测试页。
- 根因：`prepareForStep(.voiceTest)` 没有检查 staged Binding 是否存在，只在部分情况下依赖 `continueFlow` 提前暂存。
- 修复：进入语音测试页时，只要 `stagedVoiceToolBinding == nil` 或 SayAll 语音配置与当前计划不一致，就重新暂存当前配对计划。

### 7. 完成页不复核 SayAll 自身语音配置

- 现象：完成页 `canContinue` 只检查权限、连接和音频；语音测试之后若 SayAll 语音配置被外部改动，完成页仍可完成向导。
- 根因：完成步没有复用 `sayAllVoiceKeyConfigurationReady`，`FirstUseDiagnosticContext` 也没有语音配置输入。
- 修复：新增 `OnboardingCompletionConfigurationPolicy` 与 `OnboardingCompletionRecoveryPolicy`；完成页要求 SayAll 语音配置仍与当前配对计划一致。能力退化优先回到权限/连接/音频页，能力正常而语音配置异常时提示并返回语音测试页。

## 验证

- `swift test --disable-keychain --filter 'OnboardingFlowTests|OnboardingVoicePairingPlanTests|FirstUse|LocalizationTests'`：173 项、5 个套件通过。
- `swift test --disable-keychain`：1849 项 / 130 个套件通过。
- `swift build --disable-keychain`：通过。
- `SAYALL_PRIVATE_PLATFORM_MODE=public zsh scripts/build-app.sh`：通过（公开 Release、资源组装与 ad-hoc 签名）。
- `SKIP_SWIFT_PACKAGE_BUILD=1 scripts/test.sh`：50 项通过（`RESULT passed=50 failed=0`）。
- `bash scripts/verify-repository-governance.sh`：通过。

新增回归覆盖：

- `voiceTestCompletionRequiresConfigurationConfirmationForEveryTool`
- `verifiedTranscriptRequiresPassedAttempt`
- `changingResolvedVoiceGestureRequiresReconfirmingToolSetup`
- `gestureChoicesOnlyShowModesSupportedByBothSourceAndTool`
- `explicitPreferredGestureOverridesOlderVerifiedBindingGesture`
- `incompatibleSavedBindingFallsBackToDocumentedOnboardingPlan`
- `resumingAtVoiceTestRestagesPairingPlan`
- `completionRequiresSayAllVoiceConfigurationStillReady`

## 验证边界

- 上述修改只由单元测试、离屏生产视图和静态断言证明状态、门禁与文案；未在本轮执行真实小米/苹果遥控器、真实音频设备切换、Typeless/Vokie 文字上屏和真实设置页/连接页点击关闭的窗口切换。
- 真实环境验收完成前，PR 保持 Draft，不将自动化结果表述为真机验收通过。
