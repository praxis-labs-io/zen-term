import ServerKit

// How a wait on a `--keep` pane ends. Its program's exit leaves a shell there, which ends no wait, so a program that
// never reported a status leaves nothing to wait for.
enum KeptRunWait: Equatable {
    case answered(ServerWait)
    case leftAtShell

    // The wait takes no cancellation, so whichever ends first answers and the other is left to the connection's close.
    static func first(
        of waiting: Task<ServerWait, Error>, shellReturned: AsyncStream<Void>,
        everReported: @escaping @Sendable () async throws -> Bool
    ) async throws -> KeptRunWait {
        let (endings, continuation) = AsyncStream.makeStream(of: Result<KeptRunWait, Error>.self)
        let answering = Task { continuation.yield(await waiting.result.map(KeptRunWait.answered)) }
        let watching = Task {
            for await _ in shellReturned {
                if try await !everReported() { continuation.yield(.success(.leftAtShell)) }
                return
            }
        }
        defer {
            answering.cancel()
            watching.cancel()
        }
        for await ending in endings { return try ending.get() }
        throw CancellationError()
    }
}

extension ServerConnection {
    // Yields once the terminal's own shell is in front, at once when it already is.
    func shellReturns(in address: String) -> AsyncStream<Void> {
        let (returns, continuation) = AsyncStream.makeStream(of: Void.self)
        watchTerminals(
            .init(onForeground: { changed, foreground in
                if changed == address, foreground?.shell == true { continuation.yield() }
            }))
        return returns
    }

    // A wait on a program that reported a status and is not working answers at once, and one on a program that never
    // reported holds until its timeout, here none. It names no caller, so it takes none of the caller's messages.
    func hasReported(_ address: String) async throws -> Bool {
        try await wait(on: address, seconds: 0, caller: nil).ended
    }
}
