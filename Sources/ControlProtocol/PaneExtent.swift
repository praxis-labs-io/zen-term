import Foundation

/// A pane's size along one axis: a fraction of its tab's canvas, or points. On the wire a fraction is a number and
/// points a string such as `"440pt"`, as `zen` takes them.
public enum PaneExtent: Codable, Equatable, Sendable {
    case fraction(Double)
    case points(Double)

    /// Reads `0.25` as a fraction and `440pt` as points. Nil for anything else.
    public init?(_ text: String) {
        let trimmed = text.trimmingCharacters(in: .whitespaces)
        if trimmed.hasSuffix("pt") {
            guard let points = Double(trimmed.dropLast(2)), points.isFinite else { return nil }
            self = .points(points)
        } else {
            guard let fraction = Double(trimmed), fraction.isFinite else { return nil }
            self = .fraction(fraction)
        }
    }

    /// A fraction above 0 and at most 1, or points above 0.
    public var isValid: Bool {
        switch self {
        case .fraction(let fraction): fraction > 0 && fraction <= 1
        case .points(let points): points > 0
        }
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.singleValueContainer()
        if let fraction = try? c.decode(Double.self) {
            self = .fraction(fraction)
            return
        }
        let text = try c.decode(String.self)
        guard text.hasSuffix("pt"), let extent = PaneExtent(text) else {
            throw DecodingError.dataCorruptedError(
                in: c, debugDescription: "A size is a fraction such as 0.25, or points such as \"440pt\".")
        }
        self = extent
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.singleValueContainer()
        switch self {
        case .fraction(let fraction): try c.encode(fraction)
        case .points(let points): try c.encode("\(Self.trimmed(points))pt")
        }
    }

    private static func trimmed(_ points: Double) -> String {
        points.rounded() == points && abs(points) < 1e15 ? String(Int(points)) : String(points)
    }
}
