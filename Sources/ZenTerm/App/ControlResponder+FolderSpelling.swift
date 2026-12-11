import ControlProtocol
import Foundation
import WorktreeKit

extension ControlResponder {
    func respellingWorkspaceFolder(of request: ControlRequest, then body: @escaping (ControlRequest) -> Void) {
        guard let address = request.args.workspace, case .folder(let path) = ControlAddress.Workspace(address) else {
            return body(request)
        }
        let open = windows().flatMap { $0.runningWorkspaces().filter { $0.machine == nil }.map(\.folder) }
        if FolderSpelling.spellsExactly(path, oneOf: open) { return body(request) }
        loadWorkspaces { entries in
            respell(address, among: [open, entries.map(\.path)]) { spelled in
                var args = request.args
                args.workspace = spelled
                body(ControlRequest(id: request.id, cmd: request.cmd, args: args, caller: request.caller, v: request.v))
            }
        }
    }

    func respell(_ address: String, among tiers: [[URL]], then body: @escaping (String) -> Void) {
        guard case .folder(let path) = ControlAddress.Workspace(address),
            !FolderSpelling.spellsExactly(path, oneOf: tiers.first ?? [])
        else { return body(address) }
        DispatchQueue.global(qos: .userInitiated).async {
            let spelled = FolderSpelling.spelling(of: path, among: tiers)
            DispatchQueue.main.async { body(spelled) }
        }
    }
}
