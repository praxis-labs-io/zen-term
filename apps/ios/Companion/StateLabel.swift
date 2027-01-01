import SwiftUI

/// A row's mark and the word for it.
struct StateLabel: View {
    let row: Row

    @Environment(\.theme) private var theme

    var body: some View {
        HStack(spacing: 5) {
            if let mark = row.mark { StateMark(mark: mark) }
            Text(row.word).contentTransition(.opacity)
        }
        .foregroundStyle(theme.subtle)
    }
}
