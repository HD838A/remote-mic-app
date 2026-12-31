import Combine
import SwiftUI

/// 使用量统计的独立变更发布者。
///
/// 统计值在每次按键和语音会话结束时都会变化；若继续挂在 `AppSettings` 的
/// `@Published` 上，所有观察 `AppSettings` 的视图（整个设置页与根视图）都会在
/// 每次按键后重算，在 Intel 上单次可达数百毫秒。设置页里只有统计页需要监听它。
final class UsageStatisticsNotifier: ObservableObject {
    @Published private(set) var revision: UInt64 = 0

    func notifyChange() {
        revision &+= 1
    }
}

/// 仅在 `UsageStatisticsNotifier` 发布变化时重新求值内容，其余设置变化不会触发。
struct UsageStatisticsRefreshView<Content: View>: View {
    @ObservedObject var notifier: UsageStatisticsNotifier
    let content: () -> Content

    var body: some View {
        content()
    }
}
