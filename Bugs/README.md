# Bug 记录

排查当前版本的问题，请先看[排障指南](../TROUBLESHOOTING.md)。以下记录按当时的版本描述故障。

- [小米蓝牙遥控器 2（RC001）首次向导反复 `bridge_failed`：现有日志无法区分 GATT 初始化阶段](./2026-12-31-xiaomi-bridge-failed-rc001.md)
- [启动后首次按住语音键未唤起输入法](./2026-12-31-first-press-voice-input-not-opened.md)
- [选中其他遥控器时语音输入页仍显示 Chromecast 语音键模式](./2026-12-31-chromecast-voice-mode-visible-for-other-remotes.md)
- [苹果遥控器在 Typeless Fn 点按模式下持续按住 Fn](./2026-12-30-apple-remote-typeless-fn-tap.md)
- [未选输出设备时连接页仍提示语音已就绪](./2026-12-30-voice-output-hints.md)
- [Preview staging 冷 Swift 编译超过 600 秒超时](./2026-12-29-release-swift-build-timeout.md)
- [小米遥控器已在目标输入法时仍使用软件 Fn](./2026-12-30-xiaomi-fn-route.html)
- [苹果与小米遥控器语音首字丢失：分层调查与修复方案](./2026-12-28-voice-first-word-loss-preroll.html)
- [重连或服务重建后原生键中和未重写，导致 OK 自定义动作双发](./2026-12-25-ok-native-mapping-skipped-after-rebuild.md)
- [默认输出设备重连后虚拟音频复用旧引擎并播放到蓝牙耳机](./2026-12-24-virtual-audio-follows-default-output.md)
- [Sparkle 更新后 Siri Remote helper 仍为旧版本](./2026-12-23-sparkle-update-keeps-old-siri-helper.md)
- [macOS CI 等待 GitHub 托管运行器后被取消](./2026-12-22-mac-ci-hosted-runner.md)
- [蓝牙重连时 HID 设备调度崩溃与会话释放竞争](./2026-12-22-hid-device-runloop-release-crash.md)
- [升级或重启后 Fn 点按变为按住](./2026-12-26-fn-tap-persistence.md)
- [苹果遥控器等待用户操作标记残留导致启动不准备语音且必须点击“启用”](./2026-12-22-siri-remote-stale-authorization-blocks-startup.md)
- [升级时的键盘布局误作语音目标](./2026-12-26-upgrade-input-source.md)
- [老版本输入法选择升级后未迁移到自动切换输入法](./2026-12-21-legacy-input-method-auto-switch-migration.md)
- [小米遥控器 OK 键偶发失效或回退默认行为：代码分析与修复](./2026-12-20-ok-key-intermittent-failure-analysis.md)
- [Onboarding 小米遥控器停在“正在识别”且普通按键被持续抑制](./2026-12-19-onboarding-xiaomi-model-identity-paused.md)
- [提交窗口内快速重启会话提前恢复原来源](./2026-12-19-rapid-voice-session-commit-window.md)
- [Onboarding 语音测试等待文字窗口过短导致 Typeless 迟到文字仍判失败](./2026-12-19-onboarding-transcript-deadline.md)
- [自动切换目标输入源时的恢复窗口与诊断日志](./2026-12-18-auto-switch-restore-window-and-diagnostics.md)
- [苹果遥控器语音从 Mac 扬声器回放，现有日志无法定位实际输出方](./2026-12-18-apple-remote-voice-speaker-echo-diagnostics.md)
- [自动切换输入法到豆包后语音启动失败且未恢复原输入法](./2026-12-18-auto-switch-doubao-start-and-restore.md)
- [自动切换输入法到豆包后语音偶尔不唤起](./2026-12-17-auto-switch-doubao-fn-race.md)
- [语音输入页第一步工具卡在 Fn 点按排空后仍置灰](./2026-12-17-voice-input-fn-cleanup-disabled.md)
- [翻页与翻半页滚动距离过大](./2026-12-17-page-scroll-distance-too-large.md)
- [Onboarding 全路径审计：语音测试门禁、手势选择与重启恢复缺口](./2026-12-17-onboarding-path-audit-gaps.md)
- [Onboarding 语音测试页把工具侧“按一下”显示成小米遥控器操作](./2026-12-17-onboarding-voice-gesture-prompt.md)
- [移动语音在 Typeless 模式下持续按住 Fn](./2026-12-16-mobile-voice-typeless-fn-tap.md)
- [语音键设为右 Command 时发出的合成事件缺少 flagsChanged 类型](./2026-12-13-right-command-voice-key-missing-flags-changed.md)
- [输入法面板观察器同步读取 AX 阻塞语音启动](./2026-12-12-voice-tool-panel-observer-blocks-voice-start.md)
- [Mac 下载入口测试仍匹配旧版 README](./2026-12-16-readme-mac-download-test.md)
- [macOS Stable promotion 在 feed 同步前要求 stable channel 已更新](./2026-12-11-mac-stable-feed-order.md)
- [iPhone 触控板可移动 Mac 光标，但 Mac 不显示光圈](./2026-12-08-phone-pointer-missing-and-no-halo.md)
- [macOS 27 状态栏悬停提示残留在屏幕底部](./2026-12-08-status-item-tooltip-stuck-macos27.md)
- [测试偏好耗尽 cfprefsd 文件描述符，2.0.19 安装后误显示 Onboarding](./2026-12-08-test-preferences-cfprefsd-exhaustion.md)
- [唤醒后第一次按语音键只重连，不启动语音（Intel 与 Apple Silicon 均复现）](./2026-12-06-voice-key-first-press-after-wake.md)
- [休眠唤醒后语音键映射未生效：先写单条语音表，并先于设备打开写入](./2026-12-04-voice-key-mapping-write-order.html)
- [运行中 F5→Fn 映射失效，小米遥控器语音键无反应](./2026-12-03-voice-key-mapping-neutralized-externally.md)
- [遥控器只有语音键可用：HID 设备打开被系统拒绝，重启 Mac 才恢复](./2026-12-01-hid-device-open-not-permitted.md)
- [遥控器音频已送达虚拟设备，语音工具有波形但不出字](./2026-12-01-no-transcript-with-delivered-audio.md)
- [系统唤醒后语音键保持原始 F5，语音工具收不到 Fn 长按](./2026-11-30-voice-key-stays-f5-after-system-wake.md)
- [macOS 27 机器语音启动全部被拒，公开诊断无法区分失败阶段](./2026-11-30-macos-27-voice-start-rejected.md)
- [PKG 未选苹果遥控器组件时 Onboarding 不显示来源](./2026-11-29-onboarding-siri-remote-hidden-without-component.html)
- [遥控器 HID 被独占时 Onboarding 不再说明原因，用户无法完成普通按键检查](./2026-11-29-onboarding-hid-exclusive-hint-removed.md)
- [HID-only 档案未绑定 BLE identifier，小米遥控器语音键没有音频](./2026-11-29-hid-only-profile-unlinked-to-ble.md)
- [重复档案合并丢失迁移的按住模式](./2026-11-29-profile-merge-drops-migrated-hold-mode.md)
- [Apple Silicon 方向键原生事件泄漏到前台 App](./2026-11-28-apple-silicon-directional-native-arrow-leak.md)
- [设置页蓝牙入口与教程浮层的文案和关闭按钮](./2026-11-27-permission-ui-clarity.html)
- [事件 tap 回调对象释放后访问](./2026-11-26-event-tap-owner-use-after-free.html)
- [安装器因 HAL 目录带组可写位阻止升级](./2026-11-26-installer-blocked-by-writable-hal-parent.md)
- [应用内安装 Siri Remote 组件后 Onboarding 仍不显示苹果遥控器](./2026-11-25-onboarding-siri-remote-hidden-without-installer-receipt.md)
- [RC003 语音流起始空洞（关联 10/16 秒录音尾字丢失）](./2026-11-24-rc003-early-stream-gap-first-word.md)
- [虚拟音频引擎初始化阻塞导致语音会话永不结束、菜单栏图标长期变红](./2026-11-24-audio-engine-init-hang-stuck-voice-warning.md)
- [Mac 麦克风选择 iPhone 连续互通麦克风后无音频](./2026-11-23-mac-microphone-continuity-capture-slow-start.md)
- [睡眠唤醒后自动重连暂停，Fn 语音键必须手动连接或重启才恢复](./2026-11-23-fn-voice-recovery-paused.md)
- [小米 2 Pro 原生映射校验失败后整场不再接管按键](./2026-11-23-native-mapping-verify-failure-no-retry.md)
- [键位方案里的 disable 显示成「本方案禁用」，实际含义是「未设置」](./2026-11-22-profile-disabled-label-means-not-set.md)
- [键位方案引用失效时显示「配置不可用」且按键变成死键](./2026-11-22-profile-unavailable-shortcut-references.md)
- [键位方案的旧快捷键引用在换机或迁移后失效](./2026-11-22-profile-shortcut-selfcontained-migration.md)
- [升级后同一遥控器档案 UUID 变化导致自定义配置丢失](./2026-11-22-remote-profile-continuity-custom-config-loss.md)
- [关于页显示“此版本暂未提供可展示的更新内容”](./2026-11-22-about-update-release-notes-unavailable.md)
- [按下音量键触发档案切换后松键不停止重复](./2026-11-21-volume-repeat-after-profile-switch.md)
- [双传输档案旁多出默认 BLE 档案导致卡片常驻“状态确认中”](./2026-11-21-card-confirming-both-ble-duplicate.md)
- [切换遥控器后残留上一台设备的按键编辑区](./2026-11-20-mapping-remote-switch-stale-editor.md)
- [重新配对后 HID 指纹与 BLE identifier 分裂，遥控器语音链路永久超时](./2026-11-21-stale-bluetooth-identity-after-repair.md)
- [连接页扫描逐设备写忽略日志导致主线程 BLE 风暴](./2026-11-21-ble-discovery-main-thread-storm.md)
- [控制来源未连接时 Onboarding 卡在音频页](./2026-11-20-onboarding-audio-gate-disconnected-remote.md)
- [Typeless 的 Fn 组合快捷键在 2.0.8 预览版后无法定义](./2026-11-20-typeless-fn-shortcut-unavailable.md)
- [卸载后残留 Siri Remote 安装收据和 Dock 固定项](./2026-11-20-uninstaller-stale-siri-receipt-and-dock-tile.md)
- [Build 409 遥控器可用但卡片持续“状态确认中”](./2026-11-19-remote-card-confirming-on-build-409.md)
- [虚拟音频启动阻塞导致遥控器卡片长期“状态确认中”](./2026-11-19-audio-configure-timeout-card-stuck.md)
- [Onboarding 语音测试松键后不结束，无法进入下一步](./2026-11-19-onboarding-voice-test-end-blocked-by-cleared-source.md)
- [Onboarding 切到非 Siri 来源后仍保持 Siri Remote 临时启用](./2026-11-19-onboarding-source-switch-keeps-siri-enabled.md)
- [Onboarding 无法在 RC003 已连接时选择并连接 RC001](./2026-11-18-onboarding-xiaomi-remote-model-selection.md)
- [Onboarding 苹果遥控器组件缺失时误显示重新授权](./2026-11-18-onboarding-siri-component-missing.md)
- [安装器因重复的兼容麦克风驱动阻止升级](./2026-11-17-installer-duplicate-driver-block.md)
- [快速连接时遥控器卡片闪现黄色状态](./2026-11-17-remote-card-transient-yellow-flicker.md)
- [历史设备持续盲连且缺少手动恢复入口](./2026-11-15-bounded-remote-recovery.md)
- [HID 普通按键动作失败会停止整台遥控器](./2026-11-16-hid-action-failure-stops-all-buttons.md)

- [Preview publication 在 feed 同步前要求 preview channel 已更新](./2026-11-16-preview-publication-feed-order.md)

- [私有发布构件把本机构建路径带进 2.0.3 发布 App](./2026-11-16-private-release-local-build-paths.md)

- [PreferredInputSourceMonitor 取消测试依赖真实 timer，CI 偶发超时失败](./2026-11-15-preferred-input-source-activation-timeout-flake.md)

- [macOS 27 HID device 回调注册后不投递，显示已连接但遥控器无响应](./2026-11-15-hid-device-callback-silent-after-monitor-restart.md)

- [方案来源前缀挤占按键卡片动作名](./2026-11-15-profile-source-prefix-card-truncation.md)

- [设置页截图夹具显示旧版本更新](./2026-11-15-settings-screenshot-stale-update-fixture.md)

- [键位方案内的快捷键/focus 绑定只读，动作变化后旧按住设置残留](./2026-11-15-profile-shortcut-focus-editability-and-dependent-hold.md)

- [设置相关页面装饰性图标颜色不一致](./2026-11-14-settings-decorative-icon-colors.md)

- [音频引擎重绑后误报可用并在活跃语音中持续丢包](./2026-11-14-audio-engine-recovery-backoff.md)

- [macOS 27 写入 native key mapping 后 HID 报告停止投递](./2026-11-14-macos-27-native-mapping-blocks-hid-reports.md)

- [断连后设备不再被接管，语音键的 F5→Fn 映射没有写回](./2026-11-13-voice-key-reconnect-mapping-not-reapplied.md)

- [蓝牙语音停止前等待虚拟麦克风尾音排空](./2026-11-13-bluetooth-tail-release.md)

- [远端 60 秒停止后语音工具没有收到 Fn 抬起](./2026-11-13-remote-timeout-does-not-commit-voice-key.md)

- [远端 60 秒停止后本地转写候选被取消](./2026-11-13-transcript-capture-canceled-on-remote-stop.md)

- [附近连接空闲等待未随系统睡眠暂停](./2026-11-12-nearby-idle-sleep-lifecycle.md)

- [公开本地打包入口强制要求私有输入](./2026-11-12-public-local-package-requires-private-inputs.md)

- [输入组合动作名称时的 Caps Lock 崩溃](./2026-11-12-caps-lock-event-tap-crash.html)

- [语音键与语音工具绑定不是同一个键时只有电平、没有文字](./2026-11-11-voice-key-binding-mismatch.md)

- [语音键映射、Fn 观察与构建来源诊断缺口](./2026-11-10-voice-key-diagnostic-gaps.md)

- [Intel 上方向键一次按下移动两格](./2026-11-07-intel-directional-double-step.md)
- [唤醒后 BLE 语音链路静默停死](./2026-11-07-ble-wake-recovery-stall.md)

- [只有一只 Siri Remote 时 Onboarding 永久卡在音频页](./2026-11-07-siri-remote-onboarding-audio-gate.md)

- [APP 适配的聚焦方式选项空白区域无法点击](./2026-11-07-focus-option-hit-area.md)

- [常用语粘贴后自定义 Return 继承残留 Command 变成换行](./2026-11-06-shortcut-inherits-stale-command.md)

- [聚焦 WorkBuddy 后光标落在文字之前](./2026-11-05-workbuddy-composer-caret-before-text.md)

- [macOS CI 上主队列投递延迟导致自聚焦用例误报](./2026-11-05-macos-ci-main-queue-delivery-flake.md)

- [睡眠期间遥控器链路一直保持，系统把它当成唤醒源](./2026-11-04-remote-hid-link-keeps-mac-awake.md)

- [Sparkle 更新组件停留在已知漏洞版本](./2026-11-01-sparkle-security-version.md)
- [按键手势学习的双击间隔被压缩到 0–1 ms](./2026-11-01-gesture-learning-double-click-interval.md)

- [按键页控制器卡片到工具行留白过大且保存入口不右对齐](./2026-11-01-mapping-toolbar-spacing-and-save-alignment.md)

- [发布校验拒绝有意留空的英文文案，导致无法打出任何正式包](./2026-11-01-release-verify-rejects-intentional-empty-copy.md)

- [独立修饰键事件缺少左右设备标志](./2026-10-31-standalone-modifier-missing-side-flags.md)

- [个人中心页头隐私说明冗余与累计语音时长省略号截断](./2026-10-31-profile-header-and-kpi-truncation.md)

- [Intel 音量键原生泄露（原生事件早于拦截登记）](./2026-10-29-intel-volume-native-leak-before-arm.md)

- [选择 Mac 麦克风后过早收音](./2026-10-28-mac-microphone-capture-before-voice-key.html)
- [音量按一次后持续变化](./2026-10-26-volume-native-release-stuck.html)

- [录入普通快捷键时崩溃](./2026-10-26-shortcut-capture-input-source-crash.html)

- [苹果遥控器 Onboarding 语音授权恢复](./2026-10-25-siri-remote-authorization-recovery.html)

- [原生松开漏拦截与快捷键诊断](./2026-10-25-native-release-and-shortcut-diagnostics.html)

- [Mac 麦克风按钮误触发语音与窗口切换](./2026-10-25-mac-microphone-unwanted-trigger.html)

- [Mac 麦克风会话启动后立即停止](./2026-10-24-mac-microphone-capture-immediate-stop.html)

- [遥控器松键后的原生按键延迟泄露](./2026-10-24-delayed-native-key-leak.html)

- [HID 与 Siri Remote 共享运行时权限检查](./2026-10-24-shared-runtime-permissions.html)
- [引导页权限轮询 1 Hz 过密，且 SayAll 在后台仍然查询](./2026-10-24-onboarding-permission-poll-interval.md)

- [主线程同步查权限 + event tap 挂在主 RunLoop，导致整机输入停摆](./2026-10-24-event-tap-blocks-system-input.md)
- [历史来源值导致整日归档不可见](./2026-10-24-archive-source-decoding.html)
- [HID 诊断窗口过期后仍记录普通按键](./2026-10-24-hid-filter-log-window.html)

- [更新录音应用信息时扫描全部录音](./2026-10-24-recording-metadata-lookup.html)

- [自身前台输入框聚焦导致死锁](./2026-10-23-self-composer-focus-deadlock.html)

- [原生方向键把伪Fn带入自定义快捷键](./2026-10-20-shortcut-inherits-navigation-function.html)

- [苹果遥控器数据流释放时崩溃](./2026-10-20-apple-remote-packet-logger-deinit.html)

- [回眸操作顺序与删除对齐](./2026-10-15-reflections-action-alignment.html)

- [RC003 语音采样缺失：起始空洞与 10/16 秒录音尾字丢失（问题待定位）](./2026-10-13-rc003-audio-delivery-rate-shortfall.md)

- [回眸播放、应用识别和删除入口问题](./2026-10-15-reflections-playback-and-capture.md)

- [使用日历末列、悬停摘要与底部留白](./2026-10-12-calendar-details.html)

- [BLE 重连在缓存直连被绕过后退化为「只扫描」，卡死到用户手动重连](./2026-10-11-ble-scan-stall-after-cached-target-bypass.md)
- [小程序连接码超时（-1101）](./2026-10-11-mini-program-code-timeout.md)
- [Intel Mac 最小化后 Dock 图标回退为方形](./2026-10-10-intel-dock-rounded-app-icon.html)
- [组合动作搜索与返回按键页](./2026-10-10-combination-action-search-and-return.html)

- [回眸日期重复与倒序错乱](./2026-10-10-reflections-date-order.html)

- [macOS Finder 与 Launchpad 图标出现银白色外框](./2026-10-05-macos-app-icon-system-wrapper.html)
- [遥控器卡片空白区域点击失效](./2026-10-05-remote-card-hit-area.html)
- [移动端连接状态、说明与授权图标显示问题](./2026-10-03-mobile-connection-presentation.md)
- [全键盘控制导入误报 shortcuts](./2026-10-05-full-keyboard-access-shortcuts.html)
- [常用语列表阻断 CI Release 构建](./2026-10-03-common-phrase-library-type-check.md)
- [蓝牙遥控器电量长时间停留在旧值](./2026-10-03-bluetooth-battery-level-stale.md)
- [HID 权限按实例重复轮询](./2026-09-25-per-instance-permission-poll.md)
- [自定义组合快捷键丢失左右修饰键侧别](./2026-09-30-custom-shortcut-modifier-side-lost.md)
- [Dock 偏好、系统媒体动作、音量摘要与窗口菜单回归](./2026-09-13-dock-media-window-actions.md)
- [休眠期间仍持续蓝牙扫描和重连](./2026-09-29-sleeping-ble-scan-and-reconnect.md)
- [个人中心日历按行读取连续日期，导致星期标签与日期错位](./2026-09-29-profile-calendar-weekday-layout.md)
- [使用日历最后一格未锚定当天](./2026-10-10-calendar-ending-today.html)
- [自定义组合快捷键缺少修饰键释放](./2026-09-16-custom-shortcut-missing-modifier-release.md)
- [后台长时间运行后累积大量 event tap，导致全系统界面卡顿](./2026-09-27-event-tap-port-not-invalidated.md)
- [同机多账户切回自己账户后遥控器按键可用但麦克风不拾音](./2026-09-26-multi-user-session-switch-mic-no-audio.md)
- [Onboarding 输入工具未运行、配对状态残留与语音测试页裁切](./2026-09-22-onboarding-tool-runtime-and-voice-test-gates.md)
- [Onboarding 语音测试页失控循环：`removeDuplicates()` 重订阅反复触发语音 attempt](./2026-09-20-onboarding-voice-attempt-runaway-loop.md)
- [虚拟设备被静音时仍判定「送达成功」，并把失败归因为第三方工具配置](./2026-09-20-miremotev-muted-misreported-as-third-party.md)
- [Onboarding 重新运行后无法可靠完成并进入可用主页面](./2026-09-20-onboarding-rerun-cannot-complete.md)
- [配置解码失败被静默重置（用户配置无声丢失且无线索）](./2026-09-05-settings-decode-failure-silently-resets-configuration.md)
- [未完成语音握手的外设留下无法删除的幽灵遥控器卡片](./2026-09-05-ghost-remote-profile-from-unready-peripheral.md)
- [关闭原始录音开关仍保存当前音频](./2026-08-27-original-recording-cancel-commits-audio.md)
- [Onboarding 语音测试页隐藏第三方配置](./2026-09-05-onboarding-voice-test-hidden-tool-configuration.md)
- [1.9.19 偶发显示“暂时无法获取更新信息”](./2026-09-03-github-api-update-feed-unavailable/DEBUG.md)
- [Onboarding 语音诊断无法区分焦点、音频输出与第三方未提交](./2026-08-31-onboarding-voice-attempt-diagnostics/DEBUG.md)
- [首次设置中切换语音工具后安装入口消失](./2026-08-29-onboarding-install-link-hidden.md)
- [Onboarding 已收到语音但没有文字，诊断事件反复跳变](./2026-08-29-onboarding-voice-test-focus-and-diagnostics.md)
- [Onboarding 权限页返回按钮点击后停留原页](./2026-08-29-onboarding-permissions-back-auto-route.md)
- [预览包 Build 回退导致更新误判与版本历史按钮误导](./2026-08-27-sparkle-preview-build-regression-and-history-button.md)
- [点击 Siri Remote 页面因私有资源 Bundle 路径崩溃](./2026-09-08-siri-remote-page-resource-bundle-crash.md)
- [MiRemoteV 2ch 启动时历史选择丢失导致无法语音](./2026-09-12-miremotev-selection-lost-on-startup.md)

- [回眸无可编辑输入框时录音归为未知应用且不可见](./2026-08-27-reflections-recording-metadata-fallback.md)
- [1.9.13 搜索框与 cmux 语音输入边界](./2026-08-26-voice-input-search-and-cmux-boundary.md)
- [休眠唤醒后蓝牙失效，以及语音工具有电平但没有文字](./2026-08-25-sleep-wake-and-voice-failure.md)
- [自定义快捷键连续快速按只有第一次生效](./2026-08-25-custom-shortcut-rapid-press-dropped.md)
- [历史蓝牙缓存持续固定频率重连](./2026-08-24-ble-cached-reconnect-storm.md)
- [运行日志缺少实例归属、轮转与有效降噪](./2026-08-24-runtime-log-operational-quality.md)
- [语音流期间进程 CPU 接近占满单核](./2026-08-24-voice-stream-cpu-saturation.md)
- [不同版本的无线麦可同时运行](./2026-08-24-duplicate-app-instances.md)
- [语音结束时最后一个词偶发未识别](./2026-08-24-final-word-tail-loss/DEBUG.md)
- [设置窗口在失去焦点后被移出屏幕](./2026-08-22-settings-window-hides-on-deactivate.md)
- [Intel macOS 13 将 SayAll App 图标显示为完整正方形](./2026-08-21-intel-macos13-square-app-icon.md)
- [预览发布身份校验缺少 GH_TOKEN](./2026-08-21-release-identity-missing-gh-token.md)
- [App 改名后 PKG 升级时旧进程未及时停止](./2026-08-21-pkg-legacy-app-process-order.md)
- [签名前失败的 attestation 阻止同版本预览恢复](./2026-08-21-pre-signing-attestation-blocks-preview-recovery.md)
- [Onboarding 离开输入法页后重复触发输入法确认](./2026-08-21-onboarding-input-source-confirmation-repeats.md)
- [HID 遥控器被其他输入工具占用时 Onboarding 无法继续](./2026-08-20-hid-exclusive-access-input-tools.md)
- [Onboarding 已发现遥控器但永远等不到首个 HID 按键](./2026-08-20-onboarding-hid-discovery-report-deadlock.md)
- [GitHub Release 标题回退为旧品牌](./2026-08-19-github-release-title-legacy-brand.md)
- [Issue #100：升级后权限失效且旧 App 影响安装](./2026-08-20-issue-100-upgrade-permission-repair.md)
- [Onboarding 已授权权限无法再次打开系统设置](./2026-08-20-onboarding-granted-permissions-not-clickable.md)
- [macOS 1.9.0 签名流程的 Swift Release 冷构建被 180 秒误杀](./2026-08-19-macos-release-swift-build-timeout.md)
- [组合动作后立即说话导致回眸整段漏记](./2026-08-19-reflections-initial-focus-unavailable.md)
- [组合动作输入框学习容易与回眸 MCP 配置混淆](./2026-08-19-macro-focus-mcp-guidance-confusion.md)
- [1.9.0 内测版 OK 键偶发无响应且日志无法定位](./2026-08-19-ok-button-intermittent-hid-report-loss.md)
- [v1.9.0 内测包升级后系统权限失效](./2026-08-19-v1.9.0-preview-permission-identity.md)
- [遥控器持续连接时虚拟音频阻止 Mac 自动休眠](./2026-08-18-connected-virtual-audio-blocks-mac-idle-sleep.md)
- [Watch 停止后立即重新收音被判定占用](./2026-08-19-watch-voice-restart-during-audio-drain.md)
- [Apple Watch BLE 语音已启动但没有有效电平](./2026-08-18-watch-ble-audio-no-signal.md)
- [回眸页面阻断 Intel Ventura 构建](./2026-08-18-reflections-intel-ventura-onchange.md)
- [v1.8.25 安装后 App bundle 仍显示 Remote Mic](./2026-08-17-v1.8.25-remote-mic-bundle-name.md)
- [MiRemoteV 2ch 音频通道偶发失效，重新选择后恢复](./2026-08-17-miremotev-audio-channel-stale-until-reselected.md)
- [没有实体遥控器的用户无法完成 Onboarding](./2026-08-17-onboarding-requires-physical-remote.md)
- [移动设备已连接后仍显示正在等待](./2026-08-15-mobile-connection-still-shows-waiting/DEBUG.md)
- [macOS 签名发布并发缓存冲突与无限等待](./2026-08-16-macos-signed-release-timeout.md)
- [发布阶段 heartbeat 与 timeout 同时到期导致 CI 偶发失败](./2026-08-16-release-stage-heartbeat-timeout-flake.md)
- [正式版晋升 Runner 缺少 ripgrep](./2026-08-17-stable-promotion-runner-missing-rg.md)
- [Intel Sparkle appcast 缺少本地化更新说明](./2026-08-13-intel-appcast-missing-release-notes.md)
- [SwiftPM 资源构建路径进入发布 App](./2026-08-13-swiftpm-resource-build-path-leak.md)
- [GitHub Actions 无法读取私有 Mac 远控组件](./2026-08-13-private-mac-remote-package-ci-access.md)
- [真实候选版本号导致预发布生命周期测试夹具失败](./2026-08-13-preview-lifecycle-fixture-current-version.md)
- [语音记录在快速发送或连续语音时丢失](./2026-08-17-transcript-history-quick-send-loss.md)
- [导入配置几乎不校验，可为遥控器按键装上任意应用与快捷键触发器](./2026-09-05-configuration-import-accepts-arbitrary-app-and-shortcut.md)
- [安装/卸载脚本在音频服务缺失时于成功之后报错中止](./2026-09-05-installer-audio-service-restart-aborts-script.md)
- [遥控器连接且空闲时音频引擎自我维持的重绑循环](./2026-09-05-idle-audio-rebind-loop.md)
- [排空尾音期间音频重配置导致语音会话永久卡死](./2026-09-05-voice-session-wedges-when-audio-reconfigures-mid-drain.md)
- [Codex MCP 配置使用无效 TOML 转义](./codex-mcp-invalid-toml-escaping.md)

本目录统一保存已经发现、调查或修复的问题。每个 Bug 使用独立 Markdown 文件，至少记录时间、状态、影响范围、功能点、简单描述和详细过程；无法从历史提交恢复的细节会明确标注，不补写推测。

新增 Bug 时先按“观察 → 假设 → 实验 → 结论”记录调查，确认根因后补充修复与验证。DEBUG.md 只保留入口说明，历史内容已迁移到这里。

## 固定解决流程

所有 Bug 统一按以下顺序处理：

1. **先复现 Bug**：记录触发条件、错误结果和正常边界；无法复现时明确缺少的条件。
2. **查看日志**：核对现场时间、事件顺序、设备或会话身份以及最终结果，不能把“已接收、已解码、已入队”直接当成功能可用。
3. **查看代码**：根据复现和日志缩小范围，提出根因假设并用最小实验验证。
4. **修复 Bug**：根因确认后只修改直接相关的代码，避免扩大范围。
5. **验证修复**：重新执行原复现，使同一用例从失败变为通过，并检查受影响的稳定基线。

每份 Bug 文档还必须明确实际执行过的测试、测试结果，以及模拟器、自动化和真机验证之间的边界。

## 硬件模拟与真机验收边界

- 硬件模拟作为日常回归主路径：固定回放控制事件、音频分片、停止时序、设备交替、异常包和 HID 手势，并直接驱动生产协议解析、解码、路由及停止策略。模拟用例必须能先复现旧 Bug，再证明修复后通过。
- 真机验收只负责模拟器无法证明的系统边界：真实蓝牙发现与订阅、固件实际时序、CoreBluetooth 与 HID 共存、权限、音频设备绑定、第三方语音工具触发，以及最终听感和文字输入体验。
- 真机语音按步骤写入 UTC 开始/结束标记；每个会话记录 trace、设备型号、时长、解码量、入队失败、输出路线和最终缓冲状态，但不记录用户语音内容。发现问题后只分析对应步骤区间，并继续遵循“复现 → 日志 → 代码 → 修复 → 重验”。
- 普通改动优先运行模拟回归；修改共享蓝牙协议、音频、HID、设备识别、Fn 模拟或系统权限时，发布预览版前仍需对受影响路线执行最小真机门禁，不能用构建、签名或模拟测试代替。

## 索引

| 时间 | Bug | 状态 |
| --- | --- | --- |
| 2026-12-30 | [未选输出设备时连接页仍提示语音已就绪](./2026-12-30-voice-output-hints.md) | 候选修正仅涉及提示和日志，选择变空的原因待查 |
| 2026-12-29 | [Preview staging 冷 Swift 编译超过 600 秒超时](./2026-12-29-release-swift-build-timeout.md) | 已修复：Swift 编译预算升至 900 秒，App 组装 1080 秒，lane 1500 秒，supervisor 1620 秒；本地夹具通过，等待同版本 staging 复验 |
| 2026-12-28 | [苹果与小米遥控器语音首字丢失：分层调查与修复方案](./2026-12-28-voice-first-word-loss-preroll.html) | 调查中：小米存在启动阻塞、回调入口供给不足与低音量；苹果重复短语在归档中只保留一次，开读时刻未知。[候选修复](./2026-12-29-voice-start-gate.md)待真机验证 |
| 2026-12-23 | [Sparkle 更新后 Siri Remote helper 仍为旧版本](./2026-12-23-sparkle-update-keeps-old-siri-helper.md) | 候选修复：私有平台恢复用户授权 helper 安装与一次性运行版本修复，公开宿主在更新首次启动静默复核后排队一次恢复；私有平台新版本 pin、真实 Sparkle、管理员授权和实体语音待验收 |
| 2026-12-22 | [macOS CI 等待 GitHub 托管运行器后被取消](./2026-12-22-mac-ci-hosted-runner.md) | 仅在托管运行器未接单时重跑公开作业，待线上事件验证 |
| 2026-12-22 | [蓝牙重连时 HID 设备调度崩溃与会话释放竞争](./2026-12-22-hid-device-runloop-release-crash.md) | 候选修复。HID 会话在报告线程管理设备接入与释放，待 macOS 26、27 实机验收 |
| 2026-12-19 | [Onboarding 小米遥控器停在“正在识别”且普通按键被持续抑制](./2026-12-19-onboarding-xiaomi-model-identity-paused.md) | 候选修复：未知型号档案在 Onboarding 显式按键、BLE identity 绑定或重进步骤时按策略请求一次 manual 有界重连，以解除自动恢复预算暂停并读取 DIS 型号；不改恢复预算核心；定向 154 项、完整 1945 项 / 135 suite 通过，反向验证与治理/边界检查通过；真实 RC001/RC003 首次配对现场验收待完成 |
| 2026-12-16 | [移动语音在 Typeless 模式下持续按住 Fn](./2026-12-16-mobile-voice-typeless-fn-tap.md) | 候选修复：新增 `MobileVoiceInputSession`，iPhone/Apple Watch/微信小程序/Android App 的移动语音在 Fn 点按模式下按目标就绪→开始 Fn 点按→pre-roll/音频→自然排空→结束 Fn 点按执行；点按失败不改全局开关或 HID 映射，目标取消/开口失败会通知并结束当前会话，Fn 点按模式与实体遥控器互斥；关闭开关保留按住路径，Mac 麦克风不发送语音键；定向 136 项、更新套件 15 项、全量 1831 项通过（附带同步 main 既有 README 下载章节断言）；真实客户端与 Typeless 验收待完成 |
| 2026-12-12 | [输入法面板观察器同步读取 AX 阻塞语音启动](./2026-12-12-voice-tool-panel-observer-blocks-voice-start.md) | 候选修复：完整移除 `VoiceToolPanelObserver` 及其启动、收尾和退出取消调用；失败会话 `first_callback_offset_ms` 普遍 3000–3031、音频样本完整但整段在松手后到达；保留输入框文字长度时间线、`field_role` 和 `fn_snapshot` 修饰键状态；定向 21 项、全量 1826 项、SelfTest 50 项通过；真实语音工具与遥控器复测待完成 |
| 2026-12-08 | [macOS 27 状态栏悬停提示残留在屏幕底部](./2026-12-08-status-item-tooltip-stuck-macos27.md) | 已修复：macOS 27 及以后不设置可见 `toolTip`，保留无障碍标签；定向 12 项、本地化 15 项、全量 1857 项通过；Build 527 在 macOS 27.0.1 完成悬停、菜单、Esc、指针移动验证，无残留窗口；macOS 26 悬停基线待实测 |
| 2026-12-01 | [遥控器只有语音键可用：HID 设备打开被系统拒绝，重启 Mac 才恢复](./2026-12-01-hid-device-open-not-permitted.md) | 调查中：四次新进程均 `HID DEVICE OPEN FAILED seize/monitor=kIOReturnNotPermitted`；重启后对照会话显示同一权限快照（`input=true accessibility=true`）下 open 结果相反，接管恢复为 `mode=monitored`、卡片 `buttons=ready`。本次只补诊断（管理器级失败原先无日志、错误码还原符号名），打开策略与文案未改；具体卡住的系统组件仍待下一次复现指认 |
| 2026-12-01 | [遥控器音频已送达虚拟设备，语音工具有波形但不出字](./2026-12-01-no-transcript-with-delivered-audio.md) | 调查中（[#1268](https://github.com/HD838A/remote-mic-app/issues/1268)）：90 次按下 89 次音频完整渲染进 `MiRemoteV 2ch`、0 丢样本，`F5 → Fn` 全程 `matched`；已补写点回执（`output_level_percent` / `output_clipped_pct`）与整段电平分布（`session_level_pct_above`），只改诊断不改行为；定向 34 项、全量 1775 项通过；现场 12-01 复现时段无日志，待新日志判定。2026-12-05 补输入框文字长度时间线、变化前后的长度和光标位置、语音工具面板观察，以及 `fn_snapshot` 的修饰键状态；2026-12-12 因面板观察器同步读取 AX 阻塞语音启动，已完整移除该观察器；用户确认出问题时语音工具有反应、文字从未出现 |
| 2026-11-30 | [系统唤醒后语音键保持原始 F5，语音工具收不到 Fn 长按](./2026-11-30-voice-key-stays-f5-after-system-wake.md) | 候选修复：`screenDidWake` 后补写 `F5 → Fn`（`systemDidWake` 仅在屏幕已亮时触发），0.5/2/5/10 秒四次有界重试，只写语音键映射、不重建监视；定向 53 项、全量 1768 项通过；报障机日志未取得，真实 RC003 睡眠唤醒待验收 |
| 2026-11-30 | [macOS 27 机器语音启动全部被拒，公开诊断无法区分失败阶段](./2026-11-30-macos-27-voice-start-rejected.md) | 已合入：`voice_key_press_failed` 拆成 pending/source/inject 四阶段，`bluetooth_unavailable` 拆成五种系统状态，只改诊断不改行为；定向 126 项、全量 1769 项通过；该机 `runtime.log` 或下一次上传待获取 |
| 2026-11-29 | [遥控器 HID 被独占时 Onboarding 不再说明原因，用户无法完成普通按键检查](./2026-11-29-onboarding-hid-exclusive-hint-removed.md) | 候选修复：新增 `OnboardingHIDBusyPolicy`，只在遥控器页、小米来源、未收到普通按键且 HID 状态为 `kIOReturnExclusiveAccess` 时显示共享的 Karabiner/通用占用文案；恢复卡与重新检测不变；策略与静态引用测试通过，生产视图离屏渲染出图；真实 Karabiner-Elements 独占环境待验收 |
| 2026-11-26 | [安装器因 HAL 目录带组可写位阻止升级](./2026-11-26-installer-blocked-by-writable-hal-parent.md) | 候选修复：`reconcile` 只对 root 所有、真实目录、唯一异常是可写位的 library 作用域 HAL 层级目录执行 `chmod go-w` 并输出 `phase=repaired`；非 root、符号链接、System 只读与其它异常仍停止。新增两项夹具并完成反向验证，治理检查通过；真实签名 PKG 的 Installer 与 CoreAudio 现场验收待完成 |
| 2026-11-25 | [应用内安装 Siri Remote 组件后 Onboarding 仍不显示苹果遥控器](./2026-11-25-onboarding-siri-remote-hidden-without-installer-receipt.md) | 候选修复：可用性判定统一为「Installer 收据 或 helper + LaunchDaemon」，Onboarding 改为实时求值，向导内安装成功后即可见；卸载器同步改为每次卸载都清除收据；公开与 Siri 开关两种构建定向测试通过；PKG 与 App 内安装两条真实路径待签名候选包验收 |
| 2026-11-24 | [RC003 语音流起始空洞（关联 10/16 秒录音尾字丢失）](./2026-11-24-rc003-early-stream-gap-first-word.md) | 调查中：与 2026-10-13 RC003 采样缺失关联；Build 442 连续短语音 6 段中 3 段在 165–181ms 出现 88–161ms 空洞；另有 10 秒录音少 55 批次/826ms、16 秒录音少 58 批次/870ms，目标框与回眸录音同缺尾字；App 侧丢弃/入队/播放/录音计数一致；1.9.21 现场覆盖率 83.9%～95.8%，不支持“2.0.10 新引入”；两版都已有回眸录音；`856d169e`/#1028 build 346 真机回归（覆盖率 96.4%→94.3%、目标文字 93→0）已关闭，禁止直接复用；当前候选只减 2.0.10 主线程逐批负载（用量汇总、去掉临时数组），需先解释回归并补 10 次 16 秒真机与 HCI/遥控器端证据 |
| 2026-11-24 | [虚拟音频引擎初始化阻塞导致语音会话永不结束、菜单栏图标长期变红](./2026-11-24-audio-engine-init-hang-stuck-voice-warning.md) | 候选修复：把设备枚举、`AVAudioEngine()` 构造、连线、绑定设备与 `prepare`/`start` 一并纳入有界执行，一次 HAL 阻塞最多占队列 2 秒；新增阻塞夹具并完成反向验证；真实 MiRemoteV、RC003 和第三方文字上屏待验收 |
| 2026-11-25 | [Build 443 复测：20 秒尾字完整，50 秒仍缺“侧缺失”](./2026-10-13-rc003-audio-delivery-rate-shortfall.md#2026-11-25-00170023-复测结果) | 候选部分有效：19.6–20.8 秒会话覆盖率 96.0%～97.5% 且尾字完整；50.294/53.132 秒覆盖率 93.9%/81.9%，目标文本和回眸录音都止于“遥控器”附近；App 侧计数一致、无 flush、主线程最大滞后 38ms；与 #1032 的 HCI 边界一致，缺口在物理松键前已停止发送，待产品交互或固件处理 |
| 2026-11-23 | [睡眠唤醒后自动重连暂停，Fn 语音键必须手动连接或重启才恢复](./2026-11-23-fn-voice-recovery-paused.md) | 候选修复：自动失败预算与系统唤醒/语音键意图分离；暂停后选中设备可各执行一次免预算恢复；71 项定向测试通过；真实 RC003、睡眠矩阵和第三方文字上屏待验收 |
| 2026-11-20 | [Typeless 的 Fn 组合快捷键在 2.0.8 预览版后无法定义](./2026-11-20-typeless-fn-shortcut-unavailable.md) | 调查中；已补启动/退出 Fn 快照、HID/session Fn 边沿、Fn 组合观察、软件 Fn 提交和快捷键录入日志；90 项定向测试通过；根因待现场日志确认 |
| 2026-11-20 | [卸载后残留 Siri Remote 安装收据和 Dock 固定项](./2026-11-20-uninstaller-stale-siri-receipt-and-dock-tile.md) | 候选修复：卸载成功后按条件清除 Siri Remote 收据；只移除当前控制台用户中指向被卸载 App 的 Dock 固定项；新增伪卷/偏好回放与静态门禁。真实签名 PKG、Installer 授权、双架构和真实 Dock 待验收 |
| 2026-11-17 | [安装器因重复的兼容麦克风驱动阻止升级](./2026-11-17-installer-duplicate-driver-block.md) | 候选修复：HAL 扫描拆分为 `hal_scan` + 精确 `detail`/`scope`/`level`/`issue` 枚举；可写 HAL 中的本产品多余副本移入 root 废纸篓并强制重启 Core Audio；符号链接、只读 System HAL 副本和权限异常仍停止。隔离夹具全部通过；真实 Installer、CoreAudio 与现场日志待回收 |
| 2026-11-15 | [PreferredInputSourceMonitor 取消测试依赖真实 timer，CI 偶发超时失败](./2026-11-15-preferred-input-source-activation-timeout-flake.md) | 候选修复：移除 0.04 秒真实 timer，改在 production waiter 的循环内确定触发取消；定向 20/20、1456 项完整测试、48 项项目自检通过；无产品源码改动，等待 CI |
| 2026-11-15 | [macOS 27 HID device 回调注册后不投递，显示已连接但遥控器无响应](./2026-11-15-hid-device-callback-silent-after-monitor-restart.md) | 候选修复：不再按“回调已注册”丢弃 manager 报告，改为按实际报告去重；新增 `path=` 与 10 秒汇总日志，device 静默时重挂回调并有界退避；180 项定向测试、1456 项完整测试、Release 构建和 48 项项目自检通过，真实 RC001/RC003 断连重连验收待完成 |
| 2026-11-14 | [回眸页首次切换耗时过长](./2026-11-14-reflections-page-switch-latency.md) | 候选修复：日期头和记录行改为同一 LazyVStack 懒加载，去重刷新并缓存图标/格式化器；Build 381 本机实测首次显示从约 1.3–1.7 秒降到约 0.5–1.0 秒；更大归档与 Intel 复测待完成 |
| 2026-11-13 | [断连后设备不再被接管，语音键的 F5→Fn 映射没有写回](./2026-11-13-voice-key-reconnect-mapping-not-reapplied.md) | 候选修复：映射校验失败回报上层，按 0.5/1/2/4/8 秒有界重试且不要求蓝牙桥 ready；1401 项自动化通过，反向验证两处断言变红后恢复；真实 Intel 复测待完成 |
| 2026-11-13 | [蓝牙语音停止前等待虚拟麦克风尾音排空](./2026-11-13-bluetooth-tail-release.md) | 候选修复：正常停止先等待已入队音频自然排空，再释放语音键；不 flush；新会话清理旧按键保持；1399 项自动化通过，真实 RC003 尾字复测待完成 |
| 2026-11-13 | [远端 60 秒停止后语音工具没有收到 Fn 抬起](./2026-11-13-remote-timeout-does-not-commit-voice-key.md) | 已修复并真机验收：仅对远端超时强制一次软件 Fn 抬起，正常松键不变；build 345 语音工具 60 秒超时提交/结束通过，60 秒后音频仍不延长 |
| 2026-11-13 | [远端 60 秒停止后本地转写候选被取消](./2026-11-13-transcript-capture-canceled-on-remote-stop.md) | 候选修复：结束时已有合法候选则保存最后一个，只有没有候选才取消；定向自动化与真实 60 秒复测待完成 |
| 2026-11-12 | [附近连接空闲等待未随系统睡眠暂停](./2026-11-12-nearby-idle-sleep-lifecycle.md) | 2026-11-13 build 352 真机：iPhone 自动重连、音量 +、唤醒后语音、连续三轮睡眠/唤醒和 Watch 两次回归通过。自动化覆盖暂停恢复、迟到事件、语音排空和重启上限。整夜功耗、实际 Bonjour/Watch 广播停止仍待验收，现场周期性唤醒归因未确认 |
| 2026-11-11 | [语音键与语音工具绑定不是同一个键时只有电平、没有文字](./2026-11-11-voice-key-binding-mismatch.md) | 用户改回标准配法（SayAll 语音触发键 = Fn，语音工具长按模式 = fn，免按模式留空）后自述恢复；提示形态已由 PR #1010 改为可执行内联条；未在本机复现，`target_response=unknown`，尚未回收改后日志做前后对照 |
| 2026-11-07 | [Intel 上方向键一次按下移动两格](./2026-11-07-intel-directional-double-step.md) | 已修复并验收（方向键登记事件级兜底，默认只在 Intel 构建启用；Apple Silicon 保持零差异）；5 项回归随 CI 1227 tests 全绿；Intel build 289 验收通过，Apple Silicon build 290 日志确认零登记、零待匹配窗口 |
| 2026-11-07 | [只有一只 Siri Remote 时 Onboarding 永久卡在音频页](./2026-11-07-siri-remote-onboarding-audio-gate.md) | 已修复（音频门禁改为按控制来源区分：Siri Remote 的语音音频在按下语音键时才建立，不再要求它提前持续 Ready；小米与 Chromecast 仍要求持续 Ready，设备消失时两种来源都继续阻塞）；新增 2 项回归，反向验证策略与视图接线各自变红后恢复通过；2026-11-08 真机复验通过（只有一只苹果遥控器的机器上重跑向导可走完，音频页显示「语音开始时连接音频」） |
| 2026-11-07 | [APP 适配的聚焦方式选项空白区域无法点击](./2026-11-07-focus-option-hit-area.md) | 已修复（`SettingsView.applicationFocusOption` 在标签布局后补与背景一致的 `contentShape`）；实际设置窗口文字、图标、左右留白、边框内侧与按钮外部/间隙坐标点击通过，Tab、Shift-Tab、空格与重启保留通过；未覆盖遥控器、第三方 APP 聚焦执行与 VoiceOver |
| 2026-11-07 | [唤醒后 BLE 语音链路静默停死](./2026-11-07-ble-wake-recovery-stall.md) | PR #921 待最终检查；公开 1,421 项 Swift Testing / 4 项 XCTest 通过；2026-11-14 RC003 短时系统睡眠、离线超过五分钟、四次扫描超时后自动恢复及首次/连续完整语音通过；实际系统候选采纳、缓存空返回、RC001 与长期睡眠未测 |
| 2026-11-05 | [macOS CI 上主队列投递延迟导致自聚焦用例误报](./2026-11-05-macos-ci-main-queue-delivery-flake.md) | 已修复（等待预算由「轮询次数」改为墙钟，`perform` 默认 10 秒产品超时不变并由新用例锁定；`PermissionStatusProbeTests` 的 20 秒预算同步提到 60 秒）；30 秒主线程阻塞夹具下修复前 3 个 issue、修复后 1212 项全绿，夹具已删除不入库 |
| 2026-11-04 | [睡眠期间遥控器链路一直保持，系统把它当成唤醒源](./2026-11-04-remote-hid-link-keeps-mac-awake.md) | 已确认应用层无法修复：睡眠前用带 `DoNotAutoConnectBuiltInServices` 的取消断开 CB 会话后，两次真机实测（Build 304，合盖+外接显示器）都在入睡 5 秒内被 `bluetoothd` 的 `Bluetooth LE HID Activity` 升级为完全唤醒；候选实现与测试已回退，结论回填 #441、#778 |
| 2026-11-01 | [Sparkle 更新组件停留在已知漏洞版本](./2026-11-01-sparkle-security-version.md) | 依赖升级至 2.9.6 完成（三条上游安全公告覆盖），SwiftPM 解析、Release 构建与 CI 通过；真实安装更新待下次发布通道验收 |
| 2026-11-01 | [按键手势学习的双击间隔被压缩到 0–1 ms](./2026-11-01-gesture-learning-double-click-interval.md) | 已修复（报告改用 HID 硬件时间戳并透传到学习器；2/3 与 3/3 的重复边沿整对忽略，计数不变、无需用户补按）；新增 6 项回归与全量 1175 项通过，等待 rc003 真机复验 |
| 2026-11-01 | [按键页控制器卡片到工具行留白过大且保存入口不右对齐](./2026-11-01-mapping-toolbar-spacing-and-save-alignment.md) | 候选修复已实现（卡片底边对齐页头、方案行固定为页头横带的工具行、三个控件统一成同高 12pt 胶囊）；离屏渲染与 80 项定向回归通过，等待真实多方案窗口、私有构建与真机复验 |
| 2026-11-01 | [发布校验拒绝有意留空的英文文案，导致无法打出任何正式包](./2026-11-01-release-verify-rejects-intentional-empty-copy.md) | 已修复（`verify-app.sh` 采用与 `LocalizationTests` 一致的显式空值白名单）；双架构签名 App 校验通过、反向对照仍失败，等待下一次完整打包复验 |
| 2026-10-29 | [Intel 音量键原生泄露（原生事件早于拦截登记）](./2026-10-29-intel-volume-native-leak-before-arm.md) | 修复方式：HID 报告迁到专用线程并在报告回调内提前登记，与主线程共用同一套事件级拦截与权限判据。build 269 实测 223 次音量键动作按下边沿 0 泄露。范围已收窄：设备级映射与投递观察日志移出，观察器生命周期另立；评审提出的三个阻塞项已修复，门禁收紧后需 Intel 复验 |
| 2026-10-24 | [引导页权限轮询 1 Hz 过密，且 SayAll 在后台仍然查询](./2026-10-24-onboarding-permission-poll-interval.md) | 候选修复已实现（周期降到 2 s、App 在后台不做周期查询）；构建、定向回归与渲染对照通过，等待真实权限切换与续接旅程验收 |

| 2026-10-24 | [主线程同步查权限 + event tap 挂在主 RunLoop，导致整机输入停摆](./2026-10-24-event-tap-blocks-system-input.md) | 候选修复已实现（tap 迁到专用线程、权限查询移出主线程、权限撤销时释放 tap）；构建、定向回归（99 项）与三组修复前后对照通过，全量 959 项中 958 项通过、1 项因本机缺 ripgrep 失败，等待真机按键链路与真实权限切换场景验收 |
| 2026-10-11 | [BLE 重连在缓存直连被绕过后退化为「只扫描」，卡死到用户手动重连](./2026-10-11-ble-scan-stall-after-cached-target-bypass.md)（Issue #438 相关） | 候选修复与定向自动化通过，等待真实 RC003 掉线复验 |
| 2026-10-10 | [Intel 最小化窗口缩略图的小 Logo 为方形](./2026-10-10-intel-dock-rounded-app-icon.html) | 运行时缩略图同步已修复；等待新 Intel 包完成现场与白底回归验收 |
| 2026-10-08 | [音频重配在主线程访问 `AVAudioEngine.mainMixerNode` 导致 App 长时间无响应](./2026-10-07-audio-configure-blocks-main-thread.md)（Issue #596） | 候选修复；音频引擎重配已移出主线程，自动化通过，等待真实音频设备验收 |
| 2026-10-03 | [蓝牙遥控器电量长时间停留在旧值](./2026-10-03-bluetooth-battery-level-stale.md)（Issue #463） | 候选修复与自动化完成，等待 RC001 / RC003 真机电量变化验收 |
| 2026-09-13 | [Dock 偏好、系统媒体动作、音量摘要与窗口菜单回归](./2026-09-13-dock-media-window-actions.md)（Issues #386、#407、#412、#413） | 最小候选修复与 754 项自动化通过，等待真实 Dock、播放器与窗口菜单验收 |
| 2026-09-29 | [休眠期间仍持续蓝牙扫描和重连](./2026-09-29-sleeping-ble-scan-and-reconnect.md)（Issue #441） | 候选修复与定向自动化通过，等待真实整夜休眠、实体遥控器和 `pmset` 验收 |
| 2026-09-29 | [个人中心日历按行读取连续日期，导致星期标签与日期错位](./2026-09-29-profile-calendar-weekday-layout.md)（Issue #444） | 最小修复、自动化、Release App 与生产截图验证通过，等待真实页面点击验收 |
| 2026-10-10 | [使用日历最后一格未锚定当天](./2026-10-10-calendar-ending-today.html) | 连续日期修复、自动化、生产截图与本机页面点击通过，用户真实统计待复验 |
| 2026-09-27 | [后台长时间运行后累积大量 event tap，导致全系统界面卡顿](./2026-09-27-event-tap-port-not-invalidated.md) | 修复完成；构建、定向回归与修复前后对照通过，等待真机长时间运行与遥控器反复重连验收 |
| 2026-09-26 | [同机多账户切回自己账户后遥控器按键可用但麦克风不拾音](./2026-09-26-multi-user-session-switch-mic-no-audio.md)（Issue #497） | 未复现、根因未确认；已补针对性日志与受门控的会话恢复，等待双账户真机复现验收 |
| 2026-09-21 | [Onboarding 语音文字在松键后消失](./2026-09-21-onboarding-voice-text-disappears-on-release.md) | 修复已实现，等待两款输入法、Typeless 与实体遥控器真实验收 |
| 2026-09-20 | [Onboarding 语音测试页失控循环：`removeDuplicates()` 重订阅反复触发语音 attempt](./2026-09-20-onboarding-voice-attempt-runaway-loop.md) | 已修复（候选）；`OnboardingFlowTests` 50 项与本机真机语音测试通过，等待合入与发布后验证 |
| 2026-09-20 | [虚拟设备被静音或音量过低时仍判定「送达成功」，并把失败归因为第三方工具配置](./2026-09-20-miremotev-muted-misreported-as-third-party.md) | 自动解除静音与低于 0.2 的音量保护完成；MiRemoteV 2ch 属性自愈实测通过，等待 BlackHole 与完整语音链路验收 |
| 2026-09-20 | [Onboarding 重新运行后无法可靠完成并进入可用主页面](./2026-09-20-onboarding-rerun-cannot-complete.md)（Issue #456） | 调查中；产品边界已确认，#468 的语音 attempt 失控循环是最强根因候选但证据版本不一致，等待最新主线复现与日志定位 |
| 2026-09-11 | [苹果遥控器 Command 语音键再次无法唤醒目标输入法](./2026-09-11-siri-remote-command-voice-regression.md) | 候选修复与失败门禁完成，等待真实遥控器和目标输入法验收 |
| 2026-09-05 | [排空尾音期间音频重配置导致语音会话永久卡死](./2026-09-05-voice-session-wedges-when-audio-reconfigures-mid-drain.md) | 修复已实现，自动化覆盖多等待方与 normal/forced 结果；等待真实 RC003 + Typeless/语音工具在排空间隙切换设备、睡眠唤醒与断连重连验收 |
| 2026-09-05 | [未完成语音握手的外设留下无法删除的幽灵遥控器卡片](./2026-09-05-ghost-remote-profile-from-unready-peripheral.md)（PR #359） | 当前主线已复现；758 项 Swift 测试、48 项项目自检、Release 构建与仓库边界通过，等待双架构 CI 和真实双设备蓝牙验收 |
| 2026-09-03 | [1.9.19 偶发显示“暂时无法获取更新信息”](./2026-09-03-github-api-update-feed-unavailable/DEBUG.md) | 候选修复、自动化与生产通道部署完成，等待 `1.9.21` 真实 Sparkle UI 验收 |
| 2026-09-01 | [1.9.18「语音键模拟 Fn 点按」自动关闭](./2026-09-01-fn-tap-auto-disable/DEBUG.md) | 根因确认并完成候选修复；自动化通过，等待 RC003 与 Typeless 真机验收 |
| 2026-08-31 | [Onboarding 语音诊断无法区分焦点、音频输出与第三方未提交](./2026-08-31-onboarding-voice-attempt-diagnostics/DEBUG.md) | 用户确认语音工具麦克风配置根因；候选诊断、双端确认卡和本地完整验证完成，等待 PR CI 与独立真机验收 |
| 2026-08-31 | [Onboarding 允许 Command 导致第三方语音工具不提交文字](./2026-08-31-onboarding-voice-key-policy-mismatch.md) | 修复完成，等待 PR CI 与真实第三方工具验收 |
| 2026-08-29 | [Issue #101：卸载 PKG 运行后 App 仍保留](./2026-08-29-issue-101-uninstaller-keeps-app.md) | 候选修复完成，等待正式签名 PKG 与双架构真实卸载验收 |
| 2026-08-29 | [首次设置中切换语音工具后安装入口消失](./2026-08-29-onboarding-install-link-hidden.md) | 候选修复完成，58 张生产截图复验通过 |
| 2026-08-29 | [Onboarding 已收到语音但没有文字，诊断事件反复跳变](./2026-08-29-onboarding-voice-test-focus-and-diagnostics.md) | 候选修复完成，等待真实第三方语音工具验收 |
| 2026-08-29 | [Onboarding 权限页返回按钮点击后停留原页](./2026-08-29-onboarding-permissions-back-auto-route.md) | 候选修复完成，等待真实点击复验 |
| 2026-08-27 | [回眸无可编辑输入框时录音归为未知应用且不可见](./2026-08-27-reflections-recording-metadata-fallback.md) | 候选修复完成，等待真实 RC003 与第三方 App 验收 |
| 2026-08-26 | [1.9.13 搜索框与 cmux 语音输入边界](./2026-08-26-voice-input-search-and-cmux-boundary.md) | 最小候选修复完成，等待 Spotlight、Launchpad、飞书/Lark、cmux 和语音工具真实验收 |
| 2026-08-25 | [休眠唤醒后蓝牙失效，以及语音工具有电平但没有文字](./2026-08-25-sleep-wake-and-voice-failure.md) | 补充 HID 晚到候选修复；真实休眠唤醒基础路径通过，等待现场命中重试分支 |
| 2026-08-25 | [自定义快捷键连续快速按只有第一次生效](./2026-08-25-custom-shortcut-rapid-press-dropped.md) | 候选修复完成；自动化与项目自检通过，等待 RC001 / RC003 真机连按验收 |
| 2026-08-24 | [历史蓝牙缓存持续固定频率重连](./2026-08-24-ble-cached-reconnect-storm.md) | 自动化、硬件模拟与 Release App 验证通过，等待 RC001 / RC003 真机重连验收 |
| 2026-08-24 | [运行日志缺少实例归属、轮转与有效降噪](./2026-08-24-runtime-log-operational-quality.md) | 候选修复完成；自动化、事务故障夹具与 Release App 验证通过，等待真实 BLE / CoreAudio、废纸篓权限与长时间运行验收 |
| 2026-08-24 | [语音流期间进程 CPU 接近占满单核](./2026-08-24-voice-stream-cpu-saturation.md) | 候选修复完成；自动化、项目自检与 Release App 验证通过，等待真实 RC003 性能对照 |
| 2026-08-24 | [不同版本的无线麦可同时运行](./2026-08-24-duplicate-app-instances.md) | 修复完成，等待双版本、登录项与 Sparkle 更新真实验收 |
| 2026-08-24 | [语音结束时最后一个词偶发未识别](./2026-08-24-final-word-tail-loss/DEBUG.md) | 调查中，诊断日志已补充；尚未修复，等待 RC003/语音工具标记会话 |
| 2026-08-22 | [设置窗口在失去焦点后被移出屏幕](./2026-08-22-settings-window-hides-on-deactivate.md) | 第三轮候选修复完成，等待可见 App 验收 |
| 2026-08-21 | [Intel macOS 13 将 SayAll App 图标显示为完整正方形](./2026-08-21-intel-macos13-square-app-icon.md) | 候选修复完成，等待真实 Intel macOS 13 图标与缓存验收 |
| 2026-08-20 | [HID 遥控器被其他输入工具占用时 Onboarding 无法继续](./2026-08-20-hid-exclusive-access-input-tools.md) | 候选修复完成，等待 Karabiner-Elements 与其他 HID 工具真机验收 |
| 2026-08-21 | [App 改名后 PKG 升级时旧进程未及时停止](./2026-08-21-pkg-legacy-app-process-order.md) | 已修复，等待正式签名 PKG 与实体遥控器升级验收 |
| 2026-08-20 | [Onboarding 已发现遥控器但永远等不到首个 HID 按键](./2026-08-20-onboarding-hid-discovery-report-deadlock.md) | 根因已确认并完成候选修复，等待 RC001 / RC003 真机验收 |
| 2026-08-19 | [GitHub Release 标题回退为旧品牌](./2026-08-19-github-release-title-legacy-brand.md) | 已修复 |
| 2026-08-20 | [Issue #100：升级后权限失效且旧 App 影响安装](./2026-08-20-issue-100-upgrade-permission-repair.md) | 权限入口与旧进程时序已修复，等待正式签名 PKG 验收 |
| 2026-08-20 | [Onboarding 已授权权限无法再次打开系统设置](./2026-08-20-onboarding-granted-permissions-not-clickable.md) | 候选修复完成，等待正式签名升级权限连续性验收 |
| 2026-08-19 | [macOS 1.9.0 签名流程的 Swift Release 冷构建被 180 秒误杀](./2026-08-19-macos-release-swift-build-timeout.md) | 代码修复完成，等待受保护 Developer ID canary |
| 2026-08-19 | [组合动作后立即说话导致回眸整段漏记](./2026-08-19-reflections-initial-focus-unavailable.md) | 候选修复完成，等待真实 Codex 与遥控器验收 |
| 2026-08-19 | [Watch 停止后立即重新收音被判定占用](./2026-08-19-watch-voice-restart-during-audio-drain.md) | 候选修复完成，等待真机验收 |
| 2026-08-19 | [组合动作输入框学习容易与回眸 MCP 配置混淆](./2026-08-19-macro-focus-mcp-guidance-confusion.md) | 说明已优化，等待最终签名包页面人工验收 |
| 2026-08-19 | [1.9.0 内测版 OK 键偶发无响应且日志无法定位](./2026-08-19-ok-button-intermittent-hid-report-loss.md) | 诊断增强完成，等待 RC003 真机复现并确认根因 |
| 2026-08-19 | [v1.9.0 内测包升级后系统权限失效](./2026-08-19-v1.9.0-preview-permission-identity.md) | 候选修复完成，等待真实签名包升级验收 |
| 2026-08-18 | [遥控器持续连接时虚拟音频阻止 Mac 自动休眠](./2026-08-18-connected-virtual-audio-blocks-mac-idle-sleep.md) | 候选修复完成，等待真实休眠与 `pmset` 验收 |
| 2026-08-18 | [回眸页面缺少侧边栏入口](./2026-08-18-reflections-sidebar-entry-missing.md) | 已修复，等待 800 × 650 组合页面人工验收 |
| 2026-08-18 | [回眸页面阻断 Intel Ventura 构建](./2026-08-18-reflections-intel-ventura-onchange.md) | 已修复，等待 Intel 真机验收 |
| 2026-08-18 | [Apple Watch BLE 语音已启动但没有有效电平](./2026-08-18-watch-ble-audio-no-signal.md) | 诊断修复完成，等待真机验收 |
| 2026-08-18 | [Codex MCP 配置使用无效 TOML 转义](./codex-mcp-invalid-toml-escaping.md) | 修复完成，等待真实 Codex 验收 |
| 2026-08-17 | [语音记录在快速发送或连续语音时丢失](./2026-08-17-transcript-history-quick-send-loss.md) | 修复完成，等待真实快速发送复验 |
| 2026-08-18 | [800 × 650 按键映射页页头被压成竖排](./2026-08-18-settings-mapping-header-compressed-800x650.md) | 已修复，等待最终打包 App 可见页面复验 |
| 2026-07-29 | [睡眠或音频路由变化后打开页面崩溃](./2026-07-29-audio-route-change-player-crash.md) | 已修复 |
| 2026-07-30 | [Automatic Application Focus Investigation](./2026-07-30-automatic-application-focus.md) | 已修复 |
| 2026-07-30 | [cmux Frontmost Refocus Follow-up](./2026-07-30-cmux-frontmost-refocus-follow-up.md) | 已修复 |
| 2026-07-30 | [普通安装要求下载 Xcode 命令行工具](./2026-07-30-installer-requires-xcode-command-line-tools.md) | 已修复 |
| 2026-07-31 | [cmux Frontmost Refocus Follow-up 2](./2026-07-31-cmux-frontmost-refocus-follow-up-2.md) | 已修复 |
| 2026-08-01 | [切换语言时菜单项重复挂载异常](./2026-08-01-language-switch-menu-duplicate-mount.md) | 已修复 |
| 2026-08-03 | [iOS 从后台返回后不自动重连](./2026-08-03-ios-foreground-auto-reconnect.md) | 已修复 |
| 2026-08-03 | [iPhone 麦克风权限已开但无法开始录音](./2026-08-03-ios-microphone-permission-open-but-recording-fails.md) | 已修复 |
| 2026-08-03 | [iOS 手机语音键无响应](./2026-08-03-ios-phone-voice-button-no-response.md) | 已修复，真机体验曾要求复验 |
| 2026-08-03 | [iOS 重启后仍无法重新连接 Mac](./2026-08-03-ios-relaunch-reconnect.md) | 已修复 |
| 2026-08-04 | [iOS 0.8.3 无法连接 Mac App](./2026-08-04-ios-083-cannot-connect-mac.md) | 已修复 |
| 2026-08-05 | [邀请码 Return 重复提交与二维码切换不稳定](./2026-08-05-phone-invite-return-and-qr-state.md) | 已修复 |
| 2026-08-05 | [预发布更新源不可用时阻止正式更新](./2026-08-05-prerelease-update-source-blocks-stable.md) | 已修复 |
| 2026-08-05 | [正式构建遗漏手机网页版服务器地址](./2026-08-05-production-web-relay-url-missing.md) | 已修复 |
| 2026-08-05 | [周统计与全部累计不一致](./2026-08-05-weekly-statistics-total-mismatch.md) | 已修复 |
| 2026-08-06 | [macOS 1.7.6 连接遥控器时启动退出](./2026-08-06-macos-176-hid-client-startup-crash.md) | 已修复 |
| 2026-08-06 | [手机网页版按键只能触发单击](./2026-08-06-mobile-web-buttons-only-single-click.md) | 已修复 |
| 2026-08-08 | [RC001-MS 语音遥控器适配](./2026-08-08-rc001-voice-remote-compatibility.md) | 兼容性调查已归档 |
| 2026-08-08 | [RC001 / RC003 型号与充电状态识别](./2026-08-08-remote-model-and-power-detection.md) | 已修复 <!-- workshop:status=已完成;priority=P2 --> |
| 2026-08-09 | [Centered Remote Mapping Layout](./2026-08-09-centered-remote-mapping-layout.md) | UI 缺陷已修复 |
| 2026-08-09 | [Custom Shortcut Repeat and Sidebar Focus Regression](./2026-08-09-custom-shortcut-repeat-and-sidebar-focus.md) | 已修复 |
| 2026-08-09 | [Frontmost Remote Mic Navigation Repeat Error Sound](./2026-08-09-frontmost-navigation-repeat-error-sound.md) | 已修复 |
| 2026-08-09 | [Held Remote Key Leaks Native Auto-repeat](./2026-08-09-held-key-native-auto-repeat-leak.md) | 已修复 |
| 2026-08-09 | [Home and Volume-down Connector Crossing Follow-up](./2026-08-09-home-volume-down-connector-crossing.md) | UI 缺陷已修复 |
| 2026-08-09 | [Mapping Connector Overlap and Excessive Side Gaps](./2026-08-09-mapping-connectors-overlap-and-gaps.md) | UI 缺陷已修复 |
| 2026-08-09 | [Menu and TV Connector Crossing Follow-up](./2026-08-09-menu-tv-connector-crossing.md) | UI 缺陷已修复 |
| 2026-08-09 | [Multi-Remote Automatic HID Routing and RC003 Voice Regression](./2026-08-09-multi-remote-hid-routing-and-rc003-voice.md) | 已修复 |
| 2026-08-09 | [Post-fix Multi-Remote HID Report Routing Regression](./2026-08-09-post-fix-multi-remote-hid-routing.md) | 已修复 |
| 2026-08-09 | [RC001 Short Voice Stream Tail Dropped on STREAM_STOP](./2026-08-09-rc001-short-voice-stream-tail-dropped.md) | 已修复，模拟与真机回归通过 |
| 2026-08-10 | [Unbound Multi-Remote Button Actions Are Ignored](./2026-08-10-unbound-multi-remote-actions-ignored.md) | 已修复，双遥控器真机复验通过 |
| 2026-08-10 | [Upgrade Leaves Custom Button Mapping Inactive](./2026-08-10-upgrade-custom-mapping-not-activated.md) | 已修复，签名升级验证通过；待实体按键确认 |
| 2026-08-10 | [RC003 普通语音会话约一分钟停止](./2026-08-10-rc003-one-minute-voice-session-timeout.md) | `MIC_EXTEND` 候选方案已撤回，问题未解决 |
| 2026-08-10 | [已占用组合键无法录入](./2026-08-10-reserved-shortcut-capture.md) | 候选修复完成，等待真实系统热键验证 |
| 2026-08-10 | [左右键按住不能连续移动](./2026-08-10-left-right-hold-repeat.md) | 候选修复完成，硬件模拟通过，等待真机验证 |
| 2026-08-10 | [增益滑块轨道拖动带动整个窗口](./2026-08-10-gain-slider-drags-window.md) | 已修复，等待可见界面复验 |
| 2026-08-11 | [预发布候选工作流依赖 Runner 未安装的 rg](./2026-08-11-preview-candidate-runner-missing-rg.md) | 已修复 |
| 2026-08-11 | [Onboarding 新配对遥控器 BLE 与 HID 状态不刷新](./2026-08-11-onboarding-new-remote-ble-hid-refresh.md) | 已修复 <!-- workshop:status=已完成;priority=P2 --> |
| 2026-08-11 | [Onboarding 全流程恢复与最终可用性审计](./2026-08-11-onboarding-end-to-end-recovery-audit.md) | 候选修复完成，等待真实全流程验收 |
| 2026-08-11 | [遥控器设备卡名称、状态截断并重复展示](./2026-08-11-remote-device-card-clipping-and-duplication.md) | 候选修复完成，浅/深色页面通过 |
| 2026-08-11 | [升级后 Onboarding 已收到实体按键但仍显示蓝牙未连接](./2026-08-11-onboarding-upgrade-hid-before-ble.md) | 已修复 <!-- workshop:status=已完成;priority=P2 --> |
| 2026-08-11 | [蓝牙断连后虚拟麦克风仍保持活动](./2026-08-11-bluetooth-disconnect-keeps-virtual-microphone-active.md) | 已修复 <!-- workshop:status=已完成;priority=P2 --> |
| 2026-08-11 | [已安装用户升级后被要求重新完成 Onboarding](./2026-08-11-existing-users-forced-through-onboarding.md) | 候选修复完成，等待真实升级验收 |
| 2026-08-11 | [Onboarding 错误拒绝 BlackHole 2ch](./2026-08-11-onboarding-requires-miremote-audio-device.md) | BlackHole 支持已恢复，等待真实音频设备验收 |
| 2026-08-12 | [Remote Mic 运行期间 MacBook 实体方向键偶发失效](./2026-08-12-physical-arrow-keys-blocked.md) | 已修复，自动化通过，等待真机复验 |
| 2026-08-12 | [Mac 等待手机后无法取消或切换设备](./2026-08-12-mac-phone-waiting-cannot-cancel.md) | 已修复，等待多手机真机验收 |
| 2026-08-13 | [GitHub Actions 无法读取私有 Mac 远控组件](./2026-08-13-private-mac-remote-package-ci-access.md) | 已修复，两架构 CI 验证通过 |
| 2026-08-13 | [真实候选版本号导致预发布生命周期测试夹具失败](./2026-08-13-preview-lifecycle-fixture-current-version.md) | 已修复，自动化验证通过 |
| 2026-08-14 | [内测邀请码兑换成功但客户端无反应](./2026-08-14-early-access-fractional-server-time.md) | 已修复，等待签名安装包与用户验收 |
| 2026-08-14 | [预览候选首次打开设置窗口因私有资源 Bundle 路径崩溃](./2026-08-14-preview-private-resource-bundle-startup-crash.md) | 已修复，等待新签名候选验证 |
| 2026-08-14 | [1.8.22 点击快捷指令后 App 崩溃](./2026-08-14-quick-commands-click-crash.md) | 源码修复完成，等待新签名包与用户验收 |
| 2026-08-14 | [私有邀请码页面显示本地化 Key 且文本编辑快捷键不可用](./2026-08-14-private-enrollment-localization-edit-shortcuts.md) | 候选修复完成，等待最终签名 App 人工验收 |
| 2026-08-14 | [Watch 与 iPhone 附近连接同时回归](./2026-08-14-watch-ios-nearby-connection-regression/DEBUG.md) | 已修复并通过自动化/本机发布验证，等待实际设备验收 |
| 2026-08-15 | [Watch BLE 音频积压阻塞 iPhone 语音](./2026-08-15-watch-ble-audio-backlog-blocks-iphone/DEBUG.md) | 候选修复完成，等待真实 Watch 与实际测试 Mac 验收 |
| 2026-08-15 | [移动设备已连接后仍显示正在等待](./2026-08-15-mobile-connection-still-shows-waiting/DEBUG.md) | 候选修复完成，等待真实 iPhone / Watch 验收 |
| 2026-08-16 | [macOS 签名发布并发缓存冲突与无限等待](./2026-08-16-macos-signed-release-timeout.md) | 第二次修复完成，等待下一次真实受保护工作流验证 |
| 2026-08-16 | [发布阶段 heartbeat 与 timeout 同时到期导致 CI 偶发失败](./2026-08-16-release-stage-heartbeat-timeout-flake.md) | 已修复，自动化验证通过 |
| 2026-08-17 | [正式版晋升 Runner 缺少 ripgrep](./2026-08-17-stable-promotion-runner-missing-rg.md) | 已修复，等待下一次受保护晋升验证 |
| 2026-08-17 | [MiRemoteV 2ch 音频通道偶发失效，重新选择后恢复](./2026-08-17-miremotev-audio-channel-stale-until-reselected.md) | 宿主侧候选修复完成，等待真实 MiRemoteV 与第三方 App 验收 |
| 2026-08-17 | [Onboarding 语音工具页卡片错位并依赖内部滚动](./2026-08-17-onboarding-voice-tool-layout-scroll.md) | 候选修复完成，浅色与深色页面已复验 |
| 2026-08-17 | [没有实体遥控器的用户无法完成 Onboarding](./2026-08-17-onboarding-requires-physical-remote.md) | 候选修复完成，等待 iPhone 与网页版真机验收 |
| 2026-08-18 | [Onboarding 普通音频设备与手动文字错误通过](./2026-08-18-onboarding-miremote-and-manual-text-gates.md) | 候选修复完成，等待真实语音工具验收 |
| 2026-08-19 | [Onboarding 错误拒绝 BlackHole 2ch](./2026-08-19-onboarding-blackhole-support.md) | 候选修复完成，等待真实 BlackHole 验收 |
| 2026-08-21 | [签名前失败的 attestation 阻止同版本预览恢复](./2026-08-21-pre-signing-attestation-blocks-preview-recovery.md) | 已修复，自动化验证通过；等待受保护预览发布验证 |
| 2026-08-21 | [预览发布身份校验缺少 GH_TOKEN](./2026-08-21-release-identity-missing-gh-token.md) | 已修复，`v1.9.6` 受保护预览发布验证通过 |
| 2026-08-21 | [Onboarding 离开输入法页后重复触发输入法确认](./2026-08-21-onboarding-input-source-confirmation-repeats.md) | 已修复，自动化通过；等待两款输入法真机验收 |
| 2026-08-23 | [运行时切换输入法反复触发系统确认且不会恢复原输入法](./2026-08-23-runtime-input-source-confirmation-and-restore.md) | 候选修复完成，等待两款输入法与遥控器验收 |
| 2026-08-21 | [设置页只展示已连接遥控器](./2026-08-21-settings-connected-remotes-only.md) | 已修复，自动化与构建通过；等待真实双遥控器和首次配对验收 |
| 2026-08-20 | [重新授权后 HID 监听未恢复](./2026-08-20-hid-permission-recovery.md) | 候选修复完成，等待真实权限与遥控器验收 |
| 2026-08-28 | [回眸记录过多时重复、空白、卡顿及应用记录不可见](./2026-08-28-transcript-history-list-identity-and-window.md) | 候选修复完成，等待大规模归档与微信真机 UI 验收 |
| 2026-08-31 | [Issue #307 输入源激活顺序](./2026-08-31-input-source-trigger-order.md) | 候选修复完成，等待两款输入法真机验收 |
| 2026-08-31 | [Issue #106 默认返回键](./2026-08-31-default-back-button.md) | 候选修复完成，等待实体遥控器真机验收 |
| 2026-08-31 | [Issue #283 恢复最近物理输入](./2026-08-31-default-input-restore.md) | 候选修复完成，等待 Wave Link 真机验收 |
| 2026-09-10 | [Siri Remote 触摸指示器缺失与移动/滚动边界不清](./2026-09-10-siri-remote-touch-feedback-and-mode-boundary.md) | 候选修复及自动化完成，等待签名包真机视觉与体感验收 |

## 调查证据与验证边界

按根目录 `AGENTS.md` 的证据驱动流程调查。可以先查看代码来形成假设，再使用现场复现、已有日志、失败回归测试或最小实验验证。正式修复前必须确认根因；日志缺失时记录原因和替代证据。每份记录区分已确认事实、假设、自动化结果和真实环境结果，不得把模拟或构建通过写成真机验收。

## 记录模板

新文件至少包含以下字段：

- 时间：发现或首次记录日期
- 状态：调查中、已修复、等待真机验证或已归档
- 影响范围：版本、平台、设备和用户场景
- 功能点：对应模块或用户功能
- 简单描述：一句话说明错误行为
- 原始记录：日志、提交、版本历史或用户反馈

详细过程记录错误证据、可用日志或缺口、假设实验、根因、最小修复、原始用例复验及稳定回归；历史资料不足时应明确说明，不得补写推测。

- [2026-11-16：统一遥控器卡片、历史名称与整体状态候选](2026-11-16-remote-card-history-and-status.md)
