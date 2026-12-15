/// A page's last warnings, errors, uncaught exceptions and failed element loads, oldest first. Sequence numbers
/// keep counting past the entries the cap drops.
public struct PageConsole: Sendable, Equatable {
    public enum Kind: String, Sendable {
        case warning, error, exception, load
    }

    public struct Entry: Sendable, Equatable {
        public let seq: Int
        public let kind: Kind
        public let text: String
        /// Where it came from: a script's `file:line`, or the URL that did not load.
        public let source: String?
    }

    public static let capacity = 200
    static let longestText = 2000

    public private(set) var entries: [Entry] = []
    private var lastSeq = 0

    public init() {}

    public mutating func append(_ kind: Kind, _ text: String, source: String? = nil) {
        lastSeq += 1
        entries.append(
            Entry(
                seq: lastSeq, kind: kind, text: String(text.prefix(Self.longestText)),
                source: source.map { String($0.prefix(Self.longestText)) }))
        if entries.count > Self.capacity { entries.removeFirst(entries.count - Self.capacity) }
    }

    /// The entries whose sequence number is past `seq`.
    public func entries(after seq: Int) -> [Entry] {
        entries.filter { $0.seq > seq }
    }
}
