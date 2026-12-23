// The changes to whether a pane ends with its parent that wait on the server, one per pane. A request for a pane that
// already has one out gets that one's answer, since two could each undo what the other did.
@MainActor
final class PaneParentRequests<Answer: Sendable> {
    private struct Out {
        var task: Task<Answer, Never>
        var following: Bool
    }

    private var out: [Int: Out] = [:]

    // `request` is handed whether to focus the pane, true once any request that joined it asked for that.
    func run(
        _ token: Int, following: Bool = false,
        _ request: @escaping @MainActor (_ follows: () -> Bool) async -> Answer
    ) async -> Answer {
        if let first = out[token] {
            out[token]?.following = first.following || following
            return await first.task.value
        }
        let task = Task {
            defer { out[token] = nil }
            return await request { self.out[token]?.following == true }
        }
        out[token] = Out(task: task, following: following)
        return await task.value
    }
}
