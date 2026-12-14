import Testing

@testable import ZenTerm

nonisolated struct ScopedAppConfig: TestTrait, SuiteTrait, TestScoping {
    var isRecursive: Bool { true }

    @concurrent
    func provideScope(
        for test: Test, testCase: Test.Case?, performing function: @concurrent @Sendable () async throws -> Void
    ) async throws {
        guard testCase != nil || !test.isSuite else { return try await function() }
        let state = await AppConfig.State()
        try await AppConfig.$scopedState.withValue(state) { try await function() }
    }
}

extension Trait where Self == ScopedAppConfig {
    nonisolated static var scopedAppConfig: Self { Self() }
}
