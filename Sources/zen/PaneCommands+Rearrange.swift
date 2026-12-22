import ArgumentParser
import ControlProtocol

extension PaneCommands {
    private static let answer =
        "Prints the tab's new layout as JSON. A float and a tab in Focus Mode refuse, and a drawer pane refuses a change "
        + "inside the layout. The user's focus stays where it is unless --focus is passed."

    struct Move: ParsableCommand {
        static let configuration = CommandConfiguration(
            abstract: "Move a pane one step in its tab's layout, or to another tab, a new tab, a drawer or Scratch.",
            discussion: "Pass one of --dir, --tab, --new-tab, --drawer and --scratch. --tab can go with --drawer or "
                + "--scratch to name another tab's. With --dir it exchanges places with the pane beside "
                + "it, joins the row or column beside it, or leaves its own, and refuses at the edge of the tab. With "
                + "--tab or --new-tab it joins the end of that tab's layout with its program still running, in the "
                + "same window and on the same machine, and prints that tab's layout. --tab with the own tab of a "
                + "drawer's or Scratch's pane moves it back to the layout. With --drawer it moves into that drawer and "
                + "shows it. With --scratch it moves into Scratch, which stays hidden unless --focus is passed. A pane "
                + "already there takes the exact place this one left. A tab it empties closes. "
                + PaneCommands.answer)

        @OptionGroup var connection: ConnectionOptions

        @OptionGroup var target: PaneTarget

        @Option(help: "left, right, up or down.")
        var dir: PaneSide?

        @Option(help: "The tab it moves to, as an address like w1.t3.")
        var tab: String?

        @Flag(help: "Move it to a new tab, in its own workspace unless --workspace names another.")
        var newTab = false

        @Option(help: "bottom or right: that drawer of its own tab, or of the one --tab names.")
        var drawer: ListResult.Drawer?

        @Flag(help: "Move it to Scratch of its own tab, or of the one --tab names.")
        var scratch = false

        @Option(help: "The workspace the new tab opens in: a folder, or a title.")
        var workspace: String?

        @Flag(help: "Show the pane and give it the keyboard.")
        var focus = false

        @Flag(help: "Move the last pane out of a tab that has a drawer or Scratch running, which ends them.")
        var force = false

        var args: ControlArgs {
            ControlArgs(
                workspace: workspace.map(CommandPath.workspace), tab: tab, focus: focus ? true : nil,
                force: force ? true : nil, pane: target.pane, newTab: newTab ? true : nil, edge: drawer, toward: dir,
                scratch: scratch ? true : nil)
        }

        func validate() throws {
            _ = try target.required()
            guard [dir != nil, tab != nil || drawer != nil || scratch, newTab].filter({ $0 }).count == 1,
                drawer == nil || !scratch
            else {
                throw ValidationError("Pass one of --dir, --tab, --new-tab, --drawer and --scratch.")
            }
            guard workspace == nil || newTab else { throw ValidationError("--workspace goes with --new-tab.") }
        }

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
