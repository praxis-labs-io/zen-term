import Darwin
import Foundation

// Never ties a session to a surface: a guess could adopt a sibling's session and kill a live pane.
final class ShellSessionLedger {
    static let shared = ShellSessionLedger()

    let worker = DispatchQueue(label: "com.drucial.zenterm.shell-session-ledger", qos: .utility)

    private let lock = NSLock()
    private var known: Set<pid_t> = []

    private var watches: [pid_t: DispatchSourceProcess] = [:]
    private var recordedLeaderChildrenThisTurn = false

    private let sampleLock = NSLock()
    private var sampleDeadline: Date?

    var isEmpty: Bool {
        lock.lock()
        defer { lock.unlock() }
        return known.isEmpty
    }

    func record(_ sessions: Set<pid_t>) {
        lock.lock()
        let fresh = sessions.subtracting(known)
        known.formUnion(sessions)
        for pid in fresh {
            watches[pid] = makeWatch(for: pid)
        }
        lock.unlock()
    }

    func recordLeaderChildrenOncePerTurn(
        foregroundSession: pid_t? = nil,
        parent: (pid_t) -> pid_t? = LocalForeground.system.parent,
        walk: () -> Set<pid_t> = ShellSession.leaderChildren
    ) {
        if let foregroundSession, parent(foregroundSession) == getpid() {
            record([foregroundSession])
        }
        guard Thread.isMainThread else { return record(walk()) }
        guard !recordedLeaderChildrenThisTurn else { return }
        recordedLeaderChildrenThisTurn = true
        DispatchQueue.main.async { self.recordedLeaderChildrenThisTurn = false }
        record(walk())
    }

    private func makeWatch(for pid: pid_t) -> DispatchSourceProcess {
        let source = DispatchSource.makeProcessSource(
            identifier: pid, eventMask: .exit,
            queue: DispatchQueue.global(qos: .userInitiated))
        source.setEventHandler { ShellSessionReaper.shared.scheduleSweep() }
        source.resume()
        return source
    }

    // libghostty forks the shell after `ghostty_surface_new` returns, so one snapshot finds nothing.
    func sample(for duration: TimeInterval, every interval: TimeInterval) {
        let deadline = Date().addingTimeInterval(duration)
        sampleLock.lock()
        if let existing = sampleDeadline {
            sampleDeadline = max(existing, deadline)
            sampleLock.unlock()
            return
        }
        sampleDeadline = deadline
        sampleLock.unlock()

        worker.async {
            while true {
                self.record(ShellSession.leaderChildren())
                Thread.sleep(forTimeInterval: interval)
                self.sampleLock.lock()
                guard let until = self.sampleDeadline, Date() < until else {
                    self.sampleDeadline = nil
                    self.sampleLock.unlock()
                    return
                }
                self.sampleLock.unlock()
            }
        }
    }

    // Only safe once every surface is torn down; otherwise it kills a live pane's session.
    func takeAll() -> [pid_t] {
        lock.lock()
        defer { lock.unlock() }
        let all = Array(known)
        known.removeAll()
        for watch in watches.values { watch.cancel() }
        watches.removeAll()
        return all
    }

    // Candidates are read before the walk so a session recorded mid-walk is never judged against it.
    func takeOrphans() -> [pid_t] {
        lock.lock()
        let candidates = known
        lock.unlock()
        let exited = ShellSession.orphaned(among: candidates)
        guard !exited.isEmpty else { return [] }

        lock.lock()
        defer { lock.unlock() }
        let orphans = exited.filter { known.contains($0) }
        known.subtract(orphans)
        for pid in orphans {
            watches.removeValue(forKey: pid)?.cancel()
        }
        return orphans
    }
}
