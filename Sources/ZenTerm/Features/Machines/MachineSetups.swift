// The machine setups that outlive their cards, and the line their prompts wait in. One card shows at a time, in
// whichever window is the host.
@MainActor
final class MachineSetups {
    struct Host {
        // Calls `closed` once the card is gone, whoever took it down.
        let present: (_ setup: MachineSetup, _ closed: @escaping () -> Void) -> Void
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

    // One that failed or was cancelled stays, so `start` can try it again.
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

    // Nil while no window can show a card. The prompts wait for the next host.
    func move(to host: Host?) {
        closeCard()
        self.host = host
        showNext()
    }

    // A card its window took down for something else comes back here, or with the next change in the line.
    func showNext() {
        guard shown == nil, let host, let next = waiting.first else { return }
        tickets += 1
        let ticket = tickets
        shown = Shown(setup: next, ticket: ticket)
        host.present(next) { [weak self] in
            if self?.shown?.ticket == ticket { self?.shown = nil }
        }
    }

    private func changed(_ setup: MachineSetup) {
        if setup.state.needsPerson {
            if !waiting.contains(where: { $0 === setup }) { waiting.append(setup) }
        } else {
            waiting.removeAll { $0 === setup }
            if shown?.setup === setup { closeCard() }
        }
        if case .done = setup.state { held.removeAll { $0.setup === setup } }
        showNext()
    }

    private func closeCard() {
        guard shown != nil else { return }
        shown = nil
        host?.close()
    }
}
