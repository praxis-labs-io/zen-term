import Foundation

/// A message on its way to an agent. It is drawn from the tap on Send until the conversation holds it.
struct OutgoingMessage: Equatable {
    let text: String
    let pictures: [Picture]
    var isSent = false
    /// What the bridge said about it, which is over once it arrives.
    var news: String?
    private let known: Set<String>

    @MainActor init(_ draft: Draft, after items: [Conversation.Item]) {
        pictures = draft.pictures
        text = draft.text.trimmingCharacters(in: .whitespacesAndNewlines)
        known = Set(items.map(\.id))
    }

    func isIn(_ items: [Conversation.Item]) -> Bool {
        items.contains { $0.kind == .mine && Self.words(of: $0.text ?? "") == words && !known.contains($0.id) }
    }

    var words: String { Self.words(of: text) }

    /// What tells two messages apart. Beside a picture, Claude Code drops blank lines and turns tabs into spaces.
    static func words(of text: String) -> String {
        text.split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }
}
