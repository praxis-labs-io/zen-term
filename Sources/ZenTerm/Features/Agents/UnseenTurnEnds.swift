import ServerKit
import TerminalKit

// Keeps each unseen turn end as a label on its pane's terminal, waits again on the ones a relaunch finds there, and
// answers one whose label another client takes off.
// Main-thread only.
final class UnseenTurnEnds {
    private let attention: AttentionStore
    private let isSeen: (SurfaceID) -> Bool
    private let label: (SurfaceID, _ turnUnseen: Bool) -> Void
    private let seenElsewhere: (SurfaceID) -> Void

    private var labeled: Set<SurfaceID> = []
    // Without it, this app's own earlier clear, heard late, would answer the turn end that came after it.
    private var confirmed: Set<SurfaceID> = []
    private var awaitingReport: Set<SurfaceID> = []
    // The server redelivers labels it read earlier, so only a pane's first ones can restore a turn end.
    private var settled: Set<SurfaceID> = []
    private var hasOnlyRested: [SurfaceID: Bool] = [:]

    init(
        attention: AttentionStore, isSeen: @escaping (SurfaceID) -> Bool,
        label: @escaping (SurfaceID, _ turnUnseen: Bool) -> Void, seenElsewhere: @escaping (SurfaceID) -> Void
    ) {
        self.attention = attention
        self.isSeen = isSeen
        self.label = label
        self.seenElsewhere = seenElsewhere
    }

    func labelsLoaded(_ id: SurfaceID, turnUnseen: Bool) {
        guard settled.insert(id).inserted, turnUnseen else { return }
        labeled.insert(id)
        confirmed.insert(id)
        awaitingReport.insert(id)
        restoreIfReported(id)
        answerPanesInView()
    }

    func labelsChanged(_ id: SurfaceID, _ labels: [String: String]) {
        guard labeled.contains(id) else { return }
        guard labels[ServerLabel.turnUnseen] != "true" else {
            confirmed.insert(id)
            return
        }
        guard confirmed.contains(id) else { return }
        awaitingReport.remove(id)
        if attention.agentWait(of: id) == .turnEnd { seenElsewhere(id) }
        syncLabels()
    }

    func reported(_ id: SurfaceID, _ state: TerminalProgramStatus.State) {
        let rests = AgentStateEngine.state(of: state) == .idle
        hasOnlyRested[id] = rests && hasOnlyRested[id] != false
        restoreIfReported(id)
    }

    func answerPanesInView() {
        let inView = awaitingReport.filter(isSeen)
        guard !inView.isEmpty else { return }
        awaitingReport.subtract(inView)
        syncLabels()
    }

    func syncLabels() {
        let waiting = attention.turnEnds
        for id in waiting.subtracting(labeled) {
            labeled.insert(id)
            settled.insert(id)
            label(id, true)
        }
        for id in labeled.subtracting(waiting).subtracting(awaitingReport) {
            labeled.remove(id)
            confirmed.remove(id)
            label(id, false)
        }
    }

    func agentEnded(_ id: SurfaceID) {
        awaitingReport.remove(id)
        hasOnlyRested[id] = nil
        syncLabels()
    }

    // A released pane's terminal can outlive it, so its label stays for the pane that shows it next.
    func forget(_ id: SurfaceID) {
        labeled.remove(id)
        confirmed.remove(id)
        awaitingReport.remove(id)
        settled.remove(id)
        hasOnlyRested[id] = nil
    }

    private func restoreIfReported(_ id: SurfaceID) {
        guard let rested = hasOnlyRested[id], awaitingReport.remove(id) != nil else { return }
        if rested { attention.endTurn(id, seen: isSeen(id)) }
        syncLabels()
    }
}
