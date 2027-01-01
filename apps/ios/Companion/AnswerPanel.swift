import SwiftUI

/// What a person can do to the terminal on screen: answer its prompt, send it text or stop it.
struct AnswerPanel: View {
    let row: Row
    let terminal: OpenTerminal
    let bridge: Bridge
    /// Whether the Mac does not answer. What the person wrote stays, and nothing can be sent.
    let isAway: Bool
    let isUnderMessages: Bool
    @Binding var isTyping: Bool

    @Environment(\.theme) private var theme

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if isAsking { answers.transition(.arrives) } else { status.transition(.opacity) }
            if !note.isEmpty { Text(note).font(.subheadline).foregroundStyle(theme.subtle).transition(.opacity) }
            if !isAsking, let draft = terminal.macDraft {
                MacDraft(text: draft) { end in Task { await terminal.end(draft, by: end, on: bridge) } }
                    .disabled(isAway || !terminal.canAct(on: row))
                    .transition(.arrives)
            }
            if row.actions.text != nil {
                MessageField(row: row, terminal: terminal, bridge: bridge, isAway: isAway, isTyping: $isTyping)
            }
        }
        .padding(.horizontal, 16)
        .padding(.top, isAsking ? 20 : 10)
        .padding(.bottom, 10)
        .background {
            if isAsking {
                shape.fill(theme.raised).ignoresSafeArea(edges: .bottom).transition(.opacity)
            }
        }
        .moves(with: row.actions)
        .moves(with: isAsking)
        .moves(with: row.word)
        .moves(with: note)
        .moves(with: terminal.macDraft)
        .moves(with: terminal.suggestion(for: row))
        .onChange(of: isTyping) { if isTyping { terminal.beganTyping(at: row) } }
        .onChange(of: isAsking) { if isAsking, terminal.draft.isBlank { isTyping = false } }
        .task(id: terminal.asked(row)) { await terminal.look(at: row, on: bridge) }
    }

    private var isAsking: Bool { terminal.isAsking(row) }

    private var note: String {
        guard row.refusal.isEmpty else { return row.refusal }
        return isUnderMessages && terminal.isBrief ? "" : terminal.said
    }

    private var shape: UnevenRoundedRectangle {
        UnevenRoundedRectangle(topLeadingRadius: 28, topTrailingRadius: 28, style: .continuous)
    }

    @ViewBuilder private var answers: some View {
        Group {
            if let prompt = terminal.screen?.prompt {
                PromptCard(prompt: prompt, isShort: isTyping) { press($0.key, $0.label) }
            } else if !isTyping {
                KeyPad(press: press)
            }
        }
        .disabled(isAway || !terminal.canAnswer)
    }

    private var status: some View {
        HStack(spacing: 8) {
            StateLabel(row: row)
            Age(began: row.began)
            Spacer()
            if let context = terminal.conversation?.context {
                Text(context).font(.caption).monospacedDigit().foregroundStyle(theme.muted).lineLimit(1)
                    .contentTransition(.numericText())
            }
            if row.actions.stop, row.actions.text == nil || terminal.suggestion(for: row) != nil {
                Button("Stop", systemImage: "stop.fill") { Task { await terminal.stop(row, on: bridge) } }
                    .buttonStyle(.plain)
                    .padding(.horizontal, 16)
                    .frame(minHeight: 44)
                    .background(theme.fill, in: .capsule)
                    .disabled(isAway || !terminal.canAct(on: row))
                    .transition(.opacity)
            }
        }
        .font(.subheadline)
    }

    private func press(_ key: String, _ label: String) {
        Task { await terminal.press(key, label, on: bridge) }
    }
}
