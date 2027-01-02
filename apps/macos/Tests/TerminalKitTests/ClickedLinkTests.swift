import Foundation
import GhosttyKit
import Testing
import ZenTermTestSupport

@testable import TerminalKit

@Suite(.leakChecked)
struct ClickedLinkTests {
    private static let program = GHOSTTY_ACTION_OPEN_URL_KIND_OSC8
    private static let found = GHOSTTY_ACTION_OPEN_URL_KIND_UNKNOWN

    private func verdict(
        _ link: String, _ kind: ghostty_action_open_url_kind_e, machine: String? = nil
    ) -> ProgramLinkPolicy.Verdict {
        ClickedLink(link, kind: kind, machine: machine, folder: nil).verdict
    }

    private func settled(_ link: String, _ kind: ghostty_action_open_url_kind_e) -> ProgramLinkPolicy.Verdict {
        guard case .inspect(let url) = verdict(link, kind) else { return verdict(link, kind) }
        return ProgramLinkPolicy.inspect(url)
    }

    private func url(_ string: String) throws -> URL { try #require(URL(string: string)) }

    @Test func onlyAnOSC8LinkIsTheProgramsChoice() {
        #expect(ClickedLink.isProgramLink(GHOSTTY_ACTION_OPEN_URL_KIND_OSC8))
        #expect(!ClickedLink.isProgramLink(GHOSTTY_ACTION_OPEN_URL_KIND_UNKNOWN))
        #expect(!ClickedLink.isProgramLink(GHOSTTY_ACTION_OPEN_URL_KIND_TEXT))
        #expect(!ClickedLink.isProgramLink(GHOSTTY_ACTION_OPEN_URL_KIND_HTML))
    }

    @Test(arguments: [
        "https://example.com/a?b=1", "http://example.com", "mailto:drew@example.com", "mailto:?to=drew@example.com",
    ])
    func webAndMailLinksOpenFromEitherKind(_ link: String) throws {
        #expect(verdict(link, Self.program) == .open(try url(link)))
        #expect(verdict(link, Self.found) == .open(try url(link)))
    }

    @Test(arguments: [program, found])
    func aWebLinkInAPaneOnAnotherMachineIsThatMachinesPage(_ kind: ghostty_action_open_url_kind_e) throws {
        let link = ClickedLink("http://localhost:3000/a", kind: kind, machine: "air", folder: nil)
        #expect(link.remoteWebLink == RemoteWebLink(url: try url("http://localhost:3000/a"), machine: "air"))
    }

    @Test(arguments: ["mailto:drew@example.com", "vscode://file/tmp/a.txt", "/Users/drew/a.md", "file:///a.md"])
    func anyOtherLinkInAPaneOnAnotherMachineIsNoPage(_ link: String) {
        #expect(ClickedLink(link, kind: Self.found, machine: "air", folder: nil).remoteWebLink == nil)
    }

    @Test func aWebLinkOnThisMacIsNoPage() {
        #expect(ClickedLink("https://example.com", kind: Self.found, machine: nil, folder: nil).remoteWebLink == nil)
    }

    @Test func aProgramsWebLinkThePolicyRefusesIsNoPage() {
        let link = ClickedLink("https://example.com/\u{202E}gpj.exe", kind: Self.program, machine: "air", folder: nil)
        #expect(link.remoteWebLink == nil)
    }

    @Test(arguments: ["https:relative", "http://", "mailto:", "mailto:?subject=hi"])
    func aProgramsWebOrMailLinkThatNamesNothingIsRefused(_ link: String) {
        #expect(verdict(link, Self.program) == .held(.refused(target: link, reason: .malformed)))
    }

    @Test(arguments: ["vscode://file/tmp/a.txt", "x-man-page://ls", "ssh://host"])
    func aProgramsCustomSchemeWaitsForConfirmationAndAFoundOneOpens(_ link: String) throws {
        #expect(verdict(link, Self.program) == .held(.needsConfirmation(try url(link))))
        #expect(verdict(link, Self.found) == .open(try url(link)))
    }

    @Test func aProgramsLinkWithHiddenCharactersIsRefusedShowingThem() {
        let link = "https://example.com/\u{202E}gpj.exe"

        #expect(
            verdict(link, Self.program)
                == .held(.refused(target: "https://example.com/\\u{202E}gpj.exe", reason: .hiddenCharacters)))
    }

    @Test func aProgramsFileLinkToAnotherHostIsRefused() {
        #expect(
            verdict("file://elsewhere/etc/hosts", Self.program)
                == .held(.refused(target: "file://elsewhere/etc/hosts", reason: .malformed)))
    }

    @Test func aProgramsLinkToAPlainFileWaitsForConfirmationAndAFoundOneOpensUnchecked() throws {
        try withFolder { folder in
            let file = folder.appendingPathComponent("notes.md")
            try Data("x".utf8).write(to: file)

            let held = ProgramLinkPolicy.Verdict.held(.needsConfirmation(file.resolvingSymlinksInPath()))
            #expect(settled(file.absoluteString, Self.program) == held)
            #expect(verdict(file.absoluteString, Self.found) == .open(file))
            #expect(settled(file.path, Self.program) == held)
        }
    }

    @Test func aProgramsLinkToAMissingFileIsRefused() throws {
        try withFolder { folder in
            let file = folder.appendingPathComponent("gone.md").resolvingSymlinksInPath()

            #expect(
                settled(file.absoluteString, Self.program)
                    == .held(.refused(target: file.path, reason: .missing)))
        }
    }

    @Test func aProgramsLinkToAnExecutableFileIsRefusedAndAFoundOneOpensAsBefore() throws {
        try withFolder { folder in
            let tool = folder.appendingPathComponent("run")
            try Data("#!/bin/sh\n".utf8).write(to: tool)
            try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: tool.path)

            expectRefusedAsCode(tool, shown: tool)
            #expect(verdict(tool.absoluteString, Self.found) == .open(tool))
        }
    }

    @Test func aProgramsLinkToAnAppBundleOrALaunchingFileIsRefused() throws {
        try withFolder { folder in
            let app = folder.appendingPathComponent("Calculator.app", isDirectory: true)
            try FileManager.default.createDirectory(at: app, withIntermediateDirectories: true)
            let command = folder.appendingPathComponent("setup.command")
            try Data("echo hi\n".utf8).write(to: command)

            expectRefusedAsCode(app, shown: app)
            expectRefusedAsCode(command, shown: command)
        }
    }

    @Test func aProgramsLinkThroughASymlinkIsJudgedByWhatItPointsTo() throws {
        try withFolder { folder in
            let tool = folder.appendingPathComponent("run")
            try Data("#!/bin/sh\n".utf8).write(to: tool)
            try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: tool.path)
            let alias = folder.appendingPathComponent("readme.txt")
            try FileManager.default.createSymbolicLink(at: alias, withDestinationURL: tool)

            expectRefusedAsCode(alias, shown: tool)
        }
    }

    @Test func aProgramsRemoteFileLinkToAnAppIsRefusedAndAnyOtherWaitsForConfirmation() {
        #expect(
            verdict("file:///Users/drew/Tool.app", Self.program, machine: "air")
                == .held(.refused(target: "/Users/drew/Tool.app", reason: .runsCode)))
        #expect(
            verdict("/Users/drew/a.md", Self.program, machine: "air")
                == .held(.remoteFileNeedsConfirmation(RemoteFileLink(path: "/Users/drew/a.md", machine: "air"))))
        #expect(
            verdict("/Users/drew/Tool.app", Self.found, machine: "air")
                == .openRemote(RemoteFileLink(path: "/Users/drew/Tool.app", machine: "air")))
    }

    @Test func aProgramsLinkToADocumentWithTheExecutableBitIsNotRefused() throws {
        try withFolder { folder in
            let notes = folder.appendingPathComponent("notes.md")
            try Data("x".utf8).write(to: notes)
            try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: notes.path)

            #expect(
                settled(notes.absoluteString, Self.program)
                    == .held(.needsConfirmation(notes.resolvingSymlinksInPath())))
        }
    }

    @Test(arguments: ["build.py", "start.sh", "home.fileloc", "Thing.prefPane/", "Plugin.bundle/"])
    func aProgramsLinkToAScriptALocationFileOrABundleIsRefused(_ name: String) throws {
        try withFolder { folder in
            let item = folder.appendingPathComponent(name)
            if name.hasSuffix("/") {
                try FileManager.default.createDirectory(at: item, withIntermediateDirectories: true)
            } else {
                try Data("x".utf8).write(to: item)
            }

            expectRefusedAsCode(item, shown: item)
        }
    }

    @Test func aProgramsLinkToAFinderAliasIsJudgedByWhatItPointsTo() throws {
        try withFolder { folder in
            let app = folder.appendingPathComponent("Calculator.app", isDirectory: true)
            try FileManager.default.createDirectory(at: app, withIntermediateDirectories: true)
            let alias = folder.appendingPathComponent("readme")
            try URL.writeBookmarkData(try app.bookmarkData(options: .suitableForBookmarkFile), to: alias)

            expectRefusedAsCode(alias, shown: app)
        }
    }

    @Test func aProgramsLinkWhoseDecodedPathHoldsHiddenCharactersIsRefused() throws {
        try withFolder { folder in
            let file = folder.appendingPathComponent("a\u{202E}dm.txt")
            try Data("x".utf8).write(to: file)
            let shown = TerminalLinkText.revealed(file.resolvingSymlinksInPath().path)

            #expect(!TerminalLinkText.hasHiddenCharacters(file.absoluteString))
            #expect(
                settled(file.absoluteString, Self.program)
                    == .held(.refused(target: shown, reason: .hiddenCharacters)))
        }
    }

    @Test func aProgramsFileLinkInAPaneOnAnotherMachineMustNameThatMachine() {
        #expect(
            verdict("file://elsewhere/Users/drew/a.md", Self.program, machine: "air")
                == .held(.refused(target: "file://elsewhere/Users/drew/a.md", reason: .malformed)))
        #expect(
            verdict("file://air.local/Users/drew/a.md", Self.program, machine: "air")
                == .held(.remoteFileNeedsConfirmation(RemoteFileLink(path: "/Users/drew/a.md", machine: "air"))))
        #expect(
            verdict("/Users/drew/build.py", Self.program, machine: "air")
                == .held(.refused(target: "/Users/drew/build.py", reason: .runsCode)))
    }

    @Test(arguments: ["notes.md:3", "notes.md:3:7"])
    func aProgramsLinkWithALineNumberOffersTheFileThatOpens(_ name: String) throws {
        try withFolder { folder in
            let notes = folder.appendingPathComponent("notes.md")
            try Data("x".utf8).write(to: notes)

            #expect(
                settled(folder.path + "/" + name, Self.program)
                    == .held(.needsConfirmation(notes.resolvingSymlinksInPath())))
        }
    }

    @Test func aProgramsLinkWithALineNumberIsJudgedByTheFileThatOpens() throws {
        try withFolder { folder in
            let script = folder.appendingPathComponent("build.py")
            try Data("x".utf8).write(to: script)
            let numbered = folder.appendingPathComponent("build.py:3")

            expectRefusedAsCode(numbered, shown: script)
            try Data("x".utf8).write(to: numbered)
            #expect(
                settled(numbered.absoluteString, Self.program)
                    == .held(.needsConfirmation(numbered.resolvingSymlinksInPath())))
        }
    }

    @Test(arguments: ["deploy.command", "build.py"])
    func aFoundLinkWithALineNumberAsksBeforeAFileThatRunsCode(_ name: String) throws {
        try withFolder { folder in
            let script = folder.appendingPathComponent(name)
            let numbered = folder.appendingPathComponent(name + ":12")
            #expect(ProgramLinkPolicy.inspectNumbered(numbered) == nil)

            try Data("x".utf8).write(to: script)
            #expect(ProgramLinkPolicy.inspectNumbered(numbered) == .held(.needsConfirmation(script)))

            try Data("x".utf8).write(to: numbered)
            #expect(ProgramLinkPolicy.inspectNumbered(numbered) == .open(numbered))
        }
    }

    @Test func aFoundLinkWithALineNumberOpensAFileThatRunsNoCode() throws {
        try withFolder { folder in
            let notes = folder.appendingPathComponent("notes.md")
            try Data("x".utf8).write(to: notes)
            #expect(ProgramLinkPolicy.inspectNumbered(folder.appendingPathComponent("notes.md:3:7")) == .open(notes))
        }
    }

    @Test(arguments: ["/Users/drew/build.py:3", "/Users/drew/Tool.app:3:1", "/Users/drew/setup.command:9"])
    func aProgramsRemoteLinkIsRefusedWhenAnyNameItCanOpenRunsCode(_ path: String) {
        #expect(verdict(path, Self.program, machine: "air") == .held(.refused(target: path, reason: .runsCode)))
    }

    private func expectRefusedAsCode(
        _ file: URL, shown: URL, sourceLocation: SourceLocation = #_sourceLocation
    ) {
        #expect(
            settled(file.absoluteString, Self.program)
                == .held(.refused(target: shown.resolvingSymlinksInPath().path, reason: .runsCode)),
            sourceLocation: sourceLocation)
    }

    private func withFolder(_ body: (URL) throws -> Void) throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(
            "ClickedLinkTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        try body(folder)
    }
}
