import SwiftUI

/// Opens and closes what runs beside the agents of a section. `label` says what that is.
struct RestButton<Label: View>: View {
    let rest: RunningSection.Rest
    @Binding var isOpen: Bool
    @ViewBuilder let label: Label

    @Environment(\.theme) private var theme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Button {
            withAnimation(.move(unless: reduceMotion)) { isOpen.toggle() }
        } label: {
            HStack(spacing: 5) {
                label
                Image(systemName: "chevron.right").imageScale(.small).rotationEffect(.degrees(isOpen ? 90 : 0))
            }
            .foregroundStyle(rest.hasFailed ? theme.blocked : theme.muted)
            .frame(minHeight: 44)
            .padding(.leading, 12)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .fixedSize()
        .padding(.vertical, -6)
        .accessibilityLabel(rest.label)
        .accessibilityValue(isOpen ? "Open" : "Closed")
    }
}
