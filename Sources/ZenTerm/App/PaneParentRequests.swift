// The changes to whether a pane ends with its parent that wait on the server, one per pane. A request for a pane that
// already has one out gets that one's answer, since two could each undo what the other did.
@MainActor
final class PaneParentRequests<Answer: Sendable> {
    private var out: [Int: Task<Answer, Never>] = [:]

    func run(_ token: Int, _ request: @escaping @MainActor () async -> Answer) async -> Answer {
        if let first = out[token] { return await first.value }
        let task = Task { await request() }
        out[token] = task
        defer { out[token] = nil }
        return await task.value
    }
}
