import AppKit
import TabKit
import Testing
import ZenTermTestSupport

@testable import ZenTerm

@Suite(.leakChecked)
@MainActor
struct TabBarRenderTests {
    private func mounted(directory: @escaping (TabID) -> URL? = { _ in nil }) -> TabBarView {
        let tabBar = TabBarView(onSelect: { _ in }, onClose: { _ in }, onRename: { _ in }, directory: directory)
        tabBar.translatesAutoresizingMaskIntoConstraints = true
        tabBar.frame = NSRect(x: 0, y: 0, width: 400, height: 30)
        return tabBar
    }

    private func item(_ id: Int, _ title: String, index: Int, active: Bool = false) -> TabBarItem {
        TabBarItem(id: TabID(id), index: index, title: title, isActive: active, indicator: nil)
    }

    @Test func aTabRunningAProgram_leadsWithItsChip() throws {
        let tabBar = mounted()
        var nvim = item(1, "zen-term", index: 1, active: true)
        nvim.process = ProcessIcon.forProgram("nvim")
        let plain = item(2, "notes", index: 2)

        tabBar.render([nvim, plain])
        tabBar.layoutSubtreeIfNeeded()

        let chips = tabBar.chipsForTesting
        let badge = try #require(chips[0].processBadgeForTesting, "a tab running nvim shows a chip")
        #expect(badge.process.name == "Neovim")
        #expect(chips[1].processBadgeForTesting == nil, "a tab with no process shows no chip")
    }

    @Test func aKeptChip_swapsToTheNewProgramsMark() throws {
        let tabBar = mounted()
        var tab = item(1, "zen-term", index: 1, active: true)
        tab.process = .shell
        tabBar.render([tab])

        tab.process = ProcessIcon.forProgram("lazygit")
        tabBar.render([tab])

        #expect(try #require(tabBar.chipsForTesting.first?.processBadgeForTesting).process.name == "Git")
    }

    @Test func render_keepsEachTabsChipAcrossARerender() {
        let tabBar = mounted()
        tabBar.render([item(1, "one", index: 1, active: true), item(2, "two", index: 2)])
        let before = tabBar.chipsForTesting

        tabBar.render([item(1, "renamed", index: 1, active: true), item(2, "two", index: 2)])

        let after = tabBar.chipsForTesting
        #expect(after.count == 2)
        #expect(before[0] === after[0], "the chip for tab 1 is the same view")
        #expect(before[1] === after[1], "and so is tab 2's")
        #expect(tabBar.chipLabelsForTesting.first?.string == "renamed", "the kept chip shows the new title")
    }

    @Test func render_dropsTheChipOfAClosedTab() {
        let tabBar = mounted()
        tabBar.render([item(1, "one", index: 1, active: true), item(2, "two", index: 2)])
        let closing = tabBar.chipsForTesting[1]

        tabBar.render([item(1, "one", index: 1, active: true)])

        #expect(tabBar.chipsForTesting.count == 1)
        #expect(closing.superview == nil, "the closed tab's chip leaves the bar")
    }

    @Test func render_renumbersAKeptChipsShortcut() {
        let tabBar = mounted()
        tabBar.render([item(1, "one", index: 1, active: true), item(2, "two", index: 2)])
        #expect(tabBar.chipTooltipsForTesting[1].shortcut == CommandCatalog.spec(for: .selectTab(2)).shortcut)

        tabBar.render([item(2, "two", index: 1, active: true)])

        #expect(
            tabBar.chipTooltipsForTesting[0].shortcut == CommandCatalog.spec(for: .selectTab(1)).shortcut,
            "the kept chip's tooltip names its new number")
    }

    @Test func reapplyTheme_beforeAnyRender_doesNotCrash() {
        let tabBar = TabBarView(onSelect: { _ in }, onClose: { _ in }, onRename: { _ in })
        tabBar.reapplyThemeTree()
        #expect(tabBar.chipsForTesting.isEmpty)
    }

    @Test func chipLabel_isTheTitleAlone() {
        let tabBar = mounted()
        tabBar.render([item(1, "one", index: 1, active: true), item(10, "ten", index: 10)])

        #expect(tabBar.chipLabelsForTesting.map(\.string) == ["one", "ten"], "no number, no command glyph")
    }

    @Test func chipTooltip_namesThatTabsDirectoryWithCommandShortcut() {
        let home = HomeFolder.path
        let dirs = [TabID(1): URL(fileURLWithPath: home + "/Dev/one"), TabID(10): URL(fileURLWithPath: "/tmp/ten")]
        let tabBar = mounted(directory: { dirs[$0] })
        tabBar.render([item(1, "one", index: 1, active: true), item(10, "ten", index: 10)])

        let tooltips = tabBar.chipTooltipsForTesting
        #expect(tooltips.count == 2)
        #expect(tooltips[0].label == "~/Dev/one")
        #expect(tooltips[0].shortcut == CommandCatalog.spec(for: .selectTab(1)).shortcut)
        #expect(tooltips[1].label == "/tmp/ten")
        #expect(tooltips[1].shortcut == nil)
    }

    private final class Ran {
        var actions: [String] = []
    }

    private func withMenu(_ ran: Ran = Ran(), canMove: Bool = true) -> TabBarView {
        let bar = TabBarView(
            onSelect: { ran.actions.append("select \($0.raw)") }, onClose: { _ in }, onRename: { _ in })
        bar.tabMenu = TabMenu(
            onRename: { ran.actions.append("rename \($0.raw)") }, onMoveTo: { ran.actions.append("move \($0.raw)") },
            onClose: { ran.actions.append("close \($0.raw)") },
            onCloseOthers: { ran.actions.append("close others \($0.raw)") }, canMove: { _ in canMove })
        return bar
    }

    private func titles(_ groups: [[RowMenu.Item]]) -> [[String]] { groups.map { $0.map(\.title) } }

    @Test func everyMenuItem_actsOnTheClickedTab_whileAnotherIsActive() {
        let ran = Ran()
        let bar = withMenu(ran)
        bar.render([item(1, "active", index: 1, active: true), item(2, "clicked", index: 2)])

        let groups = bar.menuItems(for: TabID(2))
        #expect(titles(groups) == [["Rename Tab", "Move Tab To…"], ["Close Tab", "Close Other Tabs"]])
        for item in groups.flatMap({ $0 }) { item.run() }

        #expect(ran.actions == ["rename 2", "move 2", "close 2", "close others 2"])
    }

    @Test func theMenu_leavesOutAMoveWithNowhereToGo_andClosingOthersOnAnOnlyTab() {
        let bar = withMenu(canMove: false)
        bar.render([item(1, "only", index: 1, active: true)])

        #expect(titles(bar.menuItems(for: TabID(1))) == [["Rename Tab"], ["Close Tab"]])
    }

    @Test func onlyTheActiveTabsMenu_namesShortcuts() {
        let bar = withMenu()
        bar.render([item(1, "active", index: 1, active: true), item(2, "other", index: 2)])

        #expect(
            bar.menuItems(for: TabID(1)).flatMap { $0.map(\.shortcut) }
                == [.command(.command(.renameTab)), .command(.command(.moveTabTo)), .command(.command(.closeTab)), nil])
        #expect(bar.menuItems(for: TabID(2)).flatMap { $0 }.allSatisfy { $0.shortcut == nil })
    }

    @Test func onlyTheMiddleButtonCloses() {
        #expect(TerminalTabChip.closesOn(mouseButton: 2))
        #expect(!TerminalTabChip.closesOn(mouseButton: 0))
        #expect(!TerminalTabChip.closesOn(mouseButton: 1))
        #expect(!TerminalTabChip.closesOn(mouseButton: 3))
    }
}
