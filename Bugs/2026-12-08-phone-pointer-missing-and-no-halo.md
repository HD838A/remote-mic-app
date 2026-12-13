# iPhone 触控板可移动 Mac 光标，但 Mac 不显示光圈

- 时间：2026-12-08
- 状态：iPhone 触控已恢复；Mac 光圈源码修复完成，真实 Mac 新构建验收未完成
- 影响范围：macOS App；iPhone 触控板；`pointerEventsV1`；现有 Siri Remote 光圈
- 简单描述：iPhone 触控板已能移动 Mac 光标。当前 Mac 构建没有把手机指针事件接到 `SiriRemoteCursorFeedbackController`，所以光标周围没有光圈。

## 错误证据

1. 用户实测：iPhone 触控板恢复；Mac 光标移动；Mac 光标周围没有光圈。
2. 已安装的 Mac App `2.0.19 (527)` 包含 `PhonePointerInjector` 和 `pointerEventsV1`，所以指针注入可用。它的二进制不包含 `showPhonePointer`、`hidePhonePointer` 或 `phone_pointer`，所以没有手机光圈接入。
3. `origin/main` 的手机指针事件只注入系统鼠标事件，没有调用 `SiriRemoteCursorFeedbackController`。因此光标会动，光圈不出现。
4. iOS 只有收到 `pointerEventsV1` 才发送指针消息。当前 Mac 已声明该能力，iOS 发送正常。

## 原因

1. 手机指针注入已经存在。
2. 光圈控制器只服务 Apple Remote 反馈，没有手机指针入口。
3. Mac 发布构建不包含本 PR 的光圈接入。用户当前构建无法显示手机光圈。

## 修复

- 新增 `SiriRemoteCursorFeedbackController.showPhonePointer(speed:isPressed:)` 和 `hidePhonePointer(reason:)`。复用现有光圈的视图和定位，不进入 Apple Remote 的悬停点击状态。
- `BridgeAppModel` 在主线程把 `pointerMove` / `pointerButton` 结果映射到光圈：
  - 移动且未按下：显示 0.55 秒，再按空闲收起。
  - 按下和拖动：保持显示。
  - 释放、断开、权限失败或结果不可用：立即收起。
- 所有生命周期释放入口统一走 `releasePhonePointer(reason:)`，同时释放左键并收起光圈。
- `PhonePointerInjector.isPressed` 提供线程安全的按下状态只读值。

## 自动化验证

```text
swift test --disable-keychain \
  --filter 'PhonePointerInjectorTests|PhonePointerEventTests|SiriRemoteCursorFeedbackTests|RemoteButtonsTests|NearbyRemoteLifecycleTests'
```

结果：245 项 Swift Testing 通过；PhonePointerInjectorTests 14 项 XCTest 通过；0 失败。

真实协议客户端 harness：

- 使用真实 `PhoneRemoteServer`（TCP + ChaChaPoly + Bonjour 邀请）。
- `ready.capabilities` 返回 `["buttonEventsV1", "pointerEventsV1"]`。
- `pointerMove` 使光标移动；事件 tap 记录 `mouseMoved`。
- `pointerButton press` 产生 `leftMouseDown`，拖动产生 `leftMouseDragged`，释放产生 `leftMouseUp`。
- 断开时自动释放左键；权限缺失时返回 `pointerError` / `pointer_permission_required`。
- 光圈在移动、按下、拖动时可见，释放与断开后收起。截图见 PR 附件。

## 未完成与边界

- 真实 iPhone + 真实 Mac 的新 Mac 构建光圈验收未完成。
- 真实 Wi-Fi/P2P、辅助功能授权、真实触控手势、语音并发、多显示器和长按拖动仍需在真实设备上验收。
- 当前 Mac App `2.0.19 (527)` 不包含本修复。需要新的 Mac App 构建。
- 本次没有修改 iOS 源码，也没有修改 `pointerEventsV1` 协议字段。
