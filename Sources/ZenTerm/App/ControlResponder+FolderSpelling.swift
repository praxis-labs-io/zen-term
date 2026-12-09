import ControlProtocol
import Foundation

extension ControlResponder {
    func respellingWorkspaceFolder(of request: ControlRequest, then body: @escaping (ControlRequest) -> Void) {
        guard let address = request.args.workspace, case .folder(let path) = ControlAddress.Workspace(address) else {
            return body(request)
        }
        let open = windows().flatMap { $0.runningWorkspaces().filter { $0.machine == nil }.map(\.folder) }
        if Self.spellsExactly(path, oneOf: open) { return body(request) }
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
            !Self.spellsExactly(path, oneOf: tiers.first ?? [])
        else { return body(address) }
        DispatchQueue.global(qos: .userInitiated).async {
            let spelled = Self.spelling(of: path, among: tiers)
            DispatchQueue.main.async { body(spelled) }
        }
    }

    // The first tier holding the folder decides, and an exact spelling in it wins over a symlink twin.
    private nonisolated static func spelling(of path: String, among tiers: [[URL]]) -> String {
        let typed = URL(fileURLWithPath: path).standardizedFileURL.path
        let wanted = resolvedFolder(URL(fileURLWithPath: path))
        for tier in tiers {
            if tier.contains(where: { $0.standardizedFileURL.path == typed }) { return path }
            let matches = Set(tier.filter { resolvedFolder($0) == wanted }.map(\.standardizedFileURL.path))
            if matches.count == 1, let spelled = matches.first { return spelled }
            if !matches.isEmpty { return path }
        }
        return path
    }

    nonisolated static func resolvedFolder(_ url: URL) -> String {
        url.resolvingSymlinksInPath().standardizedFileURL.path
    }

    private nonisolated static func spellsExactly(_ path: String, oneOf known: [URL]) -> Bool {
        let typed = URL(fileURLWithPath: path).standardizedFileURL.path
        return known.contains { $0.standardizedFileURL.path == typed }
    }
}
