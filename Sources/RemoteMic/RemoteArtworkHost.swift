import AppKit
import Foundation

#if SAYALL_REMOTE_ARTWORK_ENABLED && canImport(SayAllRemoteArtwork)
import SayAllRemoteArtwork
#endif

/// 宿主侧远程图片接入点。私有组件缺席时（公开独立构建）一律返回 nil，
/// 界面回退宿主内置的规范占位图；旧真机照片不再内置进任何包。
enum RemoteArtworkHost {
    static func start() {
        #if SAYALL_REMOTE_ARTWORK_ENABLED && canImport(SayAllRemoteArtwork)
        RemoteArtworkStore.shared.start()
        #endif
    }

    /// 资源名（VoiceRemoteCatalog 的路由键）→ 图位图片。
    /// 无远程覆盖时返回私有包内置的通用图；图位被下架时返回规范占位图。
    /// 私有组件缺席（公开构建）时返回宿主内置的同规范占位图。
    static func image(resourceName: String) -> NSImage? {
        #if SAYALL_REMOTE_ARTWORK_ENABLED && canImport(SayAllRemoteArtwork)
        guard let slot = RemoteArtworkSlot(photoResourceName: resourceName) else { return nil }
        return RemoteArtworkStore.shared.image(for: slot)
        #else
        guard let slotName = slotName(forResourceName: resourceName) else { return nil }
        return placeholderImage(slotName: slotName)
        #endif
    }

    /// 资源名 → 图位原始名（与私有包 RemoteArtworkSlot 的路由规则一致，供无组件时使用）。
    static func slotName(forResourceName resourceName: String) -> String? {
        switch resourceName {
        case "RC001-remote-photo": return "rc001"
        case "RC003-remote-photo": return "rc003"
        default: return nil
        }
    }

    /// 图位规范占位图。私有模式取存储层当前图（远程/通用/占位按回退链）；
    /// 公开模式加载宿主 `Resources/<slot>-placeholder.png`（与远程图同尺寸/包围盒模板）。
    static func placeholderImage(slotName: String) -> NSImage? {
        #if SAYALL_REMOTE_ARTWORK_ENABLED && canImport(SayAllRemoteArtwork)
        guard let slot = RemoteArtworkSlot(rawValue: slotName) else { return nil }
        return RemoteArtworkStore.shared.image(for: slot)
        #else
        return bundledPlaceholder(slotName: slotName)
        #endif
    }

    private static let placeholderCacheLock = NSLock()
    private static var placeholderCache: [String: NSImage?] = [:]

    private static func bundledPlaceholder(slotName: String) -> NSImage? {
        if let cached = placeholderCacheLock.withLock({ placeholderCache[slotName] }) {
            return cached
        }
        let image = Bundle.main
            .url(forResource: "\(slotName)-placeholder", withExtension: "png")
            .flatMap { NSImage(contentsOf: $0) }
        placeholderCacheLock.withLock { placeholderCache[slotName] = image }
        return image
    }
}
