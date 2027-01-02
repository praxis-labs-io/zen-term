/// The size a page lays out at: its own, in points, or its pane's. `"390x844"` or `"fill"` on the wire and in `zen`.
public enum PageViewport: Codable, Equatable, Sendable {
    case size(width: Int, height: Int)
    case fill

    public static let longestSide = 8192

    /// Reads two whole numbers from 1 to `longestSide` joined by `x`, or `fill`. Nil for anything else.
    public init?(_ text: String) {
        if text == "fill" {
            self = .fill
            return
        }
        let sides = text.split(separator: "x", omittingEmptySubsequences: false).compactMap { Int($0) }
        guard sides.count == 2, sides.allSatisfy((1...Self.longestSide).contains) else { return nil }
        self = .size(width: sides[0], height: sides[1])
        guard self.text == text else { return nil }
    }

    public var text: String {
        switch self {
        case .size(let width, let height): "\(width)x\(height)"
        case .fill: "fill"
        }
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.singleValueContainer()
        guard let viewport = PageViewport(try c.decode(String.self)) else {
            throw DecodingError.dataCorruptedError(
                in: c,
                debugDescription:
                    "A viewport is two whole numbers from 1 to \(Self.longestSide) such as \"390x844\", or \"fill\".")
        }
        self = viewport
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.singleValueContainer()
        try c.encode(text)
    }
}
