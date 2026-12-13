import SwiftUI

/// Keeps every settings row icon in the same optical box and column.
struct SettingsRowIcon: View {
    let systemName: String

    var body: some View {
        Image(systemName: systemName)
            .resizable()
            .scaledToFit()
            .foregroundStyle(Color.accentColor)
            .frame(width: 18, height: 18)
            .frame(width: 34, height: 18)
    }
}

/// Aligns the leading icon with the row title, then indents the detail text.
struct SettingsRowHeader<Title: View, Detail: View>: View {
    let systemName: String
    let spacing: CGFloat
    let detailSpacing: CGFloat
    private let title: Title
    private let detail: Detail

    init(
        systemName: String,
        spacing: CGFloat = 14,
        detailSpacing: CGFloat = 2,
        @ViewBuilder title: () -> Title,
        @ViewBuilder detail: () -> Detail
    ) {
        self.systemName = systemName
        self.spacing = spacing
        self.detailSpacing = detailSpacing
        self.title = title()
        self.detail = detail()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: detailSpacing) {
            HStack(alignment: .center, spacing: spacing) {
                SettingsRowIcon(systemName: systemName)
                title
            }
            detail
                .padding(.leading, 34 + spacing)
        }
    }
}
