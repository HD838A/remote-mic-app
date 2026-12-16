import SwiftUI

/// Shared by navigation and the account entry so multi-line labels keep the same alignment.
struct SettingsSidebarRow: View {
    @Environment(\.colorScheme) private var colorScheme

    let title: Text
    let systemImage: String
    var showsUpdateBadge = false
    var reminderCount: Int? = nil

    var body: some View {
        HStack(alignment: .center, spacing: 8) {
            Image(systemName: systemImage)
                .resizable()
                .scaledToFit()
                .font(.system(size: 18, weight: .semibold))
                .frame(width: 18, height: 18)
                .accessibilityHidden(true)
            title
                .font(.system(size: 13, weight: .semibold))
                .multilineTextAlignment(.leading)
                .lineLimit(nil)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
            if let reminderCount {
                Text("\(reminderCount)")
                    .font(.system(size: 11, weight: .bold))
                    .foregroundStyle(colorScheme == .dark
                        ? Color(red: 242 / 255, green: 184 / 255, blue: 94 / 255)
                        : Color(red: 143 / 255, green: 97 / 255, blue: 17 / 255))
                    .frame(minWidth: 16, minHeight: 16)
                    .padding(.horizontal, 4)
                    .background(
                        colorScheme == .dark
                            ? Color(red: 64 / 255, green: 45 / 255, blue: 19 / 255)
                            : Color(red: 255 / 255, green: 240 / 255, blue: 214 / 255),
                        in: Capsule()
                    )
                    .accessibilityHidden(true)
            } else if showsUpdateBadge {
                Circle()
                    .fill(Color.red)
                    .frame(width: 6, height: 6)
                    .accessibilityHidden(true)
            }
        }
        .padding(.leading, 9)
        .padding(.trailing, (showsUpdateBadge || reminderCount != nil) ? 7 : 9)
        .padding(.vertical, 4)
        .frame(maxWidth: .infinity, minHeight: 40, alignment: .leading)
        .contentShape(Rectangle())
    }
}
