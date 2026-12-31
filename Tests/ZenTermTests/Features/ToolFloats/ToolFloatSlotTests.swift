import AppKit
import TabKit
import TerminalKit
import Testing
import ZenTermCore
import ZenTermTestSupport

@testable import ZenTerm

// What a window's float slot keeps across tabs, folder moves and the float panes it shows, with no window.
@Suite(.leakChecked, .scopedMotion)
@MainActor
struct ToolFloatSlotTests {
    private final class Slot {
        let host = NSView(frame: NSRect(x: 0, y: 0, width: 900, height: 600))
        var tab = TabID(1)
        var cwd = FileManager.default.temporaryDirectory
        var spawned: [RecordingSurface] = []
        var focusRestores = 0
        var paneHomes: [SurfaceID] = []
        var toolHomes: [String] = []
        lazy var floats = ToolFloatController(
            presentOverlay: { [host] in host.addSubview($0) },
            toolHome: { [unowned self] id in
                toolHomes.append(id)
                return nil
            },
            paneHome: { [unowned self] id in
                paneHomes.append(id)
                return nil
            },
            sessionCWD: { [unowned self] in cwd },
            yieldFocus: {},
            restoreFocus: { [unowned self] in focusRestores += 1 },
            currentTabID: { [unowned self] in tab },
            makeSurface: { [unowned self] in
                let surface = RecordingSurface()
                spawned.append(surface)
                return surface
            },
            probeRepo: {
                $2(.notARepo)
                return .init()
            })

        func surfaces(running command: String) -> [RecordingSurface] {
            spawned.filter { $0.lastConfig?.args == ["-l", "-i", "-c", command] }
        }

        isolated deinit { floats.shutdown(by: .agent) }
    }

    private static let btop = ToolFloat(
        id: "btop", order: 0, title: "btop", icon: ToolFloatConfig.defaultIcon, command: "btop", dir: nil,
        widthFraction: 0.85, heightFraction: 0.85, requiresGitRepo: false, persist: .window,
        toggle: KeyChord(command: true, shift: true, key: "b"))

    @Test func endingAHiddenFloat_endsItAlone_andLeavesTheOneOnScreen() throws {
        let slot = Slot()
        slot.floats.toggle(Self.btop)
        slot.floats.toggle(Self.btop)
        let hidden = try #require(slot.floats.surfaceID("btop"))
        slot.floats.toggle(.scratch)
        let restores = slot.focusRestores

        slot.floats.end(hidden)

        #expect(slot.spawned.map(\.closer) == [.user, nil])
        #expect(slot.floats.showsScratch)
        #expect(slot.focusRestores == restores, "the keyboard stays where it was")
        #expect(slot.floats.surfaceID("btop") == nil)
    }

    @Test func aWindowFloatIsOneInstanceSharedAcrossTabs() {
        let slot = Slot()
        slot.floats.toggle(Self.btop)
        slot.floats.toggle(Self.btop)

        slot.tab = TabID(2)
        slot.floats.toggle(Self.btop)

        let all = slot.surfaces(running: "btop")
        #expect(all.count == 1, "a second tab must reveal the window's instance, not spawn its own")
        #expect(all.first?.startCount == 1, "the shared surface must not be restarted")
        #expect(all.first?.terminated == false)
        #expect(slot.floats.shownSurface === all.first)
    }

    @Test(arguments: [false, true])
    func readySwapFocusesItsReplacementWithoutRestoringTheTab(_ reduced: Bool) throws {
        let slot = Slot()
        let landings = MotionLandings()
        Motion.isReduceMotionEnabled = { reduced }
        Motion.landing = landings.hold
        defer { landings.discard() }

        slot.floats.toggle(.scratch)
        let scratch = try #require(slot.floats.shownSurface as? RecordingSurface)
        slot.floats.toggle(Self.btop)
        let tool = try #require(slot.floats.shownSurface as? RecordingSurface)
        #expect(tool.focusCount == 1)
        slot.floats.toggle(.scratch)
        #expect(slot.floats.shownSurface === scratch)
        #expect(scratch.focusCount == 2)
        #expect(slot.focusRestores == 0, "a ready swap must not revisit the responder behind the float")

        landings.land()
        #expect(slot.floats.shownSurface === scratch)
        #expect(!scratch.terminated && !tool.terminated)
        #expect(slot.focusRestores == 0, "landing a stale departure must not steal focus")

        slot.floats.close()
        #expect(slot.focusRestores == 1)
    }

    @Test func aWindowFloatSurvivesTheTabItWasOpenedIn() {
        let slot = Slot()
        slot.tab = TabID(2)
        slot.floats.toggle(Self.btop)
        slot.floats.toggle(Self.btop)

        slot.floats.shutdownScope(TabID(2), by: .agent)

        let all = slot.surfaces(running: "btop")
        #expect(all.count == 1)
        #expect(all.first?.terminated == false, "a window float outlives the tab it was opened from")
        #expect(slot.floats.isLiveInBackground("btop"))
    }

    @Test func aDismissKeepsAWindowFloatAlive_andTheReopenReusesIt() {
        let slot = Slot()
        slot.floats.toggle(Self.btop)
        let surface = slot.surfaces(running: "btop").first

        slot.floats.close()
        #expect(surface?.terminated == false, "a persistent float must survive the dismiss")

        slot.tab = TabID(2)
        slot.floats.toggle(Self.btop)
        let all = slot.surfaces(running: "btop")
        #expect(all.count == 1, "reopening after a tab switch must reuse the window's instance")
        #expect(all.first?.startCount == 1, "the shared surface must not be restarted")
    }

    @Test func aHiddenFloatsNotification_isRelayedWithNoTab() throws {
        let slot = Slot()
        slot.floats.toggle(Self.btop)
        let surface = try #require(slot.surfaces(running: "btop").first)
        slot.floats.toggle(Self.btop)
        var relayed: [(TerminalNotification, ToolFloat, TabID?)] = []
        slot.floats.onNotification = { relayed.append(($1, $2, $3)) }

        surface.delegate?.surface(
            surface, didPostNotification: TerminalNotification(title: "Claude", body: "needs input"))

        #expect(relayed.count == 1, "a hidden float's notification must not be dropped")
        #expect(relayed.first?.1.id == "btop", "the banner needs the float it came from to name it")
        #expect(relayed.first?.2 == nil, "a window float belongs to no tab, so the banner takes the active one")
    }

    @Test func aWindowFloatNeverReanchorsWhenTheFolderMoves() throws {
        let slot = Slot()
        slot.floats.toggle(Self.btop)
        let first = try #require(slot.surfaces(running: "btop").first)
        slot.floats.toggle(Self.btop)

        slot.cwd = slot.cwd.appendingPathComponent("elsewhere", isDirectory: true)
        slot.floats.toggle(Self.btop)

        #expect(!first.terminated, "a window float has no anchor to go stale")
        #expect(slot.surfaces(running: "btop").count == 1, "reopen must reuse, not respawn")
    }

    @Test func aShownFloatPaneTakesTheSlot_andHidingItKeepsItRunning() {
        let slot = Slot()
        let pane = RecordingSurface()

        slot.floats.showPane(pane, id: SurfaceIDs.mint(), tab: slot.tab, docks: true)
        #expect(slot.floats.shownSurface === pane)

        slot.floats.close()
        #expect(slot.floats.shownSurface == nil)
        #expect(!pane.terminated)
    }

    @Test func helperFlightsResolveTheirOwnHomesAgainOnHide_butNotOnRemoval() {
        let slot = Slot()
        Motion.isReduceMotionEnabled = { true }
        let first = SurfaceIDs.mint()
        let second = SurfaceIDs.mint()
        let a = RecordingSurface()
        let b = RecordingSurface()

        slot.floats.showPane(a, id: first, tab: slot.tab, docks: true)
        slot.floats.showPane(b, id: second, tab: slot.tab, docks: true)
        slot.floats.hidePane(second)

        #expect(slot.paneHomes == [first, first, second, second])
        #expect(!a.terminated && !b.terminated)

        slot.floats.showPane(a, id: first, tab: slot.tab, docks: true)
        slot.floats.removePanePresentation(first)
        slot.floats.toggle(Self.btop)
        slot.floats.close()

        #expect(slot.paneHomes == [first, first, second, second, first])
        #expect(slot.toolHomes == [Self.btop.id, Self.btop.id])
    }

    @Test func anotherFloatHidesAFloatPane_andAConfigChangeLeavesItShown() {
        let slot = Slot()
        let pane = RecordingSurface()
        slot.floats.showPane(pane, id: SurfaceIDs.mint(), tab: slot.tab, docks: true)

        slot.floats.prune(against: ToolFloatCatalog.all)
        #expect(slot.floats.shownSurface === pane, "a config change closed it")

        slot.floats.toggle(Self.btop)
        #expect(slot.floats.shownSurface !== pane)
        #expect(!pane.terminated)
    }
}
