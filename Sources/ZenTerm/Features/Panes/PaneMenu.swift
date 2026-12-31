import AppKit
import PageKit
import TerminalKit
import ZenTermCore

// The right-click menu of a pane's header, and the items the terminal's own menu shares with it. An item runs the
// header's control, so it shows only while its button would and acts on that header's pane.
@MainActor
enum PaneMenu {
    static let arranging: [PaneHeader.Control] = [.splitVertical, .splitHorizontal, .focusMode]
    static let closing: [PaneHeader.Control] = [.close, .end]
    private static let hidingDrawer: [PaneHeader.Control] = [.hideBottomDrawer, .hideRightDrawer]

    @discardableResult
    static func attach(to header: PaneHeader, _ groups: @escaping (PaneHeader) -> [[RowMenu.Item]]) -> RowMenu {
        let menu = RowMenu()
        header.onSecondaryClick = { [weak header] point in
            guard let header else { return }
            menu.open(groups(header), from: header, placement: .atPointer(point))
        }
        return menu
    }

    static func items(_ controls: [PaneHeader.Control], of header: PaneHeader) -> [RowMenu.Item] {
        controls.filter(header.offers).map { control in
            RowMenu.Item(title: control.label, shortcut: control.chord.map { .command($0) }) { [weak header] in
                header?.press(control)
            }
        }
    }

    static func groups(
        of header: PaneHeader, lead: [[RowMenu.Item]], movePane: @escaping () -> Void
    ) -> [[RowMenu.Item]] {
        let move = RowMenu.Item(
            title: CommandCatalog.title(for: .command(.movePaneTo)), shortcut: .command(.command(.movePaneTo)),
            run: movePane)
        let hide = items(hidingDrawer, of: header)
        let arrange = items(arranging, of: header)
        let panes = hide.isEmpty ? [arrange, [move]] : [arrange + [move]]
        return lead + panes + [hide + items(closing, of: header)]
    }

    static func floatGroups(of header: PaneHeader, lead: [[RowMenu.Item]]) -> [[RowMenu.Item]] {
        lead + [items([.dock, .moveToLayout], of: header), items([.minimize, .hideScratch] + closing, of: header)]
    }

    static func page(
        offering offered: [PageAction], perform: @escaping (PageAction) -> Void
    ) -> [[RowMenu.Item]] {
        let groups: [[PageAction]] = [[.back, .forward, .reload], [.copyAddress, .openInBrowser, .showInFinder]]
        return groups.map { group in
            group.filter(offered.contains).map { action in
                RowMenu.Item(title: action.title, shortcut: nil) { perform(action) }
            }
        }
    }

    static func page(of page: PageSurface?) -> [[RowMenu.Item]] {
        Self.page(offering: page?.actions ?? []) { [weak page] in page?.perform($0) }
    }

    // A pane keeps its last local folder behind `ssh`, which is not the folder its header shows.
    static func copyPath(of surface: TerminalSurface?, openedIn opened: URL? = nil) -> [RowMenu.Item] {
        if let foreground = surface?.foreground, isSsh(foreground: ForegroundFacts(foreground)) { return [] }
        guard let folder = surface?.currentDirectory ?? opened else { return [] }
        return [RowMenu.Item(title: "Copy Path", shortcut: nil) { copy(folder.path) }]
    }

    static func copy(_ text: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }
}
