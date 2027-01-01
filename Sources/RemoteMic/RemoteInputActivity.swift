import Combine
import Foundation
import SwiftUI

/// 高频按键活动状态（按下/松开、最近按键、映射画布高亮）。
///
/// 这些值每个 HID 事件都会变化；若作为 `BridgeAppModel` 的 `@Published`，每次按键
/// 都会让观察整个 model 的设置页与根视图重算，在 Intel 上造成数百毫秒输入延迟。
/// 改为独立发布者后，只有真正展示按键高亮的画布和引导页接收这些更新。
final class RemoteInputActivity: ObservableObject {
    @Published var activeRemoteButtons: Set<RemoteButton> = []
    @Published var activeAppleRemoteControlIDs: Set<String> = []
    @Published var activeChromecastControlIDs: Set<String> = []
    @Published var lastRemoteButtonPress: RemoteButton?
    @Published var lastRemoteButtonPressProfileID: UUID?
}

/// 仅在按键活动变化时重新求值内容，避免把整个设置页一起刷新。
struct RemoteInputActivityRefreshView<Content: View>: View {
    @ObservedObject var activity: RemoteInputActivity
    let content: () -> Content

    var body: some View {
        content()
    }
}
