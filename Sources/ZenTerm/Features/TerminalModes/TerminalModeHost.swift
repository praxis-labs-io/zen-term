import AppKit
import TerminalKit

protocol TerminalModeHost: NSView {
    var header: PaneHeader? { get }
    func setScrollCursor(
        _ state: ScrollCursorView.State?, readout: String?, metrics: @escaping () -> TerminalCellMetrics?)
    @discardableResult func setFindFieldShown(_ shown: Bool) -> FindField?
}
