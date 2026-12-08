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
    while !held, ContinuousClock.now < deadline {
        // swiftlint:disable:next real_time_wait_in_tests - the one poll interval every event wait shares
        do { try await Task.sleep(for: .milliseconds(10)) } catch { break }
        held = await holds()
    }
    guard !held else { return nil }
    return "timed out waiting for \(description)" + (lastError.map { ", last error: \($0)" } ?? "")
}
