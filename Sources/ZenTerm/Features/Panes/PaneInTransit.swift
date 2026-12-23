import Foundation
import PaneKit
import TerminalKit

// A live pane between two tabs, with what the tab it left knew of it.
struct PaneInTransit {
    let content: PaneContent
    let token: Int
    var surfaceID: SurfaceID?
    var cwd: URL?
    var record = PaneRecord()
    var launch: TerminalSurfaceConfig?
    var wasFloat = false

    // What another Mac's Dock, or its move to a float, did to the pane this Mac now moves the same way.
    func moved(toFloat isFloat: Bool) -> PaneInTransit {
        var pane = self
        if isFloat != wasFloat { pane.record.outlivesParent = !isFloat }
        return pane
    }
}
