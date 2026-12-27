import Combine
import Foundation

/// Resolves the resource bundle used by the running app and by the SwiftPM
/// screenshot executable. Release apps always win; the repository fallback is
/// only considered when the executable has no localized resources (the normal
/// `swift run` layout).
enum RemoteMicResourceBundle {
    static var mainOrDevelopment: Bundle {
        if hasLocalizedResources(in: .main) {
            return .main
        }

        for candidate in candidates {
            if let bundle = Bundle(path: candidate.path), hasLocalizedResources(in: bundle) {
                return bundle
            }
        }
        return .main
    }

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

    init(
        settings: AppSettings,
        resourceBundle: Bundle = .main,
        operatingSystemVersion: OperatingSystemVersion = ProcessInfo.processInfo.operatingSystemVersion
    ) {
        self.settings = settings
        self.resourceBundle = resourceBundle
        self.operatingSystemVersion = operatingSystemVersion
        accessibilityPermissionEra = AccessibilityPermissionEra.resolve(
            operatingSystemVersion: operatingSystemVersion
        )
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
        if let localizedBundle = bundle(for: locale.identifier) {
            let value = localizedBundle.localizedString(
                forKey: key,
                value: nil,
                table: "Localizable"
            )
            if value != key {
                return value
            }
        }

        if locale.identifier != AppLanguage.english.rawValue,
           let englishBundle = bundle(for: AppLanguage.english.rawValue) {
            return englishBundle.localizedString(
                forKey: key,
                value: key,
                table: "Localizable"
            )
        }

        return key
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

    private func bundle(for localizationIdentifier: String) -> Bundle? {
        guard let path = resourceBundle.path(
            forResource: localizationIdentifier,
            ofType: "lproj"
        ) else {
            return nil
        }
        return Bundle(path: path)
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
