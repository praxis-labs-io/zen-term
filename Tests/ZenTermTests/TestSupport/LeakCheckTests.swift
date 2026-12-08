import Foundation
import Synchronization
import Testing

@testable import ZenTermTestSupport

@Suite(.leakChecked)
struct LeakCheckTests {
    private final class Kept {
        var surface: RecordingSurface?
    }

    private func checked(_ body: @escaping @concurrent @Sendable () async throws -> Void) async throws {
        let test = try #require(Test.current)
        try await LeakCheck(teardownWait: .zero).provideScope(for: test, testCase: Test.Case.current, performing: body)
    }

    private func onMainQueue(_ work: @escaping @MainActor @Sendable () -> Void) async {
        await withCheckedContinuation { done in
            DispatchQueue.main.async {
                work()
                done.resume()
            }
        }
    }

    @Test func aTestThatHoldsASurfaceFails() async throws {
        let kept = Kept()
        try await withKnownIssue {
            try await checked { await MainActor.run { kept.surface = RecordingSurface() } }
        } matching: {
            $0.description.contains("left behind: a RecordingSurface")
        }
    }

    @Test func aTestThatReleasesItsSurfacePasses() async throws {
        try await checked { await MainActor.run { _ = RecordingSurface() } }
    }

    @Test func aTestThatLeavesAChildRunningFails() async throws {
        let child = Process()
        child.executableURL = URL(fileURLWithPath: "/bin/sleep")
        child.arguments = ["30"]
        defer { child.terminate() }
        try await withKnownIssue {
            try await checked { try child.run() }
        } matching: {
            $0.description.contains("left behind: process \(child.processIdentifier)")
        }
    }

    @Test func ofTwoTestsRunningAtOnce_onlyTheOneThatLeaksFails() async throws {
        let kept = Kept()
        let (leaked, markLeaked) = AsyncStream<Void>.makeStream()
        let (cleanIsRunning, markCleanIsRunning) = AsyncStream<Void>.makeStream()
        async let leaking: Void = withKnownIssue {
            try await checked {
                for await _ in cleanIsRunning { break }
                await onMainQueue { kept.surface = RecordingSurface() }
                markLeaked.yield()
            }
        } matching: {
            $0.description.contains("left behind: a RecordingSurface")
        }
        async let clean: Void = checked {
            markCleanIsRunning.yield()
            for await _ in leaked { break }
            await onMainQueue { _ = RecordingSurface() }
        }
        _ = try await (leaking, clean)
    }

    @Test func whatNoTestIdentityReaches_isBlamedOnEveryTestRunningThen_onceTheLastEnds() async {
        let ledger = LeakLedger()
        let first = ledger.open("first", activity: 1)
        let second = ledger.open("second", activity: 2)

        let origin = await Task.detached { ledger.originOfNewThing() }.value

        let blame = LeakBlame(suspects: [first, second], isAttributed: false)
        #expect(origin?.blame == blame)
        #expect(!ledger.blamesDue(closing: first).map(\.blame).contains(blame))
        #expect(ledger.blamesDue(closing: second).map(\.blame).contains(blame))
        #expect(ledger.names(of: blame) == "first, second")
    }

    @Test func aSurfaceMadeAfterItsTestEnded_fails() async throws {
        let (ended, markEnded) = AsyncStream<Void>.makeStream()
        try await withKnownIssue {
            let late = Mutex<Task<Void, Never>?>(nil)
            try await checked {
                late.withLock {
                    $0 = Task { @MainActor in
                        for await _ in ended { break }
                        _ = RecordingSurface()
                    }
                }
            }
            markEnded.yield()
            await late.withLock { $0 }?.value
        } matching: {
            $0.description.contains("made a surface after it ended")
        }
    }
}
