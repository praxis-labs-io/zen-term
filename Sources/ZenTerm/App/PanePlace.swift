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
            let message = PaneAmbiguity.message(
                name, named: "\(found.pane.token)", addressed: "\(addressed.pane.token)")
            return .failure(ControlError(.ambiguous, message))
        }
        return .success(PanePlace(window: found.window, tab: found.tab, pane: found.pane))
    }
}
