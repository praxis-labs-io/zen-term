import Foundation
import TerminalKit
import Testing
import WorktreeKit
import ZenTermTestSupport

@testable import ZenTerm

@MainActor
@Suite(.leakChecked)
final class RemoteFileOpenerTests {
    private let there = FileManager.default.temporaryDirectory.appending(path: "RemoteFileOpenerTests-there-\(UUID())")
    private let root = FileManager.default.temporaryDirectory.appending(path: "RemoteFileOpenerTests-copies-\(UUID())")
    private var opened: [URL] = []
    private var toasts: [ToastContent] = []
    private var opens = true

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

    private func open(_ path: String, exec: RemoteFileOpener.Exec? = nil) async {
        let opener = RemoteFileOpener(
            exec: exec ?? execOnFakeMachine(),
            open: { [unowned self] in
                opened.append($0)
                return opens
            }, root: root)
        await opener.open(RemoteFileLink(path: path, machine: "air")) { [unowned self] in toasts.append($0) }.value
    }

    private func write(_ text: String, to name: String) throws -> String {
        let url = there.appending(path: name)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(text.utf8).write(to: url)
        return url.path
    }

    @Test func aFileOpensAsAReadOnlyCopyFromItsMachine() async throws {
        let path = try write("from air", to: "notes/a.md")

        await open(path)

        let copy = try #require(opened.first)
        #expect(opened.count == 1)
        #expect(toasts.isEmpty)
        #expect(copy.path.hasPrefix(root.appending(path: "air").standardized.path + "/"))
        #expect(copy.lastPathComponent == "a.md")
        #expect(try String(contentsOf: copy, encoding: .utf8) == "from air")
        let mode = try FileManager.default.attributesOfItem(atPath: copy.path)[.posixPermissions] as? Int
        #expect(mode == 0o444)
        #expect(try copy.resourceValues(forKeys: [.quarantinePropertiesKey]).quarantineProperties != nil)
    }

    @Test func eachClickGetsItsOwnCopy() async throws {
        let path = try write("first", to: "a.log")
        await open(path)
        _ = try write("second", to: "a.log")

        await open(path)

        #expect(toasts.isEmpty)
        let copies = try opened.map { try String(contentsOf: $0, encoding: .utf8) }
        #expect(copies == ["first", "second"])
        #expect(Set(opened).count == 2)
    }

    @Test func aPathUnderHomeOrRelativeStartsInThatMachinesHome() async throws {
        _ = try write("home", to: "h.txt")

        await open("~/h.txt")
        await open("h.txt")

        #expect(toasts.isEmpty)
        #expect(opened.count == 2)
        #expect(opened.allSatisfy { (try? String(contentsOf: $0, encoding: .utf8)) == "home" })
    }

    @Test(arguments: [":42", ":10:5"])
    func aPathWithALineNumberOpensTheFileWithoutIt(_ numbers: String) async throws {
        _ = try write("code", to: "src/main.rs")

        await open("~/src/main.rs" + numbers)
        await open("src/main.rs" + numbers)
        await open(there.path + "/src/main.rs" + numbers)

        #expect(toasts.isEmpty)
        #expect(opened.map(\.lastPathComponent) == ["main.rs", "main.rs", "main.rs"])
    }

    @Test func aFileWhoseNameEndsInDigitsOpensBeforeTheOneWithoutThem() async throws {
        _ = try write("bare", to: "log")
        let path = try write("numbered", to: "log:42")

        await open(path)

        #expect(toasts.isEmpty)
        #expect(try opened.map { try String(contentsOf: $0, encoding: .utf8) } == ["numbered"])
    }

    @Test func aMissingFileWithALineNumberIsNamedAsClicked() async {
        let link = RemoteFileLink(path: there.path + "/gone.rs:42", machine: "air")

        await open(link.path)

        #expect(opened.isEmpty)
        #expect(toasts == [RemoteFileOpener.toast(.missing, link: link)])
    }

    @Test func aFolderOpensNothingAndSaysItIsAFolderThere() async {
        await open(there.path)

        #expect(opened.isEmpty)
        #expect(toasts == [RemoteFileOpener.toast(.folder, link: RemoteFileLink(path: there.path, machine: "air"))])
    }

    @Test func aMissingFileOpensNothingAndSaysItIsNotThere() async {
        let path = there.appending(path: "gone.txt").path

        await open(path)

        #expect(opened.isEmpty)
        #expect(toasts == [RemoteFileOpener.toast(.missing, link: RemoteFileLink(path: path, machine: "air"))])
    }

    @Test func aCopyNoAppOpensSaysSo() async throws {
        let path = try write("data", to: "a.unknownkind")
        opens = false

        await open(path)

        #expect(opened.count == 1)
        #expect(toasts == [RemoteFileOpener.toast(.noApp, link: RemoteFileLink(path: path, machine: "air"))])
    }

    @Test func aDeviceOrPipeOpensNothing() async {
        await open("/dev/null")

        #expect(opened.isEmpty)
        #expect(toasts == [RemoteFileOpener.toast(.notAFile, link: RemoteFileLink(path: "/dev/null", machine: "air"))])
    }

    @Test func aFileOverTheCapOpensNothing() async throws {
        let url = there.appending(path: "big.bin")
        try Data(count: RemoteFileOpener.maxFileBytes + 1).write(to: url)

        await open(url.path)

        #expect(opened.isEmpty)
        #expect(toasts == [RemoteFileOpener.toast(.tooLarge, link: RemoteFileLink(path: url.path, machine: "air"))])
    }

    @Test func aCutOffReadOpensNothing() async {
        await open("/a") { _, _, _ in
            MachineExecResult(
                code: 0, stdout: Data("x".utf8), stderr: Data("/a".utf8), timedOut: false, truncated: true)
        }

        #expect(opened.isEmpty)
        #expect(toasts == [RemoteFileOpener.toast(.tooLarge, link: RemoteFileLink(path: "/a", machine: "air"))])
    }

    @Test func anUnreachableMachineOpensNothing() async {
        await open("/a") { _, machine, _ in throw MachineCommand.NoServer(machine: machine) }

        #expect(opened.isEmpty)
        #expect(toasts == [RemoteFileOpener.toast(.unreachable, link: RemoteFileLink(path: "/a", machine: "air"))])
    }

    @Test func aCopyNeverLandsOutsideItsOwnFolder() throws {
        let copy = try #require(RemoteFileOpener.copyURL(for: "/a/../../../etc/passwd", machine: "air", in: root))

        #expect(copy.deletingLastPathComponent().deletingLastPathComponent() == root.appending(path: "air/"))
        #expect(copy.lastPathComponent == "passwd")
        #expect(RemoteFileOpener.copyURL(for: "/a/..", machine: "air", in: root) == nil)
        #expect(RemoteFileOpener.copyURL(for: "/", machine: "air", in: root) == nil)
        #expect(RemoteFileOpener.copyURL(for: "/etc/passwd", machine: "..", in: root) == nil)
        #expect(RemoteFileOpener.copyURL(for: "/etc/passwd", machine: "a/b", in: root) == nil)
    }
}
