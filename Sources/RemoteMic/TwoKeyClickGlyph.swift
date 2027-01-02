import SwiftUI

/// The Two-key Click icon: two keycaps `[↑][+]` matching the two-key code style.
struct TwoKeyClickGlyph: View {
    var size: CGFloat = 24
    var color: Color = .primary

    var body: some View {
        HStack(spacing: size * 0.14) {
            keycap("↑")
            keycap("+")
        }
        .accessibilityHidden(true)
    }

    private func keycap(_ symbol: String) -> some View {
        Text(symbol)
            .font(.system(size: size * 0.68, weight: .bold, design: .monospaced))
            .foregroundStyle(color)
            .frame(width: size, height: size)
            .overlay {
                RoundedRectangle(cornerRadius: size * 0.24, style: .continuous)
                    .stroke(color, lineWidth: max(1, size * 0.075))
            }
    }
}

/// Renders Function Panel icons, including the custom two-key glyph that cannot
/// be represented by a single SF Symbol name.
struct FunctionPanelIconView: View {
    let systemImage: String

    var body: some View {
        if systemImage == FunctionPanelCatalog.twoKeyClickGlyphIcon {
            TwoKeyClickGlyph(size: 28)
        } else {
            Image(systemName: systemImage)
                .font(.system(size: 38, weight: .regular))
                .foregroundStyle(.primary)
        }
    }
}
