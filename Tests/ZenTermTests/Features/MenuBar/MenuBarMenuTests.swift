import AppKit
import Foundation
import LayoutKit
import ServerKit
import TerminalKit
import Testing
import WorktreeKit
import ZenTermTestSupport

@testable import ZenTerm

@Suite(.leakChecked)
@MainActor
struct MenuBarMenuTests {
    private let zenTerm = UUID()
    private let craftwork = UUID()

    @Test func theMenuListsAgentsByGroupThenWorkspacesThenTheAppItems() {
        let menu = MenuBarMenu(choose: { _ in }, refresh: {})
        menu.show(running(reports: [report("t1", .blocked(nil)), report("t2", .working)]))

        #expect(
            menu.menu.items.map(\.title) == [
                "Waiting", "claude", "Working", "claude", "", "Workspaces", "", "Open ZenTerm", "Settings…", "",
                "Quit ZenTerm", "Quit and End Programs",
            ])
        #expect(menu.menu.items[0].isSectionHeader)
        #expect(menu.menu.items[5].submenu?.items.map(\.title) == ["Zen Term", "Craftwork"])
        #expect(menu.menu.items[5].submenu?.items.map { $0.badge?.stringValue } == ["2 tabs", "1 tab"])
        #expect(menu.menu.items.allSatisfy { $0.keyEquivalent.isEmpty })
        #expect(quit(in: menu)?.action == #selector(AppDelegate.quitZenTerm(_:)))
        #expect(menu.menu.items[1].subtitle == "Zen Term · Waiting for your approval.")
        #expect(quit(in: menu)?.subtitle == MenuBarMenu.quitSubtitle)
    }

    @Test func withNoAgentTheMenuStartsAtWorkspaces() {
        let menu = MenuBarMenu(choose: { _ in }, refresh: {})
        menu.show(running(reports: []))

        #expect(menu.menu.items.first?.title == "Workspaces")
    }

    @Test func withNothingRunningOneDisabledRowSaysSoAndQuitLosesItsSubtitle() {
        let menu = MenuBarMenu(choose: { _ in }, refresh: {})
        menu.show(.nothingRunning)

        #expect(
            menu.menu.items.map(\.title) == [
                "No programs running", "", "Open ZenTerm", "Settings…", "", "Quit ZenTerm",
                "Quit and End Programs",
            ])
        #expect(menu.menu.items[0].isEnabled == false)
        #expect(quit(in: menu)?.subtitle == nil)
    }

    @Test func anAgentOnlyOnAnotherMachine_isListed_andQuitClaimsNothingRunsHere() {
        let menu = MenuBarMenu(choose: { _ in }, refresh: {})
        menu.show(
            MenuBarContents(
                layout: [workspace(craftwork, named: "Craftwork")],
                live: [terminal("air/t4", in: craftwork, tab: "b", pane: 9)],
                reports: [report("air/t4", .blocked(.question))]))

        #expect(
            menu.menu.items.map(\.title) == [
                "Waiting", "claude", "", "Open ZenTerm", "Settings…", "", "Quit ZenTerm", "Quit and End Programs",
            ])
        #expect(quit(in: menu)?.subtitle == nil)
        #expect(menu.menu.items[1].isEnabled == false, "no pane or saved layout holds air/t4, so the row only informs")
    }

    @Test func aRemoteAgentRow_whoseTerminalTheLayoutHolds_landsOnItsPane() throws {
        _ = NSApplication.shared
        var chosen: [MenuBarTarget] = []
        let menu = MenuBarMenu(choose: { chosen.append($0) }, refresh: {})
        var craftworkOnAir = workspace(craftwork, named: "Craftwork")
        craftworkOnAir.tabs = [
            LayoutDocument.Tab(
                key: UUID(), name: nil, panes: .leaf(LayoutDocument.Terminal(cwd: "/home", terminal: "air/t4")),
                drawers: LayoutDocument.Drawers(), floats: [], recipe: nil)
        ]
        menu.show(
            MenuBarContents(
                layout: [craftworkOnAir], live: [terminal("air/t4", in: craftwork, tab: "b", pane: 9)],
                reports: [report("air/t4", .blocked(.question))]))

        let row = try #require(menu.menu.items.first { $0.title == "claude" })
        #expect(row.isEnabled)
        menu.menu.performActionForItem(at: menu.menu.index(of: row))
        #expect(chosen == [.agent(address: "air/t4")])
    }

    @Test func beforeTheFirstReadTheMenuClaimsNothing() {
        let menu = MenuBarMenu(choose: { _ in }, refresh: {})

        #expect(
            menu.menu.items.map(\.title) == ["Open ZenTerm", "Settings…", "", "Quit ZenTerm", "Quit and End Programs"])
    }

    @Test func choosingEachRowReachesItsTarget() throws {
        _ = NSApplication.shared
        var chosen: [MenuBarTarget] = []
        let menu = MenuBarMenu(choose: { chosen.append($0) }, refresh: {})
        menu.show(running(reports: [report("t2", .working)]))
        let items = menu.menu.items
        let workspaces = try #require(items.first { $0.title == "Workspaces" }?.submenu)

        menu.menu.performActionForItem(at: 1)
        workspaces.performActionForItem(at: 1)
        try menu.menu.performActionForItem(at: #require(items.firstIndex { $0.title == "Open ZenTerm" }))
        try menu.menu.performActionForItem(at: #require(items.firstIndex { $0.title == "Settings…" }))

        #expect(chosen == [.agent(address: "t2"), .workspace(pane: 4), .layout, .settings])
    }

    @Test func openingTheMenuRechecksWhetherSettingsHasATarget() throws {
        var available = true
        let menu = MenuBarMenu(choose: { _ in }, refresh: {}, canOpenSettings: { available })
        for target in [false, true] {
            available = target
            menu.menuWillOpen(menu.menu)
            let settings = try #require(menu.menu.items.first { $0.title == "Settings…" })
            #expect(settings.isEnabled == target)
            menu.menuDidClose(menu.menu)
        }
    }

    @Test func openingTheMenuAsksForAFreshRead() {
        var refreshed = 0
        let menu = MenuBarMenu(choose: { _ in }, refresh: { refreshed += 1 })

        menu.menuWillOpen(menu.menu)

        #expect(refreshed == 1)
    }

    @Test func whileOpenAnAgentRowUpdatesWhereItStandsAndAnEndedOneDisables() async {
        let menu = MenuBarMenu(choose: { _ in }, refresh: {})
        menu.show(running(reports: [report("t1", .working, at: 1), report("t2", .working, at: 2)]))
        menu.menuWillOpen(menu.menu)

        menu.show(running(reports: [report("t2", .blocked(.question), at: 3)]))

        #expect(menu.menu.items.map(\.title).prefix(3) == ["Working", "claude", "claude"])
        #expect(menu.menu.items[1].isEnabled == false)
        #expect(menu.menu.items[2].isEnabled)
        #expect(menu.menu.items[2].subtitle == "Zen Term · Waiting for your answer.")

        let chosen = menu.menu.items[2]
        menu.menuDidClose(menu.menu)

        #expect(menu.menu.items[2] === chosen, "the chosen row left the menu before AppKit sent its action")
        await waitUntil("the closed menu rebuilds") { menu.menu.items.first?.title == "Waiting" }
    }

    @Test func whileOpenQuitDropsItsSubtitleOnceNothingRuns() {
        let menu = MenuBarMenu(choose: { _ in }, refresh: {})
        menu.show(running(reports: [report("t1", .working)]))
        menu.menuWillOpen(menu.menu)

        menu.show(.nothingRunning)

        #expect(quit(in: menu)?.subtitle == nil)
    }

    private func running(reports: [MenuBarContents.Report]) -> MenuBarContents {
        MenuBarContents(
            layout: [workspace(zenTerm, named: "Zen Term"), workspace(craftwork, named: "Craftwork")],
            live: [
                terminal("t1", in: zenTerm, tab: "a", pane: 1), terminal("t2", in: zenTerm, tab: "b", pane: 2),
                terminal("t3", in: craftwork, tab: "x", pane: 4),
            ],
            reports: reports)
    }

    private func quit(in menu: MenuBarMenu) -> NSMenuItem? {
        menu.menu.item(withTitle: "Quit ZenTerm")
    }

    private func workspace(_ key: UUID, named name: String) -> LayoutDocument.Workspace {
        LayoutDocument.Workspace(
            key: key, folder: "/tmp", configured: true, name: name, pinnedName: nil, worktree: nil,
            tabs: [])
    }

    private func terminal(_ address: String, in workspace: UUID, tab: String, pane: Int) -> LiveTerminal {
        LiveTerminal(
            address: address, cwd: "/tmp",
            labels: [ServerLabel.workspace: workspace.uuidString, ServerLabel.tab: tab, ServerLabel.pane: "\(pane)"])
    }

    private func report(_ address: String, _ state: TerminalProgramStatus.State, at second: TimeInterval = 1)
        -> MenuBarContents.Report
    {
        let status = TerminalProgramStatus(state: state, app: "claude")
        let group = MenuBarContents.Group(TerminalStatusRecord(status: status, turn: 0), turnSeen: nil)
        return MenuBarContents.Report(
            address: address, status: status, group: group ?? .working, since: Date(timeIntervalSince1970: second))
    }
}
