import Foundation

// WebKit never answers a script whose document a load replaced, so a commit ends each race in flight. WebKit can also
// keep a pending script's callback without keeping the page or its view alive.
@MainActor
final class PageScriptRaces {
    private var ends: [UUID: () -> Void] = [:]

    func race<Value: Sendable>(
        within limit: Duration, _ operation: (@escaping @MainActor (Result<Value, Error>) -> Void) -> Void
    ) async throws -> Value? {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Value?, Error>) in
            let finish = PageRaceFinish(continuation)
            let id = UUID()
            let deadline = Task { @MainActor [weak self] in
                try? await Task.sleep(for: limit)
                self?.ends.removeValue(forKey: id)
                finish.resume(with: .success(nil))
            }
            ends[id] = {
                deadline.cancel()
                finish.resume(with: .failure(PageScriptError.replaced))
            }
            operation { [weak self] outcome in
                deadline.cancel()
                self?.ends.removeValue(forKey: id)
                finish.resume(with: outcome.map(Optional.some))
            }
        }
    }

    func endAll() {
        let ends = ends.values
        self.ends.removeAll()
        for end in ends { end() }
    }
}

// Resumes its continuation once, for whichever side of a race finishes first.
@MainActor
private final class PageRaceFinish<Value: Sendable> {
    private var continuation: CheckedContinuation<Value?, Error>?

    init(_ continuation: CheckedContinuation<Value?, Error>) {
        self.continuation = continuation
    }

    func resume(with outcome: Result<Value?, Error>) {
        continuation?.resume(with: outcome)
        continuation = nil
    }
}
