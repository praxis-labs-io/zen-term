import Foundation
import Testing

@testable import ServerKit

struct ServerEndpointDeadlineTests {
    @Test func aCommandWhoseChildKeepsItsErrorPipeOpen_failsAtItsDeadline_ratherThanBlocking() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("zs-deadline-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let hc = folder.appendingPathComponent("hc")
        try Data("#!/bin/sh\nsleep 8 >/dev/null &\necho hc 1.0.0\n".utf8).write(to: hc)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: hc.path)
        let started = ContinuousClock.now

        #expect(throws: ServerError.self) { try ServerEndpoint(executable: hc).bundledVersion() }

        #expect(ContinuousClock.now - started < .seconds(ServerEndpoint.queryTimeout + 2))
    }
}
