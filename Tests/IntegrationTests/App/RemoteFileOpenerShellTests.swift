import Foundation
import TerminalKit
import Testing
import ZenTermTestSupport

@testable import ZenTerm

@MainActor
@Suite(.leakChecked)
final class RemoteFileOpenerShellTests {
    private let there = FileManager.default.temporaryDirectory.appending(
        path: "RemoteFileOpenerShellTests-there-\(UUID())")
    private let root = FileManager.default.temporaryDirectory.appending(
        path: "RemoteFileOpenerShellTests-copies-\(UUID())")

    init() throws {
        try FileManager.default.createDirectory(at: there, withIntermediateDirectories: true)
    }

    deinit {
        let files = FileManager.default
        for url in [there, root] {
            if let found = files.enumerator(atPath: url.path) {
                for case let path as String in found {
                    try? files.setAttributes([.posixPermissions: 0o755], ofItemAtPath: url.appending(path: path).path)
                }
            }
            try? files.removeItem(at: url)
        }
    }

    private func execOnFakeMachine() -> RemoteFileOpener.Exec {
        let home = there.path
        return { argv, _, _ in
            let process = Process()
            process.executableURL = URL(fileURLWithPath: argv[0])
            process.arguments = Array(argv.dropFirst())
            process.environment = ["HOME": home, "PATH": "/usr/bin:/bin"]
            process.currentDirectoryURL = URL(fileURLWithPath: home)
            let stdout = Pipe()
            let stderr = Pipe()
            process.standardOutput = stdout
            process.standardError = stderr
            try process.run()
            let out = stdout.fileHandleForReading.readDataToEndOfFile()
            let err = stderr.fileHandleForReading.readDataToEndOfFile()
            process.waitUntilExit()
            return MachineExecResult(
                code: process.terminationStatus, stdout: out, stderr: err, timedOut: false,
                truncated: out.count > RemoteFileOpener.maxFileBytes)
        }
    }

    private func write(_ text: String, to name: String) throws -> String {
        let url = there.appending(path: name)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(text.utf8).write(to: url)
        return url.path
    }

    private func link(_ target: String, at name: String) throws {
        try FileManager.default.createDirectory(at: there.appending(path: "app"), withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(
            atPath: there.appending(path: name).path, withDestinationPath: target)
    }

    private func resolved(_ name: String) throws -> String {
        let folder = try #require(realpath(there.path, nil))
        defer { free(folder) }
        return String(cString: folder) + "/" + name
    }

    @Test func copyScriptFetchesRegularFiles_andExitsWithTheRightCodeForEverythingElse() async throws {
        let exec = execOnFakeMachine()
        _ = try write("home", to: "h.txt")
        _ = try write("code", to: "src/main.rs")
        _ = try write("bare", to: "log")
        let numbered = try write("numbered", to: "log:42")
        let big = there.appending(path: "big.bin")
        try Data(count: RemoteFileOpener.maxFileBytes + 1).write(to: big)

        for (path, expectedName, expectedText) in [
            ("~/h.txt", "h.txt", "home"),
            ("h.txt", "h.txt", "home"),
            ("~/src/main.rs:42", "main.rs", "code"),
            ("src/main.rs:10:5", "main.rs", "code"),
            (there.path + "/src/main.rs:42", "main.rs", "code"),
            (numbered, "log:42", "numbered"),
        ] {
            let result = await RemoteFileOpener.copy(RemoteFileLink(path: path, machine: "air"), exec: exec, into: root)
            let copy = try #require(try? result.get(), "\(path): \(result)")
            #expect(copy.lastPathComponent == expectedName)
            #expect(try String(contentsOf: copy, encoding: .utf8) == expectedText)
        }

        for (path, refusal) in [
            (there.path, RemoteFileOpener.Refusal.folder),
            (there.path + "/gone.rs:42", .missing),
            ("/dev/null", .notAFile),
            (big.path, .tooLarge),
        ] {
            let result = await RemoteFileOpener.copy(RemoteFileLink(path: path, machine: "air"), exec: exec, into: root)
            #expect(result == .failure(refusal), "\(path)")
        }
    }

    @Test func resolveScriptFollowsSymlinks_andKeepsSpecialCharactersWithoutExpandingThem() async throws {
        let opener = RemoteFileOpener(exec: execOnFakeMachine(), open: { _ in true }, root: root)
        _ = try write("shared", to: "shared/AGENTS.md")
        try link("../shared/AGENTS.md", at: "app/AGENTS.md")
        #expect(
            await opener.resolve(RemoteFileLink(path: there.path + "/app/AGENTS.md", machine: "air"))
                == .success(try resolved("shared/AGENTS.md")))

        for name in ["app/it's \"a\" $(touch hit) `x`.md", "app/-n.svg", "app/a%20b #1?.md", "app/ab.html\n"] {
            let path = try write("text", to: name)
            let expected = try resolved(name)
            #expect(await opener.resolve(RemoteFileLink(path: path, machine: "air")) == .success(expected), "\(name)")
            #expect(await opener.resolve(RemoteFileLink(path: name, machine: "air")) == .success(expected), "\(name)")
        }
        #expect(!FileManager.default.fileExists(atPath: there.appending(path: "hit").path))

        _ = try write("<script></script>", to: "notes.md/index.html")
        try link("/dev/null", at: "app/null.md")
        try link("gone", at: "app/broken.md")
        for (path, refusal) in [
            ("~/notes.md", RemoteFileOpener.Refusal.folder),
            ("~/gone.md", .missing),
            ("~/app/broken.md", .missing),
            ("~/app/null.md", .notAFile),
        ] {
            #expect(await opener.resolve(RemoteFileLink(path: path, machine: "air")) == .failure(refusal), "\(path)")
        }
    }
}
