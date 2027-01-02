import SwiftUI

/// The answers to an agent's questions, each under what it answers.
struct AnswerList: View {
    let answers: [Answer]
    let fill: Color

    @Environment(\.theme) private var theme

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            ForEach(Array(answers.enumerated()), id: \.offset) { _, each in
                VStack(alignment: .leading, spacing: 1) {
                    Text(each.question).font(.footnote).foregroundStyle(theme.muted)
                    Text(each.answer).font(.subheadline)
                }
                .accessibilityElement(children: .combine)
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(fill, in: .rect(cornerRadius: 18))
    }
}
