import Foundation

/// What a person and an agent said to each other, and the steps the agent took, oldest first.
struct Conversation: Decodable, Equatable, Sendable {
    let version: String
    /// Left out when the app has seen this version of them.
    let items: [Item]?
    /// How much of its context the agent has filled, in words.
    let context: String?

    struct Item: Decodable, Equatable, Identifiable, Sendable {
        enum Kind: String, Decodable { case mine, said, did, note }
        enum Icon: String, Decodable { case command, edit, read, search, web, agent, question, other }

        let id: String
        let kind: Kind
        let text: String?
        /// Why a message of the person's is not with the agent yet.
        let status: String?
        let canTakeBack: Bool?
        /// What came with the message, in words.
        let pictures: String?
        /// How many of those the Mac can send.
        let pictureCount: Int?
        let blocks: [Block]?
        let icon: Icon?
        /// What the person answered, when the step asked them something.
        let answers: [Answer]?
    }

    /// A part of an agent's Markdown. Its text can hold inline Markdown unless it is code.
    struct Block: Decodable, Equatable, Sendable {
        enum Kind: String, Decodable { case text, heading, item, quote, code }

        let kind: Kind
        let text: String
        let marker: String?
        let depth: Int?
    }
}
