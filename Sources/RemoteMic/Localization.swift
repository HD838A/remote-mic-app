import Combine
import Foundation

/// Resolves the resource bundle used by the running app and by the SwiftPM
/// screenshot executable. Release apps always win; the repository fallback is
/// only considered when the executable has no localized resources (the normal
/// `swift run` layout).
enum RemoteMicResourceBundle {
    /// 解析一次即可：主程序包或开发资源目录在进程生命周期内不变，
    /// 避免视图体里反复做 `Bundle.path(forResource:)` 文件系统查询。
    static let mainOrDevelopment: Bundle = {
        if hasLocalizedResources(in: .main) {
            return .main
        }

        for candidate in candidates {
            if let bundle = Bundle(path: candidate.path), hasLocalizedResources(in: bundle) {
                return bundle
            }
        }
        return .main
    }()

    private static var candidates: [URL] {
        var urls: [URL] = []
        if let explicitPath = ProcessInfo.processInfo.environment[
            "REMOTE_MIC_RESOURCE_ROOT"
        ], !explicitPath.isEmpty {
            urls.append(URL(fileURLWithPath: explicitPath, isDirectory: true))
        }

        let currentDirectory = URL(
            fileURLWithPath: FileManager.default.currentDirectoryPath,
            isDirectory: true
        )
        urls.append(currentDirectory.appendingPathComponent("Resources", isDirectory: true))

#if DEBUG
        // `#filePath` points into Sources/RemoteMic in local SwiftPM builds.
        // Keep this development-only fallback out of Release binaries so a
        // shipped app never embeds the developer's absolute source path.
        let sourceRoot = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        urls.append(sourceRoot.appendingPathComponent("Resources", isDirectory: true))
#endif
        return urls.reduce(into: []) { result, url in
            guard !result.contains(url) else { return }
            result.append(url)
        }
    }

    private static func hasLocalizedResources(in bundle: Bundle) -> Bool {
        bundle.path(forResource: "en", ofType: "lproj") != nil ||
            bundle.path(forResource: "zh-Hans", ofType: "lproj") != nil
    }
}

enum AppLanguage: String, CaseIterable, Codable, Identifiable {
    case system
    case simplifiedChinese = "zh-Hans"
    case english = "en"

    var id: String { rawValue }

    var nativeDisplayName: String {
        guard self != .system else { return rawValue }
        let nativeLocale = Locale(identifier: rawValue)
        return nativeLocale.localizedString(forIdentifier: rawValue) ?? rawValue
    }
}

struct LocalizedMessage: Equatable {
    let key: String
    let arguments: [String]

    init(_ key: String, arguments: [String] = []) {
        self.key = key
        self.arguments = arguments
    }

    func text(using localization: LocalizationStore) -> String {
        let template = localization.text(key)
        guard !arguments.isEmpty else { return template }
        return String(
            format: template,
            locale: localization.locale,
            arguments: arguments
        )
    }
}

final class LocalizationStore: ObservableObject {
    @Published private(set) var language: AppLanguage
    @Published private(set) var locale: Locale

    private let settings: AppSettings
    private let resourceBundle: Bundle
    private let accessibilityPermissionEra: AccessibilityPermissionEra
    private let operatingSystemVersion: OperatingSystemVersion
    private var localeObserver: NSObjectProtocol?
    /// 按语言缓存的 Localizable.strings 表。`Bundle.localizedString` 走新 Bundle
    /// 会重新解析整份 strings 文件；在 Intel 上单次就是几百毫秒，主线程反复查文案
    /// 会持续卡顿。这里每种语言只解析一次，之后全部是字典查找。
    private let stringsTableLock = NSLock()
    private var stringsTables: [String: [String: String]] = [:]
    private let stringsTableLoader: (String) -> [String: String]

    /// 进程级缓存：动作反馈、弹窗等路径会临时新建 `LocalizationStore`，
    /// 只做实例内缓存的话每个新实例仍会重新解析 strings 文件，因此共享一份解析结果。
    private static let sharedStringsTablesLock = NSLock()
    private static var sharedStringsTables: [String: [String: String]] = [:]

    init(
        settings: AppSettings,
        resourceBundle: Bundle = .main,
        operatingSystemVersion: OperatingSystemVersion = ProcessInfo.processInfo.operatingSystemVersion,
        stringsTableLoader: ((String) -> [String: String])? = nil
    ) {
        self.settings = settings
        self.resourceBundle = resourceBundle
        self.operatingSystemVersion = operatingSystemVersion
        accessibilityPermissionEra = AccessibilityPermissionEra.resolve(
            operatingSystemVersion: operatingSystemVersion
        )
        let bundle = resourceBundle
        self.stringsTableLoader = stringsTableLoader ?? { identifier in
            Self.cachedStringsTable(from: bundle, localizationIdentifier: identifier)
        }
        language = settings.applicationLanguage
        locale = Self.resolvedLocale(
            for: settings.applicationLanguage,
            resourceBundle: resourceBundle
        )
        localeObserver = NotificationCenter.default.addObserver(
            forName: NSLocale.currentLocaleDidChangeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            guard let self, self.language == .system else { return }
            self.locale = Self.resolvedLocale(
                for: .system,
                resourceBundle: self.resourceBundle
            )
        }
    }

    deinit {
        if let localeObserver {
            NotificationCenter.default.removeObserver(localeObserver)
        }
    }

    func select(_ language: AppLanguage) {
        guard self.language != language else { return }
        settings.applicationLanguage = language
        self.language = language
        locale = Self.resolvedLocale(for: language, resourceBundle: resourceBundle)
    }

    func text(_ key: String) -> String {
        var text = rawText(key)
        guard text.contains("%{") else { return text }
        let isEnglish = locale.language.languageCode?.identifier == "en"
        if text.contains("%{accessibility") {
            let name = accessibilityPermissionEra.systemName(isEnglish: isEnglish)
            let title = accessibilityPermissionEra.displayTitle(isEnglish: isEnglish)
            text = text
                .replacingOccurrences(of: "%{accessibility_name}", with: name)
                .replacingOccurrences(of: "%{accessibility}", with: title)
        }
        if text.contains("%{background_item_path}") {
            text = text.replacingOccurrences(
                of: "%{background_item_path}",
                with: Self.backgroundItemSettingsPath(
                    operatingSystemVersion: operatingSystemVersion,
                    isEnglish: isEnglish
                )
            )
        }
        return text
    }

    private static func backgroundItemSettingsPath(
        operatingSystemVersion: OperatingSystemVersion,
        isEnglish: Bool
    ) -> String {
        if operatingSystemVersion.majorVersion >= 26 {
            return isEnglish
                ? "General → Login Items & Extensions → Background App Activity"
                : "通用 → 登录项与扩展 → 后台App活动"
        }
        if operatingSystemVersion.majorVersion >= 15 {
            return isEnglish
                ? "General → Login Items & Extensions → Allow in the Background"
                : "通用 → 登录项与扩展 → 允许在后台"
        }
        return isEnglish
            ? "General → Login Items → Allow in the Background"
            : "通用 → 登录项 → 允许在后台"
    }

    private func rawText(_ key: String) -> String {
        let identifier = locale.identifier
        if let value = localizedText(key, localizationIdentifier: identifier), value != key {
            return value
        }

        if identifier != AppLanguage.english.rawValue,
           let value = localizedText(key, localizationIdentifier: AppLanguage.english.rawValue) {
            return value
        }

        return key
    }

    private func localizedText(_ key: String, localizationIdentifier: String) -> String? {
        stringsTableLock.lock()
        defer { stringsTableLock.unlock() }
        let table: [String: String]
        if let cached = stringsTables[localizationIdentifier] {
            table = cached
        } else {
            table = stringsTableLoader(localizationIdentifier)
            stringsTables[localizationIdentifier] = table
        }
        return table[key]
    }

    /// 从进程级缓存取指定语言的字符串表；首次访问时解析一次。
    static func cachedStringsTable(
        from resourceBundle: Bundle,
        localizationIdentifier: String
    ) -> [String: String] {
        let cacheKey = "\(resourceBundle.bundleURL.path)#\(localizationIdentifier)"
        sharedStringsTablesLock.lock()
        defer { sharedStringsTablesLock.unlock() }
        if let cached = sharedStringsTables[cacheKey] {
            return cached
        }
        let loaded = loadStringsTable(
            from: resourceBundle,
            localizationIdentifier: localizationIdentifier
        )
        sharedStringsTables[cacheKey] = loaded
        return loaded
    }

    /// 读取并解析指定语言的 Localizable.strings。找不到或格式异常时返回空表，调用方回退。
    static func loadStringsTable(
        from resourceBundle: Bundle,
        localizationIdentifier: String
    ) -> [String: String] {
        guard let lprojPath = resourceBundle.path(
            forResource: localizationIdentifier,
            ofType: "lproj"
        ) else {
            return [:]
        }
        let stringsURL = URL(fileURLWithPath: lprojPath, isDirectory: true)
            .appendingPathComponent("Localizable.strings")
        guard let data = try? Data(contentsOf: stringsURL),
              let propertyList = try? PropertyListSerialization.propertyList(
                  from: data,
                  options: [],
                  format: nil
              ),
              let table = propertyList as? [String: String] else {
            return [:]
        }
        return table
    }

    func localizedURL(forResource name: String, withExtension extension: String) -> URL? {
        if let localizedURL = resourceBundle.url(
            forResource: name,
            withExtension: `extension`,
            subdirectory: nil,
            localization: locale.identifier
        ) {
            return localizedURL
        }

        guard locale.identifier != AppLanguage.english.rawValue else { return nil }
        return resourceBundle.url(
            forResource: name,
            withExtension: `extension`,
            subdirectory: nil,
            localization: AppLanguage.english.rawValue
        )
    }

    var localizedWebsiteURL: URL {
        AppLinks.website(for: locale)
    }

    /// 系统语言（不跟随应用内语言设置）的字符串查找，结果与 `NSLocalizedString`
    /// 在同一个 bundle 上的结果一致：按 bundle 的首选本地化查找，缺 key 时回退英文，
    /// 仍缺则返回 key。走与 `LocalizationStore` 相同的进程级字符串表缓存，避免
    /// `NSLocalizedString` 每次调用都重新解析整份 `Localizable.strings`。
    static func systemLocalizedText(
        _ key: String,
        resourceBundle: Bundle = RemoteMicResourceBundle.mainOrDevelopment
    ) -> String {
        let identifier = resourceBundle.preferredLocalizations.first
            ?? AppLanguage.english.rawValue
        let table = cachedStringsTable(
            from: resourceBundle,
            localizationIdentifier: identifier
        )
        if let value = table[key], value != key {
            return value
        }
        if identifier != AppLanguage.english.rawValue {
            let english = cachedStringsTable(
                from: resourceBundle,
                localizationIdentifier: AppLanguage.english.rawValue
            )
            if let value = english[key] {
                return value
            }
        }
        return key
    }

    private static func resolvedLocale(
        for language: AppLanguage,
        resourceBundle: Bundle
    ) -> Locale {
        switch language {
        case .simplifiedChinese:
            return Locale(identifier: "zh-Hans")
        case .english:
            return Locale(identifier: "en")
        case .system:
            let supportedLocalizations = resourceBundle.localizations.filter { $0 != "Base" }
            let preferredLocalization = Bundle.preferredLocalizations(
                from: supportedLocalizations,
                forPreferences: Locale.preferredLanguages
            ).first ?? AppLanguage.english.rawValue
            return Locale(identifier: preferredLocalization)
        }
    }
}
