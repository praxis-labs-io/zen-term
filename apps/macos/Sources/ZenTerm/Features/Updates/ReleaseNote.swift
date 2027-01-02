enum ReleaseNote: Equatable, ExpressibleByStringLiteral {
    enum Mark: String, CaseIterable {
        case server, globe, terminal
        case keyRound = "key-round"
    }

    case highlight(title: String, sentence: String, mark: Mark)
    case plain(String)

    init(stringLiteral text: String) { self = .plain(text) }

    var text: String {
        switch self {
        case .highlight(let title, let sentence, _): return "\(title): \(sentence)"
        case .plain(let text): return text
        }
    }
}
