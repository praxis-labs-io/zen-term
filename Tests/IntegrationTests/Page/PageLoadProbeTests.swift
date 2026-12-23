import Foundation
import PageKit
import Testing
import ZenTermTestSupport

// Temporary: times one page load per test on a CI runner. Never merged.
@Suite(.leakChecked, .serialized)
@MainActor
struct PageLoadProbeTests {
    private static let keeper: PageSurface = {
        let page = PageSurface()
        page.load(URL(string: "data:text/html,<p>keeper</p>")!)
        return page
    }()

    private func load(_ label: String) async throws {
        let file = FileManager.default.temporaryDirectory.appending(path: "probe-\(UUID().uuidString).html")
        try "<p>probe</p>".write(to: file, atomically: true, encoding: .utf8)
        defer { try? FileManager.default.removeItem(at: file) }
        for round in 0..<2 {
            let started = ContinuousClock.now
            let page = PageSurface()
            page.load(file)
            _ = await page.settled(within: 10)
            print("PROBE \(label) load \(round) \(ContinuousClock.now - started)")
            page.end()
        }
    }

    @Test func aCold0() async throws {
        try await load("aCold0")
    }

    @Test func aCold1() async throws {
        try await load("aCold1")
    }

    @Test func aCold2() async throws {
        try await load("aCold2")
    }

    @Test func aCold3() async throws {
        try await load("aCold3")
    }

    @Test func bKeep() async throws {
        _ = Self.keeper
        _ = await Self.keeper.settled(within: 10)
        try await load("bKeep")
    }

    @Test func cKept0() async throws {
        try await load("cKept0")
    }

    @Test func cKept1() async throws {
        try await load("cKept1")
    }

    @Test func cKept2() async throws {
        try await load("cKept2")
    }

    @Test func cKept3() async throws {
        try await load("cKept3")
    }
}
