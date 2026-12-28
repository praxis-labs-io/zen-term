import Foundation
import Testing
import ZenTermTestSupport

@testable import TerminalKit

@Suite(.leakChecked)
struct TerminalLinkTests {
    private static let folder = URL(fileURLWithPath: "/work/app")

    private func link(_ text: String, isShown: Bool = true, machine: String? = nil) -> TerminalLink {
        TerminalLink(text, isShown: isShown, machine: machine, folder: Self.folder)
    }

    @Test(arguments: [true, false])
    func aWebLinkOpensAsAPage(isShown: Bool) {
        let web = link("https://example.com/a", isShown: isShown)
        #expect(web.webPage?.absoluteString == "https://example.com/a")
        #expect(web.file == nil)
    }

    @Test func aPathReadsFromThePanesFolder() {
        #expect(link("src/a.swift").file?.path == "/work/app/src/a.swift")
        #expect(link("../b.md").file?.path == "/work/b.md")
        #expect(link("/etc/hosts").file?.path == "/etc/hosts")
        #expect(link("src/a.swift").webPage == nil)
    }

    @Test func aFileOnAnotherMachineIsNoFileHere() {
        #expect(link("src/a.swift", machine: "air").file == nil)
        #expect(link("file:///etc/hosts", machine: "air").file == nil)
        #expect(link("http://localhost:3000", machine: "air").machine == "air")
    }

    @Test(arguments: ["https://exa\u{200B}mple.com", "/tmp/a\u{202E}txt.command"])
    func aLinkWithHiddenCharactersThatIsNotReadOnScreenIsOnlyCopied(_ text: String) {
        let hidden = link(text, isShown: false)
        #expect(hidden.webPage == nil)
        #expect(hidden.file == nil)
        #expect(hidden.text == text)
    }

    @Test(arguments: ["docs/notes.md", "docs/notes.md:12", "docs/notes.md:12:4"])
    func aFilesPathDropsItsLineAndColumn(_ text: String) {
        #expect(link(text).filePath == "/work/app/docs/notes.md")
        #expect(link(text, machine: "air").filePath == "/work/app/docs/notes.md")
    }

    @Test func aProgramsFileLinkNamesItsPathOnEitherMachine() {
        #expect(link("file:///tmp/a%20b.html").filePath == "/tmp/a b.html")
        let remote = link("file://air/tmp/a.html", machine: "air")
        #expect(remote.filePath == "/tmp/a.html")
        #expect(remote.isProgramLink)
        #expect(!link("docs/a.html", machine: "air").isProgramLink)
    }

    @Test(arguments: [
        "file://other/tmp/a.md", "file:///tmp/a.command", "file:///tmp/a.md?x", "https://example.com/a.md",
    ])
    func aRefusedLinkOrAWebLinkNamesNoFile(_ text: String) {
        #expect(link(text, machine: "air").filePath == nil)
    }

    @Test func aFileHereIsFoundPastSymlinksAndRefusedAsTheirTargetIs() throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString).resolvingSymlinksInPath()
        try FileManager.default.createDirectory(
            at: folder.appending(path: "folder.md"), withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        for name in ["real.md", "run.command"] { try Data().write(to: folder.appending(path: name)) }
        for (name, target) in ["linked.md": "real.md", "trap.md": "run.command"] {
            try FileManager.default.createSymbolicLink(
                at: folder.appending(path: name), withDestinationURL: folder.appending(path: target))
        }
        func found(_ name: String) throws -> URL {
            try link(folder.appending(path: name).absoluteString).fileOnThisMac()
        }

        #expect(try found("linked.md").lastPathComponent == "real.md")
        #expect(try link(folder.path + "/real.md:12").fileOnThisMac().lastPathComponent == "real.md")
        #expect(throws: HeldLink.Refusal.missing) { try found("gone.md") }
        #expect(throws: HeldLink.Refusal.malformed) { try found("folder.md") }
        #expect(throws: HeldLink.Refusal.runsCode) { try found("trap.md") }
        #expect(throws: HeldLink.Refusal.malformed) { try link("/etc/hosts", machine: "air").fileOnThisMac() }
    }

    @Test(arguments: ["zen-unknown-scheme://run", "tel:123"])
    func aLinkToAnotherAppWaitsForThePerson(_ text: String) throws {
        let held = HeldLink.needsConfirmation(try #require(URL(string: text)))
        #expect(link(text).clicked.verdict == .held(held))
    }
}
