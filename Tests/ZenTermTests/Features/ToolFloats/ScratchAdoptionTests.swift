import Foundation
import TabKit
import TerminalKit
import Testing
import ZenTermTestSupport

@testable import ZenTerm

@MainActor
final class ScratchAdoptionTests {
    private let tab = TabID(1)
    private var spawned: [RecordingSurface] = []
    private lazy var floats = ToolFloatController(
        presentOverlay: { _ in }, sessionCWD: { nil }, yieldFocus: {}, restoreFocus: {},
        currentTabID: { [unowned self] in tab },
        makeSurface: { [unowned self] in
            let surface = RecordingSurface()
            spawned.append(surface)
            return surface
        },
        startShell: { _, _, _ in })

    private func adopt() -> Bool {
        floats.adoptScratch(in: tab, cwd: nil, backingScale: 2, start: { _, _, _ in })
    }

    @Test func aTabWithNoScratch_adoptsTheRestoredOne() {
        #expect(adopt())
        #expect(spawned.count == 1)
    }

    @Test func aLateRestore_leavesTheScratchTheTabAlreadyShows() throws {
        floats.toggle(.scratch)
        let shown = try #require(floats.shownSurface)

        #expect(!adopt(), "the late restore gave the shown Scratch a second surface")
        #expect(spawned.count == 1)
        let held = floats.surfaceID(ToolFloat.scratch.id).flatMap(floats.surface)
        #expect(held === shown)
    }

    @Test func aTabThatAdoptedItsScratch_refusesASecond() {
        #expect(adopt())
        #expect(!adopt())
        #expect(spawned.count == 1)
    }
}
