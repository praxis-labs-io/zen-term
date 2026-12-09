import Foundation

// A rename keeps a machine's id, and its server names that machine's terminals by the new name from then on.
struct MachineRenames: Equatable {
    let newNameByOld: [String: String]

    init(from old: [Machine], to new: [Machine]) {
        let names = Dictionary(new.map { ($0.id, $0.name) }) { first, _ in first }
        newNameByOld = Dictionary(
            old.compactMap { machine in names[machine.id].flatMap { $0 == machine.name ? nil : (machine.name, $0) } }
        ) { first, _ in first }
    }

    var isEmpty: Bool { newNameByOld.isEmpty }

    func renamed(_ address: String) -> String? {
        guard let slash = address.firstIndex(of: "/"), let name = newNameByOld[String(address[..<slash])] else {
            return nil
        }
        return name + address[slash...]
    }

    // An entry already under the new name came from the server after the rename, so it wins over the moved one.
    func renamingKeys<Value>(_ byAddress: [String: Value]) -> [String: Value] {
        var moved: [String: Value] = [:]
        for (address, value) in byAddress {
            if let renamed = renamed(address) { moved[renamed] = value }
        }
        for (address, value) in byAddress where renamed(address) == nil { moved[address] = value }
        return moved
    }
}
