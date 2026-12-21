import AppKit
import Foundation

#if SAYALL_REMOTE_ARTWORK_ENABLED && canImport(SayAllRemoteArtwork)
import SayAllRemoteArtwork
#endif

/// 宿主侧远程图片接入点。私有组件缺席时（公开独立构建）一律返回 nil，
/// 界面回退占位图；旧真机照片不再内置进任何包。
enum RemoteArtworkHost {
    static func start() {
        #if SAYALL_REMOTE_ARTWORK_ENABLED && canImport(SayAllRemoteArtwork)
        RemoteArtworkStore.shared.start()
        #endif
    }

    /// 资源名（VoiceRemoteCatalog 的路由键）→ 图位图片。
    /// 无远程覆盖时返回私有包内置的通用图；图位被下架或无组件时返回 nil。
    static func image(resourceName: String) -> NSImage? {
        #if SAYALL_REMOTE_ARTWORK_ENABLED && canImport(SayAllRemoteArtwork)
        guard let slot = RemoteArtworkSlot(photoResourceName: resourceName) else { return nil }
        return RemoteArtworkStore.shared.image(for: slot)
        #else
        return nil
        #endif
    }
}
