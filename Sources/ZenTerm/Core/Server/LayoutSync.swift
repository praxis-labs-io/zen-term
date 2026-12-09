import AppLog
import Foundation
import TerminalKit

// One sync slot and recorder per machine, each writing only that machine's workspaces to that machine's document.
final class LayoutSync {
    struct Documents {
        let read: (String?) async throws -> StoredDocument
        let write: (String?, Data, UInt64) async throws -> UInt64
    }

    nonisolated struct Restored: Sendable {
        let storedSchema: Int?
        let seed: LayoutSyncSlot.Seed?
    }

    // What a launch shows: this Mac's document, and each other machine's from this Mac's copy.
    nonisolated struct Launch: Sendable {
        var local = LayoutDocument(workspaces: [])
        var elsewhere: [LayoutRestore.MachineWorkspaces] = []
        var restored: [String?: Restored] = [:]
    }

    private struct Sync {
        let slot: LayoutSyncSlot
        let recorder: LayoutRecorder
    }

    private let documents: Documents
    private let capture: (String?) -> LayoutDocument
    private let keepCopy: (String, Data, UInt64) -> Void
    private let clock: MainClock
    private var syncs: [String?: Sync] = [:]
    private var states: [String: TerminalKit.Machine.State] = [:]
    private var isFinished = false

    // `capture` gives a machine's workspaces, nil for this Mac's, with addresses as this Mac's server names them.
    init(
        documents: Documents, restored: [String?: Restored], clock: MainClock = TimerClock(),
        capture: @escaping (String?) -> LayoutDocument, keepCopy: @escaping (String, Data, UInt64) -> Void
    ) {
        self.documents = documents
        self.capture = capture
        self.keepCopy = keepCopy
        self.clock = clock
        for (machine, restored) in restored { add(machine, restored) }
        if syncs[nil] == nil { add(nil, Restored(storedSchema: nil, seed: nil)) }
    }

    nonisolated static func launch(local: StoredDocument?, copies: [LayoutCopies.Copy]) -> Launch {
        var launch = Launch()
        switch local?.json.map(LayoutDocument.read) {
        case .document(let read)?:
            launch.local = read
            launch.restored[nil] = Restored(
                storedSchema: read.schema, seed: LayoutSyncSlot.Seed(document: read, version: local?.version))
            if read.workspaces.isEmpty { Log.info("layout document holds no workspaces", category: .workspace) }
        case .newer(let schema)?: launch.restored[nil] = Restored(storedSchema: schema, seed: nil)
        case .unreadable?: break
        case nil: Log.info("no layout document to restore", category: .workspace)
        }
        var shown = Set(launch.local.workspaces.map(\.key))
        for copy in copies {
            switch LayoutDocument.read(copy.json) {
            case .document(let read):
                let workspaces = read.qualified(by: copy.machine).workspaces.filter { shown.insert($0.key).inserted }
                launch.elsewhere.append(LayoutRestore.MachineWorkspaces(machine: copy.machine, workspaces: workspaces))
                launch.restored[copy.machine] = Restored(
                    storedSchema: read.schema, seed: LayoutSyncSlot.Seed(document: read, version: copy.version))
            case .newer(let schema): launch.restored[copy.machine] = Restored(storedSchema: schema, seed: nil)
            case .unreadable: continue
            }
        }
        return launch
    }

    func layoutChanged() {
        for sync in syncs.values { sync.recorder.layoutChanged() }
    }

    @discardableResult
    func machinesChanged(_ machines: [TerminalKit.Machine]) -> Task<Void, Never>? {
        var rereads: [Task<Void, Never>] = []
        for machine in machines {
            let was = states[machine.name]
            states[machine.name] = machine.state
            if syncs[machine.name] == nil { add(machine.name, Restored(storedSchema: nil, seed: nil)) }
            if machine.state == .connected, was != .connected, let reread = refresh(machine.name) {
                rereads.append(reread)
            }
        }
        return Self.all(rereads)
    }

    // A change at the version this Mac holds is the echo of its own write.
    @discardableResult
    func documentChanged(_ change: DocumentChange) -> Task<Void, Never>? {
        guard change.name == LayoutDocument.name, let sync = syncs[change.machine] else { return nil }
        guard sync.slot.version.map({ change.version > $0 }) ?? true else { return nil }
        return refresh(change.machine)
    }

    @discardableResult
    func documentsMissed() -> Task<Void, Never>? {
        let reachable = syncs.keys.filter { machine in
            machine.map { states[$0] ?? .connected } ?? .connected == .connected
        }
        return Self.all(reachable.compactMap(refresh))
    }

    var pendingWrite: Task<Void, Never>? {
        Self.all(syncs.values.compactMap(\.recorder.pendingWrite))
    }

    func finish(within timeout: TimeInterval, then completion: @escaping () -> Void) {
        isFinished = true
        let finished = DispatchGroup()
        for sync in syncs.values {
            finished.enter()
            sync.recorder.finish(within: timeout) { finished.leave() }
        }
        finished.notify(queue: .main, execute: completion)
    }

    // A machine this Mac showed nothing of starts from an empty base, so its first write never removes what it holds.
    private func add(_ machine: String?, _ restored: Restored) {
        let documents = documents
        let seed =
            restored.seed
            ?? machine.map { _ in LayoutSyncSlot.Seed(document: LayoutDocument(workspaces: []), version: nil) }
        let slot = LayoutSyncSlot(
            seed: seed, read: { try await documents.read(machine) },
            write: { json, version in try await documents.write(machine, json, version) },
            onStored: { [weak self] json, version in
                if let machine { self?.keepCopy(machine, json, version) }
            })
        let capture = capture
        let seedCore = seed?.document.core
        let recorder = LayoutRecorder(
            clock: clock, storedSchema: restored.storedSchema, written: machine == nil ? nil : seed?.document,
            capture: { [weak slot] in
                let shown = capture(machine)
                guard let machine else { return shown }
                return shown.bare(on: machine, core: slot?.stored?.core ?? seedCore)
            },
            save: slot.save)
        syncs[machine] = Sync(slot: slot, recorder: recorder)
    }

    private func refresh(_ machine: String?) -> Task<Void, Never>? {
        guard !isFinished, let slot = syncs[machine]?.slot else { return nil }
        return Task {
            do {
                try await slot.refresh()
            } catch {
                Log.info("layout document of \(machine ?? "this Mac") not reread: \(error)", category: .workspace)
            }
        }
    }

    private static func all(_ tasks: [Task<Void, Never>]) -> Task<Void, Never>? {
        guard !tasks.isEmpty else { return nil }
        return Task {
            for task in tasks { await task.value }
        }
    }
}
