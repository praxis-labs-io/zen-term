import Dispatch

enum WorktreeGit {
    private static let queue = DispatchQueue(label: "com.zenterm.worktree-verbs", qos: .userInitiated)

    static func run<Answer: Sendable>(_ work: @escaping @Sendable () throws -> Answer)
        async throws(ZenFailure) -> Answer
    {
        let result: Result<Answer, ZenFailure> = await withCheckedContinuation { reply in
            queue.async {
                do {
                    reply.resume(returning: .success(try work()))
                } catch let failure as ZenFailure {
                    reply.resume(returning: .failure(failure))
                } catch {
                    reply.resume(returning: .failure(ServerLayout.failure(.failed, error.localizedDescription)))
                }
            }
        }
        return try result.get()
    }
}
