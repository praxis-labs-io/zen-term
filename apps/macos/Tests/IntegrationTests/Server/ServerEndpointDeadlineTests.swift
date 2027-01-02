import Foundation
import Testing
import ZenTermTestSupport
import os

@testable import ServerKit

@Suite(.leakChecked)
struct ServerEndpointDeadlineTests {
    private static let recordSleeper = #"echo $! >"${0%/*}/holder""#

    private func fakeHC(_ body: String) throws -> (ServerEndpoint, cleanUp: () -> Void) {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("zs-deadline-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let hc = folder.appendingPathComponent("hc")
        try Data("#!/bin/sh\n\(body)\n".utf8).write(to: hc)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: hc.path)
        return (
            ServerEndpoint(executable: hc),
            {
                let holder = try? String(contentsOf: folder.appendingPathComponent("holder"), encoding: .utf8)
                if let pid = holder.flatMap({ pid_t($0.trimmingCharacters(in: .whitespacesAndNewlines)) }) {
                    kill(pid, SIGKILL)
                }
                try? FileManager.default.removeItem(at: folder)
            }
        )
    }

    @Test func aCommandWhoseChildKeepsItsErrorPipeOpen_failsAtItsDeadline_ratherThanBlocking() throws {
        let status = #"{"version":"1.0.0","pid":1,"uptime_ms":5,"live":0,"holders":[]}"#
        var (endpoint, cleanUp) = try fakeHC("sleep 3 >/dev/null &\n\(Self.recordSleeper)\necho '\(status)'")
        defer { cleanUp() }
        endpoint.queryTimeout = 0.05
        let started = ContinuousClock.now

        let error = #expect(throws: ServerError.self) {
            try endpoint.status { $0.waitUntilExit() }
        }

        guard case .commandFailed(_, let detail) = error else {
            Issue.record("\(String(describing: error))")
            return
        }
        #expect(detail.contains("kept its output open"), "\(detail)")
        #expect(ContinuousClock.now - started < .seconds(1.5))
    }

    @Test func aTimeoutAfterHCExited_saysAChildKeptItsOutputOpen_andCarriesWhatHCPrinted() throws {
        let (endpoint, cleanUp) = try fakeHC("echo 'core busy' >&2\nsleep 3 >/dev/null &\n\(Self.recordSleeper)")
        defer { cleanUp() }

        let error = #expect(throws: ServerError.self) {
            try endpoint.run(["server", "stop"], within: 0.05) { $0.waitUntilExit() }
        }

        guard case .commandFailed(_, let detail) = error else {
            Issue.record("\(String(describing: error))")
            return
        }
        #expect(detail.contains("kept its output open"), "\(detail)")
        #expect(detail.contains("core busy"), "\(detail)")
    }

    @Test func aCommandThatClosesItsOutputAndKeepsRunning_failsAtItsDeadline() throws {
        let (endpoint, cleanUp) = try fakeHC("exec >&- 2>&-\nexec sleep 5")
        defer { cleanUp() }
        let started = ContinuousClock.now

        let error = #expect(throws: ServerError.self) {
            try endpoint.run(["--version"], within: 0.05) { process in
                for output in [process.standardOutput, process.standardError] {
                    guard let pipe = output as? Pipe else {
                        Issue.record("Expected a process output pipe")
                        continue
                    }
                    var ready = pollfd(fd: pipe.fileHandleForReading.fileDescriptor, events: Int16(POLLIN), revents: 0)
                    #expect(poll(&ready, 1, 3_000) == 1)
                    #expect(ready.revents & Int16(POLLHUP) != 0)
                }
            }
        }

        guard case .commandFailed(_, let detail) = error else {
            Issue.record("\(String(describing: error))")
            return
        }
        #expect(detail.contains("did not finish within"), "\(detail)")
        #expect(ContinuousClock.now - started < .seconds(2))
    }

    @Test func timedOutCommands_leaveNoWorkerBlockedOnTheirPipes() async throws {
        let (endpoint, cleanUp) = try fakeHC("sleep 10 >/dev/null &\necho $! > \"$2\"\necho hc 1.0.0")
        defer { cleanUp() }
        let folder = endpoint.executable.deletingLastPathComponent()
        let runs: [(failure: Error?, holder: pid_t?)] = await withCheckedContinuation { finished in
            let results = OSAllocatedUnfairLock<[(failure: Error?, holder: pid_t?)]>(initialState: [])
            for index in 0..<80 {
                let holderFile = folder.appendingPathComponent("holder-\(index)")
                Thread.detachNewThread {
                    let failure: Error?
                    do {
                        _ = try endpoint.run(["--version", holderFile.path], within: 0.05) { hc in hc.waitUntilExit() }
                        failure = nil
                    } catch {
                        failure = error
                    }
                    let holder = (try? String(contentsOf: holderFile, encoding: .utf8)).flatMap {
                        pid_t($0.trimmingCharacters(in: .whitespacesAndNewlines))
                    }
                    let all = results.withLock { results in
                        results.append((failure, holder))
                        return results.count == 80 ? results : nil
                    }
                    if let all { finished.resume(returning: all) }
                }
            }
        }
        defer { for case let holder? in runs.map(\.holder) { kill(holder, SIGKILL) } }
        for run in runs {
            guard case .commandFailed(_, let detail) = run.failure as? ServerError else {
                Issue.record("\(String(describing: run.failure))")
                continue
            }
            #expect(detail.contains("kept its output open"), "the child must hold the pipe: \(detail)")
        }

        let started = ContinuousClock.now
        await withCheckedContinuation { ran in DispatchQueue.global().async { ran.resume() } }

        #expect(ContinuousClock.now - started < .seconds(1), "a global-queue job waited on a free worker")
    }
}
