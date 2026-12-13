import ControlProtocol
import Foundation

// A pane that shows a web page lives only in the app, so zen finds it in the app's view, never on the server.
enum WebPane {
    // The app reads a path against its caller's folder, which a `--socket` call does not send, so zen sends it whole.
    // Text shaped like a path names a file, so a missing one is refused rather than searched for.
    static func absolute(_ address: String, folder: String = FileManager.default.currentDirectoryPath)
        throws(ZenFailure) -> String
    {
        guard !address.contains("://") else { return address }
        let expanded = (address as NSString).expandingTildeInPath
        let path = URL(fileURLWithPath: expanded, relativeTo: URL(fileURLWithPath: folder)).standardizedFileURL.path
        if FileManager.default.fileExists(atPath: path) { return path }
        let first = address.split(separator: "/", maxSplits: 1).first.map(String.init) ?? address
        let namesHost = address.contains("/") && (first.contains(":") || first.contains("."))
        let pathShaped =
            ["/", "./", "../", "~"].contains { address.hasPrefix($0) }
            || (!namesHost && [".html", ".htm"].contains { address.lowercased().hasSuffix($0) })
        if pathShaped { throw .app("No file at \(path).") }
        return address
    }

    static let kind = "web"

    // A name reaches the caller's own pages before another pane's, as it does for terminals.
    static func find(_ address: ControlAddress.Pane?, in view: ViewResult?, caller: Int?) -> ListResult.Pane? {
        guard let address, let view else { return nil }
        let pages = view.windows.flatMap { $0.workspaces.flatMap { $0.tabs.flatMap(\.panes) } }
            .filter { $0.kind == kind }
        switch address {
        case .token(let token):
            return pages.first { $0.token == token }
        case .name(let name):
            let named = pages.filter { $0.name == name }
            return named.first { caller != nil && $0.parent == caller } ?? named.first
        }
    }

    static func refusal(_ page: ListResult.Pane, command: String) -> ZenFailure {
        .app(
            "Pane \(page.argument) shows a web page, so `\(command)` does not apply. "
                + "Use `zen pane navigate` to load another page, or `zen pane read` to read it.")
    }

    // A load settles in the app within about 15 seconds, past the client's default wait.
    static func client(_ client: ControlClient) -> ControlClient {
        var client = client
        client.replyTimeout = 30
        return client
    }
}

extension ServerPaneVerbs {
    func webPane(_ address: ControlAddress.Pane?) -> (app: ControlClient, page: ListResult.Pane)? {
        guard let app, let page = WebPane.find(address, in: shown, caller: app.caller?.pane) else { return nil }
        return (app, page)
    }

    func refuseWebPane(_ address: ControlAddress.Pane?, command: String) throws(ZenFailure) {
        if let (_, page) = webPane(address) { throw WebPane.refusal(page, command: command) }
    }
}
