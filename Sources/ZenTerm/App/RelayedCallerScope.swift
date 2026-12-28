import ControlProtocol

// What a pane reaches when its terminal runs on another machine and its request came through ZenTerm Server: a page
// it opens, and the pages it opened. The relay carries any process on that machine.
enum RelayedCallerScope {
    static let pageCommands: Set<ControlCommand> = [
        .pageNavigate, .pageRead, .pageEval, .pageConsole, .pageWait, .paneSnapshot, .pageResize,
        .paneClose,
    ]

    // `targetParent` is the parent of the page `pane` names, nil when it names no page.
    static func refusal(of cmd: ControlCommand, pane: ControlAddress.Pane?, targetParent: Int?, caller: Int)
        -> ControlError?
    {
        if cmd == .pageOpen {
            guard pane == nil else {
                return ControlError(.refused, "From another machine, a page opens beside the pane that asks for it.")
            }
            return nil
        }
        guard pageCommands.contains(cmd) else {
            return ControlError(
                .refused,
                "From another machine, zen reaches only the pages its pane opened: open, navigate, read, eval, "
                    + "console, wait, snapshot, resize and close.")
        }
        guard pane != nil, targetParent == caller else {
            return ControlError(.notFound, "\(named(pane)) is not a page this pane opened.")
        }
        return nil
    }

    private static func named(_ pane: ControlAddress.Pane?) -> String {
        switch pane {
        case .token(let token)?: "Pane \(token)"
        case .name(let name)?: "Pane \(name)"
        case nil: "This pane"
        }
    }
}
