import ArgumentParser
import ControlProtocol

extension PaneCommands {
    struct Dock: ParsableCommand {
        static let configuration = CommandConfiguration(
            abstract: "Turn an agent float into a pane in its tab, and print its new bounds as JSON.",
            discussion: "The pane joins the end of the tab's layout and keeps running after its parent ends. It still "
                + "reports to its parent. zen pane move --float turns it back. " + PaneTarget.thisPaneByDefault)

        @OptionGroup var connection: ConnectionOptions

        @OptionGroup var target: PaneTarget

        @Flag(help: "Show the pane's tab and focus it.")
        var focus = false

        var pane: ControlAddress.Pane? { target.pane }

        func run() throws {
            let args = ControlArgs(focus: focus ? true : nil, pane: pane)
            var client = try connection.client(for: .paneDock)
            client.replyTimeout = ControlClient.replyTimeout(for: .paneDock)
            let docked = try client.send(.paneDock, args, expecting: PaneBoundsResult.self)
            print(try JSONOutput.text(docked))
        }
    }
}
