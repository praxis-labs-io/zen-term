import Foundation

/// How a machine login asks ssh's questions: the program ssh runs as `SSH_ASKPASS`, and the variables that program
/// needs to reach whoever answers.
public struct LoginAskpass: Sendable, Equatable {
    public let program: URL
    public let environment: [String: String]

    public init(program: URL, environment: [String: String]) {
        self.program = program
        self.environment = environment
    }

    // The CLI sets SSH_ASKPASS_REQUIRE itself under `--askpass`.
    var processEnvironment: [String: String] { environment.merging(["SSH_ASKPASS": program.path]) { $1 } }
}
