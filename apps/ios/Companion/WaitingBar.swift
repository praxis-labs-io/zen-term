import SwiftUI

/// Says that other agents need the person, and opens the one that has waited longest.
struct WaitingBar: View {
    let rows: [Row]
    let open: (String) -> Void

    @Environment(\.theme) private var theme

    var body: some View {
        VStack {
            if let first = rows.first {
                Button {
                    open(first.address)
                } label: {
                    label(first)
                }
                .buttonStyle(.plain)
                .transition(.opacity.combined(with: .offset(y: -12)))
            }
        }
        .padding(.horizontal, 16)
        .frame(maxWidth: .infinity)
        .moves(with: rows.map(\.address))
        .sensoryFeedback(trigger: rows.count) { $1 > $0 ? .warning : nil }
    }

    private func label(_ row: Row) -> some View {
        HStack(spacing: 10) {
            ProgramIcon(program: row.icon)
            Text("\(Text(row.name).fontWeight(.semibold)) needs you").lineLimit(1).truncationMode(.middle)
            Spacer(minLength: 0)
            if rows.count > 1 { Text("+\(rows.count - 1)").foregroundStyle(theme.blocked).fontWeight(.semibold) }
            Image(systemName: "chevron.right").imageScale(.small).foregroundStyle(theme.muted)
        }
        .font(.subheadline)
        .padding(.leading, 10)
        .padding(.trailing, 16)
        .frame(minHeight: 44)
        .contentShape(.capsule)
        .glassEffect(.regular.tint(theme.raised.opacity(0.85)).interactive(), in: .capsule)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(row.name) needs you" + (rows.count > 1 ? ", and \(rows.count - 1) more" : ""))
    }
}
