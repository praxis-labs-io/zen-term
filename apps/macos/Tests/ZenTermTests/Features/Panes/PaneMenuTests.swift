import AppKit
import PageKit
import TerminalKit
import Testing
import ZenTermTestSupport

@testable import ZenTerm

@Suite(.leakChecked)
@MainActor
struct PaneMenuTests {
    private func titles(_ groups: [[RowMenu.Item]]) -> [[String]] {
        groups.map { $0.map(\.title) }.filter { !$0.isEmpty }
    }

    private func header(_ controls: [PaneHeader.Control], onControl: @escaping (PaneHeader.Control) -> Void = { _ in })
        -> PaneHeader
    {
        PaneHeader(
            content: PaneHeader.Content(process: .shell, name: "zsh", path: nil), controls: controls,
            onControl: onControl)
    }

    @Test func aTiledPanesMenu() {
        let pane = header([.moveToFloat, .splitHorizontal, .splitVertical, .focusMode, .close])
        let lead = [PaneMenu.copyPath(of: nil, openedIn: URL(fileURLWithPath: "/work"))]
        #expect(
            titles(PaneMenu.groups(of: pane, lead: lead, movePane: {})) == [
                ["Copy Path"], ["Split Vertically", "Split Horizontally", "Focus Mode"], ["Move Pane To…"],
                ["Close Pane"],
            ])
    }

    @Test(arguments: [PaneHeader.Control.hideBottomDrawer, .hideRightDrawer])
    func aDrawersMenuHasNoSplitAndHidesTheDrawerAboveClose(hide: PaneHeader.Control) {
        let drawer = header([hide, .focusMode, .close])
        #expect(
            titles(PaneMenu.groups(of: drawer, lead: [PaneMenu.copyPath(of: nil)], movePane: {})) == [
                ["Focus Mode", "Move Pane To…"], ["Hide Drawer", "Close Pane"],
            ])
    }

    @Test func copyPathIsLeftOutBehindSSH() {
        func offered(_ foreground: ForegroundProgram?) -> [String] {
            let surface = RecordingSurface()
            surface.currentDirectory = URL(fileURLWithPath: "/work")
            surface.foreground = foreground
            return PaneMenu.copyPath(of: surface, openedIn: URL(fileURLWithPath: "/opened")).map(\.title)
        }
        #expect(offered(.job("/usr/bin/ssh", "devbox")) == [])
        #expect(offered(.job("nvim", "main.rs")) == ["Copy Path"])
        #expect(offered(.shell) == ["Copy Path"])
        #expect(offered(nil) == ["Copy Path"])
    }

    @Test func aPagesMenuLeadsWithWhatThePageOffers_andLeavesItsFileExtrasOut() {
        var performed: [PageAction] = []
        let lead = PaneMenu.page(
            offering: [.back, .reload, .copyAddress, .showInFinder, .openInDefaultApp, .copyPath]
        ) { performed.append($0) }
        let page = header([.back, .reload, .splitVertical, .focusMode, .close])
        #expect(
            titles(PaneMenu.groups(of: page, lead: lead, movePane: {})) == [
                ["Back", "Reload"], ["Copy Page Address", "Show in Finder"], ["Split Vertically", "Focus Mode"],
                ["Move Pane To…"], ["Close Pane"],
            ])
        for item in lead.joined() { item.run() }
        #expect(performed == [.back, .reload, .copyAddress, .showInFinder])
    }

    @Test func aFloatsMenuFollowsItsHeadersButtons() {
        func menu(_ controls: [PaneHeader.Control], lead: [[RowMenu.Item]] = []) -> [[String]] {
            titles(PaneMenu.floatGroups(of: header(controls), lead: lead))
        }
        #expect(menu(ToolFloat.paneHeaderControls(docks: true)) == [["Dock Float"], ["Minimize", "Close"]])
        #expect(menu(ToolFloat.paneHeaderControls(docks: false)) == [["Minimize", "Close"]])
        #expect(
            menu(ToolFloat.scratch.headerControls) == [["Move Pane to Tab Layout"], ["Hide Scratch", "Close"]])
        let page = PaneMenu.page(offering: [.reload, .copyAddress]) { _ in }
        #expect(menu([.back, .reload, .end], lead: page) == [["Reload"], ["Copy Page Address"], ["Close"]])
    }

    @Test func minimizeShowsTheShortcutThatHidesAFloat() {
        let items = PaneMenu.items([.minimize, .end], of: header(ToolFloat.toolHeaderControls))
        #expect(items.map(\.shortcut) == [.command(.command(.closePane)), nil])
    }

    @Test func anItemPressesTheHeadersControl() {
        var pressed: [PaneHeader.Control] = []
        let pane = header([.splitVertical, .focusMode, .close]) { pressed.append($0) }
        for item in PaneMenu.groups(of: pane, lead: [], movePane: {}).joined() { item.run() }
        #expect(pressed == [.splitVertical, .focusMode, .close])
    }
}
