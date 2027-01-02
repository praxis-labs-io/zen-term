import Foundation
import TerminalKit
import ZenTermCore

// Main-thread only.
final class AgentStateTracker {
    // Long enough to outlast a dropped spinner frame, short enough that a real turn end still feels immediate.
    static let idleHold: TimeInterval = 0.7

    private struct Entry {
        var title = ""
        var restingTitle: String?
        var progress = AgentRules.clearedProgress
        var published: AgentSignalState = .idle
        var status: TerminalProgramStatus?
        var pendingIdleSince: Date?
        var reportsProgress = false
    }

    private var entries: [SurfaceID: Entry] = [:]
    private var busy = BusyFallWatch()
    private let clock: MainClock

    init(clock: MainClock) {
        self.clock = clock
    }

    // Kept for every pane, since a reattached agent repaints its title before anything names it an agent.
    func noteTitle(_ title: String, of id: SurfaceID) {
        entries[id, default: Entry()].title = title
        if !isWorkingTitle(title: title) { entries[id]?.restingTitle = title }
    }

    // Kept for every pane too, since an agent can report progress before anything names it.
    func noteProgress(_ progress: String, of id: SurfaceID) {
        entries[id, default: Entry()].progress = progress
        entries[id]?.reportsProgress = true
    }

    // An agent's exit drops its entry. A pane with no agent has no such exit, so its progress ends with its program.
    func trackProgress(isRunning: (SurfaceID) -> Bool) {
        for id in entries.filter(\.value.reportsProgress).keys where busy.fell(id, isBusy: isRunning(id)) {
            endProgress(of: id)
        }
    }

    func endProgress(of id: SurfaceID) {
        entries[id]?.progress = AgentRules.clearedProgress
        entries[id]?.reportsProgress = false
        busy.forget(id)
    }

    func noteStatus(_ status: TerminalProgramStatus?, of id: SurfaceID) {
        entries[id, default: Entry()].status = status
    }

    // A program that reports OSC 7501 owns its state, and the screen-reading fallbacks stand down.
    func status(of id: SurfaceID) -> TerminalProgramStatus? { entries[id]?.status }

    var reportingWork: Set<SurfaceID> { Set(entries.filter { $0.value.status?.state == .working }.keys) }

    func title(of id: SurfaceID) -> String { entries[id]?.title ?? "" }

    // The last title with no spinner of its own, whose task a working title repeats after its activity.
    func restingTitle(of id: SurfaceID) -> String? { entries[id]?.restingTitle }

    func progress(of id: SurfaceID) -> String { entries[id]?.progress ?? AgentRules.clearedProgress }

    func outcome(
        of id: SurfaceID, agentName: String?, hasParent: @autoclosure () -> Bool = false
    ) -> AgentStateEngine.Outcome {
        AgentStateEngine.evaluate(
            AgentRules.rules(for: agentName), title: title(of: id), progress: progress(of: id), status: status(of: id),
            hasParent: hasParent())
    }

    func publish(_ id: SurfaceID, _ outcome: AgentStateEngine.Outcome) -> AgentSignalState? {
        let next = outcome.state
        var entry = entries[id] ?? Entry()
        defer { entries[id] = entry }

        guard next != entry.published else {
            entry.pendingIdleSince = nil
            return nil
        }

        if entry.published == .working, next == .idle, outcome == .fallback {
            let started = entry.pendingIdleSince ?? clock.now
            entry.pendingIdleSince = started
            guard clock.now.timeIntervalSince(started) >= Self.idleHold else { return nil }
        }

        entry.pendingIdleSince = nil
        entry.published = next
        return next
    }

    func state(of id: SurfaceID) -> AgentSignalState {
        entries[id]?.published ?? .idle
    }

    // Claude clears its progress at launch, so an agent that reports none has its progress turned off.
    func reportsProgress(_ id: SurfaceID) -> Bool {
        entries[id]?.reportsProgress == true
    }

    func isHoldingIdle(_ id: SurfaceID) -> Bool {
        entries[id]?.pendingIdleSince != nil
    }

    // An agent that stopped goes quiet, so no later signal arrives to end the hold.
    func onIdleHoldEnd(of id: SurfaceID, _ recheck: @escaping () -> Void) {
        guard isHoldingIdle(id) else { return }
        _ = clock.schedule(after: Self.idleHold) { [weak self] in
            if self?.isHoldingIdle(id) == true { recheck() }
        }
    }

    func drop(_ id: SurfaceID) {
        entries[id] = nil
        busy.forget(id)
    }
}
