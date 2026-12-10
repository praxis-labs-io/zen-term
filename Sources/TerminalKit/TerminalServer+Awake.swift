import Foundation
import ServerKit

extension TerminalServer {
    /// Ends every `zen awake` hold on the machine named `machine` (nil: the server's own) through `awake.off`. Throws
    /// when the server cannot be reached or refuses the call, such as `machine_unknown`.
    public nonisolated func endAwakeHolds(on machine: String?) async throws {
        try await connection.connect()
        _ = try await connection.endAwake(on: machine)
    }
}
