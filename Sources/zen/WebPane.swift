import ControlProtocol
import Foundation

// A pane that shows a web page lives only in the app, so zen finds it in the app's view, never on the server.
enum WebPane {
    // The app reads a path against its caller's folder, which a `--socket` call does not send, so zen sends it whole.
    // Text shaped like a path names a file, so a missing one is refused rather than searched for.
    static func absolute(
        _ address: String, folder: String = FileManager.default.currentDirectoryPath, checkingFile: Bool = true
    ) throws(ZenFailure) -> String {
        guard checkingFile, !address.contains("://") else { return address }
        let expanded = (address as NSString).expandingTildeInPath
        let path = URL(fileURLWithPath: expanded, relativeTo: URL(fileURLWithPath: folder, isDirectory: true))
            .standardizedFileURL.path
        var isFolder: ObjCBool = false
        if FileManager.default.fileExists(atPath: path, isDirectory: &isFolder), !isFolder.boolValue { return path }
        if PagePath.isPathShaped(address) { throw .app("No file at \(path).") }
        return address
    }

    static let kind = "web"

    // A name reaches the caller's own page, then its own terminal, then another session's terminal before its page, as
    // the app resolves it, so a web pane never takes a name a terminal answered to before.
    static func find(
        _ address: ControlAddress.Pane?, in view: ViewResult?, caller: Int?, ownedByCaller: Bool = false
    ) throws(ZenFailure) -> ListResult.Pane? {
        guard let address, let view else { return nil }
        if ownedByCaller, caller == nil { return nil }
        let panes = view.windows.flatMap { $0.workspaces.flatMap { $0.tabs.flatMap(\.panes) } }
            .filter { !ownedByCaller || $0.kind != kind || $0.parent == caller }
        switch address {
        case .token(let token):
            return panes.first { $0.kind == kind && $0.token == token }
        case .name(let name):
            let named = panes.filter { $0.name == name }
            let found =
                named.first { caller != nil && $0.parent == caller && $0.kind == kind }
                ?? named.first { caller != nil && $0.parent == caller }
                ?? named.first { $0.kind != kind } ?? named.first
            guard let found, found.kind == kind else { return nil }
            if let addressed = view.pane(address: name) {
                throw ServerLayout.failure(
                    .ambiguous,
                    PaneAmbiguity.message(
                        name, named: found.argument, addressed: addressed.token.map(String.init) ?? name))
            }
            return found
        }
    }

    static func refusal(_ page: ListResult.Pane, command: String) -> ZenFailure {
        .app(
            "Pane \(page.argument) shows a web page, so `\(command)` does not apply. "
                + "Use `zen pane navigate` to load another page, or `zen pane read` to read it.")
    }

    // A tab parts the text from the URL, so a URL holding a space stays one field.
    static func linkLines(_ links: [PageResult.Link]) -> String {
        links.map { "\($0.text)\t\($0.url)" }.joined(separator: "\n")
    }

    // A tab parts the path from its state, and a failure's reason follows its own tab.
    static func downloadLines(_ downloads: [PageResult.Download]) -> String {
        let lines = downloads.map { download in
            let state =
                switch download.state {
                case .inProgress: "in progress"
                case .done: "done"
                case .failed: "failed"
                }
            return ([download.path, state] + (download.error.map { [$0] } ?? [])).joined(separator: "\t")
        }
        return (["Downloads:"] + lines).joined(separator: "\n")
    }

    static func overflowLine(_ overflow: PageResult.Overflow) -> String {
        "Overflow: the page is \(overflow.document) px wide in a \(overflow.viewport) px viewport, so it scrolls sideways."
    }

    // A load settles in the app within about 15 seconds, past the client's default wait, and a wait for text takes
    // up to 15 more.
    static func client(_ client: ControlClient, waitingForText: Bool = false) -> ControlClient {
        var client = client
        client.replyTimeout = replyTimeout(waitingForText: waitingForText)
        return client
    }

    static func replyTimeout(waitingForText: Bool) -> time_t { waitingForText ? 45 : 30 }
}

extension ServerPaneVerbs {
    func webPane(_ address: ControlAddress.Pane?) throws(ZenFailure) -> (app: ControlClient, page: ListResult.Pane)? {
        guard let app, let page = try WebPane.find(address, in: shown, caller: app.caller?.pane) else { return nil }
        return (app, page)
    }

    func refuseWebPane(_ address: ControlAddress.Pane?, command: String) throws(ZenFailure) {
        if let (_, page) = try? webPane(address) { throw WebPane.refusal(page, command: command) }
    }
}
