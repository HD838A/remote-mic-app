import Foundation

/// 决定一个按键的标题要不要同步给某一类接收端。
///
/// 两套接收端的差别不在产品语义，而在传输层：
/// - 手机、网页走 TCP / WebSocket，消息再大也能完整到达，所以**每个有动作的键都发**，
///   包括出厂默认。TV（切换 App）、菜单（上下文菜单）这类默认动作从图标看不出来，
///   不下发就是一片空白，用户无从判断按键做什么。
/// - Watch 走 BLE 通知，`WatchBluetoothRemoteServer` 用单次 `updateValue` 发送、不按 MTU 分片，
///   超长会被静默截断，而手表端对每条通知整帧解码——截断即 `ble_message_rejected`，握手直接失败。
///   手表目前也不渲染标题，所以保持原来的「只发用户改过的键」小字典。
enum PhoneRemoteButtonTitlePolicy {
    /// 手机 / 网页：除真正没有动作（`.disabled`）的键外都下发。
    ///
    /// 空标题同样不发：客户端把「有标题」当作「要渲染文字」，空串会占掉标签位置、
    /// 把图标挤小，却什么也不显示。
    static func publishesFullTitle(action: ButtonAction, hasProfileTitle: Bool, title: String) -> Bool {
        guard !title.isEmpty else { return false }
        return hasProfileTitle || action != .disabled
    }

    /// Watch：只下发键位方案覆盖过、或与出厂默认不同的键，保持 `ready` 消息的现有体积。
    ///
    /// 没有出厂默认的键（Chromecast 的 YouTube / Netflix / 输入源）只要配了动作就算自定义；
    /// 它们没配时是 `.disabled`，前面已经排除。
    static func publishesCompactTitle(
        action: ButtonAction,
        hasProfileTitle: Bool,
        defaultAction: ButtonAction?
    ) -> Bool {
        if hasProfileTitle { return true }
        guard action != .disabled else { return false }
        guard let defaultAction else { return true }
        return action != defaultAction
    }
}
