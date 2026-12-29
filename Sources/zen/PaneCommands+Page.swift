import ArgumentParser
import ControlProtocol
import Foundation

extension PaneCommands {
    struct Open: AsyncParsableCommand {
        static let configuration = CommandConfiguration(
            abstract: "Open a page in a new pane, out of sight, and print the pane and its page as JSON.",
            discussion: "The address is a URL, a file, a host such as localhost:3000, or else words to search for. "
                + "A relative file is read from this folder. Without --split, --drawer, --scratch or --float, the page "
                + "opens in a tab behind this one. --width or --height sizes the split as zen pane resize does, and the answer "
                + "then carries the bounds it reached. --viewport lays the page out at a size of its own, whatever its "
                + "pane's, and the answer then carries it. zen answers once the page has loaded, and exits 1 with the "
                + "reason when it could not, or when the text --wait-for names did not show, still printing the "
                + "pane so it can be closed.")

        @OptionGroup var connection: ConnectionOptions

        @Argument(help: "What to load: a URL, a file, a host, or words to search for.")
        var address: String

        @Option(
            help: ArgumentHelp("Open it beside the pane instead of in a tab: right or down.", valueName: "direction"))
        var split: PaneDirection?

        @Flag(help: "Open it in a tab behind this one.")
        var tab = false

        @Flag(
            help: ArgumentHelp(
                "Open it in a float over this pane's tab and show it at once, for a page a person acts on, such as a "
                    + "login. zen does not read it, run script in it or capture it while it is open."))
        var float = false

        @Option(
            help: ArgumentHelp(
                "Open it in this tab's bottom or right drawer, for a page a person hides and shows. It replaces an "
                    + "idle shell, or the page already there. Outside a pane, replacing either needs --pane.",
                valueName: "edge"))
        var drawer: ListResult.Drawer?

        @Flag(
            help: ArgumentHelp(
                "Open it in this tab's Scratch, hidden unless --focus is passed, or in place if Scratch is showing. It "
                    + "replaces what --drawer replaces."))
        var scratch = false

        @Flag(help: "With --drawer or --scratch, end the program running there.")
        var force = false

        @Option(
            help:
                "The pane to open beside, or whose workspace gets the tab, or whose tab gets the drawer, Scratch or float. This pane by default."
        )
        var pane: ControlAddress.Pane?

        @Option(help: "A name for the pane. It works anywhere a token does.")
        var name: String?

        @Flag(help: "Show it.")
        var focus = false

        @Option(help: Page.waitForHelp)
        var waitFor: String?

        @Option(help: PaneSizeHelp.width)
        var width: PaneExtent?

        @Option(help: PaneSizeHelp.height)
        var height: PaneExtent?

        @Option(help: Page.viewportHelp)
        var viewport: PageViewport?

        @Flag(help: "Keep the page open after this pane closes. Otherwise it closes with it.")
        var outliveParent = false

        func validate() throws {
            try Page.validate(waitFor: waitFor)
            if split != nil, tab { throw ValidationError("Pass --split or --tab, not both.") }
            if float, split != nil || tab || width != nil || height != nil {
                throw ValidationError(
                    "--float takes no --split, --tab, --width or --height: a float covers its tab at the float's size.")
            }
            if float, outliveParent {
                throw ValidationError(
                    "--float takes no --outlive-parent: a page float closes with its tab and parent.")
            }
            if drawer != nil, split != nil || tab || float || width != nil || height != nil {
                throw ValidationError(
                    "--drawer takes no --split, --tab, --float, --width or --height: a drawer keeps its edge's size.")
            }
            if scratch, split != nil || tab || drawer != nil || float || width != nil || height != nil {
                throw ValidationError(
                    "--scratch takes no --split, --tab, --drawer, --float, --width or --height: Scratch keeps its own "
                        + "size.")
            }
            if force, drawer == nil, !scratch {
                throw ValidationError(
                    "--force ends what a drawer or Scratch runs, so it needs --drawer or --scratch.")
            }
            if float, waitFor != nil {
                throw ValidationError("A page float waits for its URL with zen wait --url.")
            }
            if viewport != nil,
                split != nil || drawer != nil || scratch || float || width != nil || height != nil
            {
                throw ValidationError(
                    "--viewport takes no --split, --drawer, --scratch, --float, --width or --height: the page keeps its own "
                        + "size, whatever its pane's.")
            }
            if width != nil, height != nil { throw ValidationError("Pass --width or --height, not both.") }
            if width != nil, split != .right {
                throw ValidationError("--width sizes a page opened with --split right.")
            }
            if height != nil, split != .down {
                throw ValidationError("--height sizes a page opened with --split down.")
            }
            if address.allSatisfy(\.isWhitespace) { throw ValidationError("Name an address to open.") }
            if let name, !ControlAddress.Pane.isValidName(name) {
                throw ValidationError("--name needs at least one character that is not a digit or a space.")
            }
        }

        func args(loading address: String) -> ControlArgs {
            ControlArgs(
                focus: focus ? true : nil, force: force ? true : nil, pane: pane, dir: split, name: name,
                address: address, newTab: split == nil && !float && drawer == nil && !scratch ? true : nil,
                waitFor: waitFor,
                width: width, height: height, float: float ? true : nil, drawer: drawer,
                outliveParent: outliveParent ? true : nil, scratch: scratch ? true : nil, viewport: viewport)
        }

        func run() async throws {
            let route = try await PageRoute.pick(connection, command: "zen pane open")
            let args = args(loading: try Page.absolute(address, checkingFile: route.isRelay))
            try Page.print(
                try await route.send(.pageOpen, args, expecting: PageResult.self, waitingForText: waitFor != nil))
        }
    }

    struct Navigate: AsyncParsableCommand {
        static let configuration = CommandConfiguration(
            abstract: "Load another address in a page, or move back, forward or reload, and print the page as JSON.",
            usage: "zen pane navigate [<pane>] (<address> | --back | --forward | --reload) [<options>]",
            discussion: "zen answers once the page has loaded, and exits 1 with the reason when it could not, or when "
                + "the text --wait-for names did not show.")

        @OptionGroup var connection: ConnectionOptions

        @Argument(help: ArgumentHelp("The page's token or name, unless --pane names it.", valueName: "pane"))
        var leading: String?

        @Argument(
            help: ArgumentHelp("What to load: a URL, a file, a host, or words to search for.", valueName: "address"))
        var trailing: String?

        @Option(name: .customLong("pane"), help: "The pane, as an option instead of an argument.")
        var paneOption: ControlAddress.Pane?

        @Flag(exclusivity: .exclusive, help: "Move through its history, or load its page again.")
        var navigation: PageNavigation?

        @Option(help: Page.waitForHelp)
        var waitFor: String?

        func validate() throws {
            try Page.validate(waitFor: waitFor)
            let address = try target().word
            if (address == nil) == (navigation == nil) {
                throw ValidationError("Name an address, or pass one of --back, --forward or --reload.")
            }
        }

        func target() throws -> (pane: ControlAddress.Pane, word: String?) {
            try PaneTarget.split(leading, trailing, option: paneOption)
        }

        func run() async throws {
            let (pane, address) = try target()
            let route = try await PageRoute.pick(connection, command: "zen pane navigate")
            let absolute = try address.map { try Page.absolute($0, checkingFile: route.isRelay) }
            let args = ControlArgs(pane: pane, address: absolute, navigation: navigation, waitFor: waitFor)
            try Page.print(
                try await route.send(.pageNavigate, args, expecting: PageResult.self, waitingForText: waitFor != nil))
        }
    }
}

extension PaneCommands {
    struct Eval: AsyncParsableCommand {
        static let configuration = CommandConfiguration(
            abstract: "Run a script in a page and print what it returns as JSON.",
            usage: "zen pane eval [<pane>] <script> [<options>]",
            discussion: "The script is the body of an async function in the page's own world, so it reads the "
                + "page's globals and can await. zen prints {\"pane\":…,\"value\":…}, with null for a script that "
                + "returns nothing, and exits 1 with the reason when the script throws, returns a value JSON cannot "
                + "encode, or has not finished within 10 seconds. A page in a tab that is not showing gets no "
                + "animation frames. --animate runs its animations for this call and still shows nothing. It needs "
                + "ZenTerm's window to be visible, and exits 1 with the reason when the page did not animate for the "
                + "whole call.")

        @OptionGroup var connection: ConnectionOptions

        @Argument(help: ArgumentHelp("The page's token or name, unless --pane names it.", valueName: "pane"))
        var leading: String?

        @Argument(
            help: ArgumentHelp(
                "The script: the body of an async function, whose `return` gives the value.", valueName: "script"))
        var trailing: String?

        @Option(name: .customLong("pane"), help: "The pane, as an option instead of an argument.")
        var paneOption: ControlAddress.Pane?

        @Flag(help: "Run the page's animations during the script, though its tab is not showing.")
        var animate = false

        func target() throws -> (pane: ControlAddress.Pane, script: String) {
            let (pane, script) = try PaneTarget.split(leading, trailing, option: paneOption)
            guard let script, !script.allSatisfy(\.isWhitespace) else {
                throw ValidationError("Name a script to run.")
            }
            return (pane, script)
        }

        func validate() throws { _ = try target() }

        func run() async throws {
            let (pane, script) = try target()
            let route = try await PageRoute.pick(connection, command: "zen pane eval")
            let args = ControlArgs(pane: pane, script: script, animate: animate ? true : nil)
            let answer = try await route.send(.pageEval, args, expecting: PageEvalResult.self)
            try Page.print(answer, error: Self.failure(of: answer, animate: animate))
        }

        // A ZenTerm older than --animate runs the script and leaves `animated` out.
        static func failure(of answer: PageEvalResult, animate: Bool) -> String? {
            if animate, answer.animated == nil {
                return "This ZenTerm is too old for --animate, so the page did not animate. Update ZenTerm."
            }
            return answer.error
        }
    }
}

extension PaneCommands {
    struct Console: AsyncParsableCommand {
        static let configuration = CommandConfiguration(
            abstract: "Print a page's console as JSON: its warnings, errors, uncaught exceptions and failed loads.",
            discussion: "Entries come oldest first, each with a sequence number. The pane keeps its last 200 across "
                + "loads. --after prints only the entries past a sequence number, so passing the last one printed "
                + "shows only what is new.")

        @OptionGroup var connection: ConnectionOptions

        @OptionGroup var target: PaneTarget

        var pane: ControlAddress.Pane? { target.pane }

        @Option(help: ArgumentHelp("Print only the entries past this sequence number.", valueName: "seq"))
        var after: Int?

        func validate() throws {
            _ = try target.required()
            if let after, after < 0 { throw ValidationError("--after must be 0 or more.") }
        }

        func run() async throws {
            let route = try await PageRoute.pick(connection, command: "zen pane console")
            let answer = try await route.send(
                .pageConsole, ControlArgs(pane: pane, after: after), expecting: PageConsoleResult.self)
            print(try JSONOutput.text(answer))
        }
    }
}

extension Page {
    static let waitForHelp = ArgumentHelp(
        "Answer once the page's visible text contains this, 15 seconds at most after it loads. "
            + "For a page that renders after it loads.", valueName: "text")

    static let viewportHelp = ArgumentHelp(
        "The size the page lays out at, such as 390x844, up to \(PageViewport.longestSide) a side, or fill for its "
            + "pane's. A page larger than its pane is drawn smaller so all of it shows. It sets a size and does not "
            + "emulate a phone.", valueName: "size")

    static func validate(waitFor: String?) throws {
        if let waitFor, waitFor.isEmpty { throw ValidationError("--wait-for needs text to wait for.") }
    }

    // A load that failed, or whose text never showed, still prints the pane, so the agent that opened it can close it.
    static func print(_ result: PageResult) throws { try print(result, error: result.error) }

    static func print(_ result: some Encodable, error: String?) throws {
        Swift.print(try JSONOutput.text(result))
        if let error {
            Zen.printError(Page.errorLine(error))
            throw ZenFailure.answered(ZenFailure.appErrorCode)
        }
    }
}

extension PageNavigation: EnumerableFlag {}

extension PageViewport: ExpressibleByArgument {
    public init?(argument: String) { self.init(argument) }
}
