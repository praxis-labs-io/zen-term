import Foundation
import PageKit
import Testing
import ZenTermTestSupport

@testable import ZenTerm

@Suite(.leakChecked)
@MainActor
struct PageFoldersTests {
    private let site = URL(fileURLWithPath: "/tmp/site", isDirectory: true)
    private let other = URL(fileURLWithPath: "/tmp/other", isDirectory: true)

    private final class Server {
        var served: [URL] = []
        var stopped: [URL] = []
        var watches: [(folder: URL, since: String?)] = []
        var answers: [URL: CheckedContinuation<(stamp: String, changed: Bool), Error>] = [:]
        var run = 1
        var holdsStops = false
        var heldStops: [CheckedContinuation<Void, Never>] = []

        func restart() {
            run += 1
            for answer in answers.values { answer.resume(throwing: CancellationError()) }
            answers.removeAll()
        }

        func answer(_ folder: URL, _ stamp: String, changed: Bool) {
            answers.removeValue(forKey: folder)?.resume(returning: (stamp, changed))
        }
    }

    private final class Page: ServedPage {
        var changed: [URL] = []
        var moved: [URL] = []
        func servedFolderChanged(_ folder: URL) { changed.append(folder) }
        func servedFolderMoved(_ folder: URL, to base: URL) { moved.append(base) }
    }

    private func folders(_ server: Server) -> PageFolders {
        let folders = PageFolders()
        folders.serveAgainDelays = [.zero]
        folders.serveFolder = { folder in
            server.served.append(folder)
            let name = folder.lastPathComponent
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

        let base = try await folders.serve(site, for: first)
        #expect(try await folders.serve(site, for: second) == base)
        folders.keep([], for: first)
        await settle()
        #expect(server.served == [site])
        #expect(server.stopped.isEmpty)

        folders.keep([], for: second)
        await settle()
        #expect(server.stopped == [site])
        #expect(folders.servedFolders.isEmpty)
    }

    @Test func aPageThatMovesToAnotherFolderLetsTheFirstGo() async throws {
        let server = Server()
        let folders = folders(server)
        let page = Page()

        _ = try await folders.serve(site, for: page)
        _ = try await folders.serve(other, for: page)
        folders.keep([other], for: page)
        await settle()

        #expect(server.stopped == [site])
        #expect(folders.servedFolders == [other])
    }

    @Test func withoutAServerAServeThrowsAndHoldsNothingServed() async {
        let folders = PageFolders()

        await #expect(throws: PageFolders.NoServer.self) { try await folders.serve(site, for: Page()) }
        #expect(folders.servedFolders.isEmpty)
    }

    @Test func aChangeReachesEachPageThatHoldsTheFolder_andTheWatchGoesOnFromItsStamp() async throws {
        let server = Server()
        let folders = folders(server)
        let first = Page()
        let second = Page()
        let elsewhere = Page()

        _ = try await folders.serve(site, for: first)
        _ = try await folders.serve(site, for: second)
        _ = try await folders.serve(other, for: elsewhere)
        await waitUntil("both folders to wait on a change") { server.answers.count == 2 }

        server.answer(site, "quiet", changed: false)
        await waitUntil("the folder to watch again") { server.watches.last?.since == "quiet" }
        #expect(first.changed.isEmpty, "a timeout is no change")

        server.answer(site, "written", changed: true)
        await waitUntil("the folder to watch again") { server.watches.last?.since == "written" }
        #expect(first.changed == [site])
        #expect(second.changed == [site])
        #expect(elsewhere.changed.isEmpty)
        #expect(server.watches.filter { $0.folder == site }.map(\.since) == [nil, "first", "quiet", "written"])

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

    @Test func aFolderWhoseServerRestartedIsServedAgain_andEachPageHoldingItMovesToItsNewURL() async throws {
        let server = Server()
        let folders = folders(server)
        let first = Page()
        let second = Page()
        _ = try await folders.serve(site, for: first)
        _ = try await folders.serve(site, for: second)
        await waitUntil("the folder to wait on a change") { server.answers.count == 1 }

        server.restart()

        let moved = try #require(URL(string: "http://127.0.0.1:4002/site/"))
        await waitUntil("each page to move") { first.moved == [moved] && second.moved == [moved] }
        #expect(server.served == [site, site])
        #expect(try await folders.serve(site, for: first) == moved, "a later serve answers the new URL")
        await waitUntil("the new server's folder to be watched") { server.answers.count == 1 }
        #expect(folders.watchedFolders == [site])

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
        let firstBase = try await folders.serve(target, for: first)
        #expect(try await folders.serve(alias, for: second) == firstBase)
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
        _ = try await folders.serve(site, for: first)
        folders.keep([], for: first)
        await waitUntil("the stop to reach the server") { server.heldStops.count == 1 }

        let second = Page()
        let reopening = Task { try await folders.serve(site, for: second) }
        await settle()
        #expect(server.served == [site])

        server.holdsStops = false
        server.heldStops.removeFirst().resume()
        _ = try await reopening.value
        #expect(server.served == [site, site])
        folders.keep([], for: second)
        await folders.settleStops(within: .seconds(1))
    }

    @Test func settlingStopsWaitsForEveryStopInFlight() async throws {
        let server = Server()
        let folders = folders(server)
        let page = Page()
        _ = try await folders.serve(site, for: page)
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
