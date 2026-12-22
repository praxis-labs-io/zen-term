import Foundation
import PaneKit
import TerminalKit

// A live pane between two tabs: what it shows, and what the tab it left knew of it. Nothing in it is ended or
// started on the way, so its token, its surface id and its record arrive as they left.
struct PaneInTransit {
    let content: PaneContent
    let token: Int
    var surfaceID: SurfaceID?
    var cwd: URL?
    var record = PaneRecord()
    var launch: TerminalSurfaceConfig?
}
