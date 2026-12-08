import Testing

@MainActor
public func waitUntil(
    _ description: String, timeout: Duration = .seconds(2), sourceLocation: SourceLocation = #_sourceLocation,
    _ condition: () -> Bool
) async {
    let deadline = ContinuousClock.now + timeout
    var holds = condition()
    while !holds, ContinuousClock.now < deadline {
        // swiftlint:disable:next real_time_wait_in_tests - the one poll interval every event wait shares
        do { try await Task.sleep(for: .milliseconds(10)) } catch { break }
        holds = condition()
    }
    if !holds {
        Issue.record("timed out waiting for \(description)", sourceLocation: sourceLocation)
    }
}
