# 导航键（Page Down / Page Up / Home / End / 向前删除 / Help）自定义快捷键附带伪 Fn

- 时间：2026-12-18
- 状态：候选修复完成；待完整 Xcode `swift test` CI 及真实实体键盘/遥控器验收
- 影响范围：macOS 自定义快捷键录入、旧配置加载展示及快捷键执行（`v2.0.22` 及此前版本），影响全部非方向导航键（`Help` 114、`Home` 115、`Page Up` 116、`Forward Delete ⌦` 117、`End` 119、`Page Down` 121）
- 功能点：按键映射 → 自定义快捷键（`CustomKeyboardShortcut`）
- 简单描述：实体键盘录入 `Page Down` 等导航键时被保存为 `fn Page Down`，执行时还会额外注入一次物理 `Fn`（keyCode 63）按下/释放。

## 原始记录与证据

- 关联 Issue：#1390（以及历史同类 Issue #190 与提交 `18ab73a1`）。
- 现场反馈（2026-12-18，macOS 27.3 Apple Silicon，SayAll `v2.0.22` build `561`）：用户使用 ZMK 键盘通过固件切层发送 `Page Down`（固件内部切层不向系统发 `Fn`），在 SayAll 自定义快捷键录入后仍显示为 `fn Page Down`；通过「标准键盘」软键盘点选 `Page Down` 则无 `fn`。
- 日志缺口：未采集现场运行日志，根因通过本机 macOS 27.3 `CGEvent`/`NSEvent` 最小实验及编译生产源码复现确认。

## 根因实验

1. 在 macOS 27.3（arm64）构造裸 `CGEvent(keyboardEventSource: .hidSystemState, virtualKey: code, keyDown: true)` 并转为 `NSEvent`，实测默认标志位：
   - `Help (114)`、`Home (115)`、`Page Up (116)`、`Forward Delete (117)`、`End (119)`、`Page Down (121)` 全部默认携带 `cgFn=true`、`nsFn=true`（与四颗方向键 `123...126` 行为一致）。
   - `Return (36)`、`Delete (51)`、`F20 (90)` 为 `cgFn=false`、`nsFn=false`。
2. 编译未修改的 `Sources/RemoteMic/RemoteButtons.swift`、`ShortcutCaptureMonitor.swift`、`ShortcutEventSequence.swift` 运行复现验证：
   - 6 个导航键（`114, 115, 116, 117, 119, 121`）在带系统 `.maskSecondaryFn` 录入时均显示为 `"fn ..."`；
   - 通过 `ShortcutCaptureMonitor` 捕获 `Page Down (121)` 时记录 `has_function=true modifier_count=1`；
   - 通过 `ShortcutEventSequence.send` 执行时额外注入了 `Fn` 键码 63（实际事件序列 `[63, 121, 121, 63]`）。

## 代码根因

`Sources/RemoteMic/RemoteButtons.swift` 中的 `CustomKeyboardShortcut.normalizedModifierFlags(keyCode:modifierFlags:)` 在 #190 修复（提交 `18ab73a1`）中仅对四颗方向键 `(123...126)` 移除了 `.function`：

```swift
if (123...126).contains(keyCode) {
    normalized.remove(.function)
}
```

其余 6 个同样会由 macOS 自动附带伪 `.function` 标记的导航键（`114, 115, 116, 117, 119, 121`，与 `StandardKeyboardKey.navigationRows` 及 `ShortcutEventSequence.functionLayerKind` 一致）未被纳入。

## 最小修复

- 在 `Sources/RemoteMic/RemoteButtons.swift` 中定义 `CustomKeyboardShortcut.systemFunctionFlagNavigationKeyCodes` 覆盖全部 10 个导航键（`114, 115, 116, 117, 119, 121, 123, 124, 125, 126`），并在 `normalizedModifierFlags` 中移除伪 `.function`。
- 保持 `F1–F20` 及普通按键的 `.function` 语义不变（保留 `Fn + F12`、`Fn + F20`、`Fn + T` 等既有能力与测试）。
- 因 `modifierFlags` getter 复用 `normalizedModifierFlags`，历史已录制的 `fn Page Down` 等旧配置加载展示和执行时也会自动忽略伪 `Fn`，无需数据迁移。
- 补充单元测试：
  - `Tests/RemoteMicTests/RemoteButtonsTests.swift`：`extendedNavigationShortcutsIgnoreSystemFunctionMarkerWhenRecordedLoadedOrSent`（覆盖全部 6 个键的裸录、带 `⌘` 录制、旧 JSON 解码展示及 `KeyboardInjector.send` 不额外发 keyCode 63）。
  - `Tests/RemoteMicTests/ShortcutCaptureMonitorTests.swift`：`capturingNavigationKeyStripsSystemFunctionFlagAndLogsZeroModifiers`（覆盖 `ShortcutCaptureMonitor` 捕获 `Page Down` 时记录 `has_function=false`、`modifier_count=0`）。

## 验证记录与边界

- **语法与编译复验**：
  - `swiftc -parse Sources/RemoteMic/RemoteButtons.swift Tests/RemoteMicTests/RemoteButtonsTests.swift Tests/RemoteMicTests/ShortcutCaptureMonitorTests.swift` 通过。
  - 直接编译修改后的生产源码（`RemoteButtons.swift`、`VoiceKeyMode.swift`、`ShortcutCaptureMonitor.swift`、`ShortcutEventSequence.swift`、`EventTapPort.swift`、`EventTapRunLoop.swift`、`SystemKeyEventDecoder.swift`）执行隔离验证，修复前 7/7 失败用例全部转为通过（`TOTAL_FAILURES=0`：`sendCodes=[code, code]`，`has_function=false modifier_count=0`；`F20`/`F5`/`T` 显式 `.function` 保持不变）。
- **静态治理与边界检查**：已运行 `scripts/verify-repository-governance.sh`、`scripts/check-repository-boundaries.sh`、`scripts/verify-localizations.sh` 及 `git diff --check`。
- **本机环境限制与未覆盖边界**：
  - 本机仅安装 Command Line Tools（无完整 `Xcode.app`，缺少 `SwiftUIMacros` 插件），完整 `swift test --disable-keychain` 与双架构 Release 构建需由 GitHub Actions `macOS CI`（`xcode-27`）执行验证。
  - 真实实体键盘（ZMK/104 键/MacBook `Fn+↓`）、真实遥控器触发及目标 App 翻页行为验收尚未在签名包上完成，当前交付标记为候选。
