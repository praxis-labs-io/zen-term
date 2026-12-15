import ArgumentParser
import ControlProtocol
import Foundation

struct WaitCommand: AsyncParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "wait",
        abstract:
            "Wait until a pane's agent stops, its program exits, text appears, or it sends this pane something, "
            + "and print why as JSON. --children waits on the helpers this pane started instead, and --url waits "
            + "for a web pane's page URL.",
        discussion:
            "Exits 0 when the program exited 0, the text appeared, the agent stopped or the page reached the URL, 4 "
            + "when the program exited with another code or none, or the web pane closed first, 5 on timeout and 6 "
            + "on a message.")

    @OptionGroup var connection: ConnectionOptions

    @OptionGroup var target: PaneTarget

    var pane: ControlAddress.Pane? { target.pane }

    @Option(
        help: ArgumentHelp(
            "Wait on the panes this pane started with zen pane run, in place of a pane: any answers on the first "
                + "one's news, all once none is working."))
    var children: WaitChildren?

    @Option(help: "Answer once this text appears in output printed after the wait began.")
    var output: String?

    @Option(
        help: ArgumentHelp(
            "Answer once the web pane's page goes to a URL that contains this text, such as a login's callback, "
                + "even if it went there before the wait began.", valueName: "text"))
    var url: String?

    @Option(
        help: ArgumentHelp(
            "Seconds to wait before answering timeout, capped at \(ControlWire.longestPaneWait). "
                + "The default answers under the 2-minute default of agents' shell tools."))
    var timeout: Int = ControlWire.defaultPaneWait

    func validate() throws {
        switch (pane, children) {
        case (nil, nil):
            throw ValidationError("Name a pane, as an argument or with --pane, or pass --children any|all.")
        case (.some, .some): throw ValidationError("Name a pane or pass --children, not both.")
        default: break
        }
        if children != nil, output != nil { throw ValidationError("--output takes a pane, not --children.") }
        if children != nil, url != nil { throw ValidationError("--url takes a web pane, not --children.") }
        if output != nil, url != nil { throw ValidationError("Pass --output or --url, not both.") }
        if url?.isEmpty == true { throw ValidationError("--url must not be empty.") }
        guard timeout >= 1 else { throw ValidationError("--timeout must be at least 1.") }
        if output?.isEmpty == true { throw ValidationError("--output must not be empty.") }
        if output?.contains(where: \.isNewline) == true {
            throw ValidationError("--output matches within one line, so it takes no newline.")
        }
    }

    func run() async throws {
        let answer =
            if let url {
                try await waitForURL(url)
            } else {
                try await waitForPane()
            }
        try WaitAnswer.print(WaitAnswer.capping(answer, asked: timeout))
    }

    private func waitForPane() async throws(ZenFailure) -> WaitResult {
        let seconds = WaitAnswer.seconds(timeout)
        if output == nil, children == nil {
            let verbs = try ServerPaneVerbs.showing(connection)
            return try await Self.resolvePaneWait(
                pane: pane,
                socketNamed: connection.socket != nil,
                verbs: verbs,
                relay: { () async throws(ZenFailure) in
                    try await PageRoute.relayed(
                        .pageWait, ControlArgs(pane: pane, timeout: seconds), connection,
                        expecting: WaitResult.self, within: time_t(seconds + 2 * ControlWire.answerMargin))
                },
                waitPage: { app, token throws(ZenFailure) in
                    try waitForMessage(token: token, timeout: seconds, through: app)
                },
                waitTerminal: { () async throws(ZenFailure) in
                    try await verbs.wait(on: pane, output: nil, seconds: seconds)
                })
        }
        let verbs = try ServerPaneVerbs.showing(connection)
        try verbs.refuseWebPane(pane, command: "zen wait --output")
        if let children { return try await verbs.wait(onChildren: children, seconds: seconds) }
        return try await verbs.wait(on: pane, output: output, seconds: seconds)
    }

    static func resolvePaneWait(
        pane: ControlAddress.Pane?, socketNamed: Bool, verbs: ServerPaneVerbs,
        relay: () async throws(ZenFailure) -> (attempted: Bool, page: WaitResult?),
        waitPage: (ControlClient, Int) throws(ZenFailure) -> WaitResult,
        waitTerminal: () async throws(ZenFailure) -> WaitResult
    ) async throws(ZenFailure) -> WaitResult {
        if !(socketNamed || verbs.app?.caller != nil) {
            let relayed = try await relay()
            if let answer = relayed.page { return answer }
        }
        if let (app, page) = try verbs.webPane(pane), let token = page.token {
            return try waitPage(app, token)
        }
        return try await waitTerminal()
    }

    func waitForMessage(
        token: Int, timeout seconds: Int, through app: ControlClient,
        send: (ControlClient, ControlArgs) throws(ZenFailure) -> WaitResult = { client, args throws(ZenFailure) in
            try client.send(.pageWait, args, expecting: WaitResult.self)
        }
    ) throws(ZenFailure) -> WaitResult {
        var client = app
        client.replyTimeout = time_t(seconds + 2 * ControlWire.answerMargin)
        return try send(client, ControlArgs(pane: .token(token), timeout: seconds))
    }

    // A web pane lives only in the app, so the app holds the wait, past the seconds it waits by its own margin.
    private func waitForURL(_ url: String) async throws(ZenFailure) -> WaitResult {
        let seconds = WaitAnswer.seconds(timeout)
        let route = try await PageRoute.pick(connection, command: "zen wait --url")
        let answer = try await route.answer(
            .pageWait, ControlArgs(pane: pane, url: url, timeout: seconds), expecting: WaitResult.self,
            within: time_t(seconds + 2 * ControlWire.answerMargin))
        switch answer {
        case .success(let result): return result
        case .failure(let error) where error.code == .notFound:
            throw .app("\(error.message) --url waits on a web pane. A terminal pane takes --output.")
        case .failure(let error): throw ControlClient.failure(error)
        }
    }
}
