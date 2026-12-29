import Foundation
import TerminalKit
import Testing
import WorktreeKit
import ZenTermTestSupport
import os

@testable import ZenTerm

@MainActor
@Suite(.leakChecked)
final class RemoteFileOpenerTests {
    private let root = FileManager.default.temporaryDirectory.appending(path: "RemoteFileOpenerTests-copies-\(UUID())")
    private var opened: [URL] = []
    private var toasts: [ToastContent] = []
    private var opens = true

    deinit {
        let files = FileManager.default
        if let found = files.enumerator(atPath: root.path) {
            for case let path as String in found {
                try? files.setAttributes([.posixPermissions: 0o755], ofItemAtPath: root.appending(path: path).path)
            }
        }
        try? files.removeItem(at: root)
    }

    private nonisolated static func ok(
        _ stdout: String, stderr: String = "", truncated: Bool = false, timedOut: Bool = false
    ) -> MachineExecResult {
        MachineExecResult(
            code: 0, stdout: Data(stdout.utf8), stderr: Data(stderr.utf8), timedOut: timedOut, truncated: truncated)
    }

    private nonisolated static func exited(_ code: Int32) -> MachineExecResult {
        MachineExecResult(code: code, stdout: Data(), stderr: Data(), timedOut: false, truncated: false)
    }

    private func open(_ path: String, exec: @escaping RemoteFileOpener.Exec) async {
        let opener = RemoteFileOpener(
            exec: exec,
            open: { [unowned self] in
                opened.append($0)
                return opens
            }, root: root)
        await opener.open(RemoteFileLink(path: path, machine: "air")) { [unowned self] in toasts.append($0) }.value
    }

    private func page(
        _ path: String, isProgramLink: Bool = true, exec: @escaping RemoteFileOpener.Exec
    ) async -> OpenPages.LinkedPage {
        let opener = RemoteFileOpener(exec: exec, open: { _ in true }, root: root)
        return await OpenPages.page(
            for: RemoteFileLink(path: path, machine: "air"), isProgramLink: isProgramLink, through: opener)
    }

    @Test func aFileOpensAsAReadOnlyCopyFromItsMachine() async throws {
        let seen = OSAllocatedUnfairLock<(argv: [String], machine: String)?>(initialState: nil)

        await open("/home/me/notes/a.md") { argv, machine, _ in
            seen.withLock { $0 = (argv, machine) }
            return Self.ok("from air", stderr: "/home/me/notes/a.md")
        }

        let call = try #require(seen.withLock { $0 })
        #expect(call.argv == ["/bin/sh", "-c", RemoteFileOpener.script, "sh", "/home/me/notes/a.md"])
        #expect(call.machine == "air")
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
        await open("/home/me/a.log") { _, _, _ in Self.ok("first", stderr: "/home/me/a.log") }
        await open("/home/me/a.log") { _, _, _ in Self.ok("second", stderr: "/home/me/a.log") }

        #expect(toasts.isEmpty)
        let copies = try opened.map { try String(contentsOf: $0, encoding: .utf8) }
        #expect(copies == ["first", "second"])
        #expect(Set(opened).count == 2)
    }

    @Test(arguments: [
        ("~/src/main.rs:42", ["~/src/main.rs:42", "~/src/main.rs"]),
        ("src/main.rs:10:5", ["src/main.rs:10:5", "src/main.rs"]),
    ])
    func aPathWithALineNumberPassesBothCandidatesToExec(_ path: String, expected: [String]) async {
        let candidates = OSAllocatedUnfairLock<[String]>(initialState: [])

        await open(path) { argv, _, _ in
            candidates.withLock { $0 = Array(argv.dropFirst(4)) }
            return Self.ok("code", stderr: "/home/me/src/main.rs")
        }

        #expect(candidates.withLock { $0 } == expected)
        #expect(toasts.isEmpty)
        #expect(opened.map(\.lastPathComponent) == ["main.rs"])
    }

    @Test(arguments: [
        (Int32(3), RemoteFileOpener.Refusal.folder),
        (Int32(4), RemoteFileOpener.Refusal.missing),
        (Int32(5), RemoteFileOpener.Refusal.tooLarge),
        (Int32(6), RemoteFileOpener.Refusal.notAFile),
        (Int32(1), RemoteFileOpener.Refusal.notCopied),
    ])
    func eachShellExitCodeMapsToItsRefusalToast(_ code: Int32, refusal: RemoteFileOpener.Refusal) async {
        let link = RemoteFileLink(path: "/home/me/gone.rs:42", machine: "air")

        await open(link.path) { _, _, _ in Self.exited(code) }

        #expect(opened.isEmpty)
        #expect(toasts == [RemoteFileOpener.toast(refusal, link: link)])
    }

    @Test func aCutOffOrTimedOutReadOpensNothing() async {
        let link = RemoteFileLink(path: "/a", machine: "air")

        await open(link.path) { _, _, _ in Self.ok("x", stderr: "/a", truncated: true) }
        await open(link.path) { _, _, _ in Self.ok("x", stderr: "/a", timedOut: true) }

        #expect(opened.isEmpty)
        #expect(
            toasts == [
                RemoteFileOpener.toast(.tooLarge, link: link), RemoteFileOpener.toast(.notCopied, link: link),
            ])
    }

    @Test func aCopyNoAppOpensSaysSo() async {
        opens = false

        await open("/home/me/a.unknownkind") { _, _, _ in Self.ok("data", stderr: "/home/me/a.unknownkind") }

        #expect(opened.count == 1)
        #expect(
            toasts
                == [
                    RemoteFileOpener.toast(.noApp, link: RemoteFileLink(path: "/home/me/a.unknownkind", machine: "air"))
                ])
    }

    @Test func anUnreachableMachineOpensNothing() async {
        await open("/a") { _, machine, _ in throw MachineCommand.NoServer(machine: machine) }

        #expect(opened.isEmpty)
        #expect(toasts == [RemoteFileOpener.toast(.unreachable, link: RemoteFileLink(path: "/a", machine: "air"))])
    }

    @Test func theResolvedTargetDecidesWhetherAPageOpensAsksOrIsRefused() async {
        let seenArgv = OSAllocatedUnfairLock<[String]?>(initialState: nil)
        let html = URL(fileURLWithPath: "/home/me/app/evil.html", isDirectory: false)
        let notes = URL(fileURLWithPath: "/home/me/app/notes.md", isDirectory: false)
        let zip = "/home/me/app/build.zip"

        let asks = await page("~/app/diagram.png") { argv, _, _ in
            seenArgv.withLock { $0 = argv }
            return Self.ok(html.path)
        }
        let userClick = await page("~/app/diagram.png", isProgramLink: false) { _, _, _ in Self.ok(html.path) }
        let opens = await page("~/app/page.html") { _, _, _ in Self.ok(notes.path) }
        let malformed = await page("~/app/log.txt") { _, _, _ in Self.ok(zip) }
        let nonAbsolute = await page("~/app/relative.md") { _, _, _ in Self.ok("relative/notes.md") }

        #expect(
            seenArgv.withLock { $0 } == ["/bin/sh", "-c", RemoteFileOpener.resolveScript, "sh", "~/app/diagram.png"])
        #expect(asks == .asksFirst(html))
        #expect(userClick == .opens(html))
        #expect(opens == .opens(notes))
        #expect(malformed == .refused(HeldLinkPrompt.refusal(of: zip, because: .malformed)))
        #expect(
            nonAbsolute
                == .refused(
                    RemoteFileOpener.toast(.notCopied, link: RemoteFileLink(path: "~/app/relative.md", machine: "air")))
        )
    }

    @Test(arguments: ["/home/me/app/a\u{202E}b.html", "/home/me/app/a\nb.html", "/home/me/app/ab.html\n"])
    func aResolvedPathWithHiddenCharactersIsNoPage(_ resolved: String) async {
        let revealed = TerminalLinkText.revealed(resolved)
        let result = await page("~/app/plain.html") { _, _, _ in Self.ok(resolved) }

        #expect(result == .refused(HeldLinkPrompt.refusal(of: revealed, because: .hiddenCharacters)))
    }

    @Test func aPageRefusalFromTheMachineMapsToItsToast() async {
        for (code, why) in [
            (Int32(3), RemoteFileOpener.Refusal.folder), (4, .missing), (6, .notAFile),
        ] {
            let link = RemoteFileLink(path: "~/notes.md", machine: "air")
            let result = await page(link.path) { _, _, _ in Self.exited(code) }
            #expect(result == .refused(RemoteFileOpener.toast(why, link: link)))
        }

        let unreachable = RemoteFileOpener.toast(.unreachable, link: RemoteFileLink(path: "/a.md", machine: "air"))
        #expect(
            await page("/a.md") { _, machine, _ in throw MachineCommand.NoServer(machine: machine) }
                == .refused(unreachable))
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
