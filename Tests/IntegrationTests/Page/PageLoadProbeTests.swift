import AppKit
import Foundation
import PageKit
import Testing
import WebKit
import ZenTermTestSupport

// Temporary: times page loads by kind on a CI runner. Never merged.
@Suite(.leakChecked)
@MainActor
struct PageLoadProbeTests {
    private func load(_ label: String, _ url: URL, draws: Bool = false) async {
        let started = ContinuousClock.now
        let page = PageSurface()
        page.view.setFrameSize(NSSize(width: 120, height: 80))
        page.load(url)
        _ = await page.settled(within: 10)
        let settled = ContinuousClock.now
        _ = try? await page.evaluate("return 1", within: 10)
        let read = ContinuousClock.now
        if draws { _ = await page.drawnImage() }
        let drawn = ContinuousClock.now
        page.end()
        print("PROBE \(label) settled \(settled - started) read \(read - settled) drawn \(drawn - read)")
    }

    @Test func probeLoads() async throws {
        let file = FileManager.default.temporaryDirectory.appending(path: "probe-\(UUID().uuidString).html")
        try "<p>probe</p>".write(to: file, atomically: true, encoding: .utf8)
        defer { try? FileManager.default.removeItem(at: file) }
        let site = try await LoopbackSite(["/": .init(status: 200, html: "<p>probe</p>")])
        defer { site.stop() }
        let data = URL(string: "data:text/html,<p>probe</p>")!
        for round in 0..<4 {
            await load("data-\(round)", data)
            await load("file-\(round)", file)
            await load("http-\(round)", site.url("/"))
            await load("datadraw-\(round)", data, draws: true)
        }
    }
}
