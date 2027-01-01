import SwiftUI

/// The glass a text field and its round buttons sit in.
struct Field: ViewModifier {
    @Environment(\.theme) private var theme

    func body(content: Content) -> some View {
        content.frame(minHeight: 52).glassEffect(
            .regular.tint(theme.background.opacity(0.75)), in: .rect(cornerRadius: 26))
    }
}
