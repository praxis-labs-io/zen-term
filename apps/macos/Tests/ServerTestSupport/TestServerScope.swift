import Foundation
import Testing

// Gives each test its own TestServerRoot, read as TestServerRoot.current, and ends it after the test.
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
    public static var testServer: Self { TestServerScope() }
}

extension TestServerRoot {
    @TaskLocal public static var current: TestServerRoot?
}
