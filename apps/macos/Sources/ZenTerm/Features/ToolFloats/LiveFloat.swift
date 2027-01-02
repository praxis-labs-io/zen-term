import AppKit
import LayoutKit
import PageKit
import PaneKit
import TabKit
import TerminalKit

// A float that outlives being hidden, with what makes Scratch's a pane.
struct LiveFloat {
    struct Pane {
        let token: Int
        // No later restore replaces it.
        var keepsOnRestore = false
        // The folder a page's typed file address reads against. A shell reports its own.
        var pageFolder: URL?
        var record = PaneRecord()
        var launch: TerminalSurfaceConfig?
    }

    let content: PaneContent
    let spec: ToolFloat
    let tab: TabID?
    let machine: ShellMachine
    var anchor: URL?
    var pane: Pane?

    var surface: TerminalSurface? { content.terminal }

    func layout(address: (TerminalSurface) -> String?) -> LayoutDocument.Terminal? {
        guard let pane else { return nil }
        switch content {
        case .terminal(let surface):
            return LayoutDocument.Terminal(
                cwd: surface.currentDirectory?.path, terminal: address(surface), record: pane.record)
        case .page(let page):
            return LayoutDocument.Terminal(
                cwd: pane.pageFolder?.path, record: pane.record, page: page.stored(token: pane.token))
        }
    }
}

extension PaneContent {
    var view: NSView {
        switch self {
        case .terminal(let surface): surface.view
        case .page(let page): page.view
        }
    }

    func focus() {
        switch self {
        case .terminal(let surface): surface.focus()
        case .page(let page): page.focus()
        }
    }
}
