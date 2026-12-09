import AppKit

// What a key or a paste the person sends into a pane does to the draft at its prompt.
struct PaneDraftInput {
    let agents: AgentRoster
    let agentStates: AgentStateTracker

    // While an input method composes in the pane's view, only it knows what a key leaves at the prompt.
    func keyEdit(_ event: NSEvent, into surface: SurfaceID, view: NSView?) -> DraftEdit {
        if answersPrompt(surface) { return .none }
        let composing = (view as? NSTextInputClient)?.hasMarkedText() == true
        return DraftEdit(event, composing: composing, stash: AgentRules.draftStash(for: agents.live(surface)?.name))
    }

    func pasteEdit(into surface: SurfaceID) -> DraftEdit {
        answersPrompt(surface) ? .none : .addUnknown
    }

    // A key or paste into a blocked agent answers its prompt, so it neither starts the draft nor sends it.
    private func answersPrompt(_ surface: SurfaceID) -> Bool {
        if case .blocked = agentStates.status(of: surface)?.state { return true }
        return false
    }
}
