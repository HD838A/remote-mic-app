import SwiftUI

/// Keeps every settings row icon in the same 18×18 optical box and 34×34 column.
struct SettingsRowIcon: View {
    let systemName: String

    var body: some View {
        Image(systemName: systemName)
            .resizable()
            .scaledToFit()
            .foregroundStyle(Color.accentColor)
            .frame(width: 18, height: 18)
            .frame(width: 34, height: 34)
    }
}
