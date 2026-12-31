// The machine setups that outlive their cards, and the line their prompts wait in. One card shows at a time, in
// whichever window is the host.
@MainActor
final class MachineSetups {
    struct Host {
        // False while the window can't show a card, until `showNext` asks again. Calls `closed` as the card leaves,
        // whoever took it down.
        let present: (_ setup: MachineSetup, _ closed: @escaping () -> Void) -> Bool
        let close: () -> Void
    }

    private struct Held {
        let setup: MachineSetup
        let observation: MachineSetup.Observation
    }

    private struct Shown {
        let setup: MachineSetup
        let ticket: Int
    }

    private var held: [Held] = []
    private var waiting: [MachineSetup] = []
    private var host: Host?
    private var shown: Shown?
    private var tickets = 0

    // An ended one stays until it is released, so `start` can retry it and what an added machine needs isn't lost.
    var setups: [MachineSetup] { held.map(\.setup) }

    func hold(_ setup: MachineSetup) {
        guard !held.contains(where: { $0.setup === setup }) else { return }
        let observation = setup.observe { [weak self, weak setup] _ in
            guard let self, let setup else { return }
            self.changed(setup)
        }
        held.append(Held(setup: setup, observation: observation))
        changed(setup)
    }

    func release(_ setup: MachineSetup) {
        held.removeAll { $0.setup === setup }
        leaveLine(setup)
        showNext()
    }

    // Nil while there is no window to ask in. The prompts wait for the next host.
    func move(to host: Host?) {
        closeCard()
        self.host = host
        showNext()
    }

    // A window calls it once it is free to show a card.
    func showNext() {
        guard shown == nil, let host, let next = waiting.first else { return }
        tickets += 1
        let ticket = tickets
        shown = Shown(setup: next, ticket: ticket)
        let isShown = host.present(next) { [weak self] in
            if self?.shown?.ticket == ticket { self?.shown = nil }
        }
        if !isShown { shown = nil }
    }

    private func changed(_ setup: MachineSetup) {
        if setup.state.needsPerson {
            if !waiting.contains(where: { $0 === setup }) { waiting.append(setup) }
        } else {
            leaveLine(setup)
        }
        showNext()
    }

    private func leaveLine(_ setup: MachineSetup) {
        waiting.removeAll { $0 === setup }
        if shown?.setup === setup { closeCard() }
    }

    private func closeCard() {
        guard shown != nil else { return }
        shown = nil
        host?.close()
    }
}
