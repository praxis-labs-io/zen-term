import Testing

public func waitUntil(
    _ description: String, timeout: Duration = .seconds(2), sourceLocation: SourceLocation = #_sourceLocation,
    _ condition: () async -> Bool
) async {
    if await !holds(within: timeout, condition) {
        Issue.record("timed out waiting for \(description)", sourceLocation: sourceLocation)
    }
}

func holds(within timeout: Duration, _ condition: () async -> Bool) async -> Bool {
    let deadline = ContinuousClock.now + timeout
    var holds = await condition()
    while !holds, ContinuousClock.now < deadline {
        do { try await Task.sleep(for: .milliseconds(10)) } catch { break }
        holds = await condition()
    }
    return holds
}
