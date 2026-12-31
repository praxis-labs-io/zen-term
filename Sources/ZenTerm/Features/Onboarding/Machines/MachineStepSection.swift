import TerminalKit

struct MachineStepSection: Equatable {
    let caption: String
    let entries: [MachineStepEntry]

    // A host keeps its place as it connects, so no row moves from under the pointer.
    static func list(
        machines: [TerminalKit.Machine], hosts: [String]?, adds: [MachineSetup]
    ) -> [MachineStepSection] {
        let listed = Dictionary(machines.map { ($0.entryID, $0) }) { first, _ in first }
        let added = adds.compactMap { add in
            guard case .add(let target, _) = add.job else { return nil as (id: String, entry: MachineStepEntry)? }
            let id = MachineAdd.storedTarget(target)
            return MachineStepEntry(add, machine: listed[id]).map { (id, $0) }
        }
        let started = Dictionary(added.map { ($0.id, $0.entry) }) { _, last in last }
        let offered = Set((hosts ?? []).map(MachineAdd.storedTarget))
        var yours = machines.filter { !offered.contains($0.entryID) }
            .map { started[$0.entryID] ?? MachineStepEntry($0) }
        yours += added.filter { !offered.contains($0.id) && listed[$0.id] == nil }.map(\.entry)
        if hosts?.isEmpty == true { yours.append(.byAddress) }
        let named = (hosts ?? []).map { host in
            let id = MachineAdd.storedTarget(host)
            return started[id] ?? listed[id].map { MachineStepEntry($0) } ?? MachineStepEntry(host: host)
        }
        return [
            MachineStepSection(caption: "Your machines", entries: yours),
            MachineStepSection(caption: "From your SSH config", entries: named),
        ].filter { !$0.entries.isEmpty }
    }

    func withoutServer(because reason: String?) -> MachineStepSection {
        MachineStepSection(caption: caption, entries: entries.map { $0.withoutServer(because: reason) })
    }
}
