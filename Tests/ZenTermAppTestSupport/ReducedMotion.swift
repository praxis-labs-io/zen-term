#if DEBUG
    import Testing

    @testable import ZenTerm

    // Lands every spring at once, so a test of a card leaving never depends on the Mac's own Reduce Motion setting.
    struct ReducedMotion: TestTrait, SuiteTrait, TestScoping {
        var isRecursive: Bool { true }

        @MainActor private static var saved: [() -> Bool] = []

        @concurrent
        func provideScope(
            for test: Test, testCase: Test.Case?, performing function: @concurrent @Sendable () async throws -> Void
        ) async throws {
            guard testCase != nil || !test.isSuite else { return try await function() }
            await MainActor.run { Self.pin() }
            do {
                try await function()
            } catch {
                await MainActor.run { Self.unpin() }
                throw error
            }
            await MainActor.run { Self.unpin() }
        }

        @MainActor private static func pin() {
            saved.append(Motion.isReduceMotionEnabled)
            Motion.isReduceMotionEnabled = { true }
        }

        @MainActor private static func unpin() {
            if let last = saved.popLast() { Motion.isReduceMotionEnabled = last }
        }
    }
#endif
