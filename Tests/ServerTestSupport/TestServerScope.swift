import Foundation
import Testing

/// Gives each test its own `TestServerRoot`, read through `TestServerRoot.current`, and ends it after the test.
/// A root that does not stop records an issue. On a suite, it applies to each test in it.
public struct TestServerScope: TestTrait, SuiteTrait, TestScoping {
    public var isRecursive: Bool { true }

    @concurrent
    public func provideScope(
        for test: Test, testCase: Test.Case?, performing function: @concurrent @Sendable () async throws -> Void
    ) async throws {
        guard testCase != nil || !test.isSuite else { return try await function() }
        let root = try TestServerRoot()
        do {
            try await TestServerRoot.$current.withValue(root) { try await function() }
        } catch {
            await stop(root)
            throw error
        }
        await stop(root)
    }

    @concurrent
    private func stop(_ root: TestServerRoot) async {
        if await !root.end() { Issue.record("zen-server under \(root.url.path) did not stop") }
    }
}

extension Trait where Self == TestServerScope {
    /// Runs each test with its own zen-server session.
    public static var testServer: Self { TestServerScope() }
}

extension TestServerRoot {
    /// The root `TestServerScope` made for the running test.
    @TaskLocal public static var current: TestServerRoot?
}
