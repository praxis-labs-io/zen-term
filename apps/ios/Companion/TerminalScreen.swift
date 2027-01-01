import Foundation

/// One look at a terminal: its screen, and an agent's conversation when the bridge can read it.
struct TerminalReading: Decodable, Sendable {
    let screen: TerminalScreen
    let conversation: Conversation?
    /// What is in an agent's message box, where a person at the Mac typed it.
    let typed: String?

    private enum CodingKeys: CodingKey { case conversation, typed }

    init(from decoder: any Decoder) throws {
        screen = try TerminalScreen(from: decoder)
        let more = try decoder.container(keyedBy: CodingKeys.self)
        conversation = try more.decodeIfPresent(Conversation.self, forKey: .conversation)
        typed = try more.decodeIfPresent(String.self, forKey: .typed)
    }
}

/// A terminal's screen, with its lines fitted to a phone by the bridge. An answer to it carries its `mark`.
struct TerminalScreen: Decodable, Equatable, Sendable {
    let mark: String?
    let lines: [Line]
    /// A full-screen program's screen, which has no lines.
    let grid: ScreenGrid?
    /// Whether that program draws for this phone's size.
    let isFitted: Bool
    let prompt: Prompt?
    /// The prompt the agent suggests to send it next.
    let suggestion: String?
    /// Whether it asks for something the agent's messages leave out.
    let needsTerminal: Bool

    struct Line: Decodable, Equatable, Sendable {
        enum Kind: String, Decodable { case blank, text, rule, table }

        let kind: Kind
        let text: String
        let indent: Int?
    }

    /// What an agent asks, and the key that picks each choice. A question that takes several has one that moves `onward`.
    struct Prompt: Decodable, Equatable, Sendable {
        let title: String
        let about: String
        let body: String
        /// How many of several questions are answered, in words.
        let progress: String?
        /// The answers to several questions, before they are sent.
        let answers: [Answer]?
        let isQuestion: Bool
        let choices: [Choice]
        let onward: Choice?

        /// Whether only the choices that are on have changed since `other`, so a tap meant for one is meant for both.
        func asksTheSame(as other: Prompt?) -> Bool {
            onward != nil && other?.onward != nil && title == other?.title
                && choices.map(\.label) == other?.choices.map(\.label)
        }
    }

    struct Choice: Decodable, Equatable, Identifiable, Sendable {
        let key: String
        let label: String
        let detail: String?
        let isMain: Bool?
        let isRecommended: Bool?
        /// Whether it is among those picked, when a question takes several.
        let isOn: Bool?

        var id: String { key }
    }
}
