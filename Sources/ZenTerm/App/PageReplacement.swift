import ControlProtocol

// Whether a page may take the place of the pane a drawer or Scratch holds. Both follow one rule.
struct PageReplacement {
    let held: Int
    // Who opened the page held there, nil when it holds a terminal.
    let owner: PageCallerScope.Ownership?
    let container: SinglePaneContainer
    let request: ControlRequest

    func refusal(scope: PageCallerScope?, inCallersTab: Bool, stakes: () -> CloseStakes?) -> ControlError? {
        callerRefusal
            ?? scope?.replacementRefusal(in: container, owner: owner, inCallersTab: inCallersTab)
            ?? programRefusal(stakes)
    }

    // Closing the caller's own pane would close the page it opened, and a relayed caller reaches only pages it opened.
    private var callerRefusal: ControlError? {
        let caller = request.caller
        if caller?.pane == nil, request.args.pane == nil {
            return ControlError(
                .badRequest,
                "A page in \(container.name) would replace what it holds. Name a pane of the tab with --pane: outside a "
                    + "pane, zen has no tab of its own.")
        }
        if owner == nil, held == caller?.pane {
            return ControlError(
                .refused,
                container.isScratch
                    ? "This pane is in Scratch, so a page there would end it. Open the page in a drawer."
                    : "This pane is \(container.name), so a page there would end it. Open the page in the other drawer."
            )
        }
        if caller?.terminal != nil, owner == nil || owner?.opener != caller?.pane {
            return ControlError(
                .refused,
                "From another machine, a page replaces only a page its pane opened, and \(container.name) holds "
                    + "another pane.")
        }
        return nil
    }

    private func programRefusal(_ stakes: () -> CloseStakes?) -> ControlError? {
        guard request.args.force != true, owner == nil, let stakes = stakes(), stakes.needsForce else { return nil }
        return stakes.refusal(closing: container.name)
    }
}
