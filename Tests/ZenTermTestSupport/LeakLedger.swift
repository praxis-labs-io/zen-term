import Foundation
import Synchronization
import Testing

// Names the test behind each new surface and process launch: by task-local first, by os_activity id second.
final class LeakLedger: Sendable {
    static let shared = LeakLedger()

    struct Origin {
        let blame: LeakBlame
        let endedTest: String?
    }

    private struct State {
        var nextID = 0
        var names: [Int: String] = [:]
        var open: Set<Int> = []
        var byActivity: [UInt64: Int] = [:]
        var unattributed: Set<LeakBlame> = []
        var processes: [LeakBlame: Set<pid_t>] = [:]
    }

    private let state = Mutex(State())

    @TaskLocal static var currentScope: Int?

    func open(_ name: String, activity: UInt64) -> Int {
        state.withLock {
            $0.nextID += 1
            $0.names[$0.nextID] = name
            $0.open.insert($0.nextID)
            $0.byActivity[activity] = $0.nextID
            return $0.nextID
        }
    }

    // The blames whose last suspect just ended, each with its process launches.
    func close(_ scope: Int) -> [(blame: LeakBlame, processes: Set<pid_t>)] {
        state.withLock { state in
            state.open.remove(scope)
            let due = state.unattributed.filter { $0.suspects.isDisjoint(with: state.open) }
            state.unattributed.subtract(due)
            return ([LeakBlame(suspects: [scope], isAttributed: true)] + due).map {
                ($0, state.processes.removeValue(forKey: $0) ?? [])
            }
        }
    }

    func names(of blame: LeakBlame) -> String {
        state.withLock { state in blame.suspects.sorted().compactMap { state.names[$0] }.joined(separator: ", ") }
    }

    func originOfNewThing() -> Origin? {
        let activity = TestActivity.currentID
        return state.withLock { state in
            if let scope = Self.currentScope ?? state.byActivity[activity] {
                return Origin(
                    blame: LeakBlame(suspects: [scope], isAttributed: true),
                    endedTest: state.open.contains(scope) ? nil : state.names[scope])
            }
            guard !state.open.isEmpty else { return nil }
            let blame = LeakBlame(suspects: state.open, isAttributed: false)
            state.unattributed.insert(blame)
            return Origin(blame: blame, endedTest: nil)
        }
    }

    func record(process: pid_t, command: String) {
        guard let origin = originOfNewThing() else { return }
        if let test = origin.endedTest {
            Issue.record("\(test) launched \(command) after it ended")
            return
        }
        state.withLock { _ = $0.processes[origin.blame, default: []].insert(process) }
    }
}
