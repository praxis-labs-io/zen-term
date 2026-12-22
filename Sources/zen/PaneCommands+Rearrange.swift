import ArgumentParser
import ControlProtocol

extension PaneCommands {
    private static let answer =
        "Prints the tab's new layout as JSON. A drawer, a float and a tab in Focus Mode refuse. The user's focus stays "
        + "where it is unless --focus is passed."

    struct Move: ParsableCommand {
        static let configuration = CommandConfiguration(
            abstract: "Move a pane one step left, right, up or down in its tab's layout.",
            discussion: "It exchanges places with the pane beside it, joins the row or column beside it, or leaves its "
                + "own. Refuses at the edge of the tab. " + PaneCommands.answer)

        @OptionGroup var connection: ConnectionOptions

        @OptionGroup var target: PaneTarget

        @Option(help: "left, right, up or down.")
        var dir: PaneSide

        @Flag(help: "Show the pane and give it the keyboard.")
        var focus = false

        var args: ControlArgs { ControlArgs(focus: focus ? true : nil, pane: target.pane, toward: dir) }

        func validate() throws { _ = try target.required() }

        func run() throws {
            let layout = try connection.client(for: .paneMove).send(
                .paneMove, args, expecting: PaneLayoutResult.self)
            print(try JSONOutput.text(layout))
        }
    }

    struct Arrange: ParsableCommand {
        enum Flip: String, ExpressibleByArgument, CaseIterable {
            case vertical, horizontal
        }

        static let configuration = CommandConfiguration(
            abstract: "Flip, rotate or equalize the row or column that holds a pane.",
            discussion: "Pass one of --flip, --rotate, --equalize and --equalize-all. " + PaneCommands.answer)

        @OptionGroup var connection: ConnectionOptions

        @OptionGroup var target: PaneTarget

        @Option(help: "vertical reverses the nearest column, horizontal the nearest row.")
        var flip: Flip?

        @Flag(help: "Turn the pane's row into a column, or its column into a row.")
        var rotate = false

        @Flag(help: "Give each member of the pane's row or column the same share.")
        var equalize = false

        @Flag(help: "Equalize every row and column in the tab.")
        var equalizeAll = false

        @Flag(help: "Show the pane and give it the keyboard.")
        var focus = false

        private var asked: [PaneArrangement] {
            [
                flip.map { $0 == .vertical ? .flipVertical : .flipHorizontal }, rotate ? .rotate : nil,
                equalize ? .equalize : nil, equalizeAll ? .equalizeAll : nil,
            ].compactMap(\.self)
        }

        var args: ControlArgs {
            ControlArgs(focus: focus ? true : nil, pane: target.pane, arrangement: asked.first)
        }

        func validate() throws {
            _ = try target.required()
            guard asked.count == 1 else {
                throw ValidationError("Pass one of --flip, --rotate, --equalize and --equalize-all.")
            }
        }

        func run() throws {
            let layout = try connection.client(for: .paneArrange).send(
                .paneArrange, args, expecting: PaneLayoutResult.self)
            print(try JSONOutput.text(layout))
        }
    }
}

extension PaneSide: ExpressibleByArgument {}
