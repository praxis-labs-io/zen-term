import SwiftUI

/// An agent's messages, with a line for each step it took.
struct ConversationView: View {
    let terminal: OpenTerminal
    let items: [Conversation.Item]
    let bridge: Bridge?

    @Environment(\.theme) private var theme
    @State private var previews: [Line.ID: [Picture]] = [:]

    /// A message of the person's keeps its `id` from the tap on Send until the agent has it, so it stays in place while
    /// what is under it changes.
    private struct Line: Identifiable, Equatable {
        enum Content: Equatable {
            case item(Conversation.Item)
            case outgoing(OutgoingMessage)
        }

        let id: String
        let content: Content
    }

    var body: some View {
        let lines = lines
        VStack(alignment: .leading, spacing: 0) {
            ForEach(Array(lines.enumerated()), id: \.element.id) { index, line in
                view(of: line)
                    .padding(.top, index == 0 ? 0 : gap(lines[index - 1], line))
                    .transition(isMine(line) ? .comesAndGoes : .arrives)
            }
        }
        .textSelection(.enabled)
        .moves(with: lines)
        .frame(maxWidth: .infinity, alignment: .leading)
        .onChange(of: lines.last, initial: true) {
            if let last = lines.last, case .outgoing(let message) = last.content {
                previews[last.id] = message.pictures
            }
        }
    }

    private var lines: [Line] {
        var count: [String: Int] = [:]
        func id(ofMine words: String) -> String {
            count[words, default: 0] += 1
            return "mine \(count[words, default: 0]) \(words)"
        }
        let told = items.map { item in
            Line(
                id: item.kind == .mine ? id(ofMine: OutgoingMessage.words(of: item.text ?? "")) : item.id,
                content: .item(item))
        }
        guard let outgoing = terminal.outgoing else { return told }
        return told + [Line(id: id(ofMine: outgoing.words), content: .outgoing(outgoing))]
    }

    @ViewBuilder private func view(of line: Line) -> some View {
        if let bubble = bubble(of: line) {
            bubble
        } else if case .item(let item) = line.content {
            switch item.kind {
            case .said: MarkdownBlocks(blocks: item.blocks ?? [])
            case .did: StepLine(step: item)
            case .note, .mine: Text(item.text ?? "").font(.footnote).foregroundStyle(theme.muted)
            }
        }
    }

    private func bubble(of line: Line) -> MessageBubble? {
        switch line.content {
        case .outgoing(let message):
            MessageBubble(text: message.text, previews: message.pictures, status: message.isSent ? nil : "Sending…")
        case .item(let item) where item.kind == .mine:
            MessageBubble(
                text: item.text ?? "", pictures: item.pictures, previews: previews[line.id] ?? [],
                fetchable: item.pictureCount ?? 0,
                fetch: { index in
                    guard let bridge else { return nil }
                    return await terminal.picture(index, of: item, on: bridge)
                },
                status: item.status, edit: edit(item))
        case .item: nil
        }
    }

    private func edit(_ item: Conversation.Item) -> (() -> Void)? {
        guard item.canTakeBack == true, let bridge else { return nil }
        return { Task { await terminal.takeBack(item, on: bridge) } }
    }

    private func isMine(_ line: Line) -> Bool {
        if case .item(let item) = line.content { item.kind == .mine } else { true }
    }

    private func gap(_ above: Line, _ line: Line) -> CGFloat { isStep(above) && isStep(line) ? 6 : 14 }

    private func isStep(_ line: Line) -> Bool {
        if case .item(let item) = line.content { item.kind == .did || item.kind == .note } else { false }
    }
}
