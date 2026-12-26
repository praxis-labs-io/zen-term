import AppKit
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
        let lead = [PaneMenu.copyPath(URL(fileURLWithPath: "/work"))]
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
            titles(PaneMenu.groups(of: drawer, lead: [PaneMenu.copyPath(nil)], movePane: {})) == [
                ["Focus Mode", "Move Pane To…"], ["Hide Drawer", "Close Pane"],
            ])
    }

    @Test func anItemPressesTheHeadersControl() {
        var pressed: [PaneHeader.Control] = []
        let pane = header([.splitVertical, .focusMode, .close]) { pressed.append($0) }
        for item in PaneMenu.groups(of: pane, lead: [], movePane: {}).joined() { item.run() }
        #expect(pressed == [.splitVertical, .focusMode, .close])
    }
}
