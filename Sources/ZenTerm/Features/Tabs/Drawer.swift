import AppKit
import LayoutKit
import PageKit
import PaneKit
import TerminalKit

// What one drawer edge of a tab holds: a shell or a page, with the panel it shows in and its token.
struct Drawer {
    let content: PaneContent
    let panel: PanelHostView
    let token: Int
    // Nil for a page, which attention and the server know nothing of.
    var surfaceID: SurfaceID?
    // The folder a page's typed file address reads against. A shell reports its own.
    var pageFolder: URL?
    var record = PaneRecord()
    var launch: TerminalSurfaceConfig?

    var surface: TerminalSurface? { content.terminal }
    var page: PageSurface? { content.page }
    var isBusy: Bool { surface?.isBusy == true }

    func focus() {
        switch content {
        case .terminal(let surface): surface.focus()
        case .page(let page): page.focus()
        }
    }

    func handle(at edge: DrawerEdge) -> PaneHandle {
        PaneHandle(
            token: token, content: content, location: .drawer(edge), surfaceID: surfaceID,
            cwd: surface?.currentDirectory, record: record)
    }

    func layout(address: (TerminalSurface) -> String?) -> LayoutDocument.Terminal {
        switch content {
        case .terminal(let surface):
            LayoutDocument.Terminal(cwd: surface.currentDirectory?.path, terminal: address(surface), record: record)
        case .page(let page):
            LayoutDocument.Terminal(cwd: pageFolder?.path, record: record, page: page.stored(token: token))
        }
    }
}
