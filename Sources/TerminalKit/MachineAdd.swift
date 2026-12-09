import Foundation

/// Adding a machine by its ssh target. The server names it from the target's host when `name` is nil.
public struct MachineAdd: Sendable, Equatable {
    public let target: String
    public let name: String?
    /// Copies this Mac's server there first when it has none or one too old, without asking.
    public let installs: Bool

    public init(target: String, name: String? = nil, installs: Bool = false) {
        self.target = target
        self.name = name
        self.installs = installs
    }

    func arguments() -> [String] {
        ["add", target] + (name.map { ["--name", $0] } ?? []) + ["--askpass"] + (installs ? ["--install"] : [])
            + ["--json"]
    }

    /// How long the CLI's own work may take, not counting time a person spends answering. An install copies the
    /// server over the line.
    public static let timeout: TimeInterval = 600
}
