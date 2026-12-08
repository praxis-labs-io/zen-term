import AppKit

// What a window shows of the update flow: the sidebar card, the collapsed sidebar's button and the notes page.
@MainActor
protocol UpdateDisplay: AnyObject {
    var updateCard: UpdateCardView? { get }
    func showUpdateCard(_ card: UpdateCardView?)
    func showCollapsedUpdateStatus(_ state: UpdateCardView.State?)
    var updateNotes: UpdateNotesOverlay? { get }
    func presentUpdateNotes(_ overlay: UpdateNotesOverlay)
    func closeUpdateNotes()
}

// Keeps one window's update surfaces on the flow's current offer.
@MainActor
final class UpdatePresenter {
    private let flow: UpdateFlow
    private weak var display: UpdateDisplay?
    private let openLink: (URL) -> Void
    private var observer: NSObjectProtocol?

    init(flow: UpdateFlow, display: UpdateDisplay, openLink: @escaping (URL) -> Void) {
        self.flow = flow
        self.display = display
        self.openLink = openLink
        observer = NotificationCenter.default.addObserver(
            forName: .updateFlowDidChange, object: flow, queue: nil
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.render() }
        }
        render()
    }

    isolated deinit {
        if let observer { NotificationCenter.default.removeObserver(observer) }
    }

    func openNotes() {
        guard let display, let state = UpdateCardView.State(flow) else { return }
        let notes = UpdateNotesOverlay(
            flow: flow, state: state, openLink: openLink, onClose: { [weak display] in display?.closeUpdateNotes() })
        display.presentUpdateNotes(notes)
    }

    private func render() {
        guard let display else { return }
        let state = UpdateCardView.State(flow)
        renderCard(state, on: display)
        display.showCollapsedUpdateStatus(state)
        guard let notes = display.updateNotes else { return }
        if let state { notes.update(to: state) } else { display.closeUpdateNotes() }
    }

    private func renderCard(_ state: UpdateCardView.State?, on display: UpdateDisplay) {
        guard let state else { return display.showUpdateCard(nil) }
        if let card = display.updateCard { return card.update(to: state) }
        var actions = UpdateCardView.Actions()
        actions.install = { [weak flow] in flow?.install() }
        actions.later = { [weak flow] in flow?.later() }
        actions.openNotes = { [weak self] in self?.openNotes() }
        display.showUpdateCard(UpdateCardView(state: state, actions: actions))
    }
}
