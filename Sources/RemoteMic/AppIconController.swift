import AppKit
import Foundation

struct AppIconIdentifier: RawRepresentable, Hashable, Identifiable, Codable {
    static let standard = AppIconIdentifier(rawValue: "standard")
    static let facetedDuck = AppIconIdentifier(rawValue: "faceted-duck")

    let rawValue: String

    var id: String { rawValue }

    init(rawValue: String) {
        self.rawValue = rawValue
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        rawValue = try container.decode(String.self)
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(rawValue)
    }
}

struct AppIconOption: Identifiable {
    let id: AppIconIdentifier
    let titleKey: String
    private let imageBox: AppIconLazyImage

    var image: NSImage { imageBox.image }

    init(id: AppIconIdentifier, titleKey: String, image: NSImage) {
        self.id = id
        self.titleKey = titleKey
        self.imageBox = AppIconLazyImage(imageProvider: { image })
    }

    init(
        id: AppIconIdentifier,
        titleKey: String,
        imageProvider: @escaping () -> NSImage
    ) {
        self.id = id
        self.titleKey = titleKey
        self.imageBox = AppIconLazyImage(imageProvider: imageProvider)
    }

    func releaseImage() {
        imageBox.release()
    }
}

/// 候选图标只在第一次真正被显示或应用时解码，避免后台常驻时把
/// 所有 1024×1024 候选图都解码进内存。
private final class AppIconLazyImage {
    private let provider: () -> NSImage
    private var cached: NSImage?

    init(imageProvider: @escaping () -> NSImage) {
        provider = imageProvider
    }

    var image: NSImage {
        if let cached {
            return cached
        }
        let loaded = provider()
        cached = loaded
        return loaded
    }

    func release() {
        cached = nil
    }
}

private struct BundledAppIconDefinition {
    let id: AppIconIdentifier
    let resourceName: String
    let titleKey: String
    let contentScale: CGFloat
}

struct AppIconCatalog {
    // Register future icons here with a stable semantic ID and a matching
    // Resources/AppIcons/<resourceName>.png file.
    private static let bundledDefinitions: [BundledAppIconDefinition] = [
        BundledAppIconDefinition(
            id: .facetedDuck,
            resourceName: "faceted-duck",
            titleKey: "about.preferences.app_icon_faceted_duck",
            contentScale: 0.92
        ),
    ]

    let options: [AppIconOption]

    init(options: [AppIconOption]) {
        self.options = options
    }

    init(standardImage: NSImage, additionalOptions: [AppIconOption] = []) {
        options = [
            AppIconOption(
                id: .standard,
                titleKey: "about.preferences.app_icon_standard",
                image: standardImage
            ),
        ] + additionalOptions.filter { $0.id != .standard }
    }

    @MainActor
    static func live(
        resourceBundle: Bundle = RemoteMicResourceBundle.mainOrDevelopment
    ) -> AppIconCatalog {
        let standardOption = AppIconOption(
            id: .standard,
            titleKey: "about.preferences.app_icon_standard",
            imageProvider: {
                Self.image(
                    named: "standard",
                    extension: "png",
                    subdirectory: "AppIcons",
                    in: resourceBundle
                ) ?? NSApplication.shared.applicationIconImage ?? NSImage(
                    size: NSSize(width: 512, height: 512)
                )
            }
        )
        let additionalOptions = bundledDefinitions.compactMap { definition -> AppIconOption? in
            guard let url = resourceBundle.url(
                forResource: definition.resourceName,
                withExtension: "png",
                subdirectory: "AppIcons"
            ) else {
                return nil
            }
            return AppIconOption(
                id: definition.id,
                titleKey: definition.titleKey,
                imageProvider: {
                    guard let sourceImage = NSImage(contentsOf: url) else {
                        return NSImage(size: NSSize(width: 512, height: 512))
                    }
                    return Self.applicationIconImage(
                        sourceImage,
                        contentScale: definition.contentScale
                    )
                }
            )
        }
        return AppIconCatalog(options: [standardOption] + additionalOptions)
    }

    func resolvedIdentifier(for requestedIdentifier: AppIconIdentifier) -> AppIconIdentifier {
        if options.contains(where: { $0.id == requestedIdentifier }) {
            return requestedIdentifier
        }
        return options.contains { $0.id == .facetedDuck } ? .facetedDuck : .standard
    }

    func image(for requestedIdentifier: AppIconIdentifier) -> NSImage {
        option(for: requestedIdentifier).image
    }

    func releaseCachedImages() {
        for option in options {
            option.releaseImage()
        }
    }

    private func option(for requestedIdentifier: AppIconIdentifier) -> AppIconOption {
        let identifier = resolvedIdentifier(for: requestedIdentifier)
        return options.first { $0.id == identifier } ?? options[0]
    }

    static func applicationIconImage(
        _ sourceImage: NSImage,
        contentScale: CGFloat
    ) -> NSImage {
        let clampedScale = min(max(contentScale, 0.1), 1)
        guard clampedScale < 1 else { return sourceImage }

        let result = NSImage(size: sourceImage.size, flipped: false) { canvas in
            NSGraphicsContext.current?.imageInterpolation = .high
            let contentSize = NSSize(
                width: canvas.width * clampedScale,
                height: canvas.height * clampedScale
            )
            let contentRect = NSRect(
                x: canvas.midX - contentSize.width / 2,
                y: canvas.midY - contentSize.height / 2,
                width: contentSize.width,
                height: contentSize.height
            )
            sourceImage.draw(
                in: contentRect,
                from: NSRect(origin: .zero, size: sourceImage.size),
                operation: .sourceOver,
                fraction: 1
            )
            return true
        }
        result.isTemplate = sourceImage.isTemplate
        return result
    }

    private static func image(
        named resourceName: String,
        extension resourceExtension: String,
        subdirectory: String? = nil,
        in bundle: Bundle
    ) -> NSImage? {
        guard let url = bundle.url(
            forResource: resourceName,
            withExtension: resourceExtension,
            subdirectory: subdirectory
        ) else { return nil }
        return NSImage(contentsOf: url)
    }
}

@MainActor
final class AppIconController {
    let catalog: AppIconCatalog

    private let applyImage: (NSImage) -> Void
    private var operationID: UInt = 0

    init() {
        catalog = .live()
        applyImage = { image in
            // Native AppKit and SwiftUI alerts read this named image, not the Dock override.
            // Keep the bundle's opaque ICNS separate from the selected rounded runtime logo.
            NSImage(named: NSImage.applicationIconName)?.setName(nil)
            image.setName(NSImage.applicationIconName)
            let application = NSApplication.shared
            application.applicationIconImage = image
            Self.updateMiniwindowImages(image, in: application.windows)
            application.dockTile.display()
        }
    }

    static func updateMiniwindowImages(_ image: NSImage, in windows: [NSWindow]) {
        for window in windows {
            window.miniwindowImage = image
        }
    }

    init(
        catalog: AppIconCatalog,
        applyImage: @escaping (NSImage) -> Void
    ) {
        self.catalog = catalog
        self.applyImage = applyImage
    }

    @discardableResult
    func apply(
        _ requestedIdentifier: AppIconIdentifier,
        source: String
    ) -> AppIconIdentifier {
        operationID &+= 1
        let currentOperationID = operationID
        let appliedIdentifier = catalog.resolvedIdentifier(for: requestedIdentifier)
        let requestedLogIdentifier = appliedIdentifier == requestedIdentifier
            ? appliedIdentifier.rawValue
            : "unavailable"
        AppLogger.shared.write(
            "APP_ICON CHANGE operation_id=\(currentOperationID) phase=requested " +
                "source=\(source) requested=\(requestedLogIdentifier)"
        )

        applyImage(catalog.image(for: appliedIdentifier))
        let result = appliedIdentifier == requestedIdentifier ? "applied" : "fallback"
        let reason = appliedIdentifier == requestedIdentifier
            ? "selection_available"
            : "resource_unavailable"
        AppLogger.shared.write(
            "APP_ICON CHANGE operation_id=\(currentOperationID) phase=completed " +
                "result=\(result) reason=\(reason) applied=\(appliedIdentifier.rawValue)"
        )
        return appliedIdentifier
    }

    /// 后台无 Dock 图标时释放图标解码缓存；窗口再次显示或 Dock 图标
    /// 重新启用时由 `updateDockActivationPolicy` 重新应用图标。
    func releaseBackgroundImages() {
        guard NSApplication.shared.activationPolicy() == .accessory else { return }
        catalog.releaseCachedImages()
        NSImage(named: NSImage.applicationIconName)?.setName(nil)
        NSApplication.shared.applicationIconImage = NSImage(
            size: NSSize(width: 32, height: 32)
        )
    }
}
