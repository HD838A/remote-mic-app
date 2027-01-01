import AppKit

/// 进程级缓存已解码的随包位图。
///
/// SwiftUI 视图体每次刷新都会重新执行取图逻辑，直接 `NSImage(contentsOf:)`
/// 会在主线程同步解码整张 PNG；状态更新或滚动时反复解码会累积成可感知的卡顿。
/// 随包资源在进程生命周期内不会变化，因此按资源文件路径缓存解码结果。
enum BundledImageCache {
    private static let images = NSCache<NSString, NSImage>()

    static func image(
        in bundle: Bundle,
        resource: String,
        withExtension resourceExtension: String,
        subdirectory: String? = nil
    ) -> NSImage? {
        guard let url = bundle.url(
            forResource: resource,
            withExtension: resourceExtension,
            subdirectory: subdirectory
        ) else { return nil }
        return image(at: url)
    }

    static func image(at url: URL) -> NSImage? {
        let key = url.standardizedFileURL.path as NSString
        if let cached = images.object(forKey: key) {
            return cached
        }
        guard let image = NSImage(contentsOf: url) else { return nil }
        images.setObject(image, forKey: key)
        return image
    }
}
