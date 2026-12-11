import ControlProtocol
import ServerKit

// The app ends a closed pane's terminal with no caller, so zen ends the caller's own helper first, once the app's dry
// run says it would close: its exit is then no news, even to a wait already running.
struct AppClose {
    let target: ControlAddress.Pane?
    let helper: (address: String, token: Int?)?

    static func plan(_ pane: ControlAddress.Pane?, in layout: ServerLayout?, shownIn view: ViewResult?) -> AppClose {
        let helper = layout?.callersHelper(pane, shownIn: view)
        return AppClose(target: pane, helper: helper.map { ($0, view?.pane(address: $0)?.token) })
    }

    // The close after the kill names the helper by the app's token, which a pane of the same name cannot take.
    func run(
        close: (_ pane: ControlAddress.Pane?, _ dryRun: Bool) throws -> Void,
        kill: (_ address: String) async throws -> Void, shows: (_ address: String) throws -> Bool
    ) async throws {
        guard let helper else { return try close(target, false) }
        let pane = helper.token.map(ControlAddress.Pane.token) ?? .name(helper.address)
        try close(pane, true)
        let killed = (try? await kill(helper.address)) != nil
        do {
            try close(pane, false)
        } catch {
            guard killed, (try? shows(helper.address)) == false else { throw error }
        }
    }
}
