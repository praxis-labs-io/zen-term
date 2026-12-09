import Foundation

@testable import ZenTerm

final class RecordingOrphanAdopter: OrphanAdopter {
    struct Placed: Equatable {
        let address: String?
        let placement: OrphanPlacement
        let workspace: UUID?
        var beside: String?
        var machineID: String?
        var tab: UUID?
    }

    var tabs: Set<UUID> = []
    var splittableAddresses: Set<String> = []
    var workspaces: Set<UUID> = []
    var holdsRecoveredWorkspace = false
    var configuredFolders: [(UUID, URL)] = []
    var reattaching: Set<String> = []
    private(set) var placed: [Placed] = []
    private(set) var adoptedScratch: [String] = []

    func awaitsReattach(to address: String) -> Bool { reattaching.contains(address) }

    func adopt(_ orphan: LayoutRestore.Orphan, into placement: OrphanPlacement) -> Bool {
        var beside: String?
        switch placement {
        case .besidePane:
            guard case .beside(let address, _)? = orphan.placement, splittableAddresses.contains(address) else {
                return false
            }
            beside = address
        case .itsTab: guard let tab = orphan.tab, tabs.contains(tab) else { return false }
        case .itsWorkspace: guard let key = orphan.workspace, workspaces.contains(key) else { return false }
        case .activeWorkspace, .recoveredWorkspace: break
        case .newWorkspace: guard placement.madeWorkspace(for: orphan) != nil else { return false }
        }
        placed.append(
            Placed(
                address: orphan.terminal.terminal, placement: placement, workspace: orphan.workspace, beside: beside,
                machineID: orphan.machineID, tab: orphan.tab))
        return true
    }

    func adoptScratch(_ address: String, forTab key: UUID) -> Bool {
        guard tabs.contains(key) else { return false }
        adoptedScratch.append(address)
        return true
    }
}
