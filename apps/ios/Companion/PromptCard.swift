import SwiftUI

/// What an agent asks, with a button for each choice.
struct PromptCard: View {
    let prompt: TerminalScreen.Prompt
    let isShort: Bool
    let press: (TerminalScreen.Choice) -> Void

    @Environment(\.theme) private var theme

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 4) {
                if let progress = prompt.progress, !progress.isEmpty {
                    Text(progress).font(.footnote).foregroundStyle(theme.muted).contentTransition(.numericText())
                }
                Text(prompt.title).font(.headline).accessibilityAddTraits(.isHeader)
                if !prompt.about.isEmpty { Text(prompt.about).font(.subheadline).foregroundStyle(theme.subtle) }
            }
            .fixedSize(horizontal: false, vertical: true)
            if !prompt.body.isEmpty { command }
            if let answers = prompt.answers { AnswerList(answers: answers, fill: theme.strongFill) }
            if !isShort { choices.transition(.opacity) }
        }
        .moves(with: prompt)
    }

    private var choices: some View {
        VStack(spacing: 8) {
            ForEach(prompt.choices) { choice in
                if prompt.isQuestion, prompt.answers == nil {
                    ChoiceRow(choice: choice) { press(choice) }
                } else {
                    button(choice, isMain: choice.isMain == true)
                }
            }
            if let onward = prompt.onward { button(onward, isMain: true) }
        }
    }

    private func button(_ choice: TerminalScreen.Choice, isMain: Bool) -> some View {
        Button {
            press(choice)
        } label: {
            VStack(spacing: 2) {
                Text(choice.label)
                if let detail = choice.detail, !detail.isEmpty { Text(detail).font(.footnote).opacity(0.7) }
            }
        }
        .buttonStyle(WideButton(isMain: isMain))
    }

    private var command: some View {
        ViewThatFits(in: .vertical) {
            text
            ScrollView { text }
        }
        .frame(maxHeight: isShort ? 80 : 180)
        .fixedSize(horizontal: false, vertical: true)
        .background(theme.background, in: .rect(cornerRadius: 16))
    }

    private var text: some View {
        Text(prompt.body)
            .font(.footnote.monospaced())
            .textSelection(.enabled)
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}
