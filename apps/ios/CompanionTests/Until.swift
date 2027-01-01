import Testing

/// Waits for what another task does, and fails the test when it does not come.
@MainActor func until(_ isTrue: () -> Bool, from place: SourceLocation = #_sourceLocation) async throws {
    let end = ContinuousClock.now + .seconds(5)
    while !isTrue() {
        try #require(ContinuousClock.now < end, "It never came", sourceLocation: place)
        await Task.yield()
    }
}
