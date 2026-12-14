#if DEBUG
    import Testing

    @testable import ZenTerm

    // Lands every spring at once, so a test of a card leaving never depends on the Mac's own Reduce Motion setting.
    struct ReducedMotion: TestTrait, SuiteTrait, TestScoping {
        var isRecursive: Bool { true }

        let enabled: Bool?

        init(enabled: Bool? = true) {
            self.enabled = enabled
        }

        @concurrent
        func provideScope(
            for test: Test, testCase: Test.Case?, performing function: @concurrent @Sendable () async throws -> Void
        ) async throws {
            guard testCase != nil || !test.isSuite else { return try await function() }
            let settings = await MainActor.run {
                let settings = Motion.Settings()
                if let enabled { settings.isReduced = { enabled } }
                return settings
            }
            try await Motion.$scopedSettings.withValue(settings) { try await function() }
        }
    }
#endif
