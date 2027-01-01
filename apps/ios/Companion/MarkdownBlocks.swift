import SwiftUI

/// What an agent wrote.
struct MarkdownBlocks: View {
    let blocks: [Conversation.Block]

    @Environment(\.theme) private var theme

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            ForEach(Array(blocks.enumerated()), id: \.offset) { _, block in view(of: block) }
        }
        .font(.callout)
    }

    @ViewBuilder private func view(of block: Conversation.Block) -> some View {
        switch block.kind {
        case .text: words(block)
        case .heading: words(block).fontWeight(.semibold).padding(.top, 4).accessibilityAddTraits(.isHeader)
        case .item:
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(block.marker ?? "").foregroundStyle(theme.muted).monospacedDigit()
                words(block)
            }
            .padding(.leading, CGFloat(block.depth ?? 0) * 16)
        case .quote:
            words(block)
                .foregroundStyle(theme.subtle)
                .padding(.leading, 12)
                .overlay(alignment: .leading) { Capsule().fill(theme.strongFill).frame(width: 3) }
        case .code: CodeBlock(text: block.text)
        }
    }

    private func words(_ block: Conversation.Block) -> Text {
        let options = AttributedString.MarkdownParsingOptions(interpretedSyntax: .inlineOnlyPreservingWhitespace)
        return Text((try? AttributedString(markdown: block.text, options: options)) ?? AttributedString(block.text))
    }
}
