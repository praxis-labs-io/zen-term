import Foundation
import TerminalKit

// A window that can take a running terminal no pane shows.
@MainActor
protocol OrphanAdopter: AnyObject {
    var holdsRecoveredWorkspace: Bool { get }
    var configuredFolders: [(UUID, URL)] { get }
    func awaitsReattach(to address: String) -> Bool
    func adopt(_ orphan: LayoutRestore.Orphan, into placement: OrphanPlacement) -> Bool
    func adoptScratch(_ terminal: LiveTerminal, forTab key: UUID) -> Bool
}
