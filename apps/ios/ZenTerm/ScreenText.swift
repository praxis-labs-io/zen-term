import SwiftUI

/// A terminal's screen, wrapped to the phone. Only a table scrolls sideways.
struct ScreenText: View {
    let lines: [TerminalScreen.Line]

    @Environment(\.theme) private var theme
    @ScaledMetric(relativeTo: .footnote) private var column = 7.5

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            ForEach(Array(lines.enumerated()), id: \.offset) { _, line in
                switch line.kind {
                case .blank: Color.clear.frame(height: 8)
                case .rule: theme.hairline.frame(height: 1).padding(.vertical, 6)
                case .table: ScrollView(.horizontal) { Text(line.text) }.scrollIndicators(.hidden)
                case .text: Text(line.text).padding(.leading, CGFloat(line.indent ?? 0) * column)
                }
            }
        }
        .font(.footnote.monospaced())
        .textSelection(.enabled)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
