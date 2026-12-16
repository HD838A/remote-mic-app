import Foundation

/// 外设所有权规则：一台遥控器在任何时刻只应被一个桥的连接流程拥有。
///
/// 现场日志（2026-12-15/16 夜间）：屏幕唤醒路径对已 READY 的桥仍执行
/// `reconnectNow`（先拆后建），同时 discovery 桥在目标桥两次 attempt 的间隙
/// 接管同一外设——两个 `CBCentralManager` 交替建立与拆除 GATT 连接，
/// 形成每 5-21 秒一轮的自我断连风暴（`BLE DISCONNECTED phase=disconnecting
/// error_code=0`），一夜触发 wifibt 唤醒数千次。
enum BluetoothWakeRecoveryPolicy {
    /// 自动触发（唤醒恢复、发现回投）不得重建健康的语音链路；只有用户显式
    /// 手动重连才允许拆除 ready 状态的连接。与语音键路径的
    /// `guard !isRemoteConnected(profileID)` 是同一设计语言。
    static func shouldRestart(isReady: Bool, manual: Bool) -> Bool {
        manual || !isReady
    }
}

enum BluetoothDiscoveryAdmissionPolicy {
    /// discovery 桥只负责发现「尚无目标桥实例」的设备：目标桥字典里存在
    /// 标识符（无论 ready、空闲退避还是终态失败）就意味着所有权已分配，
    /// discovery 再走一遍 adopted→connectBluetoothIdentifier 只会制造第二个
    /// central 的连接竞争。空闲与失败桥的自救由自身预算和手动恢复负责。
    static func mayAdopt(identifier: UUID, ownedIdentifiers: Set<UUID>) -> Bool {
        !ownedIdentifiers.contains(identifier)
    }
}
