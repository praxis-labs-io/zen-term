import Foundation
import ServerKit

extension TerminalServer {
    /// Lets the terminal at `address` keep running after its parent's program ends, then labels it
    /// `zen.outlive-parent`. It keeps its parent. Throws `ParentCallUnsupported` when its server is older than the
    /// call, having changed nothing.
    public nonisolated func outliveParent(_ address: String) async throws {
        try await connection.connect()
        do {
            _ = try await connection.outliveParent(address)
        } catch {
            throw ParentCallUnsupported(error, at: address) ?? error
        }
        try await connection.label(address, [ServerLabel.outlivesParent: "true"])
    }

    /// Ends the terminal at `address` when its parent's program ends, then removes its `zen.outlive-parent` label. Throws
    /// `ParentCallUnsupported` when its server is older than the call, having changed nothing.
    public nonisolated func endWithParent(_ address: String) async throws {
        try await connection.connect()
        do {
            _ = try await connection.endWithParent(address)
        } catch {
            throw ParentCallUnsupported(error, at: address) ?? error
        }
        try await connection.label(address, [ServerLabel.outlivesParent: ""])
    }
}
