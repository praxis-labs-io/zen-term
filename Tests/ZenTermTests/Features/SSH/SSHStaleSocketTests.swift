import Foundation
import Testing
import ZenTermTestSupport

@testable import ZenTerm

@Suite(.leakChecked)
struct SSHStaleSocketTests {
    private let path = FileManager.default.temporaryDirectory.appendingPathComponent("zt-mux-\(UUID().uuidString)")

    private func resolve(_ check: Result<Subprocess.Output, any Error>) throws -> (pid: pid_t?, kept: Bool) {
        try #require(FileManager.default.createFile(atPath: path.path, contents: nil))
        defer { unlink(path.path) }
        let pid = SSHConnection.Watchers.master(at: path, checked: check)
        return (pid, FileManager.default.fileExists(atPath: path.path))
    }

    private func answered(stderr: String) -> Result<Subprocess.Output, any Error> {
        .success(Subprocess.Output(status: 255, stdout: "", stderr: stderr))
    }

    @Test func aRefusedCheckRemovesTheSocket() throws {
        let got = try resolve(answered(stderr: "Control socket connect(/tmp/x): Connection refused\n"))

        #expect(got.pid == nil)
        #expect(!got.kept, "a refused socket is stale and must go")
    }

    @Test func aCheckThatReachesSomethingElseLeavesTheSocket() throws {
        let got = try resolve(answered(stderr: "mux_client_hello_exchange: read packet: Broken pipe\n"))

        #expect(got.pid == nil)
        #expect(got.kept, "a socket that still answers is never removed")
    }

    @Test func aCheckThatTimedOutLeavesTheSocket() throws {
        let got = try resolve(.failure(Subprocess.TimedOut()))

        #expect(got.pid == nil)
        #expect(got.kept, "a check that never answered proves nothing about the socket")
    }

    @Test func aRunningMasterIsFoundAndLeft() throws {
        let got = try resolve(answered(stderr: "Master running (pid=4242)\n"))

        #expect(got.pid == 4242)
        #expect(got.kept)
    }
}
