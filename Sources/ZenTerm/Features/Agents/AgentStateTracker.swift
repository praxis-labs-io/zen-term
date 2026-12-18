import Foundation
import TerminalKit

// Main-thread only.
final class AgentStateTracker {
    // Long enough to outlast a dropped spinner frame, short enough that a real turn end still feels immediate.
    static let idleHold: TimeInterval = 0.7

    private struct Entry {
        var title = ""
        var shellTitle: String?
        var progress = AgentRules.clearedProgress
        var published: AgentSignalState = .idle
        var status: TerminalProgramStatus?
        var pendingIdleSince: Date?
        var reportsProgress = false
    }

    private var entries: [SurfaceID: Entry] = [:]
    private let clock: MainClock

    init(clock: MainClock) {
        self.clock = clock
    }

    // Kept for every pane, since a reattached agent repaints its title before anything names it an agent.
    func noteTitle(_ title: String, of id: SurfaceID, byShell: Bool = false) {
        entries[id, default: Entry()].title = title
        if byShell, entries[id]?.status == nil { entries[id]?.shellTitle = title }
    }

    func noteProgress(_ progress: String, of id: SurfaceID) {
        entries[id, default: Entry()].progress = progress
        entries[id]?.reportsProgress = true
    }

    func noteStatus(_ status: TerminalProgramStatus?, of id: SurfaceID) {
        entries[id, default: Entry()].status = status
    }

    // A program that reports OSC 7501 owns its state, and the screen-reading fallbacks stand down.
    func status(of id: SurfaceID) -> TerminalProgramStatus? { entries[id]?.status }

    func title(of id: SurfaceID) -> String { entries[id]?.title ?? "" }

    // The command line or folder the shell titled the pane with, which an agent that sets no title leaves there.
    func shellTitle(of id: SurfaceID) -> String? { entries[id]?.shellTitle }

    func progress(of id: SurfaceID) -> String { entries[id]?.progress ?? AgentRules.clearedProgress }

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
    }
}
