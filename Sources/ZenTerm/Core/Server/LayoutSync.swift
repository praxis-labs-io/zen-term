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
        var machineID: String?
    }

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
    // A slot belongs to one machine, so a machine that takes a removed one's name never inherits its version or base.
    private var ids: [String: String] = [:]
    private var isFinished = false
    // Machines whose document a newer app wrote, which this Mac neither shows nor writes.
    private(set) var newerLayouts: Set<String> = [] {
        didSet { if newerLayouts != oldValue { onNewerLayoutsChanged() } }
    }
    var onNewerLayoutsChanged: () -> Void = {}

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
        for copy in copies where launch.restored[copy.machine] == nil {
            switch LayoutDocument.read(copy.json) {
            case .document(let read):
                let workspaces = read.qualified(by: copy.machine).workspaces.filter { shown.insert($0.key).inserted }
                let kept = Set(workspaces.map(\.key))
                let visible = LayoutDocument(
                    workspaces: read.workspaces.filter { kept.contains($0.key) }, core: read.core)
                launch.elsewhere.append(LayoutRestore.MachineWorkspaces(machine: copy.machine, workspaces: workspaces))
                launch.restored[copy.machine] = Restored(
                    storedSchema: read.schema,
                    seed: LayoutSyncSlot.Seed(document: read, version: copy.version, shown: visible),
                    machineID: copy.machineID)
            case .newer(let schema):
                launch.restored[copy.machine] = Restored(storedSchema: schema, seed: nil, machineID: copy.machineID)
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
        let listed = Dictionary(machines.map { ($0.name, $0.id) }) { first, _ in first }
        let gone = syncs.keys.compactMap { $0 }.filter { name in
            listed[name] == nil || ids[name].map { $0 != listed[name] } == true
        }
        for name in gone { retire(name) }
        for machine in machines {
            let was = states[machine.name]
            states[machine.name] = machine.state
            if syncs[machine.name] == nil {
                add(machine.name, Restored(storedSchema: nil, seed: seed(showing: machine.name), machineID: machine.id))
            }
            if machine.state == .connected, was != .connected, let reread = refresh(machine.name, thenRecord: true) {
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
        return refresh(change.machine, above: change.version)
    }

    @discardableResult
    func documentsMissed() -> Task<Void, Never>? {
        let reachable = syncs.keys.filter { machine in
            machine.map { states[$0] == .connected } ?? true
        }
        return Self.all(reachable.compactMap { refresh($0) })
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
    // What this Mac shows of a machine it has no slot for is already there, never this Mac's addition.
    private func seed(showing machine: String) -> LayoutSyncSlot.Seed {
        LayoutSyncSlot.Seed(
            document: LayoutDocument(workspaces: []), version: nil, shown: capture(machine).bare(on: machine, core: nil)
        )
    }

    private func retire(_ machine: String) {
        newerLayouts.remove(machine)
        syncs[machine]?.slot.retire()
        syncs[machine] = nil
        states[machine] = nil
        ids[machine] = nil
    }

    private func add(_ machine: String?, _ restored: Restored) {
        if let machine, let id = restored.machineID { ids[machine] = id }
        if let machine, (restored.storedSchema ?? 0) > LayoutDocument.currentSchema { newerLayouts.insert(machine) }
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
            clock: clock, storedSchema: restored.storedSchema, written: machine == nil ? nil : seed?.shown,
            capture: { [weak slot] in
                let shown = capture(machine)
                guard let machine else { return shown }
                return shown.bare(on: machine, core: slot?.stored?.core ?? seedCore)
            },
            save: { [weak self] document in
                do {
                    try await slot.save(document)
                } catch LayoutSyncSlot.Refusal.newerSchema(let schema) {
                    if let machine, self?.syncs[machine]?.slot === slot { self?.newerLayouts.insert(machine) }
                    throw LayoutSyncSlot.Refusal.newerSchema(schema)
                }
            })
        syncs[machine] = Sync(slot: slot, recorder: recorder)
    }

    // A change made while the machine was away is written once it is back, onto what it holds now.
    private func refresh(_ machine: String?, above heard: UInt64? = nil, thenRecord: Bool = false)
        -> Task<Void, Never>?
    {
        guard !isFinished, let sync = syncs[machine] else { return nil }
        return Task {
            do {
                try await sync.slot.refresh(above: heard)
            } catch LayoutSyncSlot.Refusal.newerSchema {
                if let machine { newerLayouts.insert(machine) }
            } catch {
                Log.info("layout document of \(machine ?? "this Mac") not reread: \(error)", category: .workspace)
            }
            if thenRecord, !isFinished { sync.recorder.layoutChanged() }
        }
    }

    private static func all(_ tasks: [Task<Void, Never>]) -> Task<Void, Never>? {
        guard !tasks.isEmpty else { return nil }
        return Task {
            for task in tasks { await task.value }
        }
    }
}
