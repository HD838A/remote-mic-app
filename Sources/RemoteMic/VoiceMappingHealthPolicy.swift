import Foundation

/// 语音键原生映射的运行期健康策略。
///
/// 映射只在启动、蓝牙就绪、语音键模式切换和屏幕唤醒时写入。另一个进程
/// （第二个 App 实例、测试宿主）或 HID 服务重建都可能把它改写成别的值，
/// 此时音频流和按键页面看起来都正常，只有目标语音工具收不到触发键。
/// 这里只定义「期望映射」和「何时检查、何时修复」的纯规则；
/// `BridgeAppModel` 负责周期回读并按这些规则自我修复。
enum VoiceMappingHealthPolicy {
    /// 周期回读间隔。检查只读取 IOHID 服务上的映射属性，成本远低于写入；
    /// 15 秒把外部改写造成的失效窗口限制在最多一个检查周期加一次按键。
    static let checkInterval: TimeInterval = 15

    /// 两次修复写入之间的最短间隔，避免服务枚举抖动时连续改写。
    static let repairCooldown: TimeInterval = 30

    /// 与 `applyHIDSettings` 及唤醒补写保持一致：Fn 点按模式和非 Fn 模式
    /// 都中和物理语音键（改由软件注入触发键），Fn 长按模式要求写 `F5 → Fn`。
    static func expectedNeutralize(voiceKeyMode: VoiceKeyMode, fnTapModeEnabled: Bool) -> Bool {
        voiceKeyMode != .function || fnTapModeEnabled
    }

    static func shouldCheck(started: Bool, requiresMappingCleanup: Bool) -> Bool {
        started && !requiresMappingCleanup
    }

    enum RepairDisposition: Equatable {
        case proceed
        case deferVoiceActive
        case deferCooldown
    }

    /// 语音进行中改写 `UserKeyMapping` 可能打断已经按住的触发键；冷却窗口内
    /// 的持续不一致由下一次周期检查继续尝试。
    static func repairDisposition(
        isStreaming: Bool,
        isVoiceKeyHeld: Bool,
        lastRepairAt: Date?,
        now: Date
    ) -> RepairDisposition {
        if isStreaming || isVoiceKeyHeld {
            return .deferVoiceActive
        }
        if let lastRepairAt, now.timeIntervalSince(lastRepairAt) < repairCooldown {
            return .deferCooldown
        }
        return .proceed
    }
}
