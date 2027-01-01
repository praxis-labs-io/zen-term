import SwiftUI

/// Code or a program's output, wrapped to the phone.
struct CodeBlock: View {
    let text: String

    @Environment(\.theme) private var theme

    var body: some View {
        Text(text)
            .font(.footnote.monospaced())
            .foregroundStyle(theme.subtle)
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(theme.fill, in: .rect(cornerRadius: 14))
    }
}
