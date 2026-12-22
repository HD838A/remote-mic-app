# 苹果遥控器等待用户操作标记残留导致启动不准备语音且必须点击“启用”

- 时间：2026-12-22
- 状态：候选修复完成；待真实旧 helper 升级与实体语音复验
- 影响范围：macOS 2.1.0 的苹果遥控器（Siri Remote）音频启动、等待用户操作状态、语音键恢复
- 功能点：Siri Remote helper 版本复核、授权等待状态、语音键音频恢复

## 现场证据

- 用户反馈：2.1.0 中苹果遥控器卡片显示“语音异常”，右上角只有很小的“启用”文字；用户希望普通用户不需要点击“启用”就能使用语音。
- 2.1.0（Build 662，源码 `a967783a`，私有平台 2.28.0）会话日志按内部支持流程只读解密（不导出私钥、不输出用户内容）：
  - `2026-12-22T00:09:47.553Z ... SIRI REMOTE COMPONENT state trigger=startup ... enabled=true needs_user_action=true audio_status=unavailable:authorization_user_action_required`
  - 启动后没有出现 `APPLE REMOTE AUDIO component=starting`；`launchctl print system/com.hd838a.SayAll.AppleRemoteHCIService` 显示 `state = not running`、`runs = 0`。
  - `2026-12-22T00:09:56.036Z ... APPLE REMOTE VOICE phase=pending result=audio_capture_not_ready retry_attempt=0`
  - `2026-12-22T00:09:56.086Z ... SIRI REMOTE COMPONENT state trigger=status ... needs_user_action=true audio_status=unavailable:helper_not_running`
  - 重试 1–4 均记录 `APPLE REMOTE VOICE phase=pending result=retry_not_ready`，随后 `APPLE REMOTE VOICE phase=completed result=stopped reason=released audio_batches=0 audio_samples=0`。
  - `2026-12-22T00:10:02.897Z` 第二次按语音键重复同一序列；卡片状态为 `state=voice_failed ... voice_reason=apple_audio_unavailable`。
  - 本机偏好 `siriRemote.needsUserAction=1`。
- 安装的 `AppleRemoteHCIService` 与 App 内 `Contents/Library/LaunchServices` 副本均为 `CFBundleVersion 4`、Team ID `L3QHLDRPAY`；安装文件 mtime 为 2026-12-21 23:11（CST）。
- 最早保留的会话日志 `2026-12-21T15:23:39Z`（Build 649）已经显示 `needs_user_action=true`；之后 18:46Z、2026-12-22 00:08Z、00:09Z 的会话均相同。旧 helper 升级失败的原始日志段已轮转，无法直接读取。

## 根因

1. [BridgeAppModel.swift](../Sources/RemoteMic/BridgeAppModel.swift) 的 `startIfNeeded()` 以 `settings.siriRemoteEnabled && !settings.siriRemoteNeedsUserAction` 为启动条件。等待用户操作标记一旦持久化为 true，后续启动就完全跳过 `siriRemoteFeature.start()`，不再核对已安装 helper 版本或现有授权。
2. `onStatus` 只在 `unavailable:` 且包含 `authorization_` 时把 `siriRemoteNeedsUserAction` 设为 true，收到 `ready` 时不会清除。helper 后续更新到匹配版本后，标记仍然残留。
3. 语音键路径只对已启动的音频客户端调用 `beginCapture()`；客户端未启动时只返回 `unavailable:helper_not_running` 并执行 5 次短重试，不会启动音频服务或重新复核 helper。
4. 推断的触发链：私有平台 2.28.0 要求 helper 版本 4，旧 helper 在启动复核时返回 `authorization_helper_upgrade_*`，旧宿主把等待标记持久化；helper 更新为版本 4 后，旧标记没有机会被清除。该触发链因原始日志轮转未直接记录，置信度中高；已确认的是标记残留与启动、语音键均不恢复的行为。
5. 卡片把 `siri_audio=unavailable` 映射为通用“语音异常”，而恢复入口是卡片右上角无边框小字“启用”，普通用户容易认为功能不可用。

## 最小修复

- `SiriRemoteActivationPolicy` 新增策略：
  - `shouldRevalidateAtStartup(enabled:needsUserAction:onboardingComplete:)`：保留 Onboarding 期间原有启动行为（没有等待用户操作时仍启动）；Onboarding 完成后，即使等待用户操作标记为 true 也允许静默复核。
  - `shouldStartAudioForVoiceKey(enabled:onboardingComplete:activationNeeded:)`：Onboarding 完成后，语音链路未就绪时按下语音键允许启动音频服务。
  - `clearsNeedsUserAction(onStatus:)`：只有 `ready` 才清除等待用户操作标记。
  - `isCaptureNotReadyStatus(_:)`：区分 `beginCapture()` 返回的 `helper_not_ready`、`packet_stream_not_ready` 等采集未就绪状态，避免误判为静默复核结束。
- `startIfNeeded()` 在策略允许时调用 `siriRemoteFeature.start()`，不再被残留的 `siriRemoteNeedsUserAction` 挡住；标记为 true 时记录 `SIRI REMOTE ACTIVATION phase=revalidate result=requested source=startup needs_user_action=true audio_status=...`。
  - 该调用使用 `userInitiated: false`：只复核已安装 helper 版本与现有授权，不安装、不打开系统 UI；仍缺授权时保持 `unavailable:authorization_*` 状态，不请求授权。
  - 静默启动进行中收到用户主动启用、重试或语音键时，`startSiriRemoteAudioFromUserAction(source:)` 记录待处理来源并写 `SIRI REMOTE ACTIVATION phase=deferred result=waiting_for_revalidation source=...`；静默复核得到 `ready` 时用户操作视为已满足，得到其他终态时通过 `performSiriRemoteUserInitiatedStart(source:)` 执行用户主动启动，不丢失操作。
- 原 `onStatus` 内联逻辑提取为 `handleSiriRemoteAudioStatus(_:)`：收到 `ready` 时把 `siriRemoteNeedsUserAction` 写回 false，并记录 `SIRI REMOTE ACTIVATION phase=recovered result=cleared source=ready`；收到 `unavailable:authorization_*` 时仍写入 true 并记录授权失败；收到终态时结束静默启动并处理待处理用户操作。
- 新增 `startSiriRemoteAudioFromUserAction(source:)` 与 `performSiriRemoteUserInitiatedStart(source:)`，供卡片启用/重试（`source=user_action`）和语音键恢复（`source=voice_key`）共用；不重启 HID 适配器，只启动音频客户端。语音键的 `APPLE REMOTE VOICE phase=recovering result=start_requested` 只在真正发起启动时记录；被语音会话保护跳过的路径记录 `SIRI REMOTE ACTIVATION phase=skipped`。
- `beginAppleRemoteVoice(for:)` 在 Onboarding 完成、已启用且 `siriRemoteActivationNeeded` 为 true 时调用 `startSiriRemoteAudioFromUserAction(source: "voice_key")` 再继续原采集流程。语音键是用户主动操作，必要时可按系统流程请求一次授权。
- 语音会话采集未就绪时设置 `appleRemoteVoiceCapturePending`，不依赖固定重试工作项是否仍在排队。音频状态变为 `ready` 时，`retryPendingAppleRemoteVoiceCaptureIfNeeded()` 立即调用 `beginCapture()`，即使固定重试预算已耗尽也能开始采集；成功时记录 `APPLE REMOTE VOICE phase=started result=retry_succeeded ... reason=audio_status_ready`。用户已松键（`pendingAppleRemoteVoiceStopRequested`）时，定时重试和立即重试都不再启动采集。
- Onboarding 流程（`settings.onboardingStep != .complete`）保持原有显式“重新授权”“安装组件”恢复入口，不改变启动和语音键行为。
- 不修改卡片布局、按钮文案或“启用/重试”显示条件；真实缺少授权或 helper 版本过旧时仍显示恢复入口，只有 `ready` 后才自动清除等待状态。

## 自动化验证

- 定向测试：`SAYALL_PRIVATE_PLATFORM_MODE=public swift test --disable-keychain --filter 'SiriRemoteActivationTests'`，8 项 / 1 suite 通过；覆盖残留标记不阻塞启动和语音键恢复、Onboarding 未完成且无等待操作时保持原启动行为、`isCaptureNotReadyStatus` 判定、非 `ready` 状态不清除标记、`ready` 状态清除并持久化、静默启动期间用户操作延后处理与采集待重试接线。
- 开启 Siri 宏的定向测试：`SAYALL_PRIVATE_PLATFORM_MODE=public swift test --disable-keychain -Xswiftc -DSAYALL_SIRI_REMOTE_ENABLED --filter 'SiriRemoteActivationTests'`，8 项 / 1 suite 通过；确认 `#if SAYALL_SIRI_REMOTE_ENABLED` 宿主路径在公开兼容层下可编译运行。
- 完整公开测试：`SAYALL_PRIVATE_PLATFORM_MODE=public swift test --disable-keychain --skip BuildSigningTests`，1951 项 / 136 suites 通过。
- 自测：`SKIP_SWIFT_PACKAGE_BUILD=1 ./scripts/test.sh`，50 项通过，0 失败。
- 静态检查：`git diff --check`、`scripts/verify-localizations.sh`、`scripts/check-repository-boundaries.sh`、`scripts/verify-repository-governance.sh` 结果见 PR。
- 自动化不覆盖真实系统授权窗口、旧 helper 覆盖升级、真实 A2854/A2540 音频、Opus 解码和第三方语音工具文字上屏。

## 真实验收边界

- 需要在签名并公证的测试包上复现：旧 helper（版本 3）与等待用户操作状态存在时更新到版本 4 helper，然后完全重启 App，不点击“启用”，确认启动无系统弹窗、日志出现 `SIRI REMOTE ACTIVATION phase=revalidate`、`APPLE REMOTE AUDIO packet_stream phase=ready` 与 `SIRI REMOTE ACTIVATION phase=recovered result=cleared source=ready`，卡片不再显示“启用”，语音键首按成功。
- 在 Onboarding 进行中退出并重启：等待用户操作标记为 false 时，启动仍应准备 Siri 音频；标记为 true 时保持原显式恢复流程，不自动弹窗。
- 静默复核进行中立即点击卡片“重试”或按下语音键：确认先出现 `SIRI REMOTE ACTIVATION phase=deferred`，复核未通过后继续出现 `phase=requested`，操作不丢失；若语音键已松开，则记录 `result=dropped reason=voice_key_released` 且不再请求授权。
- 在真实取消授权后重启：确认启动不弹窗、等待状态保留；点击卡片“重试”或按下语音键才请求授权。
- 在等待用户操作状态下按语音键：确认助手未运行时启动音频服务；助手在采集重试期间或固定重试预算耗尽后变为 `ready` 时出现 `retry_succeeded ... reason=audio_status_ready`，仍按住时立即开始采集，已松键时不再采集；助手仍不可用时保留明确的失败和恢复入口。
- 完成 10 次极速按下/释放和 3 次正常语音会话，核对首字延迟、尾音完整、连续会话和异常恢复；RC001/RC003 稳定语音路径保持原行为。
