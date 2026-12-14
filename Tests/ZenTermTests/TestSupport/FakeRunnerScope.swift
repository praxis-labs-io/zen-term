import Testing
import WorktreeKit
import ZenTermTestSupport

@testable import ZenTerm

#if DEBUG
    nonisolated struct FakeRunnerScope: TestTrait, SuiteTrait, TestScoping {
        var isRecursive: Bool { true }

        @TaskLocal private static var runner: FakeRunner?

        private static let gate = Gate()

        static var current: FakeRunner {
            guard let runner else {
                Issue.record("Declare .fakeRunner on the suite that uses FakeRunnerScope.current.")
                return FakeRunner()
            }
            return runner
        }

        @concurrent
        func provideScope(
            for test: Test, testCase: Test.Case?, performing function: @concurrent @Sendable () async throws -> Void
        ) async throws {
            guard testCase != nil || !test.isSuite else { return try await function() }
            await Self.gate.acquire()
            let previous = MachineCommand.runOverrideForTesting
            GitCommand.forgetAvailabilityForTesting()
            let runner = FakeRunner.install()
            let result: Result<Void, Error>
            do {
                try await Self.$runner.withValue(runner) { try await function() }
                result = .success(())
            } catch {
                result = .failure(error)
            }
            await GitRepoStatus.settleProbesForTesting()
            MachineCommand.runOverrideForTesting = previous
            GitCommand.forgetAvailabilityForTesting()
            await Self.gate.release()
            try result.get()
        }

        private actor Gate {
            private var occupied = false
            private var waiters: [CheckedContinuation<Void, Never>] = []

            func acquire() async {
                if occupied {
                    await withCheckedContinuation { waiters.append($0) }
                } else {
                    occupied = true
                }
            }

            func release() {
                if waiters.isEmpty {
                    occupied = false
                } else {
                    waiters.removeFirst().resume()
                }
            }
        }
    }

    extension Trait where Self == FakeRunnerScope {
        nonisolated static var fakeRunner: Self { Self() }
    }
#endif
