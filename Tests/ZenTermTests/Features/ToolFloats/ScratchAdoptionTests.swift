import Foundation
import ServerKit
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

    isolated deinit { floats.shutdown(by: .agent) }

    private func adopt() -> Bool {
        guard floats.canRestoreScratch(in: tab) else { return false }
        let wasShown = floats.isOpen
        floats.endScratch(in: tab, by: .agent)
        floats.startScratch(
            in: tab, config: ShellLaunch.shell(cwd: nil), on: .thisMac, size: .zero, start: { _, _, _, _ in })
        if wasShown, let surface = floats.scratch(in: tab)?.surfaceID { floats.reveal(surface) }
        return true
    }

    private var held: TerminalSurface? {
        floats.surfaceID(ToolFloat.scratch.id).flatMap(floats.surface)
    }

    @Test func auxiliaryScratchKeepsItsTokenAndLaunchInTheTargetTab() throws {
        let background = TabID(2)
        let folder = URL(fileURLWithPath: "/tmp/project", isDirectory: true)
        let launch = ShellLaunch.program("printf ZEN_932", cwd: folder)
        var recorded: TerminalSurfaceConfig?

        floats.startScratch(
            in: background, config: launch, on: .thisMac, size: .zero, keepsOnRestore: true,
            start: { _, _, config, _ in recorded = config })

        let pane = try #require(floats.scratch(in: background))
        let id = try #require(pane.surfaceID)
        #expect(recorded?.workingDirectory == folder)
        #expect(recorded?.args == launch.args)
        #expect(recorded?.environment[NavSocketServer.paneTokenKey] == String(pane.token))
        #expect(NavRegistry.shared.isLive(token: pane.token))
        #expect(floats.scratch(in: tab) == nil)
        #expect(floats.shownSurface == nil)
        #expect(!floats.canRestoreScratch(in: background))

        floats.reveal(id)
        #expect(floats.shownSurface === pane.surface)
        #expect(floats.scratch(in: background)?.token == pane.token)
        #expect(spawned.count == 1)

        floats.endScratch(in: background, by: .agent)
        #expect(floats.scratch(in: background) == nil)
        #expect(!NavRegistry.shared.isLive(token: pane.token))
    }

    @Test func aToggledScratchsPane_leavesWithTheLaunchThatRestartsIt() throws {
        floats.toggle(.scratch)

        let pane = try #require(floats.releaseScratch(in: tab))
        defer { pane.content.terminal?.terminate(by: .agent) }

        #expect(pane.launch != nil)
        #expect(floats.scratch(in: tab) == nil)
        #expect(!floats.isOpen)
        #expect(spawned.first?.terminated == false)
    }

    @Test func aStartedScratchsPane_leavesWithTheTokenItsRestartNeeds() throws {
        floats.startScratch(
            in: tab, config: ShellLaunch.shell(cwd: nil), on: .thisMac, size: .zero, start: { _, _, _, _ in })

        let pane = try #require(floats.releaseScratch(in: tab))
        defer { pane.content.terminal?.terminate(by: .agent) }

        #expect(pane.launch?.environment[NavSocketServer.paneTokenKey] == String(pane.token))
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
