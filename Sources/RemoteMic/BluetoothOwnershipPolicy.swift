import Foundation

/// 外设所有权规则：一台遥控器在任何时刻只应被一个桥的连接流程拥有。
///
/// 现场日志（2026-12-15/16 夜间）：屏幕唤醒路径对已 READY 的桥仍执行
/// `reconnectNow`（先拆后建），一夜触发 wifibt 唤醒数千次。
enum BluetoothWakeRecoveryPolicy {
    /// 自动触发（唤醒恢复、发现回投）不得重建健康的语音链路；只有用户显式
    /// 手动重连才允许拆除 ready 状态的连接。与语音键路径的
    /// `guard !isRemoteConnected(profileID)` 是同一设计语言。
    static func shouldRestart(isReady: Bool, manual: Bool) -> Bool {
        manual || !isReady
    }
}
