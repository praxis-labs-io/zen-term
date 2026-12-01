import ControlProtocol
import Foundation

extension ControlResponder {
    func respellingWorkspaceFolder(of request: ControlRequest, then body: @escaping (ControlRequest) -> Void) {
        guard let address = request.args.workspace, case .folder(let path) = ControlAddress.Workspace(address) else {
            return body(request)
        }
        let open = windows().flatMap { $0.runningWorkspaces().map(\.folder) }
        if Self.spellsExactly(path, oneOf: open) { return body(request) }
        loadWorkspaces { entries in
            respell(address, among: open + entries.map(\.path)) { spelled in
                var args = request.args
                args.workspace = spelled
                body(ControlRequest(id: request.id, cmd: request.cmd, args: args, caller: request.caller, v: request.v))
            }
        }
    }

    // An exact spelling wins, so a symlink twin of the folder in the workspaces file never makes it ambiguous.
    func respell(_ address: String, among known: [URL], then body: @escaping (String) -> Void) {
        guard case .folder(let path) = ControlAddress.Workspace(address), !Self.spellsExactly(path, oneOf: known)
        else { return body(address) }
        DispatchQueue.global(qos: .userInitiated).async {
            let wanted = Self.resolvedFolder(URL(fileURLWithPath: path))
            let matches = Set(known.filter { Self.resolvedFolder($0) == wanted }.map(\.standardizedFileURL.path))
            let spelled = matches.count == 1 ? matches.first ?? path : path
            DispatchQueue.main.async { body(spelled) }
        }
    }

    nonisolated static func resolvedFolder(_ url: URL) -> String {
        url.resolvingSymlinksInPath().standardizedFileURL.path
    }

    private static func spellsExactly(_ path: String, oneOf known: [URL]) -> Bool {
        let typed = standardized(path)
        return known.contains { $0.standardizedFileURL.path == typed }
    }
}
