import Foundation
import TerminalKit

import struct ZenTermCore.MachineSection
import struct ZenTermCore.WorkspaceOrder

extension Notification.Name {
    static let sidebarFoldsDidChange = Notification.Name("ZenTerm.sidebarFoldsDidChange")
}

// Which machines' sidebar sections are folded. Kept on this Mac, by machine id so a rename keeps the fold.
final class SidebarFolds {
    static let shared = SidebarFolds()
    // The Agents list folds a machine apart from its workspaces.
    static let agents = SidebarFolds(key: "sidebarFoldedAgentMachines")
    static let thisMac = "this-mac"
    private let key: String
    private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard, key: String = "sidebarFoldedMachines") {
        self.defaults = defaults
        self.key = key
    }

    // An offline machine folds without touching the remembered fold, and a fold by hand there lasts while its state does.
    private var whileOffline: [String: (state: TerminalKit.Machine.State, isFolded: Bool)] = [:]

    func isFolded(_ machine: String, state: TerminalKit.Machine.State? = nil) -> Bool {
        guard let state, state.isOffline else { return folded.contains(machine) }
        guard let held = whileOffline[machine], held.state == state else { return true }
        return held.isFolded
    }

    func setFolded(_ isFolded: Bool, _ machine: String, state: TerminalKit.Machine.State? = nil) {
        if let state, state.isOffline {
            whileOffline[machine] = (state, isFolded)
            NotificationCenter.default.post(name: .sidebarFoldsDidChange, object: self)
            return
        }
        var next = folded
        if isFolded { next.insert(machine) } else { next.remove(machine) }
        guard next != folded else { return }
        defaults.set(next.sorted(), forKey: key)
        NotificationCenter.default.post(name: .sidebarFoldsDidChange, object: self)
    }

    func machinesChanged(_ machines: [TerminalKit.Machine]) {
        let states = Dictionary(machines.map { ($0.id, $0.state) }) { first, _ in first }
        whileOffline = whileOffline.filter { states[$0.key] == $0.value.state }
    }

    private var folded: Set<String> { Set(defaults.stringArray(forKey: key) ?? []) }
}

extension WorkspaceOrder {
    func foldKey(for section: MachineSection, listed: TerminalKit.Machine?) -> String? {
        guard sections.count > 1, !section.entries.isEmpty else { return nil }
        return section.machine == nil ? SidebarFolds.thisMac : listed?.id
    }

    func foldedMachines(machines: [TerminalKit.Machine], folds: SidebarFolds) -> Set<String?> {
        guard sections.count > 1 else { return [] }
        let byID = Dictionary(machines.map { ($0.id, $0) }) { first, _ in first }
        var folded: Set<String?> = []
        for section in sections {
            let listed = section.machine.flatMap { byID[$0] }
            guard let key = foldKey(for: section, listed: listed), folds.isFolded(key, state: listed?.state) else {
                continue
            }
            folded.insert(section.machine)
        }
        return folded
    }
}
