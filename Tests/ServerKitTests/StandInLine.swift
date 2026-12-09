import Foundation
import ServerTestSupport
import Testing

// The `machine add --via` command that reaches a second server core on this Mac, over a line the test can cut and restore.
struct StandInLine {
    let via: URL
    private let pidFile: URL
    private let refusal: URL

    init(_ standIn: TestServerRoot) throws {
        via = standIn.url.appendingPathComponent("via")
        pidFile = standIn.url.appendingPathComponent("line.pid")
        refusal = standIn.url.appendingPathComponent("offline")
        let bin = standIn.url.appendingPathComponent("bin")
        try FileManager.default.createDirectory(at: bin, withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(
            at: bin.appendingPathComponent(standIn.endpoint.executable.lastPathComponent),
            withDestinationURL: standIn.endpoint.executable)
        var exports = standIn.endpoint.environment
        exports["HC_SESSION"] = standIn.endpoint.session
        exports["HC_APPLICATIONS"] = standIn.url.path
        exports["HOME"] = standIn.scratch.path
        let assignments = exports.sorted { $0.key < $1.key }.map { "export \($0.key)='\($0.value)'" }
        let script =
            (["#!/bin/sh", "[ -e '\(refusal.path)' ] && exit 1"] + assignments + [
                "export PATH='\(bin.path)':\"$PATH\"", "echo $$ > '\(pidFile.path)'", "exec sh -c \"$1\"",
            ]).joined(separator: "\n")
        try Data(script.utf8).write(to: via)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: via.path)
    }

    func drop() throws {
        FileManager.default.createFile(atPath: refusal.path, contents: nil)
        let text = try String(contentsOf: pidFile, encoding: .utf8)
        let pid = try #require(pid_t(text.trimmingCharacters(in: .whitespacesAndNewlines)))
        #expect(kill(pid, SIGKILL) == 0)
    }

    func restore() throws {
        try FileManager.default.removeItem(at: refusal)
    }
}
