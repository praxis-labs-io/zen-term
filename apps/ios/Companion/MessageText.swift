import SwiftUI

/// Where a message is typed. A tap anywhere in it opens the keyboard, since the text field alone is one line high. A new
/// draft gets a field of its own, and the last one stays, hidden, until the keyboard has moved over.
struct MessageText: View {
    let draft: Draft
    let placeholder: String
    /// What the agent suggests to send, which stands in for the placeholder and wraps.
    var suggestion: String?
    @Binding var isTyping: Bool

    @Environment(\.theme) private var theme
    @State private var shown: Draft?
    @FocusState private var focused: Draft.ID?

    var body: some View {
        ZStack(alignment: .bottomLeading) {
            if let hint {
                Text(hint)
                    .foregroundStyle(theme.muted)
                    .lineLimit(3)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
                    .transition(.opacity)
            }
            ForEach(fields) { field in
                @Bindable var field = field
                TextField(
                    "Message", text: $field.text, prompt: Text(suggestion ?? placeholder).foregroundStyle(promptColor),
                    axis: .vertical
                )
                .lineLimit(1...5)
                .focused($focused, equals: field.id)
                .opacity(field.id == draft.id ? 1 : 0)
                .accessibilityHidden(field.id != draft.id)
            }
        }
        .padding(.vertical, 14)
        .frame(maxWidth: .infinity, minHeight: 52, alignment: .leading)
        .contentShape(.rect)
        .onTapGesture { focused = draft.id }
        .onChange(of: draft.id, initial: true) {
            if focused == nil, !draft.opensKeyboard { shown = draft } else { focused = draft.id }
        }
        .onChange(of: focused) {
            isTyping = focused != nil
            shown = draft
        }
        .onChange(of: isTyping) { if !isTyping { focused = nil } }
    }

    private var hint: String? { draft.text.isEmpty ? suggestion : nil }
    private var promptColor: Color { suggestion == nil ? theme.muted : .clear }

    private var fields: [Draft] {
        guard let shown, shown.id != draft.id else { return [draft] }
        return [shown, draft]
    }
}
