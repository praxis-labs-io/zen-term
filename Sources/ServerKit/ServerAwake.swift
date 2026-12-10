import Foundation

/// What holds a machine awake, as its server answers `awake.on`, `awake.off` and `awake.status`.
public struct ServerAwake: Decodable, Equatable, Sendable {
    public let holds: [Hold]
    /// Below this charge on battery every hold ends and none starts. Nil: never.
    public let batteryStop: Int?

    /// One terminal's hold, with the whole seconds it has left when it has an end.
    public struct Hold: Decodable, Equatable, Sendable {
        public let terminal: String
        public let name: String?
        public let remaining: Int?
    }

    enum CodingKeys: String, CodingKey {
        case holds
        case batteryStop = "battery_stop"
    }
}
