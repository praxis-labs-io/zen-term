import ControlProtocol
import TabKit

struct PanePlace {
    typealias Found = (window: WindowController, tab: TabID, pane: PaneHandle)

    let window: WindowController
    let tab: TabID
    let pane: PaneHandle

    static func named(_ name: String, _ found: Found, unlessAddressing addressed: Found?)
        -> Result<PanePlace, ControlError>
    {
        if let addressed, addressed.pane.token != found.pane.token {
            return .failure(
                ControlError(
                    .ambiguous,
                    "\(name) names pane \(found.pane.token) and the terminal of pane \(addressed.pane.token)."))
        }
        return .success(PanePlace(window: found.window, tab: found.tab, pane: found.pane))
    }
}
