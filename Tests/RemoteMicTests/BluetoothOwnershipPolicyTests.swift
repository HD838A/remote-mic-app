import Foundation
import Testing
@testable import RemoteMic

@Suite("Bluetooth ownership policy")
struct BluetoothOwnershipPolicyTests {
    @Test func automaticWakeNeverRestartsAReadyLink() {
        #expect(!BluetoothWakeRecoveryPolicy.shouldRestart(isReady: true, manual: false))
    }

    @Test func automaticWakeRecoversADownLink() {
        #expect(BluetoothWakeRecoveryPolicy.shouldRestart(isReady: false, manual: false))
    }

    @Test func explicitManualReconnectMayReplaceAReadyLink() {
        // 用户在卡片上点「重连」是显式意图，允许先拆后建。
        #expect(BluetoothWakeRecoveryPolicy.shouldRestart(isReady: true, manual: true))
    }

    @Test func discoverySkipsIdentifiersOwnedByTargetBridges() {
        let owned = UUID()
        let fresh = UUID()
        #expect(!BluetoothDiscoveryAdmissionPolicy.mayAdopt(
            identifier: owned, ownedIdentifiers: [owned]
        ))
        #expect(BluetoothDiscoveryAdmissionPolicy.mayAdopt(
            identifier: fresh, ownedIdentifiers: [owned]
        ))
    }

    @Test func wakeStormRegressionGuard() {
        // 现场回归（2026-12-15 夜间日志）：8890 次唤醒全部来自「ready 桥被自动
        // 触发反复重建」。模拟一轮风暴时序：桥在断开的瞬间会被 discovery 重新
        // 收养（旧行为），修复后所有权成立期间任何自动触发都必须被拒。
        let identifier = UUID()
        var bridges: [UUID] = []
        var restarts = 0
        for _ in 0 ..< 20 {
            // 桥已建立（ready）：唤醒/发现触发一律不得重建
            bridges = [identifier]
            if BluetoothWakeRecoveryPolicy.shouldRestart(isReady: true, manual: false) {
                restarts += 1
            }
            if BluetoothDiscoveryAdmissionPolicy.mayAdopt(
                identifier: identifier,
                ownedIdentifiers: Set(bridges)
            ) {
                restarts += 1
            }
        }
        #expect(restarts == 0)
    }
}
