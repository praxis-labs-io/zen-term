import ServerKit

// One request to the server that a terminal end with its parent, or outlive it, and what its failure means.
struct ParentCall {
    let address: String
    let endsWithParent: Bool
    let send: () async throws -> Void
    // Nil from a server that does not say.
    let read: () async throws -> Bool?

    // A call whose answer was lost may have run, or may still run, so only a record that shows the change settles it.
    func run() async throws {
        do {
            try await send()
        } catch {
            if let unsupported = ParentCallUnsupported(error, at: address) { throw unsupported }
            guard Self.mayHaveRun(error, at: address) else { throw error }
            guard let endsNow = try? await read(), endsNow == endsWithParent else { throw ParentCallUnconfirmed() }
        }
    }

    // `unavailable` is a refusal from this Mac's server, and also a lost line or a timeout to another machine's.
    static func mayHaveRun(_ error: Error, at address: String) -> Bool {
        switch error as? ServerError {
        case .timedOut, .disconnected, .closed, .malformedReply: true
        case .refused("cancelled", _, _): true
        case .refused("unavailable", _, _): TerminalAddress.machine(of: address) != nil
        default: false
        }
    }
}
