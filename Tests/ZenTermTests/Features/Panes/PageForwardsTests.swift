import Foundation
import PageKit
import ServerKit
import Testing
import ZenTermTestSupport

@testable import ZenTerm

@Suite(.leakChecked)
@MainActor
final class PageForwardsTests {
    @MainActor
    final class Recorder {
        var forwarded: [String] = []
        var unforwarded: [String] = []
        var localPort = 4100
        var refuses = false
        var pauseForward: (() async -> Void)?

        var transport: PageForwards.Transport {
            PageForwards.Transport(
                forward: { host, port, machine in
                    self.forwarded.append("\(machine) \(host):\(port)")
                    await self.pauseForward?()
                    if self.refuses { throw CancellationError() }
                    return self.localPort
                },
                unforward: { host, port, machine in self.unforwarded.append("\(machine) \(host):\(port)") })
        }
    }

    private let recorder = Recorder()
    private var forwarded: [String] { recorder.forwarded }
    private var unforwarded: [String] { recorder.unforwarded }
    private lazy var forwards = PageForwards(transport: recorder.transport)

    private func settle() async {
        for _ in 0..<5 { await Task.yield() }
    }

    @Test func aPageLoadsThisMacsPortAndReportsTheMachinesOwn() async throws {
        let tunnel = forwards.tunnel(on: "rohan")
        let local = try await tunnel.open(URL(string: "http://localhost:3000/app?x=1")!)
        #expect(forwarded == ["rohan 127.0.0.1:3000"])
        #expect(local == URL(string: "http://localhost:4100/app?x=1")!)
        #expect(tunnel.carries(local))
        #expect(tunnel.remote(local) == URL(string: "http://localhost:3000/app?x=1")!)
        #expect(!tunnel.carries(URL(string: "http://localhost:3000/")!))
        tunnel.close()
    }

    @Test func aWildcardAddressUsesTheMachinesIPv4Loopback() async throws {
        let tunnel = forwards.tunnel(on: "rohan")
        defer { tunnel.close() }
        let address = try #require(URL(string: "http://0.0.0.0:3000/"))
        let local = try await tunnel.open(address)
        #expect(forwarded == ["rohan 127.0.0.1:3000"])
        #expect(tunnel.remote(local) == address)
    }

    @Test func aLocalhostSubdomainKeepsItsHostThroughTheForward() async throws {
        let tunnel = forwards.tunnel(on: "rohan")
        defer { tunnel.close() }
        let address = try #require(URL(string: "http://team.localhost:3000/app"))
        let local = try await tunnel.open(address)
        #expect(forwarded == ["rohan 127.0.0.1:3000"])
        #expect(local == URL(string: "http://team.localhost:4100/app")!)
        #expect(tunnel.remote(local) == address)
    }

    @Test func theSamePortHereKeepsTheURL() async throws {
        recorder.localPort = 3000
        let tunnel = forwards.tunnel(on: "rohan")
        let url = URL(string: "http://localhost:3000/")!
        #expect(try await tunnel.open(url) == url)
        #expect(tunnel.remote(url) == url)
        tunnel.close()
    }

    @Test func aForwardEndsWithTheLastPageThatRodeIt() async throws {
        let first = forwards.tunnel(on: "rohan")
        let second = forwards.tunnel(on: "rohan")
        _ = try await first.open(URL(string: "http://localhost:3000/")!)
        let alias = try await second.open(URL(string: "http://127.0.0.1:3000/other")!)
        #expect(alias.host() == "127.0.0.1")
        first.close()
        await settle()
        #expect(unforwarded.isEmpty)
        #expect(second.carries(URL(string: "http://127.0.0.1:4100/")!))
        second.close()
        await settle()
        #expect(unforwarded == ["rohan 127.0.0.1:3000"])
        #expect(!second.carries(URL(string: "http://localhost:4100/")!))
    }

    @Test func aPendingRiderKeepsTheForwardWhileThePreviousRiderCloses() async throws {
        let first = forwards.tunnel(on: "rohan")
        let second = forwards.tunnel(on: "rohan")
        let address = try #require(URL(string: "http://localhost:3000/"))
        _ = try await first.open(address)
        let (pause, release) = AsyncStream<Void>.makeStream()
        recorder.pauseForward = {
            for await _ in pause { return }
        }
        let acquiring = Task { try await second.open(address) }
        await waitUntil("the second pane starts forwarding") { self.forwarded.count == 2 }
        first.close()
        await settle()
        #expect(unforwarded.isEmpty)

        release.finish()
        _ = try await acquiring.value
        second.close()
        await settle()
        #expect(unforwarded == ["rohan 127.0.0.1:3000"])
    }

    @Test func aPageKeepsItsAddressAfterAnotherPageGetsANewLocalPort() async throws {
        let first = forwards.tunnel(on: "rohan")
        let second = forwards.tunnel(on: "rohan")
        defer {
            first.close()
            second.close()
        }
        let remote = try #require(URL(string: "http://localhost:3000/"))
        let previous = try await first.open(remote)
        _ = try await second.open(remote)
        recorder.localPort = 4200
        let updated = try await second.open(remote)
        #expect(previous != updated)
        #expect(first.remote(previous) == remote)
        #expect(second.remote(updated) == remote)
    }

    @Test func anotherMachinesForwardIsNotThisPagesToCarry() async throws {
        let rohan = forwards.tunnel(on: "rohan")
        let gondor = forwards.tunnel(on: "gondor")
        _ = try await rohan.open(URL(string: "http://localhost:3000/")!)
        #expect(!gondor.carries(URL(string: "http://localhost:4100/")!))
        rohan.close()
        gondor.close()
    }
}

@Suite(.leakChecked, .serialized)
@MainActor
final class PageForwardsCanvasTests {
    private func canvas(on machine: ShellMachine) -> PaneCanvasController {
        PaneCanvasController(
            initialPage: PageLaunch(address: "localhost:3000", record: PaneRecord()), machine: { machine },
            makeSurface: { RecordingSurface() },
            startSurface: { _, _, _, _ in })
    }

    @Test func aWebPaneOnAnotherMachineLoadsItsLoopbackThroughAForward() async throws {
        let recorder = PageForwardsTests.Recorder()
        recorder.refuses = true
        let transport = PageForwards.shared.transport
        PageForwards.shared.transport = recorder.transport
        defer { PageForwards.shared.transport = transport }

        let canvas = canvas(on: .machine("rohan", MachineFacts(home: nil, shell: nil, integration: nil)))
        canvas.start()
        defer { canvas.shutdown(by: .agent) }
        let page = try #require(canvas.pageHandles.first?.page)
        _ = await page.settled(within: 1)
        #expect(recorder.forwarded == ["rohan 127.0.0.1:3000"])
    }

    @MainActor
    private final class RecordingFolders: PageFolderServer {
        var served: [(folder: URL, machine: String?)] = []
        func serve(_ folder: URL, on machine: String?, for page: ServedPage) async throws -> URL {
            served.append((folder, machine))
            return URL(string: "http://127.0.0.1:4555/token/")!
        }
        func keep(_ folders: Set<URL>, for page: ServedPage) {}
        func folder(serving url: URL) -> (folder: URL, base: URL)? { nil }
    }

    @Test func aFileOnAnotherMachineIsServedThereAndLoadsThroughAForward() async throws {
        let recorder = PageForwardsTests.Recorder()
        recorder.localPort = 1
        let transport = PageForwards.shared.transport
        PageForwards.shared.transport = recorder.transport
        defer { PageForwards.shared.transport = transport }
        let folders = RecordingFolders()

        let canvas = PaneCanvasController(
            initialPage: PageLaunch(address: "/srv/site/report.html", record: PaneRecord()),
            machine: { .machine("rohan", MachineFacts(home: nil, shell: nil, integration: nil)) },
            makeSurface: { RecordingSurface() },
            startSurface: { _, _, _, _ in })
        canvas.pageFolders = folders
        canvas.start()
        defer { canvas.shutdown(by: .agent) }
        let page = try #require(canvas.pageHandles.first?.page)
        _ = await page.settled(within: 2)

        #expect(folders.served.map(\.folder.path) == ["/srv/site"])
        #expect(folders.served.map(\.machine) == ["rohan"])
        #expect(recorder.forwarded == ["rohan 127.0.0.1:4555"])
        #expect(page.failure?.url == URL(fileURLWithPath: "/srv/site/report.html"))
    }

    @Test func aWebPaneOnThisMacLoadsItsLoopbackDirectly() throws {
        let canvas = canvas(on: .thisMac)
        canvas.start()
        defer { canvas.shutdown(by: .agent) }
        let page = try #require(canvas.pageHandles.first?.page)
        #expect(page.tunnel == nil)
    }
}
