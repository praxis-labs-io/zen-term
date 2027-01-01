import Foundation
import PageKit
import TerminalKit
import Testing
import ZenTermTestSupport

@testable import ZenTerm

@Suite(.leakChecked)
@MainActor
struct PageFoldersTests {
    private let site = URL(fileURLWithPath: "/tmp/site", isDirectory: true)
    private let other = URL(fileURLWithPath: "/tmp/other", isDirectory: true)
    private var siteHere: PageFolders.Folder { .init(machine: nil, path: site) }
    private var otherHere: PageFolders.Folder { .init(machine: nil, path: other) }

    private final class Server {
        var served: [PageFolders.Folder] = []
        var stopped: [PageFolders.Folder] = []
        var watches: [(folder: PageFolders.Folder, since: String?)] = []
        var answers: [PageFolders.Folder: CheckedContinuation<(stamp: String, changed: Bool), Error>] = [:]
        var run = 1
        var holdsStops = false
        var heldStops: [CheckedContinuation<Void, Never>] = []

        func restart() {
            run += 1
            for answer in answers.values { answer.resume(throwing: CancellationError()) }
            answers.removeAll()
        }

        func answer(_ folder: URL, on machine: String? = nil, _ stamp: String, changed: Bool) {
            answers.removeValue(forKey: .init(machine: machine, path: folder))?.resume(returning: (stamp, changed))
        }
    }

    private final class Page: ServedPage {
        var changed: [URL] = []
        var moved: [URL] = []
        var returned: [URL] = []
        private let returns = AsyncStream<Void>.makeStream()
        func servedFolderChanged(_ folder: URL) { changed.append(folder) }
        func servedFolderMoved(_ folder: URL, to base: URL) { moved.append(base) }
        func servedFolderReturned(_ folder: URL) {
            returned.append(folder)
            returns.continuation.yield()
        }

        func awaitReturn() async {
            for await _ in returns.stream { return }
        }
    }

    private func folders(_ server: Server) -> PageFolders {
        let folders = PageFolders()
        folders.serveAgainDelay = { _ in .zero }
        folders.serveFolder = { folder in
            server.served.append(folder)
            let name = "\(folder.machine ?? "here")/\(folder.path.lastPathComponent)"
            return URL(string: "http://127.0.0.1:\(4000 + server.run)/\(name)/")!
        }
        folders.stopServing = { folder in
            server.stopped.append(folder)
            if server.holdsStops { await withCheckedContinuation { server.heldStops.append($0) } }
        }
        folders.watchFolder = { folder, since, _ in
            server.watches.append((folder, since))
            if since == nil { return ("first", false) }
            return try await withCheckedThrowingContinuation { server.answers[folder] = $0 }
        }
        return folders
    }

    private func settle() async {
        for _ in 0..<5 { await Task.yield() }
    }

    @Test func aFolderStopsWithTheLastPageThatHoldsIt() async throws {
        let server = Server()
        let folders = folders(server)
        let first = Page()
        let second = Page()

        let base = try await folders.serve(site, on: nil, for: first)
        #expect(try await folders.serve(site, on: nil, for: second) == base)
        folders.keep([], for: first)
        await settle()
        #expect(server.served == [siteHere])
        #expect(server.stopped.isEmpty)

        folders.keep([], for: second)
        await settle()
        #expect(server.stopped == [siteHere])
        #expect(folders.servedFolders.isEmpty)
    }

    @Test func aPageThatMovesToAnotherFolderLetsTheFirstGo() async throws {
        let server = Server()
        let folders = folders(server)
        let page = Page()

        _ = try await folders.serve(site, on: nil, for: page)
        _ = try await folders.serve(other, on: nil, for: page)
        folders.keep([other], for: page)
        await settle()

        #expect(server.stopped == [siteHere])
        #expect(folders.servedFolders == [otherHere])
    }

    @Test(
        .timeLimit(.minutes(1)),
        arguments: [
            (TerminalServer.FolderRefusal.missing, PageFolderRefusal.missing), (.unreachable, .unreachable),
        ])
    func aRefusedFolderIsAskedForAgain_andItsPageHearsWhenItIsServed(
        thrown: TerminalServer.FolderRefusal, refusal: PageFolderRefusal
    ) async throws {
        let server = Server()
        let folders = folders(server)
        let serves = folders.serveFolder
        var refusals = 3
        folders.serveFolder = { folder in
            guard refusals == 0 else {
                refusals -= 1
                throw thrown
            }
            return try await serves!(folder)
        }
        let page = Page()

        await #expect(throws: refusal) { try await folders.serve(site, on: nil, for: page) }
        await page.awaitReturn()
        #expect(page.returned == [site])
        #expect(folders.servedFolders == [siteHere])
        #expect(try await folders.serve(site, on: nil, for: page) == URL(string: "http://127.0.0.1:4001/here/site/"))
    }

    @Test(.timeLimit(.minutes(1)))
    func aRefusedFolderIsAskedForAgainForALaterPage_afterTheFirstWentAway() async throws {
        let server = Server()
        let folders = folders(server)
        let serves = folders.serveFolder
        var refusing = true
        folders.serveFolder = { folder in
            if refusing { throw TerminalServer.FolderRefusal.missing }
            return try await serves!(folder)
        }
        var first: Page? = Page()
        await #expect(throws: PageFolderRefusal.missing) { try await folders.serve(site, on: nil, for: first!) }
        first = nil
        await settle()

        let later = Page()
        await #expect(throws: PageFolderRefusal.missing) { try await folders.serve(site, on: nil, for: later) }
        refusing = false
        await later.awaitReturn()
        #expect(later.returned == [site])
    }

    @Test func aRefusedFolderNoPageHoldsIsNotAskedForAgain() async {
        let server = Server()
        let folders = folders(server)
        var asked = 0
        folders.serveFolder = { _ in
            asked += 1
            throw TerminalServer.FolderRefusal.missing
        }
        let page = Page()

        await #expect(throws: PageFolderRefusal.missing) { try await folders.serve(site, on: nil, for: page) }
        folders.keep([], for: page)
        await settle()
        let after = asked
        await settle()
        #expect(asked == after)
        #expect(page.returned.isEmpty)
    }

    @Test func anotherRefusalIsNotAskedForAgain() async {
        let folders = PageFolders()
        folders.serveAgainDelay = { _ in .zero }
        var asked = 0
        folders.serveFolder = { _ in
            asked += 1
            throw PageFolders.NoServer()
        }

        await #expect(throws: PageFolders.NoServer.self) { try await folders.serve(site, on: nil, for: Page()) }
        await settle()
        #expect(asked == 1)
    }

    @Test func aServedURLNamesItsFolderOnThisMacUntilNoPageHoldsIt() async throws {
        let server = Server()
        let folders = folders(server)
        folders.watchFolder = nil
        let page = Page()
        let base = try await folders.serve(site, on: nil, for: page)
        _ = try await folders.serve(site, on: "air", for: Page())

        let found = try #require(folders.folder(serving: base.appending(path: "sub/index.html")))
        #expect(found.folder == site && found.base == base)
        #expect(folders.folder(serving: try #require(URL(string: "http://127.0.0.1:4001/air/site/x.html"))) == nil)
        #expect(folders.folder(serving: try #require(URL(string: "http://127.0.0.1:9/other/"))) == nil)

        folders.keep([], for: page)
        #expect(folders.folder(serving: base) == nil)
    }

    @Test func withoutAServerAServeThrowsAndHoldsNothingServed() async {
        let folders = PageFolders()

        await #expect(throws: PageFolders.NoServer.self) { try await folders.serve(site, on: nil, for: Page()) }
        #expect(folders.servedFolders.isEmpty)
    }

    @Test func aChangeReachesEachPageThatHoldsTheFolder_andTheWatchGoesOnFromItsStamp() async throws {
        let server = Server()
        let folders = folders(server)
        let first = Page()
        let second = Page()
        let elsewhere = Page()

        _ = try await folders.serve(site, on: nil, for: first)
        _ = try await folders.serve(site, on: nil, for: second)
        _ = try await folders.serve(other, on: nil, for: elsewhere)
        await waitUntil("both folders to wait on a change") { server.answers.count == 2 }

        server.answer(site, "quiet", changed: false)
        await waitUntil("the folder to watch again") { server.watches.last?.since == "quiet" }
        #expect(first.changed.isEmpty, "a timeout is no change")

        server.answer(site, "written", changed: true)
        await waitUntil("the folder to watch again") { server.watches.last?.since == "written" }
        #expect(first.changed == [site])
        #expect(second.changed == [site])
        #expect(elsewhere.changed.isEmpty)
        #expect(server.watches.filter { $0.folder == siteHere }.map(\.since) == [nil, "first", "quiet", "written"])

        folders.keep([], for: first)
        folders.keep([], for: second)
        folders.keep([], for: elsewhere)
        #expect(folders.watchedFolders.isEmpty)
        server.answer(site, "late", changed: true)
        server.answer(other, "late", changed: true)
        for _ in 0..<5 { await Task.yield() }
        #expect(first.changed == [site], "a stopped folder's late answer reaches no page")
        #expect(server.watches.count == 6, "a stopped folder watches no more")
    }

    @Test func aFolderOnAnotherMachineIsThatMachinesToServeWatchAndStop_apartFromTheSamePathHere() async throws {
        let server = Server()
        let folders = folders(server)
        let here = Page()
        let there = Page()
        let onRohan = PageFolders.Folder(machine: "rohan", path: site)

        let local = try await folders.serve(site, on: nil, for: here)
        let remote = try await folders.serve(site, on: "rohan", for: there)
        #expect(local != remote)
        #expect(server.served == [siteHere, onRohan])
        await waitUntil("both folders to wait on a change") { server.answers.count == 2 }

        server.answer(site, on: "rohan", "written", changed: true)
        await waitUntil("rohan's folder to watch again") {
            server.watches.contains { $0.folder == onRohan && $0.since == "written" }
        }
        #expect(there.changed == [site])
        #expect(here.changed.isEmpty)

        folders.keep([site], for: there)
        folders.keep([], for: there)
        await settle()
        #expect(server.stopped == [onRohan])
        #expect(folders.servedFolders == [siteHere])
        folders.keep([], for: here)
        await settle()
        server.answer(site, "late", changed: false)
        server.answer(site, on: "rohan", "late", changed: false)
    }

    @Test func aFolderWhoseServerRestartedIsServedAgain_andEachPageHoldingItMovesToItsNewURL() async throws {
        let server = Server()
        let folders = folders(server)
        let first = Page()
        let second = Page()
        _ = try await folders.serve(site, on: nil, for: first)
        _ = try await folders.serve(site, on: nil, for: second)
        await waitUntil("the folder to wait on a change") { server.answers.count == 1 }

        server.restart()

        let moved = try #require(URL(string: "http://127.0.0.1:4002/here/site/"))
        await waitUntil("each page to move") { first.moved == [moved] && second.moved == [moved] }
        #expect(server.served == [siteHere, siteHere])
        #expect(try await folders.serve(site, on: nil, for: first) == moved, "a later serve answers the new URL")
        await waitUntil("the new server's folder to be watched") { server.answers.count == 1 }
        #expect(folders.watchedFolders == [siteHere])

        folders.keep([], for: first)
        folders.keep([], for: second)
        await settle()
        server.answer(site, "late", changed: false)
    }

    @Test func twoSpellingsShareALifetime() async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let target = root.appending(path: "target", directoryHint: .isDirectory)
        let alias = root.appending(path: "alias", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: target, withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(at: alias, withDestinationURL: target)

        let server = Server()
        let folders = folders(server)
        folders.watchFolder = nil
        let first = Page()
        let second = Page()
        let firstBase = try await folders.serve(target, on: nil, for: first)
        #expect(try await folders.serve(alias, on: nil, for: second) == firstBase)
        #expect(server.served.count == 1)

        folders.keep([], for: first)
        #expect(folders.servedFolders.count == 1)
        folders.keep([], for: second)
        await folders.settleStops(within: .seconds(1))
        #expect(server.stopped == server.served)
    }

    @Test func reopeningWaitsForTheOldRegistrationToStop() async throws {
        let server = Server()
        server.holdsStops = true
        let folders = folders(server)
        folders.watchFolder = nil
        let first = Page()
        _ = try await folders.serve(site, on: nil, for: first)
        folders.keep([], for: first)
        await waitUntil("the stop to reach the server") { server.heldStops.count == 1 }

        let second = Page()
        let reopening = Task { try await folders.serve(site, on: nil, for: second) }
        await settle()
        #expect(server.served == [siteHere])

        server.holdsStops = false
        server.heldStops.removeFirst().resume()
        _ = try await reopening.value
        #expect(server.served == [siteHere, siteHere])
        folders.keep([], for: second)
        await folders.settleStops(within: .seconds(1))
    }

    @Test func settlingStopsWaitsForEveryStopInFlight() async throws {
        let server = Server()
        let folders = folders(server)
        let page = Page()
        _ = try await folders.serve(site, on: nil, for: page)
        server.holdsStops = true
        folders.keep([], for: page)
        await waitUntil("the stop to reach the server") { server.heldStops.count == 1 }

        var settled = false
        let settling = Task {
            await folders.settleStops(within: .seconds(60))
            settled = true
        }
        await settle()
        #expect(!settled, "settled before the stop answered")

        server.heldStops.removeFirst().resume()
        await settling.value
        #expect(settled)
        await folders.settleStops(within: .seconds(60))
    }
}
