import SwiftUI

/// A button as wide as the screen. The one a screen is for `isMain`.
struct WideButton: ButtonStyle {
    var isMain = false

    @Environment(\.theme) private var theme
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.body.weight(isMain ? .semibold : .regular))
            .multilineTextAlignment(.center)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, 20)
            .padding(.vertical, 12)
            .frame(maxWidth: .infinity, minHeight: 50)
            .foregroundStyle(isMain ? theme.onAccent : theme.ink)
            .background(isMain ? theme.accent : theme.strongFill, in: .rect(cornerRadius: 25))
            .contentShape(.rect)
            .opacity(configuration.isPressed || !isEnabled ? 0.5 : 1)
    }
}
