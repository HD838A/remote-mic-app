import AppKit
import CoreImage
import CoreImage.CIFilterBuiltins
import SayAllMacRemoteCore
import SwiftUI

enum PhoneRemoteInvitationQRCode {
    static func image(
        for invitation: PhoneRemoteInvitation,
        scale: CGFloat = 8
    ) -> NSImage? {
        guard let url = invitation.url else { return nil }
        let filter = CIFilter.qrCodeGenerator()
        filter.message = Data(url.absoluteString.utf8)
        filter.correctionLevel = "M"
        guard let output = filter.outputImage else { return nil }
        let transformed = output.transformed(
            by: CGAffineTransform(scaleX: scale, y: scale)
        )
        let representation = NSCIImageRep(ciImage: transformed)
        let image = NSImage(size: representation.size)
        image.addRepresentation(representation)
        return image
    }
}

struct PhoneRemoteInvitationCard: View {
    @EnvironmentObject private var localization: LocalizationStore
    let invitation: PhoneRemoteInvitation

    var body: some View {
        HStack(spacing: 16) {
            QRCodeImageFrame(
                image: PhoneRemoteInvitationQRCode.image(for: invitation),
                size: 132,
                padding: 10,
                cornerRadius: 14,
                kind: .phoneConnection
            )

            VStack(alignment: .leading, spacing: 8) {
                QRCodeBadge(kind: .phoneConnection)
                Text(verbatim: localization.text("connection.phone.qr_title"))
                    .font(.system(size: 15, weight: .semibold))
                    .fixedSize(horizontal: false, vertical: true)
                Text(verbatim: localization.text("connection.phone.qr_help"))
                    .font(.system(size: 13))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                Text(verbatim: localization.text("connection.phone.qr_refresh"))
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
        }
    }
}
