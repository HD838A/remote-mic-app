import AppKit
import CoreImage
import CoreImage.CIFilterBuiltins
import SwiftUI

/// Shared visual identity for the QR codes shown by the Mac app.
/// The QR image itself stays black on white; the neutral badge and frame
/// carry the purpose without depending on the user's accent color.
enum QRCodeCardKind {
    case phoneConnection
    case mobileDownload
    case websiteShare

    var badgeTitleKey: String {
        switch self {
        case .phoneConnection: "connection.phone.qr_badge"
        case .mobileDownload: "onboarding.iphone_remote.mobile_download_qr_badge"
        case .websiteShare: "share.qr_badge"
        }
    }

    var badgeSystemImage: String {
        switch self {
        case .phoneConnection: "link"
        case .mobileDownload: "arrow.down.app"
        case .websiteShare: "globe"
        }
    }

    var accessibilityLabelKey: String {
        switch self {
        case .phoneConnection: "connection.phone.qr_accessibility"
        case .mobileDownload: "onboarding.iphone_remote.mobile_download_qr_accessibility"
        case .websiteShare: "share.qr.accessibility_label"
        }
    }

    var accessibilityHintKey: String {
        switch self {
        case .phoneConnection: "connection.phone.qr_accessibility_hint"
        case .mobileDownload: "onboarding.iphone_remote.mobile_download_qr_accessibility_hint"
        case .websiteShare: "share.qr.accessibility_hint"
        }
    }
}

enum MobileDownloadQRCode {
    static func payload(for url: URL = AppLinks.mobileDownloadPage) -> Data {
        Data(url.absoluteString.utf8)
    }

    static func image(
        for url: URL = AppLinks.mobileDownloadPage,
        scale: CGFloat = 8
    ) -> NSImage? {
        let filter = CIFilter.qrCodeGenerator()
        filter.message = payload(for: url)
        filter.correctionLevel = "M"

        guard let outputImage = filter.outputImage else { return nil }
        let transformedImage = outputImage.transformed(
            by: CGAffineTransform(scaleX: scale, y: scale)
        )
        let representation = NSCIImageRep(ciImage: transformedImage)
        let image = NSImage(size: representation.size)
        image.addRepresentation(representation)
        return image
    }
}

struct QRCodeBadge: View {
    @EnvironmentObject private var localization: LocalizationStore
    let kind: QRCodeCardKind

    var body: some View {
        HStack(spacing: 5) {
            Image(systemName: kind.badgeSystemImage)
                .font(.system(size: 12, weight: .semibold))
            Text(verbatim: localization.text(kind.badgeTitleKey))
                .font(.system(size: 12, weight: .semibold))
        }
        .foregroundStyle(.primary)
        .padding(.horizontal, 10)
        .padding(.vertical, 5)
        .background(Color.primary.opacity(0.055), in: Capsule())
        .overlay {
            Capsule()
                .stroke(Color.primary.opacity(0.10), lineWidth: 0.5)
        }
        .fixedSize(horizontal: true, vertical: true)
        .accessibilityHidden(true)
    }
}

struct QRCodeImageFrame: View {
    @EnvironmentObject private var localization: LocalizationStore
    let image: NSImage?
    let size: CGFloat
    let padding: CGFloat
    let cornerRadius: CGFloat
    let kind: QRCodeCardKind

    var body: some View {
        Group {
            if let image {
                Image(nsImage: image)
                    .interpolation(.none)
                    .resizable()
                    .scaledToFit()
            } else {
                Image(systemName: "qrcode")
                    .resizable()
                    .scaledToFit()
                    .padding(size * 0.17)
                    .foregroundStyle(.secondary)
            }
        }
        .frame(width: size, height: size)
        .padding(padding)
        .background(Color.white, in: RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                .stroke(Color.black.opacity(0.12), lineWidth: 0.5)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(verbatim: localization.text(kind.accessibilityLabelKey)))
        .accessibilityHint(Text(verbatim: localization.text(kind.accessibilityHintKey)))
        .accessibilityAddTraits(.isImage)
    }
}
