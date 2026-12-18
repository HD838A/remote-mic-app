import CoreImage
import Foundation
import Testing
@testable import RemoteMic

@Suite("QR code identity and copy")
struct QRCodeStyleTests {
    @Test func sharedQRCodeIdentityIsNeutralAndAccessible() throws {
        let source = try source("Sources/RemoteMic/QRCodeCard.swift")

        #expect(source.contains("enum QRCodeCardKind"))
        #expect(source.contains("struct QRCodeBadge"))
        #expect(source.contains("struct QRCodeImageFrame"))
        #expect(source.contains("Color.primary.opacity"))
        #expect(source.contains(".accessibilityLabel(Text(kind.accessibilityLabelKey))"))
        #expect(source.contains(".accessibilityHint(Text(kind.accessibilityHintKey))"))
        #expect(source.contains(".accessibilityHidden(true)"))
        #expect(source.contains("Color.white"))
        for color in [
            "Color.accentColor",
            "Color.blue",
            "Color.green",
            "Color.purple",
            "Color.orange",
        ] {
            #expect(!source.contains(color))
        }

        #expect(QRCodeCardKind.phoneConnection.badgeSystemImage == "link")
        #expect(QRCodeCardKind.appStoreDownload.badgeSystemImage == "arrow.down.circle")
        #expect(QRCodeCardKind.androidDownload.badgeSystemImage == "arrow.down.app")
        #expect(QRCodeCardKind.websiteShare.badgeSystemImage == "globe")
    }

    @Test func androidDownloadQRCodeUsesLandingPageURL() throws {
        #expect(AppLinks.androidDownload.absoluteString == "https://www.pgyer.com/sayall-android")
        #expect(AppLinks.androidDownloadPage.absoluteString == "https://sayall.app/android")
        #expect(AndroidDownloadQRCode.payload() == Data("https://sayall.app/android".utf8))
        let image = try #require(AndroidDownloadQRCode.image())
        var rect = CGRect(origin: .zero, size: image.size)
        let cgImage = try #require(image.cgImage(forProposedRect: &rect, context: nil, hints: nil))
        let detector = try #require(CIDetector(
            ofType: CIDetectorTypeQRCode,
            context: nil,
            options: [CIDetectorAccuracy: CIDetectorAccuracyHigh]
        ))
        let messages = detector.features(in: CIImage(cgImage: cgImage)).compactMap {
            ($0 as? CIQRCodeFeature)?.messageString
        }
        #expect(messages.contains("https://sayall.app/android"))
    }

    @Test func allThreeSurfacesUseSharedQRCodeIdentity() throws {
        let invitation = try source("Sources/RemoteMic/PhoneRemoteInvitationView.swift")
        #expect(invitation.contains("QRCodeBadge(kind: .phoneConnection)"))
        #expect(invitation.contains("QRCodeImageFrame("))
        #expect(invitation.contains("kind: .phoneConnection"))
        #expect(!invitation.contains("Color.white"))
        #expect(!invitation.contains("AndroidDownloadQRCode"))

        let onboarding = try source("Sources/RemoteMic/OnboardingView.swift")
        #expect(onboarding.contains("QRCodeBadge(kind: .phoneConnection)"))
        #expect(onboarding.contains("QRCodeBadge(kind: .appStoreDownload)"))
        #expect(onboarding.contains("QRCodeBadge(kind: .androidDownload)"))
        #expect(onboarding.contains("AndroidDownloadQRCode.image()"))
        #expect(onboarding.contains("QRCodeImageFrame("))
        #expect(onboarding.contains("kind: .phoneConnection"))
        #expect(onboarding.contains("kind: .appStoreDownload"))
        #expect(onboarding.contains("kind: .androidDownload"))
        #expect(onboarding.contains("\"onboarding.iphone_remote.scan_note\""))
        #expect(onboarding.contains("\"onboarding.iphone_remote.scan_refresh\""))
        #expect(onboarding.contains("\"onboarding.iphone_remote.appstore_qr_note\""))
        #expect(onboarding.contains("\"onboarding.iphone_remote.android_qr_note\""))
        #expect(!onboarding.contains(".background(Color.white, in: RoundedRectangle(cornerRadius: 16))"))

        let settings = try source("Sources/RemoteMic/SettingsView.swift")
        let shareStart = try #require(settings.range(of: "private struct ShareCard"))
        let shareEnd = try #require(settings.range(
            of: "private struct StatisticsRankingEntry",
            range: shareStart.upperBound..<settings.endIndex
        ))
        let shareCard = String(settings[shareStart.lowerBound..<shareEnd.lowerBound])
        #expect(shareCard.contains("QRCodeBadge(kind: .websiteShare)"))
        #expect(shareCard.contains("QRCodeImageFrame("))
        #expect(shareCard.contains("kind: .websiteShare"))
        #expect(!shareCard.contains("Color.white"))
    }

    @Test func qrCodeCopyUsesExplicitNamesInBothLanguages() throws {
        let zh = try strings("zh-Hans")
        let en = try strings("en")

        #expect(zh["connection.phone.qr_badge"] == "手机 App 连接二维码")
        #expect(zh["connection.phone.qr_title"] == "用无线麦 SayAll App 连接这台 Mac")
        #expect(zh["connection.phone.qr_help"]?.contains("此二维码仅用于连接这台 Mac") == true)
        #expect(zh["connection.phone.qr_help"]?.contains("手机 App 连接二维码") == true)
        #expect(zh["connection.phone.qr_refresh"]?.contains("手机 App 连接二维码") == true)
        #expect(zh["connection.phone.qr_accessibility"] == "手机 App 连接二维码")
        #expect(zh["connection.phone.qr_accessibility_hint"]?.contains("此二维码仅用于连接这台 Mac") == true)
        #expect(zh["connection.phone.app_help"]?.contains("手机 App 连接二维码") == true)

        #expect(zh["onboarding.iphone_remote.appstore_badge"] == "App Store 下载二维码")
        #expect(zh["onboarding.iphone_remote.appstore_qr"] == "扫码下载 iOS App")
        #expect(zh["onboarding.iphone_remote.appstore_qr_note"]?.contains("此二维码仅用于下载 iOS App") == true)
        #expect(zh["onboarding.iphone_remote.appstore_qr_note"]?.contains("不能连接这台 Mac") == true)
        #expect(zh["onboarding.iphone_remote.appstore_qr_accessibility"] == "App Store 下载二维码")
        #expect(zh["onboarding.iphone_remote.appstore_qr_accessibility_hint"]?.contains("不能连接这台 Mac") == true)
        #expect(zh["onboarding.iphone_remote.android_qr_badge"] == "Android 下载二维码")
        #expect(zh["onboarding.iphone_remote.android_qr"] == "扫码下载 Android App")
        #expect(zh["onboarding.iphone_remote.android_qr_note"]?.contains("此二维码仅用于下载 Android App") == true)
        #expect(zh["onboarding.iphone_remote.android_qr_note"]?.contains("不能连接这台 Mac") == true)
        #expect(zh["onboarding.iphone_remote.android_qr_accessibility"] == "Android 下载二维码")
        #expect(zh["onboarding.iphone_remote.android_qr_accessibility_hint"]?.contains("不能连接这台 Mac") == true)
        #expect(zh["onboarding.iphone_remote.scan"] == "用无线麦 SayAll App 扫码连接")
        #expect(zh["onboarding.iphone_remote.scan_note"]?.contains("此二维码仅用于连接这台 Mac") == true)
        #expect(zh["onboarding.iphone_remote.scan_refresh"]?.contains("手机 App 连接二维码") == true)

        #expect(zh["share.qr_badge"] == "官网分享二维码")
        #expect(zh["share.show_action"] == "显示官网分享二维码")
        #expect(zh["share.card.title"] == "扫码打开官网，或复制链接")
        #expect(zh["share.card.description"]?.contains("此二维码仅用于打开官网") == true)
        #expect(zh["share.card.description"]?.contains("不能连接这台 Mac") == true)
        #expect(zh["share.qr.accessibility_label"] == "官网分享二维码")
        #expect(zh["share.qr.accessibility_hint"]?.contains("不能连接这台 Mac") == true)

        #expect(en["connection.phone.qr_badge"] == "App connection QR code")
        #expect(en["connection.phone.qr_title"] == "Connect the SayAll app to this Mac")
        #expect(en["connection.phone.qr_help"]?.contains("only for connecting to this Mac") == true)
        #expect(en["connection.phone.qr_help"]?.contains("app connection QR code") == true)
        #expect(en["connection.phone.qr_refresh"]?.contains("app connection QR code") == true)
        #expect(en["connection.phone.qr_accessibility"] == "App connection QR code")
        #expect(en["connection.phone.qr_accessibility_hint"]?.contains("only for connecting to this Mac") == true)
        #expect(en["connection.phone.app_help"]?.contains("app connection QR code") == true)

        #expect(en["onboarding.iphone_remote.appstore_badge"] == "App Store download QR code")
        #expect(en["onboarding.iphone_remote.appstore_qr"] == "Scan to download the iOS app")
        #expect(en["onboarding.iphone_remote.appstore_qr_note"]?.contains("Only for downloading the iOS app") == true)
        #expect(en["onboarding.iphone_remote.appstore_qr_note"]?.contains("cannot connect to this Mac") == true)
        #expect(en["onboarding.iphone_remote.appstore_qr_accessibility"] == "App Store download QR code")
        #expect(en["onboarding.iphone_remote.appstore_qr_accessibility_hint"]?.contains("cannot connect to this Mac") == true)
        #expect(en["onboarding.iphone_remote.android_qr_badge"] == "Android download QR code")
        #expect(en["onboarding.iphone_remote.android_qr"] == "Scan to download the Android app")
        #expect(en["onboarding.iphone_remote.android_qr_note"]?.contains("Only for downloading the Android app") == true)
        #expect(en["onboarding.iphone_remote.android_qr_note"]?.contains("cannot connect to this Mac") == true)
        #expect(en["onboarding.iphone_remote.android_qr_accessibility"] == "Android download QR code")
        #expect(en["onboarding.iphone_remote.android_qr_accessibility_hint"]?.contains("cannot connect to this Mac") == true)
        #expect(en["onboarding.iphone_remote.scan"] == "Scan with the SayAll app to connect")
        #expect(en["onboarding.iphone_remote.scan_note"]?.contains("Only for connecting to this Mac") == true)
        #expect(en["onboarding.iphone_remote.scan_refresh"]?.contains("app connection QR code") == true)

        #expect(en["share.qr_badge"] == "Website share QR code")
        #expect(en["share.show_action"] == "Show website share QR code")
        #expect(en["share.card.title"] == "Scan to open the website, or copy the link")
        #expect(en["share.card.description"]?.contains("Only for opening the website") == true)
        #expect(en["share.card.description"]?.contains("cannot connect to this Mac") == true)
        #expect(en["share.qr.accessibility_label"] == "Website share QR code")
        #expect(en["share.qr.accessibility_hint"]?.contains("cannot connect to this Mac") == true)

        let badgeKeys = [
            "connection.phone.qr_badge",
            "onboarding.iphone_remote.appstore_badge",
            "onboarding.iphone_remote.android_qr_badge",
            "share.qr_badge",
        ]
        for key in badgeKeys {
            #expect(zh[key]?.contains("二维码") == true)
            #expect(en[key]?.contains("QR code") == true)
        }
        for key in [
            "connection.phone.qr_badge",
            "connection.phone.qr_accessibility",
            "onboarding.iphone_remote.appstore_badge",
            "onboarding.iphone_remote.appstore_qr_accessibility",
            "onboarding.iphone_remote.android_qr_badge",
            "onboarding.iphone_remote.android_qr_accessibility",
            "share.qr_badge",
            "share.qr.accessibility_label",
        ] {
            #expect(zh[key] != "连接码")
            #expect(zh[key] != "下载码")
            #expect(zh[key] != "官网分享码")
        }
    }

    @Test func settingsScreenshotFixtureCanRenderWaitingConnectionQR() throws {
        let renderer = try source("Sources/RemoteMic/SettingsScreenshotRenderer.swift")
        #expect(renderer.contains("REMOTE_MIC_SETTINGS_SCREENSHOT_PHONE_REMOTE_INVITATION"))
        #expect(renderer.contains("configurePhoneRemoteConnectionForSettingsScreenshot()"))
        #expect(renderer.contains("canStartCompanionConnection: true"))

        let model = try source("Sources/RemoteMic/BridgeAppModel.swift")
        #expect(model.contains("func configurePhoneRemoteConnectionForSettingsScreenshot()"))
        #expect(model.contains("phoneRemoteInvitation = PhoneRemoteInvitation("))
        #expect(model.contains("screenshotForcesPhoneRemoteConnectionWaiting"))

        let membership = try source("Sources/RemoteMic/MembershipFeatureIntegration.swift")
        #expect(membership.contains("screenshotCanStartCompanionConnection"))
    }

    private var repositoryRoot: URL {
        URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
    }

    private func source(_ relativePath: String) throws -> String {
        try String(
            contentsOf: repositoryRoot.appendingPathComponent(relativePath),
            encoding: .utf8
        )
    }

    private func strings(_ language: String) throws -> [String: String] {
        let url = repositoryRoot.appendingPathComponent(
            "Resources/\(language).lproj/Localizable.strings"
        )
        return try #require(
            PropertyListSerialization.propertyList(
                from: Data(contentsOf: url),
                format: nil
            ) as? [String: String]
        )
    }
}
