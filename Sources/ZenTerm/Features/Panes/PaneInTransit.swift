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
}
