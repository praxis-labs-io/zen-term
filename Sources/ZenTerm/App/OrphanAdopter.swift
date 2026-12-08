import Foundation

enum OrphanPlacement { case itsTab, itsWorkspace, activeWorkspace, recoveredWorkspace }

// A window that can take a running terminal no pane shows.
@MainActor
protocol OrphanAdopter: AnyObject {
    var holdsRecoveredWorkspace: Bool { get }
    var configuredFolders: [(UUID, URL)] { get }
    func awaitsReattach(to address: String) -> Bool
    func adopt(_ orphan: LayoutRestore.Orphan, into placement: OrphanPlacement) -> Bool
    func adoptScratch(_ address: String, forTab key: UUID) -> Bool
}

extension WindowController: OrphanAdopter {}
