import Foundation
import TabKit
import TerminalKit
import Testing
import WorktreeKit
import ZenTermTestSupport

@testable import ZenTerm

@Suite(.leakChecked)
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
        startShell: { _, _, _, _, _ in })

    private func adopt() -> Bool {
        floats.adoptScratch(in: tab, cwd: nil, on: .thisMac, backingScale: 2, start: { _, _, _, _ in })
    }

    private var held: TerminalSurface? {
        floats.surfaceID(ToolFloat.scratch.id).flatMap(floats.surface)
    }

    @Test func aTabWithNoScratch_adoptsTheRestoredOne() {
        #expect(adopt())
        #expect(spawned.count == 1)
        #expect(held === spawned.first)
    }

    @Test func anUntouchedShownScratch_givesWayToTheRestoredOne_whichShowsInItsPlace() throws {
        floats.toggle(.scratch)
        let opened = try #require(spawned.first)

        #expect(adopt())

        let restored = try #require(spawned.last)
        #expect(spawned.count == 2)
        #expect(opened.terminated, "the untouched Scratch outlived the restore that replaced it")
        #expect(held === restored)
        #expect(floats.shownSurface === restored)
    }

    @Test func aShownScratchThatTookInput_staysAlone_andTheRestoredOneIsRefused() throws {
        floats.toggle(.scratch)
        let opened = try #require(spawned.first)
        opened.hasTakenInput = true

        #expect(!adopt(), "the late restore gave the shown Scratch a second surface")
        #expect(spawned.count == 1)
        #expect(!opened.terminated)
        #expect(held === opened)
        #expect(floats.shownSurface === opened)
    }

    @Test func anUntouchedHiddenScratch_givesWayToTheRestoredOne_whichStaysHidden() throws {
        floats.toggle(.scratch)
        floats.toggle(.scratch)
        let opened = try #require(spawned.first)

        #expect(adopt())

        #expect(opened.terminated)
        #expect(held === spawned.last)
        #expect(floats.shownSurface == nil)
    }

    @Test func aHiddenScratchThatTookInput_refusesTheRestoredOne() throws {
        floats.toggle(.scratch)
        floats.toggle(.scratch)
        let opened = try #require(spawned.first)
        opened.hasTakenInput = true

        #expect(!adopt())

        #expect(!opened.terminated)
        #expect(held === opened)
        #expect(floats.shownSurface == nil)
    }
}
