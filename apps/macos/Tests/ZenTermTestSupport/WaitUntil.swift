import Testing

public func waitUntil(
    _ description: String, timeout: Duration = .seconds(2), sourceLocation: SourceLocation = #_sourceLocation,
    _ condition: () async throws -> Bool
) async {
    if let failure = await timedOut(waitingFor: description, within: timeout, condition) {
        Issue.record(Comment(rawValue: failure), sourceLocation: sourceLocation)
    }
}

// A condition that throws has not held yet, and the timeout names its last error.
func timedOut(
    waitingFor description: String, within timeout: Duration, _ condition: () async throws -> Bool
) async -> String? {
    let deadline = ContinuousClock.now + timeout
    var lastError: Error?
    func holds() async -> Bool {
        do {
            return try await condition()
        } catch {
            lastError = error
            return false
        }
    }
    var held = await holds()
    for _ in 0..<8 where !held && !Task.isCancelled && ContinuousClock.now < deadline {
        await Task.yield()
        guard !Task.isCancelled else { break }
        held = await holds()
    }
    while !held, !Task.isCancelled, ContinuousClock.now < deadline {
        do { try await Task.sleep(for: .milliseconds(10)) } catch { break }
        held = await holds()
    }
    guard !held else { return nil }
    return "timed out waiting for \(description)" + (lastError.map { ", last error: \($0)" } ?? "")
}
