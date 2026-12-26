import AppKit
import TerminalKit

@testable import ZenTerm

// A pane's mode chrome with no pane behind it: it keeps what scroll mode and find last showed.
@MainActor
final class RecordingModeHost: NSView, TerminalModeHost {
    let header: PaneHeader? = nil
    private(set) var state: ScrollCursorView.State?
    private(set) var readout: String?
    private(set) var findField: FindField?
    private(set) var findFieldShows = 0

    func setScrollCursor(
        _ state: ScrollCursorView.State?, readout: String?, metrics: @escaping () -> TerminalCellMetrics?
    ) {
        self.state = state
        self.readout = readout
    }

    func setFindFieldShown(_ shown: Bool) -> FindField? {
        guard shown else {
            findField = nil
            return nil
        }
        findFieldShows += 1
        let field = findField ?? FindField()
        findField = field
        return field
    }
}
