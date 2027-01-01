import SwiftUI

/// One answer a question offers. When it takes several, a mark says whether this is among them.
struct ChoiceRow: View {
    let choice: TerminalScreen.Choice
    let pick: () -> Void

    @Environment(\.theme) private var theme

    var body: some View {
        Button(action: pick) {
            HStack(alignment: .firstTextBaseline, spacing: 12) {
                if let isOn = choice.isOn {
                    Image(systemName: isOn ? "checkmark.square.fill" : "square")
                        .foregroundStyle(isOn ? theme.ink : theme.muted)
                        .contentTransition(.symbolEffect(.replace))
                }
                VStack(alignment: .leading, spacing: 3) {
                    Text("\(choice.label)\(advice)").fontWeight(.medium)
                    if let detail = choice.detail, !detail.isEmpty {
                        Text(detail).font(.footnote).foregroundStyle(theme.subtle)
                    }
                }
            }
            .multilineTextAlignment(.leading)
            .padding(.horizontal, 16)
            .padding(.vertical, 13)
            .frame(maxWidth: .infinity, minHeight: 50, alignment: .leading)
            .background(theme.strongFill, in: .rect(cornerRadius: 18))
            .overlay {
                RoundedRectangle(cornerRadius: 18).strokeBorder(theme.muted).opacity(choice.isOn == true ? 1 : 0)
            }
            .contentShape(.rect)
        }
        .buttonStyle(Pressed())
        .accessibilityAddTraits(choice.isOn == true ? .isSelected : [])
    }

    private var advice: Text {
        guard choice.isRecommended == true else { return Text(verbatim: "") }
        return Text("  Recommended").font(.footnote).foregroundStyle(theme.muted)
    }

    /// Looks the same while an answer is on its way, so the rows hold still as they are turned on.
    private struct Pressed: ButtonStyle {
        func makeBody(configuration: Configuration) -> some View {
            configuration.label.opacity(configuration.isPressed ? 0.6 : 1)
        }
    }
}
