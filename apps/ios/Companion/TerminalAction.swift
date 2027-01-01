/// One thing to do to a terminal, by the name the bridge has for it.
struct TerminalAction: Encodable, Sendable {
    let terminal: String
    let action: String
    var key: String?
    var text: String?
    /// The names the bridge gave the pictures sent ahead of this.
    var pictures: [String]?
    var mark: String?
    /// The queued message to take back.
    var id: String?
    /// The draft at the Mac, as the phone shows it.
    var typed: String?
}

struct ActionAnswer: Decodable, Sendable {
    /// What a message that was taken back says.
    let text: String?
    let said: String?
    /// Whether `said` is news for a moment.
    let isBrief: Bool?
}
