import Foundation
import Testing
import os

@testable import ServerKit

struct ServerEndpointDeadlineTests {
    private func fakeHC(_ body: String) throws -> (ServerEndpoint, cleanUp: () -> Void) {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("zs-deadline-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let hc = folder.appendingPathComponent("hc")
        try Data("#!/bin/sh\n\(body)\n".utf8).write(to: hc)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: hc.path)
        return (ServerEndpoint(executable: hc), { try? FileManager.default.removeItem(at: folder) })
    }

    @Test func aCommandWhoseChildKeepsItsErrorPipeOpen_failsAtItsDeadline_ratherThanBlocking() throws {
        var (endpoint, cleanUp) = try fakeHC("sleep 3 >/dev/null &\necho hc 1.0.0")
        defer { cleanUp() }
        endpoint.queryTimeout = 0.3
        let started = ContinuousClock.now

        #expect(throws: ServerError.self) { try endpoint.bundledVersion() }

        #expect(ContinuousClock.now - started < .seconds(1.5))
    }

    @Test func aTimeoutAfterHCExited_saysAChildKeptItsOutputOpen_andCarriesWhatHCPrinted() throws {
        let (endpoint, cleanUp) = try fakeHC("echo 'core busy' >&2\nsleep 3 >/dev/null &")
        defer { cleanUp() }

        let error = #expect(throws: ServerError.self) { try endpoint.run(["server", "stop"], within: 0.5) }

        guard case .commandFailed(_, let detail) = error else {
            Issue.record("\(String(describing: error))")
            return
        }
        #expect(detail.contains("kept its output open"), "\(detail)")
        #expect(detail.contains("core busy"), "\(detail)")
    }

    @Test func aCommandThatClosesItsOutputAndKeepsRunning_failsAtItsDeadline() throws {
        let (endpoint, cleanUp) = try fakeHC("exec >&- 2>&-\nsleep 5")
        defer { cleanUp() }
        let started = ContinuousClock.now

        #expect(throws: ServerError.self) { try endpoint.run(["--version"], within: 0.5) }

        #expect(ContinuousClock.now - started < .seconds(2))
    }

    @Test func timedOutCommands_leaveNoWorkerBlockedOnTheirPipes() async throws {
        let (endpoint, cleanUp) = try fakeHC("sleep 10 >/dev/null &\necho hc 1.0.0")
        defer { cleanUp() }
        let failures: [Error?] = await withCheckedContinuation { finished in
            let results = OSAllocatedUnfairLock<[Error?]>(initialState: [])
            for _ in 0..<80 {
                Thread.detachNewThread {
                    let failure: Error?
                    do {
                        _ = try endpoint.run(["--version"], within: 0.5)
                        failure = nil
                    } catch {
                        failure = error
                    }
                    let all = results.withLock { results in
                        results.append(failure)
                        return results.count == 80 ? results : nil
                    }
                    if let all { finished.resume(returning: all) }
                }
            }
        }
        for failure in failures {
            guard case .commandFailed(_, let detail) = failure as? ServerError else {
                Issue.record("\(String(describing: failure))")
                continue
            }
            #expect(detail.contains("kept its output open"), "the child must hold the pipe: \(detail)")
        }

        let started = ContinuousClock.now
        await withCheckedContinuation { ran in DispatchQueue.global().async { ran.resume() } }

        #expect(ContinuousClock.now - started < .seconds(1), "a global-queue job waited on a free worker")
    }
}
