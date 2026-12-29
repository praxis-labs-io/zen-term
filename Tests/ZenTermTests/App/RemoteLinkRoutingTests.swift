import Foundation
import TerminalKit
import Testing
import ZenTermTestSupport

@testable import ZenTerm

@Suite(.leakChecked, .serialized)
@MainActor
struct RemoteLinkRoutingTests {
    private static func link(_ url: String, on machine: String = "air") throws -> RemoteWebLink {
        RemoteWebLink(url: try #require(URL(string: url)), machine: machine)
    }

    @Test(arguments: ["http://localhost:3000", "https://127.0.0.1:8443/a", "http://app.localhost", "http://[::1]:80"])
    func aLoopbackLinkLoadsOnlyFromAWorkspaceOnItsOwnMachine(_ url: String) throws {
        let link = try Self.link(url)
        #expect(OpenPages.reaches(link.url, on: link.machine, from: "air"))
        #expect(!OpenPages.reaches(link.url, on: link.machine, from: "rohan"))
        #expect(
            !OpenPages.reaches(link.url, on: link.machine, from: nil),
            "a workspace on this Mac would load this Mac's port")
    }

    @Test func aWorkspaceKnownByItsMachinesIDReachesALinkThatNamesTheMachine() throws {
        let id = "id-\(UUID())"
        let url = try Self.link("http://localhost:3000").url
        MachineNames.remember("air-\(id)", for: id)
        #expect(OpenPages.reaches(url, on: "air-\(id)", from: id))
        #expect(OpenPages.reaches(url, on: id, from: id))
    }

    @Test func aLoopbackLinkOnThisMacLoadsOnlyFromAWorkspaceHere() throws {
        let url = try Self.link("http://localhost:3000").url
        #expect(OpenPages.reaches(url, on: nil, from: nil))
        #expect(!OpenPages.reaches(url, on: nil, from: "air"))
    }

    @Test(arguments: [nil, "air", "rohan"])
    func aSiteLoadsFromAnyWorkspace(_ machineID: String?) throws {
        #expect(OpenPages.reaches(try Self.link("https://example.com/a").url, on: "air", from: machineID))
    }

    @Test func aFileLoadsOnlyFromAWorkspaceOnItsOwnMachine() {
        let file = URL(fileURLWithPath: "/work/notes.md")
        #expect(OpenPages.reaches(file, on: "air", from: "air"))
        #expect(!OpenPages.reaches(file, on: "air", from: nil), "this Mac's file at the path is another file")
        #expect(!OpenPages.reaches(file, on: nil, from: "air"))
        #expect(OpenPages.reaches(file, on: nil, from: nil))
    }

    @Test func aDrawersClickReachesTheWindowOnce() throws {
        let mounted = MountedTab()
        defer { mounted.shutdown() }
        var opened: [RemoteWebLink] = []
        mounted.tab.onSurfaceEvent = { _, event in
            if case .openRemotePage(let link) = event { opened.append(link) }
        }
        let link = try Self.link("http://localhost:3000")
        let pane = try #require(mounted.spawned.first)

        pane.delegate?.surface(pane, wantsToOpenRemotePage: link)
        #expect(opened == [link])

        mounted.tab.toggleDrawer(.right)
        let drawer = try #require(mounted.spawned.last)
        #expect(drawer !== pane)
        drawer.delegate?.surface(drawer, wantsToOpenRemotePage: link)
        #expect(opened == [link, link])
    }
}
