# 语音键设为右 Command 时发出的合成事件缺少 flagsChanged 类型

## 现象与背景

- 开发基线：`origin/main` `6a1251c018d3feced9283c8a4acdffa23d2e6171`
- 现象：将遥控器语音键设为「右 Command」，并在微信输入法中设置「长按右 Command 唤起语音输入」后，长按遥控器语音键无法唤起微信输入法语音；将语音键改回默认「Fn」时同一设备与输入法可正常唤起并收音。

## 根因

1. 默认 `VoiceKeyMode.function` 走 [RemoteVoiceFunctionMapper.swift](../Sources/RemoteMic/RemoteVoiceFunctionMapper.swift) 的 IOKit HID `UserKeyMapping` 硬件重映射，由 macOS 内核原生发送 `.flagsChanged` 事件。
2. 非 Fn 语音键（如 `.rightCommand`）先中和硬件 F5，再通过 `KeyboardInjector.setVoiceKeyPressed` → `KeyboardInjector.postKeyState`（[KeyboardInjector.swift](../Sources/RemoteMic/KeyboardInjector.swift)）软件注入。
3. 旧实现中 `postKeyState` 使用 `CGEvent(keyboardEventSource: source, virtualKey: code, keyDown: isDown)` 构造事件后直接设置 `event.flags` 并投递，**没有**将修饰键事件类型设置为 `.flagsChanged`，实际发出的是 `.keyDown` / `.keyUp`。
4. 微信输入法等通过 `.flagsChanged` 监听右 Command 长按的工具收不到对应事件；既有单元测试注入了 mock `keyStatePoster`，只断言 `(code, isDown, flags)`，未校验真实构造出的 `CGEvent.type`。

## 最小修复

- 在 `KeyboardInjector` 中新增 `modifierKeyCodes`（覆盖左/右 Command、Option、Shift、Control 与 Fn）与可测构造器 `makeKeyStateEvent`。
- 当 `code` 属于修饰键时显式设置 `event.type = .flagsChanged`（与 `ShortcutEventSequence` 保持一致），普通按键保持 `.keyDown` / `.keyUp`。
- 在 [VoiceKeyModeTests.swift](../Tests/RemoteMicTests/VoiceKeyModeTests.swift) 新增 `keyStateEventUsesFlagsChangedForAllVoiceAndStandaloneModifiers`，验证全部语音键模式、全部独立修饰键及普通按键构造出的 `CGEvent.type`、虚拟键码、修饰位和 `syntheticEventMarker`。

## 验证结果

- `swift test --disable-keychain --filter VoiceKeyModeTests`：25/25 通过。
- `swift test --disable-keychain --filter 'RemoteButtonsTests|AppSwitcher|ShortcutEventSequenceTests'`：210/210 通过。
- `scripts/verify-repository-governance.sh`：通过。
- 本机 `public` 本地测试包（`SayAll.app` build 552，commit `b1950209`）实测：用户反馈遥控器语音键设为右 Command 后可正常长按唤起微信输入法语音输入。
- 未覆盖边界：尚未在完整私有组件集成包（`required` 模式）、Intel macOS、Apple Siri Remote / Chromecast / iPhone 语音入口及豆包/Typeless 等其他工具上完成全矩阵真机验收。
