import ArgumentParser
import ControlProtocol
import Foundation
import ServerKit
import ZenTermCore

#if canImport(Darwin)
    import Darwin
#elseif canImport(Musl)
    import Musl
#elseif canImport(Glibc)
    import Glibc
#endif

struct PaneCommands: ParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "pane",
        abstract: "Run programs in, split, move, focus, close, type into, interrupt, read and inspect panes.",
        subcommands: [
            Run.self, Split.self, Drawer.self, Scratch.self, Open.self, Navigate.self, Eval.self, Console.self,
            Focus.self, Resize.self, Move.self, Arrange.self,
            Dock.self,
            Close.self, Send.self, Keys.self, Interrupt.self, Read.self, Get.self, Snapshot.self,
        ])

    private static func readText(from source: String, read: (Int) throws -> Data?) throws -> String {
        let limit = ServerFrame.maxPayload
        var bytes = Data()
        do {
            while bytes.count <= limit,
                let chunk = try read(min(64 * 1024, limit - bytes.count + 1)), !chunk.isEmpty
            {
                bytes.append(chunk)
            }
        } catch {
            throw ValidationError("Could not read \(source): \(error.localizedDescription)")
        }
        guard bytes.count <= limit else {
            throw ValidationError("The text from \(source) exceeds the server request limit of \(limit) bytes.")
        }
        guard let text = String(validating: bytes, as: UTF8.self) else {
            throw ValidationError("The text from \(source) must be UTF-8.")
        }
        return text
    }

    struct Run: AsyncParsableCommand {
        static let configuration = CommandConfiguration(
            abstract: "Run a program in a new pane, out of sight, and print the pane as JSON.",
            discussion: "Run from an agent's pane, it opens in a hidden float, which its row in the Agents list "
                + "opens. A float closes when that agent exits. Otherwise, or with --outlive-parent, it opens in a "
                + "tab behind this one. The pane closes when the program exits, unless --keep. With a first task, zen "
                + "answers once the task is sent, or says why it was not. With ZenTerm closed, the program runs, "
                + "and its pane opens when ZenTerm next opens. With --machine, it runs on that machine. A float "
                + "opens in this pane's tab, and a tab opens in the workspace there that holds its folder, else in a "
                + "new workspace at that folder.")

        @OptionGroup var connection: ConnectionOptions

        @Option(help: "A name for the pane, unique among the panes this pane starts. It works anywhere a token does.")
        var name: String?

        @Option(
            help: ArgumentHelp(
                "A first message to send the program once it reports it is ready. If it stops at a prompt first, the "
                    + "answer's first_task has the prompt's text and kept: the task goes in once the prompt is "
                    + "answered, so don't send it again. Excludes --task-file."))
        var task: String?

        @Option(
            help: ArgumentHelp("Read the first message from a local UTF-8 file. Excludes --task.", valueName: "path"))
        var taskFile: String?

        @Option(help: "Split the pane instead of opening a float or tab: right or down.")
        var split: PaneDirection?

        @Flag(
            help: "Open it in a hidden float, from a pane an agent runs in or started. It closes when that agent exits."
        )
        var float = false

        @Flag(help: "Open it in a tab behind this one.")
        var tab = false

        @Option(help: "The pane to split, or whose tab or workspace gets it. This pane by default.")
        var pane: ControlAddress.Pane?

        @Option(
            help: "The folder to start in, instead of this one. With --machine, a folder there, starting with / or ~/.")
        var cwd: String?

        @Option(
            help: ArgumentHelp(
                "Run it on another machine, by the name `zen machine ls` lists. Without --cwd, it starts in this "
                    + "folder when a workspace there holds it, else in that machine's home.",
                valueName: "name"))
        var machine: String?

        @Flag(help: "Show it.")
        var focus = false

        @Flag(help: "Keep the pane open after the program exits.")
        var keep = false

        @Flag(help: "Keep the pane open after this pane closes. Otherwise it closes with it.")
        var outliveParent = false

        @Flag(help: "Close the pane this pane started with --name, and start this one in its place.")
        var replace = false

        @Flag(
            help: ArgumentHelp(
                "Then wait until the pane's program stops, exits or prints --output, and print why as JSON. With "
                    + "--keep, only an agent's stop, --output or a message ends it, and zen exits 1 once a program "
                    + "that is no agent leaves the pane at its shell."))
        var wait = false

        @Flag(help: ArgumentHelp("With --wait, keep waiting when another pane sends this one a message."))
        var targetOnly = false

        @Option(
            help: ArgumentHelp(
                "With --wait, seconds to wait before answering timeout, capped at \(ControlWire.longestPaneWait)."))
        var timeout: Int = ControlWire.defaultPaneWait

        @Flag(help: WaitAnswer.prettyHelp)
        var pretty = false

        @Option(
            help: ArgumentHelp(
                "With --wait, answer once this text appears in the pane's output, matched as the pane opens, "
                    + "or with a first task, as the task is sent."))
        var output: String?

        @Argument(
            parsing: .captureForPassthrough,
            help: "The command and its arguments. Use -- before a command that starts with a dash.")
        var command: [String] = []

        // Passthrough capture keeps a `--` that separates the command from zen's options.
        var commandLine: String {
            let words = command.first == "--" ? Array(command.dropFirst()) : command
            return ShellCommandLine.join(words)
        }

        // Passthrough capture takes a leading `--help` as the command, so it is asked for here.
        func validate() throws {
            if let first = command.first, ["--help", "-h"].contains(first) { throw CleanExit.helpRequest(self) }
            if let first = command.first, first.hasPrefix("-"), first != "-", first != "--" {
                throw ValidationError("Unknown option '\(first)'.")
            }
            if task != nil, taskFile != nil { throw ValidationError("Pass --task or --task-file, not both.") }
            if commandLine.isEmpty { throw ValidationError("pane run needs a command to run.") }
            if float, tab { throw ValidationError("Pass --float or --tab, not both.") }
            if replace, name == nil { throw ValidationError("--replace needs --name, the pane to replace.") }
            if let name, !ControlAddress.Pane.isValidName(name) {
                throw ValidationError("--name needs at least one character that is not a digit or a space.")
            }
            guard timeout >= 1 else { throw ValidationError("--timeout must be at least 1.") }
            if output != nil, !wait { throw ValidationError("--output needs --wait.") }
            if targetOnly, !wait { throw ValidationError("--target-only needs --wait.") }
            if output?.isEmpty == true { throw ValidationError("--output must not be empty.") }
            if output?.contains(where: \.isNewline) == true {
                throw ValidationError("--output matches within one line, so it takes no newline.")
            }
        }

        func options(in folder: String) throws -> PaneRunPlan.Options {
            let firstTask = try taskFile.map { try Self.readTask(at: CommandPath.absolute($0, in: folder)) } ?? task
            return PaneRunPlan.Options(
                command: commandLine, name: name, task: firstTask, split: split,
                float: float ? true : (tab ? false : nil),
                cwd: try machine == nil ? cwd.map { try CommandPath.folder($0, in: folder) } : cwd, keep: keep,
                outliveParent: outliveParent, replace: replace, machine: machine)
        }

        private static func readTask(at path: String) throws -> String {
            let source = "--task-file at \(path)"
            let file: FileHandle
            do {
                file = try FileHandle(forReadingFrom: URL(fileURLWithPath: path))
            } catch {
                throw ValidationError("Could not read \(source): \(error.localizedDescription)")
            }
            defer { try? file.close() }
            return try readText(from: source, read: file.read(upToCount:))
        }

        // The pane starts as the app starts one on this machine: its config's shell, and the app's binaries on PATH.
        static func launch(
            _ facts: ServerMachineFacts?, environment: [String: String], folder: String, zen: URL
        ) -> PaneRunPlan.Launch {
            let home = environment["HOME"] ?? NSHomeDirectory()
            let config = ConfigFolder.generalConfig(
                in: ConfigFolder.url(environment: environment, home: URL(fileURLWithPath: home, isDirectory: true)))
            let account = environment["SHELL"] ?? facts?.shell?.first ?? "/bin/zsh"
            return PaneRunPlan.Launch(
                shell: ConfiguredShell.read(config).argv(accountShell: account),
                facts: MachineFacts(
                    home: facts?.home ?? home, shell: facts?.shell, integration: facts?.integration, bin: facts?.bin,
                    os: facts?.os, terminfo: facts?.terminfo),
                environment: environment,
                appBin: facts?.bin ?? MachineServer.build(of: zen).executable.deletingLastPathComponent().path,
                folder: folder)
        }

        func run() async throws {
            let environment = ProcessInfo.processInfo.environment
            let folder = FileManager.default.currentDirectoryPath
            let plan = try options(in: folder)
            let ran = try await ServerPaneVerbs.showing(connection).run(
                plan, beside: pane, focus: focus,
                waitSeconds: wait ? WaitAnswer.seconds(timeout) : nil,
                output: output, targetOnly: targetOnly
            ) { Self.launch($0, environment: environment, folder: folder, zen: ServerIdentity.build) }
            var standardError = StandardError()
            if ran.unshown {
                print("zen: ZenTerm is not running on this Mac, so nothing was focused.", to: &standardError)
            }
            if let machine = ran.unplacedOn {
                print("zen: \(machine) reports no home folder, so the pane runs there unshown.", to: &standardError)
            }
            if let answer = ran.wait {
                try WaitAnswer.print(WaitAnswer.capping(answer, asked: timeout), pretty: pretty)
            } else {
                print(try wait && pretty ? WaitSummary.text(ran.pane) : JSONOutput.text(ran.pane))
                if ran.leftAtShell { throw Self.leftAtShell }
            }
        }

        static let leftAtShell = ZenFailure.app(
            "The command ended and --keep left its pane open at a shell, so nothing would end this wait. Leave out "
                + "--keep to wait for the exit, or pass --output to wait for text.")
    }

    struct Split: AsyncParsableCommand {
        static let configuration = CommandConfiguration(
            abstract: "Open a pane beside one, leaving focus where it is, and print its address as JSON.",
            discussion: PaneTarget.thisPaneByDefault
                + " With ZenTerm closed, its shell runs, and its pane opens when ZenTerm next opens.")

        @OptionGroup var connection: ConnectionOptions

        @OptionGroup var target: PaneTarget

        var pane: ControlAddress.Pane? { target.pane }

        @Option(help: "Where the new pane goes: right or down.")
        var dir: PaneDirection = .right

        @Option(help: "A command to run in it.")
        var cmd: String?

        @Flag(help: "Focus it.")
        var focus = false

        func run() async throws {
            let environment = ProcessInfo.processInfo.environment
            let folder = FileManager.default.currentDirectoryPath
            let opened = try await ServerPaneVerbs.showing(connection).split(
                dir, running: cmd, beside: pane, focus: focus
            ) { Run.launch($0, environment: environment, folder: folder, zen: ServerIdentity.build) }
            if opened.unshown { StandardError.noteUnshown() }
            print(try JSONOutput.text(opened.printed(withTab: false)))
        }
    }

    struct Focus: ParsableCommand {
        static let configuration = CommandConfiguration(abstract: "Show a pane's tab and focus the pane.")

        @OptionGroup var connection: ConnectionOptions

        @OptionGroup var target: PaneTarget

        var pane: ControlAddress.Pane? { target.pane }

        func validate() throws { _ = try target.required() }

        func run() throws {
            _ = try connection.client(for: .paneFocus).send(
                .paneFocus, ControlArgs(pane: pane), expecting: NoPayload.self)
        }
    }

    struct Snapshot: AsyncParsableCommand {
        static let configuration = CommandConfiguration(
            abstract: "Save a PNG of a pane, or of one element of a page, and print the file as JSON.",
            discussion:
                "The PNG shows the pane as it is on screen, header and corners included. Without --out, the file goes in ZenTerm's caches folder, which keeps the last 64. "
                + "width divided by scale is the image's width in points. A page with a viewport, a page in "
                + "a tab that is not showing, or any page while the screen is locked, is drawn from its page, "
                + "whole and without the header, "
                + "and answers capture \"page\". A terminal in either case answers an error and writes no file. "
                + "--selector always draws from the page. It scrolls an element that is out of view into view, and "
                + "then scrolls the page back. An element larger than the page's viewport is refused.")

        @OptionGroup var connection: ConnectionOptions

        @OptionGroup var target: PaneTarget

        @Option(help: ArgumentHelp("Write the PNG here instead.", valueName: "file"))
        var out: String?

        @Option(
            help: ArgumentHelp(
                "Capture only the first element this CSS selector matches, on a page.", valueName: "css"))
        var selector: String?

        var pane: ControlAddress.Pane? { target.pane }

        func validate() throws {
            _ = try target.required()
            if selector?.isEmpty == true { throw ValidationError("--selector must not be empty.") }
        }

        func path(folder: String = FileManager.default.currentDirectoryPath) -> String? {
            out.map {
                URL(
                    fileURLWithPath: ($0 as NSString).expandingTildeInPath,
                    relativeTo: URL(fileURLWithPath: folder, isDirectory: true)
                )
                .standardizedFileURL.path
            }
        }

        // An app on another machine cannot write a file here, so a relayed call sends no path.
        func args(folder: String = FileManager.default.currentDirectoryPath, isRelay: Bool) -> ControlArgs {
            ControlArgs(path: isRelay ? nil : path(folder: folder), pane: pane, selector: selector)
        }

        func run() async throws {
            let route = try await PageRoute.pick(connection, command: "zen pane snapshot")
            let result = try await route.send(
                .paneSnapshot, args(isRelay: route.isRelay), expecting: SnapshotResult.self)
            print(try JSONOutput.text(try Self.kept(result, at: path())))
        }

        // A snapshot relayed from another machine's app carries its bytes, which land in a file here.
        static func kept(_ result: SnapshotResult, at path: String?) throws(ZenFailure) -> SnapshotResult {
            guard let png = result.png else { return result }
            let file =
                path.map { URL(fileURLWithPath: $0) }
                ?? FileManager.default.temporaryDirectory.appendingPathComponent(
                    "zen-snapshot-\(result.pane)-\(Int(Date().timeIntervalSince1970 * 1000)).png")
            do {
                try png.write(to: file, options: .atomic)
            } catch {
                throw .app("The snapshot could not be written to \(file.path): \(error.localizedDescription)")
            }
            return result.written(to: file.path)
        }
    }

    struct Resize: AsyncParsableCommand {
        static let configuration = CommandConfiguration(
            abstract: "Size a pane, or the page in it, and print the new size as JSON.",
            discussion: "Moves the divider nearest the pane across (--width) or down (--height), as far as the panes "
                + "beside it allow. --viewport sizes the page and moves no pane: the page lays out again without a "
                + "reload. Focus stays where it is.")

        @OptionGroup var connection: ConnectionOptions

        @OptionGroup var target: PaneTarget

        @Option(help: PaneSizeHelp.width)
        var width: PaneExtent?

        @Option(help: PaneSizeHelp.height)
        var height: PaneExtent?

        @Option(help: Page.viewportHelp)
        var viewport: PageViewport?

        var pane: ControlAddress.Pane? { target.pane }

        func validate() throws {
            _ = try target.required()
            if viewport != nil, width != nil || height != nil {
                throw ValidationError(
                    "Pass --viewport on its own: it sizes the page, and --width or --height sizes its pane.")
            }
            if width != nil, height != nil { throw ValidationError("Pass --width or --height, not both.") }
            if viewport == nil, width == nil, height == nil {
                throw ValidationError("Pass one of --width, --height or --viewport.")
            }
        }

        func run() async throws {
            if let viewport {
                let route = try await PageRoute.pick(connection, command: "zen pane resize")
                let args = ControlArgs(pane: pane, viewport: viewport)
                return print(
                    try JSONOutput.text(try await route.send(.pageResize, args, expecting: PageResizeResult.self)))
            }
            let result = try connection.client(for: .paneResize).send(
                .paneResize, ControlArgs(pane: pane, width: width, height: height), expecting: PaneBoundsResult.self)
            print(try JSONOutput.text(result))
        }
    }

    struct Close: AsyncParsableCommand {
        static let configuration = CommandConfiguration(
            abstract: "Close a pane. Refuses when it is running something. The last pane closes its tab.")

        @OptionGroup var connection: ConnectionOptions

        @OptionGroup var target: PaneTarget

        @Flag(help: "Close it anyway.")
        var force = false

        var pane: ControlAddress.Pane? { target.pane }

        func validate() throws { _ = try target.required() }

        func run() async throws {
            let args = ControlArgs(force: force ? true : nil, pane: pane)
            let relayed = try await PageRoute.relayed(pane, connection) { relay throws(ZenFailure) in
                try await PageRoute.relay(relay).answer(.paneClose, args, expecting: NoPayload.self)
            }
            if case .page = relayed { return }
            let verbs = try relayed.fallback(
                pane,
                local: { () throws(ZenFailure) in
                    try ServerPaneVerbs.showing(connection)
                })
            if let (app, page) = try verbs.page(pane, for: .paneClose), let token = page.token {
                let args = ControlArgs(force: force ? true : nil, pane: .token(token))
                _ = try app.send(.paneClose, args, expecting: NoPayload.self)
                return
            }
            let server = verbs.server
            guard let app = verbs.app else {
                return try await server.call { connection in
                    let layout = try await ServerLayout.read(connection, caller: server.caller, offline: true)
                    let close = try ServerClose.pane(try layout.pane(pane, onlyCallers: true), in: layout)
                    try await close.run(on: connection, in: layout, force: force)
                }
            }
            try await close(through: app, showing: verbs.shown, on: server)
        }

        // `server` is the app's, with a caller only in the caller's own session.
        private func close(through app: ControlClient, showing view: ViewResult?, on server: MachineServer)
            async throws
        {
            let layout = try? await server.call { connection in
                try await ServerLayout.read(connection, caller: server.caller, documents: false)
            }
            try await AppClose.plan(pane, in: layout, shownIn: view).run(
                close: { pane, dryRun in
                    let args = ControlArgs(force: force, pane: pane, dryRun: dryRun ? true : nil)
                    _ = try app.send(.paneClose, args, expecting: NoPayload.self)
                },
                kill: { helper in
                    try await server.call { _ = try await $0.kill(helper, caller: server.caller, byUser: false) }
                },
                shows: { try app.send(.view, expecting: ViewResult.self).pane(address: $0) != nil })
        }
    }

    struct Send: AsyncParsableCommand {
        static let configuration = CommandConfiguration(
            abstract: "Paste text into a pane.",
            usage: "zen pane send [[<pane>] <text>] [<options>]",
            discussion:
                "Use - as text to read UTF-8 from standard input. With no text, zen reads standard input if it is "
                + "not a terminal. Empty standard input is a usage error. "
                + "With bracketed paste, line feeds arrive in one block. Otherwise line feeds arrive as Return. "
                + "Unsafe control characters arrive as spaces. "
                + "Into an agent whose person has unsent text at its prompt, it is queued until they send or clear "
                + "it, or, in Claude Code, stop typing for 60 seconds, and prints {\"queued\":true}. "
                + "It refuses while the agent waits on the user, except from that agent's helper, which is "
                + "queued the same way until the agent is free. " + PaneTarget.thisPaneByDefault)

        @OptionGroup var connection: ConnectionOptions

        @Argument(help: ArgumentHelp("The pane, when the text follows it. Otherwise the text.", valueName: "pane"))
        var leading: String?

        @Argument(help: ArgumentHelp("The text to paste, or - to read standard input.", valueName: "text"))
        var trailing: String?

        @Option(name: .customLong("pane"), help: "The pane, as an option instead of an argument.")
        var paneOption: ControlAddress.Pane?

        var pane: ControlAddress.Pane? { trailing == nil ? paneOption : leading.flatMap(ControlAddress.Pane.init) }

        var text: String? { trailing ?? leading }

        @Flag(help: "Press Return after it, which runs the block once.")
        var enter = false

        @Flag(
            help: """
                Send it to an agent that is waiting on the user. From an agent's pane, or one it started, it reaches a question, not a \
                permission or a login.
                """)
        var force = false

        @Flag(help: "Then wait on the pane as zen wait does, and print why as JSON.")
        var wait = false

        @Option(
            help: ArgumentHelp(
                "With --wait, seconds to wait before answering timeout, capped at \(ControlWire.longestPaneWait)."))
        var timeout: Int = ControlWire.defaultPaneWait

        @Flag(help: WaitAnswer.prettyHelp)
        var pretty = false

        func validate() throws {
            if trailing != nil, paneOption != nil { throw PaneTarget.namedTwice }
            guard timeout >= 1 else { throw ValidationError("--timeout must be at least 1.") }
        }

        func message(
            stdinIsTerminal: Bool = isatty(STDIN_FILENO) != 0,
            readStdin: (Int) throws -> Data? = { try FileHandle.standardInput.read(upToCount: $0) }
        ) throws -> String {
            if let text, text != "-" { return text }
            if text == nil, stdinIsTerminal {
                throw ValidationError("pane send needs text. Pass - to read standard input.")
            }
            let message = try readText(from: "standard input", read: readStdin)
            guard !message.isEmpty else {
                throw ValidationError("Standard input contains no text.")
            }
            return message
        }

        func run() async throws {
            let message = try message()
            let verbs = try ServerPaneVerbs.showing(connection)
            try verbs.refusePage(pane, command: "zen pane send")
            let sent = try await verbs.send(
                message, to: pane, enter: enter, force: force, waitSeconds: wait ? WaitAnswer.seconds(timeout) : nil)
            if let answer = sent.wait {
                try WaitAnswer.print(WaitAnswer.capping(answer, asked: timeout), pretty: pretty)
            } else if sent.queued {
                print(try JSONOutput.text(PaneSendResult(queued: true)))
            }
        }
    }

    struct Keys: AsyncParsableCommand {
        static let configuration = CommandConfiguration(
            abstract: "Press keys in a pane, in order, as keystrokes rather than a paste.",
            usage: "zen pane keys [<pane>] <key> ... [<options>]")

        private static let names = "A key is one of " + PaneKey.names.joined(separator: ", ") + "."

        @OptionGroup var connection: ConnectionOptions

        @Argument(
            help: ArgumentHelp(
                "The pane, unless --pane names it, then the keys.", discussion: Keys.names, valueName: "key"))
        var words: [String] = []

        @Option(name: .customLong("pane"), help: "The pane, as an option instead of an argument.")
        var paneOption: ControlAddress.Pane?

        @Flag(
            help: """
                Press them into an agent that is waiting on the user. From an agent's pane, or one it started, they reach a question, \
                not a permission or a login.
                """)
        var force = false

        var pane: ControlAddress.Pane? { paneOption ?? words.first.map(ControlAddress.Pane.init) }

        var keys: [PaneKey] { (paneOption == nil ? words.dropFirst() : words[...]).compactMap(PaneKey.init(name:)) }

        func validate() throws {
            guard pane != nil else { throw PaneTarget.unnamed }
            let named = paneOption == nil ? words.dropFirst() : words[...]
            if named.isEmpty { throw ValidationError("Name at least one key. \(Self.names)") }
            if let unknown = named.first(where: { PaneKey(name: $0) == nil }) {
                throw ValidationError("\(unknown) is not a key. \(Self.names)")
            }
        }

        func run() async throws {
            let verbs = try ServerPaneVerbs.showing(connection)
            try verbs.refusePage(pane, command: "zen pane keys")
            try await verbs.press(keys, in: pane, force: force)
        }
    }

    struct Interrupt: AsyncParsableCommand {
        static let configuration = CommandConfiguration(
            abstract: "Stop an agent's turn with Escape, or press Ctrl-C in what a pane runs.")

        @OptionGroup var connection: ConnectionOptions

        @OptionGroup var target: PaneTarget

        var pane: ControlAddress.Pane? { target.pane }

        func validate() throws { _ = try target.required() }

        func run() async throws {
            let verbs = try ServerPaneVerbs.showing(connection)
            try verbs.refusePage(pane, command: "zen pane interrupt")
            try await verbs.interrupt(pane)
        }
    }

    struct Read: AsyncParsableCommand {
        static let configuration = CommandConfiguration(
            abstract:
                "Print a pane's text: the rows on screen, its last lines with --lines, or what it printed since its "
                + "last task with --since-task.",
            discussion: PaneTarget.thisPaneByDefault)

        @OptionGroup var connection: ConnectionOptions

        @OptionGroup var target: PaneTarget

        var pane: ControlAddress.Pane? { target.pane }

        @Option(
            help: ArgumentHelp(
                "Print the last this many lines, scrollback included. On a full-screen program, only lines with text "
                    + "count."))
        var lines: Int?

        @Flag(
            help: ArgumentHelp(
                "Print from the row where the pane's last task or message sent with --enter began, its echo included. "
                    + "Cells as they stand, not a log. A full-screen program reads as the screen showing, which can "
                    + "start before the task."))
        var sinceTask = false

        @Flag(
            help: "On a page, also print its visible links in their own block, one per line: text, a tab, the URL.")
        var links = false

        func validate() throws {
            if let lines, lines < 1 { throw ValidationError("--lines must be 1 or more.") }
            if lines != nil, sinceTask { throw ValidationError("--lines and --since-task do not go together.") }
        }

        func run() async throws {
            let args = ControlArgs(pane: pane, links: links ? true : nil)
            let relayed = try await PageRoute.relayed(pane, connection, sending: !sinceTask) {
                relay throws(ZenFailure) in
                try await PageRoute.relay(relay).answer(.pageRead, args, expecting: PageResult.self)
            }
            if case .page(let page) = relayed { return try Self.printPage(page, lines: lines) }
            let verbs = try relayed.fallback(
                pane,
                local: { () throws(ZenFailure) in
                    try ServerPaneVerbs.showing(connection)
                })
            if let (app, page) = try verbs.page(pane), let token = page.token {
                if sinceTask {
                    throw ZenFailure.app(
                        "Pane \(page.argument) shows a page, which takes no task. Read it without --since-task.")
                }
                let args = ControlArgs(pane: .token(token), links: links ? true : nil)
                return try Self.printPage(
                    try Page.client(app).send(.pageRead, args, expecting: PageResult.self), lines: lines)
            }
            if links { throw ZenFailure.app("`--links` applies to a page.") }
            let read = try await verbs.read(pane, lines: lines, sinceTask: sinceTask)
            print(read.text)
            guard read.truncated == true else { return }
            var standardError = StandardError()
            print(
                "zen: where the task began is not readable, so this reads from the oldest row or the screen showing. "
                    + "If a full-screen program is idle, --lines may read further back.",
                to: &standardError)
        }

        private static func printPage(_ read: PageResult, lines: Int?) throws {
            if let output = Page.readOutput(read, lines: lines, nonce: Page.nonce()) { Swift.print(output) }
            guard let error = read.error else { return }
            Zen.printError(Page.errorLine(error))
            throw ZenFailure.answered(ZenFailure.appErrorCode)
        }
    }

    struct Get: AsyncParsableCommand {
        static let configuration = CommandConfiguration(
            abstract: "Print one pane's state as JSON: its title, folder, program and agent status.",
            discussion: PaneTarget.thisPaneByDefault)

        @OptionGroup var connection: ConnectionOptions

        @OptionGroup var target: PaneTarget

        var pane: ControlAddress.Pane? { target.pane }

        @Flag(help: "Print a summary line instead of JSON.")
        var pretty = false

        func run() async throws {
            let verbs = try ServerPaneVerbs.showing(connection)
            let shown: ListResult.Pane
            if let (_, page) = try verbs.page(pane) { shown = page } else { shown = try await verbs.get(pane) }
            if pretty {
                print(ListTree.text(shown))
            } else {
                print(try JSONOutput.text(shown.carrying(canvas: verbs.shown?.tab(holding: shown)?.size)))
            }
        }
    }
}

extension PaneDirection: ExpressibleByArgument {}

extension WaitChildren: ExpressibleByArgument {}

extension ControlAddress.Pane: ExpressibleByArgument {
    public init?(argument: String) { self.init(argument) }
}

extension PaneExtent: ExpressibleByArgument {
    public init?(argument: String) {
        guard let extent = PaneExtent(argument), extent.isValid else { return nil }
        self = extent
    }
}

enum PaneSizeHelp {
    static let width = ArgumentHelp(
        "The width: a fraction of the canvas above 0 and at most 1, such as 0.3, or points, such as 440pt.",
        valueName: "size")
    static let height = ArgumentHelp(
        "The height: a fraction of the canvas above 0 and at most 1, such as 0.5, or points, such as 300pt.",
        valueName: "size")
}

extension PaneKey: ExpressibleByArgument {
    public init?(argument: String) { self.init(name: argument) }
}
