import Foundation
import Testing
import ZenTermTestSupport

@testable import TerminalKit

@Suite(.leakChecked)
struct TerminalLinkTargetTests {
    private let folder = URL(fileURLWithPath: "/home/drew/app")

    @Test func aWebLinkOpensHereInAnyPane() throws {
        let url = try #require(URL(string: "https://example.com/a"))

        #expect(TerminalLinkTarget(url.absoluteString, machine: nil, folder: folder) == .url(url))
        #expect(TerminalLinkTarget(url.absoluteString, machine: "air", folder: folder) == .url(url))
    }

    @Test func aPathInAPaneOnThisMacOpensThisMacsFile() {
        #expect(
            TerminalLinkTarget("/tmp/a/../b.txt", machine: nil, folder: folder)
                == .file(URL(fileURLWithPath: "/tmp/b.txt")))
    }

    @Test(arguments: ["Sources/App.swift:42", "./main.rs:10:5", "../b.md"])
    func aRelativePathInAPaneOnThisMacStartsInThePanesFolder(_ path: String) {
        let file = URL(fileURLWithPath: NSString(string: "/home/drew/app/\(path)").standardizingPath)
        #expect(TerminalLinkTarget(path, machine: nil, folder: folder) == .file(file))
    }

    @Test(arguments: ["~", "~\(NSUserName())"])
    func aPathUnderHomeInAPaneOnThisMacIsNotJoinedToThePanesFolder(_ home: String) {
        let file = URL(fileURLWithPath: NSHomeDirectory() + "/a.md:3")
        #expect(TerminalLinkTarget("\(home)/a.md:3", machine: nil, folder: folder) == .file(file))
    }

    @Test func aLineNumberIsLeftOnAPathForTheMachineThatHoldsTheFile() {
        #expect(
            TerminalLinkTarget("src/main.rs:10:5", machine: "air", folder: folder)
                == .remoteFile(RemoteFileLink(path: "/home/drew/app/src/main.rs:10:5", machine: "air")))
    }

    @Test func anAbsolutePathInAPaneOnAnotherMachineIsLeftForThatMachineToResolve() {
        #expect(
            TerminalLinkTarget("/Users/drew/notes/../a.md", machine: "air", folder: folder)
                == .remoteFile(RemoteFileLink(path: "/Users/drew/notes/../a.md", machine: "air")))
    }

    @Test func aRelativePathInAPaneOnAnotherMachineStartsInThePanesFolder() {
        #expect(
            TerminalLinkTarget("src/main.rs", machine: "air", folder: folder)
                == .remoteFile(RemoteFileLink(path: "/home/drew/app/src/main.rs", machine: "air")))
        #expect(
            TerminalLinkTarget("../x.log", machine: "air", folder: folder)
                == .remoteFile(RemoteFileLink(path: "/home/drew/app/../x.log", machine: "air")))
    }

    @Test func aRelativePathWithNoKnownFolderIsLeftToThatMachinesHome() {
        #expect(
            TerminalLinkTarget("src/main.rs", machine: "air", folder: nil)
                == .remoteFile(RemoteFileLink(path: "src/main.rs", machine: "air")))
        #expect(
            TerminalLinkTarget("~/a.md", machine: "air", folder: folder)
                == .remoteFile(RemoteFileLink(path: "~/a.md", machine: "air")))
    }

    @Test func aFileURLInAPaneOnAnotherMachineNamesThatMachinesFile() {
        #expect(
            TerminalLinkTarget("file://air.local/Users/drew/my%20file.txt", machine: "air", folder: folder)
                == .remoteFile(RemoteFileLink(path: "/Users/drew/my file.txt", machine: "air")))
    }
}
