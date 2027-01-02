import SwiftUI

/// A round glass button that floats over what scrolls or shows behind it.
struct GlassButton: ButtonStyle {
    @Environment(\.theme) private var theme

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .labelStyle(.iconOnly)
            .font(.body.weight(.semibold))
            .foregroundStyle(theme.ink)
            .frame(width: 44, height: 44)
            .contentShape(.circle)
            .glassEffect(.regular.tint(theme.background.opacity(0.75)).interactive(), in: .circle)
    }
}
