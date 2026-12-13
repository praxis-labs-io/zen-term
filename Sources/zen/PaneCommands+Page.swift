import ArgumentParser
import ControlProtocol
import Foundation

extension PaneCommands {
    struct Open: ParsableCommand {
        static let configuration = CommandConfiguration(
            abstract: "Open a web page in a new pane, out of sight, and print the pane and its page as JSON.",
            discussion: "The address is a URL, a file, a host such as localhost:3000, or else words to search for. "
                + "A relative file is read from this folder. Without --split or --tab, the page opens in a tab "
                + "behind this one. zen answers once the page has loaded, and exits 1 with the reason when it "
                + "could not, still printing the pane so it can be closed.")

        @OptionGroup var connection: ConnectionOptions

        @Argument(help: "What to load: a URL, a file, a host, or words to search for.")
        var address: String

        @Option(
            help: ArgumentHelp("Open it beside the pane instead of in a tab: right or down.", valueName: "direction"))
        var split: PaneDirection?

        @Flag(help: "Open it in a tab behind this one.")
        var tab = false

        @Option(help: "The pane to open beside, or whose workspace gets the tab. This pane by default.")
        var pane: ControlAddress.Pane?

        @Option(help: "A name for the pane. It works anywhere a token does.")
        var name: String?

        @Flag(help: "Show it.")
        var focus = false

        func validate() throws {
            if split != nil, tab { throw ValidationError("Pass --split or --tab, not both.") }
            if address.allSatisfy(\.isWhitespace) { throw ValidationError("Name an address to open.") }
            if let name, !ControlAddress.Pane.isValidName(name) {
                throw ValidationError("--name needs at least one character that is not a digit or a space.")
            }
        }

        func run() throws {
            let args = ControlArgs(
                focus: focus ? true : nil, pane: pane, dir: split, name: name, address: try WebPane.absolute(address),
                newTab: split == nil ? true : nil)
            let client = WebPane.client(try WebPane.app(connection, verb: "open"))
            try WebPane.print(try client.send(.pageOpen, args, expecting: PageResult.self))
        }
    }

    struct Navigate: ParsableCommand {
        static let configuration = CommandConfiguration(
            abstract: "Load another page in a web pane, or move back, forward or reload, and print its page as JSON.",
            usage: "zen pane navigate <pane> (<address> | --back | --forward | --reload)",
            discussion: "zen answers once the page has loaded, and exits 1 with the reason when it could not.")

        @OptionGroup var connection: ConnectionOptions

        @Argument(help: ArgumentHelp("The web pane's token or name.", valueName: "pane"))
        var pane: ControlAddress.Pane

        @Argument(help: "What to load: a URL, a file, a host, or words to search for.")
        var address: String?

        @Flag(exclusivity: .exclusive, help: "Move through its history, or load its page again.")
        var navigation: PageNavigation?

        func validate() throws {
            if (address == nil) == (navigation == nil) {
                throw ValidationError("Name an address, or pass one of --back, --forward or --reload.")
            }
        }

        func run() throws {
            let args = ControlArgs(
                pane: pane, address: try address.map { try WebPane.absolute($0) }, navigation: navigation)
            let client = WebPane.client(try WebPane.app(connection, verb: "navigate"))
            try WebPane.print(try client.send(.pageNavigate, args, expecting: PageResult.self))
        }
    }
}

extension WebPane {
    static func app(_ connection: ConnectionOptions, verb: String) throws(ZenFailure) -> ControlClient {
        guard let client = try connection.runningClient() else {
            throw .noInstance("ZenTerm is not running on this Mac. `zen pane \(verb)` needs its window.")
        }
        return client
    }

    // A load that failed, or whose text never showed, still prints the pane, so the agent that opened it can close it.
    static func print(_ result: PageResult) throws {
        Swift.print(try JSONOutput.text(result))
        if let error = result.error {
            Zen.printError("zen: \(error)")
            throw ZenFailure.answered(ZenFailure.appErrorCode)
        }
    }
}

extension PageNavigation: EnumerableFlag {}
