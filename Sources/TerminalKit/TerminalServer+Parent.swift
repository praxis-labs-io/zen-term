import Foundation
import ServerKit

extension TerminalServer {
    /// Lets the terminal at `address` keep running after its parent's program ends. It keeps its parent. The pane that
    /// shows it takes the `zen.outlive-parent` label, resent until it lands. Throws having changed nothing, except
    /// `ParentCallUnconfirmed`.
    public func outliveParent(_ address: String) async throws {
        try await change(address, toEndWithParent: false) { [connection] in
            _ = try await connection.outliveParent(address)
        }
    }

    /// Ends the terminal at `address` when its parent's program ends. The pane that shows it loses the
    /// `zen.outlive-parent` label, resent until it lands. Throws as `outliveParent` does.
    public func endWithParent(_ address: String) async throws {
        try await change(address, toEndWithParent: true) { [connection] in
            _ = try await connection.endWithParent(address)
        }
    }

    private func change(
        _ address: String, toEndWithParent ends: Bool, send: @escaping () async throws -> Void
    ) async throws {
        try await connection.connect()
        try await ParentCall(
            address: address, endsWithParent: ends, send: send,
            read: { [connection] in
                try await connection.connect()
                return try await connection.terminal(address).endsWithParent
            }
        ).run()
        guard let surface = links.values.first(where: { $0.address == address })?.surface else { return }
        label(surface, [ServerLabel.outlivesParent: ends ? "" : "true"])
    }
}
