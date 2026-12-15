import Foundation
import PageKit
import ServerKit
import Testing
import ZenTermTestSupport

@testable import ZenTerm

@Suite(.leakChecked, .serialized)
@MainActor
struct RemoteFilePageTests {
    private final class MachineFolders: PageFolderServer {
        var served: [(folder: URL, machine: String?)] = []
        func serve(_ folder: URL, on machine: String?, for page: ServedPage) async throws -> URL {
            served.append((folder, machine))
            return URL(string: "http://127.0.0.1:4555/token/")!
        }
        func keep(_ folders: Set<URL>, for page: ServedPage) {}
        func folder(serving url: URL) -> (folder: URL, base: URL)? { nil }
    }

    @Test func aFileOnAnotherMachineIsServedThereAndLoadsThroughAForward() async throws {
        let site = try await LoopbackSite(["/token/report.html": .init(status: 200, html: "<p>from rohan</p>")])
        defer { site.stop() }
        let port = try #require(site.url("/").port)
        var forwarded: [String] = []
        let transport = PageForwards.shared.transport
        PageForwards.shared.transport = PageForwards.Transport(
            forward: { host, remotePort, machine in
                forwarded.append("\(machine) \(host):\(remotePort)")
                return port
            },
            unforward: { _, _, _ in })
        defer { PageForwards.shared.transport = transport }
        let folders = MachineFolders()

        let canvas = PaneCanvasController(
            initialPage: PageLaunch(address: "/srv/site/report.html", record: PaneRecord()),
            machine: { .machine("rohan", MachineFacts(home: nil, shell: nil, integration: nil)) },
            makeSurface: { RecordingSurface() },
            startSurface: { _, _, _, _ in })
        canvas.pageFolders = folders
        canvas.start()
        defer { canvas.shutdown(by: .agent) }
        let page = try #require(canvas.pageHandles.first?.page)

        #expect(await page.settled(within: 8).error == nil)
        #expect(await page.waitForText("from rohan", within: 5))
        #expect(folders.served.map(\.folder.path) == ["/srv/site"])
        #expect(folders.served.map(\.machine) == ["rohan"])
        #expect(forwarded == ["rohan 127.0.0.1:4555"])
        #expect(page.source == URL(fileURLWithPath: "/srv/site/report.html"))
    }
}
