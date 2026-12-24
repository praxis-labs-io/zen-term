import ArgumentParser
import ControlProtocol
import Foundation

struct WaitCommand: AsyncParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "wait",
        abstract:
            "Wait until a pane's agent stops, its program exits, text appears, or it sends this pane something, "
            + "and print why as JSON. --children waits on the helpers this pane started instead, and --url waits "
            + "for a page's URL.",
        discussion:
            "Exits 0 when the program exited 0, the text appeared, the agent stopped or the page reached the URL, 4 "
            + "when the program exited with another code or none, or the page closed first, 5 on timeout and 6 "
            + "on a message. With --children, a pane an agent closed never makes it 4, unless its close is the news "
            + "that ended an any wait. A pane from zen pane run --keep whose command left it at its shell exits "
            + "1 within seconds, unless you pass --output. --pretty prints one key: value line per fact, such as reason, "
            + "from, pane, status, status text, program exit code and output file, then the last lines a program "
            + "printed. from is who sent the message, which arrives as your input. status text is from the agent's "
            + "status report, not the message. A page's value is JSON on one line. A pane an agent closed is "
            + "counted, not listed.")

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
            "Answer once the page goes to a URL that contains this text, such as a login's callback, "
                + "even if it went there before the wait began.", valueName: "text"))
    var url: String?

    @Flag(help: "Match --url against the complete URL path, without the host, query or fragment.")
    var exactPath = false

    @Option(
        help: ArgumentHelp(
            "Seconds to wait before answering timeout, capped at \(ControlWire.longestPaneWait). "
                + "The default answers under the 2-minute default of agents' shell tools."))
    var timeout: Int = ControlWire.defaultPaneWait

    @Flag(help: "Print a short answer as lines instead of JSON.")
    var pretty = false

    @Flag(help: ArgumentHelp(Self.targetOnlyHelp))
    var targetOnly = false

    static let targetOnlyHelp =
        "Keep waiting when another pane sends this one a message. Only a wait from Pi ends for one without this."

    func validate() throws {
        switch (pane, children) {
        case (nil, nil):
            throw ValidationError("Name a pane, as an argument or with --pane, or pass --children any|all.")
        case (.some, .some): throw ValidationError("Name a pane or pass --children, not both.")
        default: break
        }
        if children != nil, output != nil { throw ValidationError("--output takes a pane, not --children.") }
        if children != nil, targetOnly { throw ValidationError("--target-only takes a pane, not --children.") }
        if children != nil, url != nil { throw ValidationError("--url takes a page, not --children.") }
        if output != nil, url != nil { throw ValidationError("Pass --output or --url, not both.") }
        if url?.isEmpty == true { throw ValidationError("--url must not be empty.") }
        if exactPath && url?.hasPrefix("/") != true {
            throw ValidationError("--exact-path requires --url with a path starting with /.")
        }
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
        // An older app ignores exact_path and can match a redirect_uri in the login query.
        if exactPath, answer.reason == .url, answer.url.flatMap({ URL(string: $0) })?.path(percentEncoded: true) != url
        {
            throw ZenFailure.app("The page did not reach the requested path. Update ZenTerm and try again.")
        }
        try WaitAnswer.print(WaitAnswer.capping(answer, asked: timeout), pretty: pretty)
    }

    // zen-server caps each `app.call` at 120 seconds, so relayed waits run in shorter slices up to the total timeout.
    static let relayedWaitSlice = 30

    private func waitForPane() async throws(ZenFailure) -> WaitResult {
        let seconds = WaitAnswer.seconds(timeout)
        if output == nil, children == nil {
            let verbs = try ServerPaneVerbs.showing(connection)
            return try await Self.resolvePaneWait(
                pane: pane,
                socketNamed: connection.socket != nil,
                verbs: verbs,
                relay: { () async throws(ZenFailure) in
                    guard pane != nil, connection.socket == nil, let relay = try await AppRelay.find() else {
                        return (false, nil)
                    }
                    var firstSlice = true
                    let answer = try await Self.waitRelayed(timeout: seconds) { slice throws(ZenFailure) in
                        let isFirst = firstSlice
                        firstSlice = false
                        do throws(ZenFailure) {
                            switch try await PageRoute.relay(relay).answer(
                                .pageWait, ControlArgs(pane: pane, timeout: slice), expecting: WaitResult.self,
                                within: time_t(slice + 2 * ControlWire.answerMargin))
                            {
                            case .success(let result): return result
                            case .failure(let error) where error.code == .notFound || error.code == .notShown:
                                return nil
                            case .failure(let error): throw ControlClient.failure(error)
                            }
                        } catch let failure where isFirst && failure.exitCode == ZenFailure.noInstanceCode {
                            return nil
                        }
                    }
                    return (true, answer)
                },
                waitPage: { app, token throws(ZenFailure) in
                    try waitForMessage(token: token, timeout: seconds, through: app)
                },
                waitTerminal: { () async throws(ZenFailure) in
                    try await verbs.wait(on: pane, output: nil, targetOnly: targetOnly, seconds: seconds)
                })
        }
        let verbs = try ServerPaneVerbs.showing(connection)
        try verbs.refusePage(pane, command: "zen wait --output")
        if let children { return try await verbs.wait(onChildren: children, seconds: seconds) }
        return try await verbs.wait(on: pane, output: output, targetOnly: targetOnly, seconds: seconds)
    }

    static func waitRelayed(
        timeout total: Int, sliceLimit: Int = relayedWaitSlice,
        call: (Int) async throws(ZenFailure) -> WaitResult?
    ) async throws(ZenFailure) -> WaitResult? {
        var remaining = total
        while remaining > 0 {
            let slice = min(remaining, sliceLimit)
            guard let answer = try await call(slice) else { return nil }
            remaining -= slice
            if answer.reason != .timeout || remaining <= 0 { return answer }
        }
        return nil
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
        if let (app, page) = try verbs.page(pane), let token = page.token {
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

    // A page lives only in the app, so the app holds the wait, past the seconds it waits by its own margin.
    private func waitForURL(_ url: String) async throws(ZenFailure) -> WaitResult {
        let seconds = WaitAnswer.seconds(timeout)
        let route = try await PageRoute.pick(connection, command: "zen wait --url")
        if case .relay = route {
            let sliced = try await Self.waitRelayed(timeout: seconds) { slice throws(ZenFailure) in
                switch try await route.answer(
                    .pageWait, ControlArgs(pane: pane, url: url, exactPath: exactPath ? true : nil, timeout: slice),
                    expecting: WaitResult.self,
                    within: time_t(slice + 2 * ControlWire.answerMargin))
                {
                case .success(let result): return result
                case .failure(let error) where error.code == .notFound:
                    throw .app("\(error.message) --url waits on a page. A terminal pane takes --output.")
                case .failure(let error): throw ControlClient.failure(error)
                }
            }
            if let sliced { return sliced }
        }
        let answer = try await route.answer(
            .pageWait, ControlArgs(pane: pane, url: url, exactPath: exactPath ? true : nil, timeout: seconds),
            expecting: WaitResult.self,
            within: time_t(seconds + 2 * ControlWire.answerMargin))
        switch answer {
        case .success(let result): return result
        case .failure(let error) where error.code == .notFound:
            throw .app("\(error.message) --url waits on a page. A terminal pane takes --output.")
        case .failure(let error): throw ControlClient.failure(error)
        }
    }
}
