import AppLog
import Foundation
import LayoutKit
import TerminalKit

// One sync slot and recorder per machine, each writing only that machine's workspaces to that machine's document.
// Keyed by machine id, which a rename keeps; the server takes an id wherever it takes a machine's name.
final class LayoutSync {
    struct Documents {
        let read: (String?) async throws -> StoredDocument
        let write: (String?, Data, UInt64) async throws -> UInt64
    }

    nonisolated struct Restored: Sendable {
        let storedSchema: Int?
        let seed: LayoutSyncSlot.Seed?
        var machineName: String?

        // Windows that share a machine show its order window by window, which is not a reorder of this Mac's to write.
        func arranged(as captured: LayoutDocument) -> Restored {
            guard let seed else { return self }
            let place = Dictionary(captured.workspaces.enumerated().map { ($1.key, $0) }) { first, _ in first }
            let shown = LayoutDocument(
                workspaces: seed.shown.workspaces.sorted {
                    place[$0.key, default: .max] < place[$1.key, default: .max]
                },
                core: seed.shown.core)
            return Restored(
                storedSchema: storedSchema,
                seed: LayoutSyncSlot.Seed(
                    document: seed.document, version: seed.version, shown: shown, isRead: seed.isRead),
                machineName: machineName)
        }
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
    // Readies a machine's document, its addresses as this Mac's server names them, and returns what shows it in the app.
    private let apply: (String?, LayoutDocument) async -> () -> Void
    private let keepCopy: (LayoutCopies.Copy) -> Void
    private let clock: MainClock
    private var syncs: [String?: Sync] = [:]
    private var states: [String: TerminalKit.Machine.State] = [:]
    // Each machine's current name here by its id, which is its server id, so a document's addresses read under it.
    private var names: [String: String] = [:]
    // This Mac's server id, which another machine's document names this Mac's terminals by.
    private let core: () -> String?
    private var isFinished = false
    // A failed read or write is tried again, with backoff, so a document never stays behind for want of an event.
    private var catchUpDelays: [String?: TimeInterval] = [:]
    private var catchingUp: Set<String?> = []
    // Rereads still out, whose document may not have reached the windows yet.
    private var rereading: [String?: Int] = [:]
    // One document shows at a time, since showing one awaits the work a new workspace needs.
    private var showing: Task<Bool, Never>?
    // Machines whose document a newer app wrote, which this Mac neither shows nor writes.
    private(set) var newerLayouts: Set<String> = [] {
        didSet { if newerLayouts != oldValue { onNewerLayoutsChanged() } }
    }
    var onNewerLayoutsChanged: () -> Void = {}
    // Runs once a document shows or first turns current, either of which can place a terminal waiting on its tab.
    var onShown: () -> Void = {}

    init(
        documents: Documents, restored: [String?: Restored], core: @escaping () -> String? = { nil },
        clock: MainClock = TimerClock(),
        capture: @escaping (String?) -> LayoutDocument, apply: @escaping (String?, LayoutDocument) async -> () -> Void,
        keepCopy: @escaping (LayoutCopies.Copy) -> Void
    ) {
        self.documents = documents
        self.core = core
        self.capture = capture
        self.apply = apply
        self.keepCopy = keepCopy
        self.clock = clock
        for (machine, restored) in restored { add(machine, restored.arranged(as: capture(machine))) }
        if syncs[nil] == nil { add(nil, Restored(storedSchema: nil, seed: nil)) }
    }

    // A copy kept under a name the machine has since lost is read under the name its server answers to now.
    nonisolated static func launch(
        local: StoredDocument?, copies: [LayoutCopies.Copy], machines: [TerminalKit.Machine]?, core: String? = nil
    )
        -> Launch
    {
        let copies =
            machines.map {
                LayoutCopies.reconciled(copies, names: Dictionary($0.map { ($0.id, $0.name) }) { first, _ in first })
            } ?? copies
        let named = machines.map { $0.map { ($0.name, $0.id) } } ?? copies.map { ($0.machine, $0.machineID) }
        let ids = LayoutDocument.ServerIDs(core: core, byName: Dictionary(named) { first, _ in first })
        var launch = Launch()
        switch local?.json.map(LayoutDocument.read) {
        case .document(let read)?:
            launch.local = read.seen(from: nil, ids: ids)
            launch.restored[nil] = Restored(
                storedSchema: read.schema,
                seed: LayoutSyncSlot.Seed(document: read, version: local?.version, isRead: true))
            if read.workspaces.isEmpty { Log.info("layout document holds no workspaces", category: .workspace) }
        case .newer(let schema)?: launch.restored[nil] = Restored(storedSchema: schema, seed: nil)
        case .unreadable?: break
        case nil: Log.info("no layout document to restore", category: .workspace)
        }
        var shown = Set(launch.local.workspaces.map(\.key))
        for copy in copies where launch.restored[copy.machineID] == nil {
            switch LayoutDocument.read(copy.json) {
            case .document(let read):
                let workspaces = read.seen(from: copy.machine, ids: ids).workspaces.filter {
                    shown.insert($0.key).inserted
                }
                let kept = Set(workspaces.map(\.key))
                let visible = LayoutDocument(
                    workspaces: read.workspaces.filter { kept.contains($0.key) }, core: read.core)
                launch.elsewhere.append(
                    LayoutRestore.MachineWorkspaces(
                        machineID: copy.machineID, name: copy.machine, workspaces: workspaces))
                launch.restored[copy.machineID] = Restored(
                    storedSchema: read.schema,
                    seed: LayoutSyncSlot.Seed(document: read, version: copy.version, shown: visible),
                    machineName: copy.machine)
            case .newer(let schema):
                launch.restored[copy.machineID] = Restored(storedSchema: schema, seed: nil, machineName: copy.machine)
            case .unreadable: continue
            }
        }
        return launch
    }

    enum Settling: Equatable {
        case settled(LayoutDocument)
        // A write of this Mac's, a read of a heard version, or a reread the windows may not show yet is still out.
        case catchingUp
        // Not read yet, unreadable, or from a newer app: only a document change can tell more.
        case unknown
    }

    func currentLayout(of machine: String?) -> LayoutDocument? {
        guard let slot = syncs[machine]?.slot, slot.isCurrent, slot.isCaughtUp else { return nil }
        return slot.stored ?? LayoutDocument(workspaces: [])
    }

    func settling(of machine: String?) -> Settling {
        guard let sync = syncs[machine], sync.slot.isCurrent else { return .unknown }
        guard sync.recorder.isSettled, rereading[machine] == nil, let layout = currentLayout(of: machine) else {
            return .catchingUp
        }
        return .settled(layout)
    }

    func layoutChanged() {
        for sync in syncs.values { sync.recorder.layoutChanged() }
    }

    @discardableResult
    func machinesChanged(_ machines: [TerminalKit.Machine]) -> Task<Void, Never>? {
        var rereads: [Task<Void, Never>] = []
        let listed = Set(machines.map(\.id))
        for id in syncs.keys.compactMap({ $0 }) where !listed.contains(id) { retire(id) }
        for machine in machines {
            let was = states[machine.id]
            states[machine.id] = machine.state
            names[machine.id] = machine.name
            if syncs[machine.id] == nil {
                add(machine.id, Restored(storedSchema: nil, seed: seed(showing: machine), machineName: machine.name))
            }
            if machine.state == .connected, was != .connected, let reread = refresh(machine.id, thenRecord: true) {
                rereads.append(reread)
            }
        }
        return Self.all(rereads)
    }

    // A change at the version this Mac holds is the echo of its own write.
    @discardableResult
    func documentChanged(_ change: DocumentChange) -> Task<Void, Never>? {
        guard change.name == LayoutDocument.name, let machine = machine(named: change.machine),
            let sync = syncs[machine]
        else { return nil }
        guard sync.slot.version.map({ change.version > $0 }) ?? true else { return nil }
        return refresh(machine, above: change.version)
    }

    private var ids: LayoutDocument.ServerIDs {
        LayoutDocument.ServerIDs(
            core: core(), byName: Dictionary(names.map { ($0.value, $0.key) }) { first, _ in first })
    }

    // Nil for a name no listed machine has; `.some(nil)` is this Mac.
    private func machine(named name: String?) -> String?? {
        guard let name else { return .some(nil) }
        return names.first { $0.value == name }.map { .some($0.key) }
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
    private func seed(showing machine: TerminalKit.Machine) -> LayoutSyncSlot.Seed {
        LayoutSyncSlot.Seed(
            document: LayoutDocument(workspaces: []), version: nil,
            shown: capture(machine.id).stored(on: machine.name, core: nil, ids: ids))
    }

    private func retire(_ machine: String) {
        newerLayouts.remove(machine)
        syncs[machine]?.slot.retire()
        syncs[machine] = nil
        states[machine] = nil
        names[machine] = nil
    }

    private func add(_ machine: String?, _ restored: Restored) {
        if let machine, let name = restored.machineName { names[machine] = name }
        if let machine, (restored.storedSchema ?? 0) > LayoutDocument.currentSchema { newerLayouts.insert(machine) }
        let documents = documents
        let seed =
            restored.seed
            ?? machine.map { _ in LayoutSyncSlot.Seed(document: LayoutDocument(workspaces: []), version: nil) }
        let slot = LayoutSyncSlot(
            seed: seed, read: { try await documents.read(machine) },
            write: { json, version in try await documents.write(machine, json, version) },
            onStored: { [weak self] json, version in
                guard let self, let machine, let name = self.names[machine] else { return }
                self.keepCopy(LayoutCopies.Copy(machineID: machine, machine: name, version: version, json: json))
            })
        let capture = capture
        let seedCore = seed?.document.core
        let recorder = LayoutRecorder(
            clock: clock, storedSchema: restored.storedSchema, written: machine == nil ? nil : seed?.shown,
            capture: { [weak self, weak slot] in
                let shown = capture(machine)
                guard let self else { return shown }
                guard let machine else { return shown.stored(on: nil, core: shown.core, ids: self.ids) }
                return shown.stored(
                    on: self.names[machine] ?? machine, core: slot?.stored?.core ?? seedCore, ids: self.ids)
            },
            save: { [weak self] document in
                let wasCurrent = slot.isCurrent
                do {
                    try await slot.save(document)
                } catch LayoutSyncSlot.Refusal.newerSchema(let schema) {
                    if let machine, self?.syncs[machine]?.slot === slot { self?.newerLayouts.insert(machine) }
                    throw LayoutSyncSlot.Refusal.newerSchema(schema)
                } catch {
                    self?.catchUpLater(machine)
                    throw error
                }
                if !slot.isCaughtUp { self?.catchUpLater(machine) }
                var shown = false
                if slot.stored.map({ $0 != document }) == true {
                    shown = await self?.show(machine, duringItsOwnSave: true) == true
                }
                if !wasCurrent, !shown { self?.onShown() }
            })
        syncs[machine] = Sync(slot: slot, recorder: recorder)
    }

    // A change made while the machine was away is written once it is back, onto what it holds now.
    private func refresh(_ machine: String?, above heard: UInt64? = nil, thenRecord: Bool = false)
        -> Task<Void, Never>?
    {
        guard !isFinished, let sync = syncs[machine] else { return nil }
        rereading[machine, default: 0] += 1
        return Task {
            defer {
                rereading[machine] = rereading[machine].flatMap { $0 > 1 ? $0 - 1 : nil }
            }
            let wasCurrent = sync.slot.isCurrent
            do {
                let shown = try await sync.slot.refresh(above: heard) ? await show(machine) : false
                if !wasCurrent, sync.slot.isCurrent, !shown { onShown() }
                if sync.slot.isCaughtUp { catchUpDelays[machine] = nil }
            } catch LayoutSyncSlot.Refusal.newerSchema {
                if let machine { newerLayouts.insert(machine) }
            } catch {
                Log.info(
                    "layout document of \(machine.flatMap { names[$0] } ?? machine ?? "this Mac") not reread: \(error)",
                    category: .workspace)
                catchUpLater(machine)
            }
            if thenRecord, !isFinished { sync.recorder.layoutChanged() }
        }
    }

    private func catchUpLater(_ machine: String?) {
        guard !isFinished, !catchingUp.contains(machine), syncs[machine] != nil,
            machine.map({ states[$0] == .connected }) ?? true
        else { return }
        let delay = catchUpDelays[machine] ?? LayoutRecorder.settleDelay
        catchUpDelays[machine] = min(delay * 2, Self.longestCatchUp)
        catchingUp.insert(machine)
        _ = clock.schedule(after: delay) { [weak self] in
            self?.catchingUp.remove(machine)
            _ = self?.refresh(machine, thenRecord: true)
        }
    }

    private static let longestCatchUp: TimeInterval = 30

    // The slot's stored copy reaches the app, never written back. A copy that moved on while readied waits for its own show.
    @discardableResult
    private func show(_ machine: String?, duringItsOwnSave: Bool = false) async -> Bool {
        let previous = showing
        let shown = Task { [weak self] in
            _ = await previous?.value
            guard let self, !self.isFinished, let sync = self.syncs[machine], let stored = sync.slot.stored else {
                return false
            }
            var name: String?
            var show: () -> Void = {}
            repeat {
                name = machine.map { self.names[$0] ?? $0 }
                show = await self.apply(machine, stored.seen(from: name, ids: self.ids))
            } while machine.map({ self.names[$0] ?? $0 }) != name && !self.isFinished
            guard !self.isFinished, self.syncs[machine]?.slot === sync.slot, sync.slot.stored == stored else {
                return false
            }
            let applied = sync.recorder.applying(stored, duringItsOwnSave: duringItsOwnSave, show)
            guard let applied else { return false }
            sync.slot.shown(applied)
            self.onShown()
            return true
        }
        showing = shown
        return await shown.value
    }

    private static func all(_ tasks: [Task<Void, Never>]) -> Task<Void, Never>? {
        guard !tasks.isEmpty else { return nil }
        return Task {
            for task in tasks { await task.value }
        }
    }
}
