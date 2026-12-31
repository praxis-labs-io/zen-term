/// The command's canonical action token and its display shortcut, null when the command has no chord.
public struct ShortcutResult: ControlPayload, Equatable {
    public let name: String
    public let shortcut: String?

    public init(name: String, shortcut: String?) {
        self.name = name
        self.shortcut = shortcut
    }

    private enum CodingKeys: String, CodingKey { case name, shortcut }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(name, forKey: .name)
        try container.encode(shortcut, forKey: .shortcut)
    }
}
