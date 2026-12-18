import Foundation

enum AppLinks {
    static let githubRepository = URL(
        string: "https://github.com/HD838A/remote-mic-app"
    )!
    static let chineseWebsite = URL(string: "https://sayall.app/")!
    static let englishWebsite = URL(string: "https://sayall.app/en/")!
    static let chineseIOSAppStore = URL(
        string: "https://apps.apple.com/app/%E6%97%A0%E7%BA%BF%E9%BA%A6/id6797208067"
    )!
    static let englishIOSAppStore = URL(
        string: "https://apps.apple.com/app/sayall/id6797208067"
    )!
    static let androidDownload = URL(
        string: "https://www.pgyer.com/sayall-android"
    )!
    static let androidDownloadPage = URL(
        string: "https://sayall.app/android"
    )!
    static let androidGooglePlay = URL(
        string: "https://play.google.com/store/apps/details?id=app.sayall.android"
    )!
    static let feedback = URL(
        string: "https://my.sayall.app/api/guest-entry?source=mac"
    )!
    static let typelessWebsite = URL(
        string: "https://www.typeless.com/?via=sayall"
    )!
    static let vokieWebsite = URL(string: "https://vokie.com/?utm_source=sayall.app")!

    static func iOSAppStore(for locale: Locale) -> URL {
        locale.identifier.lowercased().hasPrefix("zh")
            ? chineseIOSAppStore
            : englishIOSAppStore
    }

    static func website(for locale: Locale) -> URL {
        locale.identifier.lowercased().hasPrefix("zh")
            ? chineseWebsite
            : englishWebsite
    }
}
