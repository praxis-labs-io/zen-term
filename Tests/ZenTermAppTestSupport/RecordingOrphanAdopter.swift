#if DEBUG
    import Foundation
    import TerminalKit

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
        private var made: [(key: UUID, machineID: String?)] = []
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
            case .itsWorkspace:
                guard let key = orphan.workspace,
                    workspaces.contains(key)
                        || made.contains(where: { $0.key == key && $0.machineID == orphan.machineID })
                else { return false }
            case .activeWorkspace, .recoveredWorkspace: break
            case .newWorkspaceWhereAsked, .newWorkspace:
                guard let workspace = placement.madeWorkspace(for: orphan, inWindowHolding: workspaces) else {
                    return false
                }
                made.append((workspace.key, orphan.machineID))
            }
            placed.append(
                Placed(
                    address: orphan.terminal.terminal, placement: placement, workspace: orphan.workspace,
                    beside: beside,
                    machineID: orphan.machineID, tab: orphan.tab))
            return true
        }

        func adoptScratch(_ terminal: LiveTerminal, forTab key: UUID) -> Bool {
            guard tabs.contains(key) else { return false }
            adoptedScratch.append(terminal.address)
            return true
        }
    }
#endif
