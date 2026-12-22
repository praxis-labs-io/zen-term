import Foundation
import PageKit
import Testing
import WebKit
import ZenTermTestSupport

// Temporary: times a page load on a CI runner. Never merged.
@Suite(.leakChecked)
@MainActor
struct PageLoadProbeTests {
    private func load(_ label: String) async {
        let started = ContinuousClock.now
        let page = PageSurface()
        page.load(URL(string: "data:text/html,<p>probe</p>")!)
        _ = await page.settled(within: 10)
        let settled = ContinuousClock.now
        _ = try? await page.evaluate("return 1", within: 10)
        let read = ContinuousClock.now
        page.end()
        print("PROBE \(label) settled \(settled - started) read \(read - settled)")
    }

    @Test func probeLoads() async {
        for round in 0..<6 { await load("cold-\(round)") }
        let keeper = PageSurface()
        keeper.load(URL(string: "data:text/html,<p>keeper</p>")!)
        _ = await keeper.settled(within: 10)
        _ = try? await keeper.evaluate("return 1", within: 10)
        for round in 0..<6 { await load("kept-\(round)") }
        keeper.end()
        for round in 0..<6 { await load("after-\(round)") }
    }
}
