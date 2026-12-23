import ArgumentParser
import ControlProtocol

extension PaneCommands {
    private static let answer =
        "Prints the tab's new layout as JSON. A float and a tab in Focus Mode refuse, and a drawer pane refuses a change "
        + "inside the layout. The user's focus stays where it is unless --focus is passed."

    struct Move: ParsableCommand {
        static let configuration = CommandConfiguration(
            abstract: "Move a pane in its tab's layout, or to another tab, a new tab, a drawer, Scratch or a "
                + "float.",
            discussion: "Pass one of --dir, --left-of, --right-of, --above, --below, --between, --swap, --edge, "
                + "--tab, --new-tab, --drawer, --scratch and --float. --tab can go with --drawer, --scratch or --edge to name another tab's. With "
                + "--left-of, --right-of, --above or --below it takes that half of the pane named. With --between it "
                + "goes on the divider between two neighbors. With --swap it trades places with a pane of its own tab. With --edge it takes that edge of the layout at full "
                + "height or width. With --dir it exchanges places with the pane beside it, joins the row or column beside it, or leaves its own, and refuses at the edge of the tab. With "
                + "--tab or --new-tab it joins the end of that tab's layout with its program still running, in the "
                + "same window and on the same machine, and prints that tab's layout. --tab with the own tab of a "
                + "drawer's or Scratch's pane moves it back to the layout. With --drawer it moves into that drawer and "
                + "shows it. With --scratch it moves into Scratch, which stays hidden unless --focus is passed. With --float "
                + "it moves to a float of the agent that started it, hidden unless --focus is passed, and closes with "
                + "that agent. A pane "
                + "already there takes the exact place this one left. A tab it empties closes. "
                + PaneCommands.answer)

        @OptionGroup var connection: ConnectionOptions

        @OptionGroup var target: PaneTarget

        @Option(help: "left, right, up or down.")
        var dir: PaneSide?

        @Option(help: "The pane to split, taking its left half.")
        var leftOf: ControlAddress.Pane?

        @Option(help: "The pane to split, taking its right half.")
        var rightOf: ControlAddress.Pane?

        @Option(help: "The pane to split, taking its top half.")
        var above: ControlAddress.Pane?

        @Option(help: "The pane to split, taking its bottom half.")
        var below: ControlAddress.Pane?

        @Option(parsing: .upToNextOption, help: "Two neighbor panes of a row or column, to go between them.")
        var between: [ControlAddress.Pane] = []

        @Option(help: "A pane of the same tab to trade places with.")
        var swap: ControlAddress.Pane?

        @Option(help: "left, right, up or down: that edge of the layout.")
        var edge: PaneSide?

        @Option(help: "The tab it moves to, as an address like w1.t3.")
        var tab: String?

        @Flag(help: "Move it to a new tab, in its own workspace unless --workspace names another.")
        var newTab = false

        @Option(help: "bottom or right: that drawer of its own tab, or of the one --tab names.")
        var drawer: ListResult.Drawer?

        @Flag(help: "Move it to Scratch of its own tab, or of the one --tab names.")
        var scratch = false

        @Flag(help: "Move it to a float of the agent that started it, while that agent runs.")
        var float = false

        @Option(help: "The workspace the new tab opens in: a folder, or a title.")
        var workspace: String?

        @Flag(help: "Show the pane and give it the keyboard.")
        var focus = false

        private var halves: [(pane: ControlAddress.Pane, side: PaneSide)] {
            [(leftOf, PaneSide.left), (rightOf, .right), (above, .up), (below, .down)].compactMap { pane, side in
                pane.map { ($0, side) }
            }
        }

        var args: ControlArgs {
            ControlArgs(
                workspace: workspace.map(CommandPath.workspace), tab: tab, focus: focus ? true : nil,
                pane: target.pane, newTab: newTab ? true : nil, float: float ? true : nil, edge: drawer, toward: dir,
                scratch: scratch ? true : nil, beside: halves.first?.pane, side: halves.first?.side,
                between: between.isEmpty ? nil : between, layoutEdge: edge, swap: swap)
        }

        func validate() throws {
            _ = try target.required()
            let toContainer = drawer != nil || scratch || tab != nil && edge == nil
            let ways = [dir != nil, !between.isEmpty, swap != nil, edge != nil, toContainer, newTab, float]
            guard ways.filter({ $0 }).count + halves.count == 1, drawer == nil || !scratch,
                tab == nil || toContainer || edge != nil
            else {
                throw ValidationError(
                    "Pass one of --dir, --left-of, --right-of, --above, --below, --between, --swap, --edge, --tab, "
                        + "--new-tab, --drawer, --scratch and --float.")
            }
            guard between.isEmpty || between.count == 2 else { throw ValidationError("--between takes two panes.") }
            guard workspace == nil || newTab else { throw ValidationError("--workspace goes with --new-tab.") }
        }

        // The app asks the terminal's server before it moves a pane to a float.
        func waiting(_ client: ControlClient) -> ControlClient {
            var client = client
            if float { client.replyTimeout = ControlClient.replyTimeout(for: .paneMove) }
            return client
        }

        func run() throws {
            let layout = try waiting(connection.client(for: .paneMove)).send(
                .paneMove, args, expecting: PaneLayoutResult.self)
            print(try JSONOutput.text(layout))
        }
    }

    struct Arrange: ParsableCommand {
        enum Flip: String, ExpressibleByArgument, CaseIterable {
            case vertical, horizontal
        }

        static let configuration = CommandConfiguration(
            abstract: "Flip or equalize the row or column that holds a pane.",
            discussion: "Pass one of --flip, --equalize and --equalize-all. " + PaneCommands.answer)

        @OptionGroup var connection: ConnectionOptions

        @OptionGroup var target: PaneTarget

        @Option(help: "vertical reverses the nearest column, horizontal the nearest row.")
        var flip: Flip?

        @Flag(help: "Give each member of the pane's row or column the same share.")
        var equalize = false

        @Flag(help: "Equalize every row and column in the tab.")
        var equalizeAll = false

        @Flag(help: "Show the pane and give it the keyboard.")
        var focus = false

        private var asked: [PaneArrangement] {
            [
                flip.map { $0 == .vertical ? .flipVertical : .flipHorizontal },
                equalize ? .equalize : nil, equalizeAll ? .equalizeAll : nil,
            ].compactMap(\.self)
        }

        var args: ControlArgs {
            ControlArgs(focus: focus ? true : nil, pane: target.pane, arrangement: asked.first)
        }

        func validate() throws {
            _ = try target.required()
            guard asked.count == 1 else {
                throw ValidationError("Pass one of --flip, --equalize and --equalize-all.")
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
