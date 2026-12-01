import AppKit

extension WindowController {
    func observeUpdateFlow() {
        if let updateFlowObserver { NotificationCenter.default.removeObserver(updateFlowObserver) }
        updateFlowObserver = nil
        if let updateFlow {
            updateFlowObserver = NotificationCenter.default.addObserver(
                forName: .updateFlowDidChange, object: updateFlow, queue: nil
            ) { [weak self] _ in
                MainActor.assumeIsolated { self?.renderUpdate() }
            }
        }
        renderUpdate()
    }

    func renderUpdate() {
        let state = updateFlow.flatMap(UpdateCardView.State.init)
        renderUpdateCard(state)
        showCollapsedUpdateStatus(state)
        guard let notes = updateNotes else { return }
        if let state { notes.update(to: state) } else { closeUpdateNotes() }
    }

    private func renderUpdateCard(_ state: UpdateCardView.State?) {
        let column = sidebarColumn
        guard let state, let flow = updateFlow else {
            column.showUpdateCard(nil)
            return
        }
        if let card = column.updateCard {
            card.update(to: state)
            return
        }
        var actions = UpdateCardView.Actions()
        actions.install = { [weak flow] in flow?.install() }
        actions.later = { [weak flow] in flow?.later() }
        actions.relaunch = { [weak flow] in flow?.relaunch() }
        actions.openNotes = { [weak self] in self?.openUpdateNotes() }
        column.showUpdateCard(UpdateCardView(state: state, actions: actions))
    }

    func openUpdateNotes() {
        guard let flow = updateFlow, let state = UpdateCardView.State(flow) else { return }
        let notes = UpdateNotesOverlay(
            flow: flow, state: state, openLink: { NSWorkspace.shared.open($0) },
            onClose: { [weak self] in self?.closeUpdateNotes() })
        presentUpdateNotes(notes)
    }
}
