import Foundation
import TerminalKit
import Testing

#if DEBUG
    // Fails a test that leaves behind a surface it made, a shell one of its surfaces started, or a process it launched.
    public struct LeakCheck: TestTrait, SuiteTrait, TestScoping {
        public var isRecursive: Bool { true }

        let teardownWait: Duration

        private static let observe: Void = {
            ProcessLaunches.observe
            SurfaceRegistry.ownerOfNewSurface = {
                guard let origin = LeakLedger.shared.originOfNewThing() else { return nil }
                if let test = origin.endedTest {
                    Issue.record("\(test) made a surface after it ended")
                    return nil
                }
                return origin.blame
            }
        }()

        @concurrent
        public func provideScope(
            for test: Test, testCase: Test.Case?, performing function: @concurrent @Sendable () async throws -> Void
        ) async throws {
            guard testCase != nil || !test.isSuite else { return try await function() }
            Self.observe
            let activity = TestActivity()
            let scope = LeakLedger.shared.open(test.name, activity: activity.id)
            let outcome: Result<Void, Error>
            do {
                try await LeakLedger.$currentScope.withValue(scope) {
                    try await withoutActuallyEscaping(function) { function in
                        let body = activity.run { Task { try await function() } }
                        try await withTaskCancellationHandler {
                            try await body.value
                        } onCancel: {
                            body.cancel()
                        }
                    }
                }
                outcome = .success(())
            } catch {
                outcome = .failure(error)
            }
            for (blame, processes) in LeakLedger.shared.blamesDue(closing: scope) {
                await failOnLeaks(blamedOn: blame, processes: processes)
            }
            try outcome.get()
        }

        @concurrent
        private func failOnLeaks(blamedOn blame: LeakBlame, processes: Set<pid_t>) async {
            @MainActor func leaks() -> [String] {
                SurfaceRegistry.surfaces(of: blame).map { "a \(type(of: $0))" }
                    + SurfaceRegistry.shellSessions(of: blame).flatMap { ProcessTable.running(inSession: $0) }.map {
                        "process \($0) of a surface's shell"
                    }
                    + processes.filter { ProcessTable.isRunning($0) || !ProcessTable.running(inGroup: $0).isEmpty }
                    .map { "process \($0)" }
            }
            var left = await leaks()
            for _ in 0..<3 where !left.isEmpty {
                await withCheckedContinuation { turn in DispatchQueue.main.async { turn.resume() } }
                left = await leaks()
            }
            if !left.isEmpty {
                _ = await timedOut(waitingFor: "leaks to clear", within: teardownWait) {
                    left = await leaks()
                    return left.isEmpty
                }
            }
            SurfaceRegistry.forget(blame)
            guard !left.isEmpty else { return }
            let names = LeakLedger.shared.names(of: blame)
            let what = left.joined(separator: ", ")
            Issue.record(
                blame.isAttributed
                    ? "\(names) left behind: \(what)"
                    : "no test identity reached what made it, running then: \(names). Left behind: \(what)")
        }
    }

    extension Trait where Self == LeakCheck {
        public static var leakChecked: Self { LeakCheck(teardownWait: .seconds(2)) }
    }
#endif
