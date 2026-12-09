import AppLog
import Foundation

// This Mac's copy of each other machine's last-read layout document, so its workspaces show at launch before it answers.
final class LayoutCopies {
    struct Copy: Codable, Equatable, Sendable {
        // Its server's permanent id, which a rename keeps.
        let machineID: String
        let machine: String
        let version: UInt64
        let json: Data
    }

    private static let key = "layoutCopies"
    private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    var all: [Copy] {
        guard let data = defaults.data(forKey: Self.key) else { return [] }
        do {
            return try JSONDecoder().decode([Copy].self, from: data)
        } catch {
            Log.warning("layout copies are unreadable: \(error)", category: .workspace)
            return []
        }
    }

    func keep(_ copy: Copy) {
        var copies = all
        if let index = copies.firstIndex(where: { $0.machineID == copy.machineID }) {
            copies[index] = copy
        } else {
            copies.append(copy)
        }
        store(copies)
    }

    // A removed machine's workspaces never show again, and a renamed one's show under the name its server answers to.
    func reconcile(names byID: [String: String]) {
        let current = all
        let kept = Self.reconciled(current, names: byID)
        if kept != current { store(kept) }
    }

    nonisolated static func reconciled(_ copies: [Copy], names byID: [String: String]) -> [Copy] {
        copies.compactMap { copy in
            byID[copy.machineID].map {
                Copy(machineID: copy.machineID, machine: $0, version: copy.version, json: copy.json)
            }
        }
    }

    private func store(_ copies: [Copy]) {
        guard let data = try? JSONEncoder().encode(copies) else { return }
        defaults.set(data, forKey: Self.key)
    }
}
