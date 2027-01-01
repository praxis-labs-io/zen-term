import SwiftUI

/// A draft someone left in the agent's message box at the Mac, and the two ways to be done with it.
struct MacDraft: View {
    let text: String
    let end: (OpenTerminal.MacDraftEnd) -> Void

    @Environment(\.theme) private var theme
    @Environment(\.isEnabled) private var isEnabled

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 8) {
                Text("Draft on the Mac").font(.footnote.weight(.medium)).foregroundStyle(theme.muted)
                Spacer(minLength: 0)
                button("Clear Draft", .clear)
                button("Send Draft", .send)
            }
            .padding(.trailing, -6)
            Text(text).font(.subheadline).foregroundStyle(theme.subtle).lineLimit(4)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.horizontal, 16)
        .padding(.top, 6)
        .padding(.bottom, 14)
        .background(theme.fill, in: .rect(cornerRadius: 22))
    }

    private func button(_ name: String, _ way: OpenTerminal.MacDraftEnd) -> some View {
        Button(name) { end(way) }
            .buttonStyle(.plain)
            .font(.footnote.weight(.medium))
            .foregroundStyle(theme.ink)
            .padding(.horizontal, 12)
            .frame(height: 32)
            .background(theme.strongFill, in: .capsule)
            .frame(minHeight: 44)
            .contentShape(.rect)
            .opacity(isEnabled ? 1 : 0.5)
    }
}
