import PageKit
import TerminalKit

/// What a leaf shows: a terminal surface or a web page.
@MainActor
public enum PaneContent {
    case terminal(TerminalSurface)
    case page(PageSurface)

    /// What a leaf opens as before its content exists: a shell, or a page that loads `address`.
    public enum Opening: Equatable, Sendable {
        case shell
        case page(address: String, agentID: String? = nil)
    }

    public var terminal: TerminalSurface? {
        guard case .terminal(let surface) = self else { return nil }
        return surface
    }

    public var page: PageSurface? {
        guard case .page(let page) = self else { return nil }
        return page
    }

    /// Ends the content: a terminal closed by `closer`, or a page.
    public func end(by closer: TerminalCloser) {
        switch self {
        case .terminal(let surface): surface.terminate(by: closer)
        case .page(let page): page.end()
        }
    }
}
