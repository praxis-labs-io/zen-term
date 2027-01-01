import SwiftUI

/// A round button inside a `Field`. The main one is the accent once it can be tapped, and nothing else there is. One that
/// `isOn` has its colors turned round.
struct RoundButton: ButtonStyle {
    let isMain: Bool
    var isOn = false

    @Environment(\.theme) private var theme
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .labelStyle(.iconOnly)
            .font(.body.weight(.semibold))
            .contentTransition(.symbolEffect(.replace))
            .frame(width: 36, height: 36)
            .foregroundStyle(isLit ? theme.onAccent : isOn ? theme.background : isEnabled ? theme.ink : theme.muted)
            .background(isLit ? theme.accent : isOn ? theme.ink : theme.strongFill, in: .circle)
            .frame(width: 52, height: 52)
            .contentShape(.rect)
            .opacity(configuration.isPressed ? 0.6 : 1)
    }

    private var isLit: Bool { isMain && isEnabled }
}
