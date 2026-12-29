// Runs a page's draws one at a time, since a capture of one element scrolls the page until it ends.
@MainActor
final class PageDrawTurns {
    private var last: Task<Void, Never>?

    func take<Value: Sendable>(_ draw: @escaping @MainActor () async throws -> Value) async throws -> Value {
        let earlier = last
        let turn = Task { @MainActor in
            await earlier?.value
            return try await draw()
        }
        last = Task { _ = try? await turn.value }
        return try await turn.value
    }
}
