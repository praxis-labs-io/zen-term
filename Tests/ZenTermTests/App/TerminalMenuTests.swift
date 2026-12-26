import AppKit
import Testing
import ZenTermTestSupport

@testable import ZenTerm

@Suite(.leakChecked)
@MainActor
struct TerminalMenuTests {
    private final class Pressed {
        var controls: [PaneHeader.Control] = []
        var actions: [TerminalMenu.Action] = []
    }

    private let pressed = Pressed()

    private func header(_ controls: [PaneHeader.Control]) -> PaneHeader {
        PaneHeader(
            content: PaneHeader.Content(process: .shell, name: "zsh", path: nil), controls: controls,
            onControl: { [pressed] in pressed.controls.append($0) })
    }

    private func menu(_ content: TerminalMenu.Content, _ header: PaneHeader?) -> [[RowMenu.Item]] {
        TerminalMenu.groups(content, header: header) { [pressed] in pressed.actions.append($0) }
    }

    private func titles(_ groups: [[RowMenu.Item]]) -> [[String]] {
        groups.map { $0.map(\.title) }.filter { !$0.isEmpty }
    }

    private let tree: [PaneHeader.Control] = [.moveToFloat, .splitHorizontal, .splitVertical, .focusMode, .close]

    @Test func everythingShowsOnASelectedWebLinkInAPane() {
        let groups = menu(.init(opensPage: true, hasLink: true, hasSelection: true, canPaste: true), header(tree))
        #expect(
            titles(groups) == [
                ["Open Link", "Open Link in New Tab", "Open Link in New Pane Right", "Copy Link"],
                ["Copy", "Paste", "Find Selection"],
                ["Split Vertically", "Split Horizontally", "Focus Mode"],
                ["Clear Screen"],
                ["Close Pane"],
            ])
    }

    @Test func aPlainSpotOffersNothingAboutALinkOrASelection() {
        #expect(
            titles(menu(.init(showsAlternateScreen: true), header(tree))) == [
                ["Split Vertically", "Split Horizontally", "Focus Mode"], ["Close Pane"],
            ])
    }

    @Test func aFileLinkShowsInFinderAndOpensNoPage() {
        let groups = menu(.init(hasLink: true, namesFile: true), header(tree))
        #expect(titles(groups).first == ["Open Link", "Copy Link", "Show in Finder"])
    }

    @Test(arguments: [
        ("/w/a.swift:12:5", ["/w/a.swift:12:5", "/w/a.swift"]), ("/w/a.swift:12", ["/w/a.swift:12", "/w/a.swift"]),
        ("/w/a.swift", ["/w/a.swift"]), ("/w/a:b.md", ["/w/a:b.md"]),
    ])
    func aPathWithALineNumberAlsoNamesTheFileWithoutIt(path: String, names: [String]) {
        #expect(TerminalMenu.files(namedBy: URL(fileURLWithPath: path)).map(\.path) == names)
    }

    @Test func aPaneWithNoRoomOffersNoSplitAndNoPageBesideIt() {
        let narrow = header(tree)
        narrow.setEnabled(false, .splitVertical)
        let groups = menu(.init(opensPage: true, hasLink: true), narrow)
        #expect(titles(groups)[0] == ["Open Link", "Open Link in New Tab", "Copy Link"])
        #expect(titles(groups)[1] == ["Split Horizontally", "Focus Mode"])
    }

    @Test func aFloatOffersOnlyItsOwnClose() {
        let groups = menu(.init(), header([.minimize, .end]))
        #expect(titles(groups) == [["Clear Screen"], ["Close"]])
    }

    @Test func choosingAnItemRunsItsOwnAction() {
        let pane = header(tree)
        let groups = menu(
            .init(opensPage: true, hasLink: true, namesFile: true, hasSelection: true, canPaste: true), pane)
        for item in groups.joined() { item.run() }
        #expect(
            pressed.actions == [
                .openLink, .openLinkInNewTab, .openLinkInNewPaneRight, .copyLink, .showInFinder, .copy, .paste,
                .findSelection, .clearScreen,
            ])
        #expect(pressed.controls == [.splitVertical, .splitHorizontal, .focusMode, .close])
    }
}
