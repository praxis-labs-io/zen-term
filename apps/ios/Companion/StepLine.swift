import SwiftUI

/// What an agent did between two messages, in one line, and what the person answered when it asked.
struct StepLine: View {
    let step: Conversation.Item

    @Environment(\.theme) private var theme

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                picture.frame(width: 16).accessibilityHidden(true)
                Text(step.text ?? "").lineLimit(2).contentTransition(.numericText())
            }
            .font(.footnote)
            .foregroundStyle(theme.muted)
            .accessibilityElement(children: .combine)
            if let answers = step.answers { AnswerList(answers: answers, fill: theme.fill).transition(.arrives) }
        }
    }

    @ViewBuilder private var picture: some View {
        switch step.icon {
        case .command: Image("terminal").renderingMode(.template).resizable().scaledToFit().frame(height: 14)
        case .edit: Image(systemName: "pencil")
        case .read: Image(systemName: "doc.text")
        case .search: Image(systemName: "magnifyingglass")
        case .web: Image(systemName: "globe")
        case .agent: Image(systemName: "person")
        case .question: Image(systemName: "questionmark.bubble")
        case .other, nil: Image(systemName: "wrench.adjustable")
        }
    }
}
