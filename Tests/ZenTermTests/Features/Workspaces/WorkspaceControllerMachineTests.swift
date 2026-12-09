import Foundation
import TabKit
import Testing
import ZenTermTestSupport

@testable import ZenTerm

@Suite(.leakChecked)
@MainActor
struct WorkspaceControllerMachineTests {
    private let folder = URL(fileURLWithPath: "/repo")

    private func workspace(on machine: String?) -> WorkspaceController {
        WorkspaceController(
            id: WorkspaceID(raw: 1), isConfigured: true, name: nil, folder: folder, firstTab: TabID(1),
            machineID: machine
        )
    }

    @Test func aWorktreeRemovedHereClosesOnlyThisMacsTabsAtThatPath() {
        #expect(workspace(on: nil).isClosedByRemoval(of: folder, tabFolder: folder))
        #expect(!workspace(on: "air").isClosedByRemoval(of: folder, tabFolder: folder))
    }

    @Test func aConfiguredFolderFindsOnlyThisMacsWorkspace() {
        #expect(workspace(on: nil).isConfiguredHere(at: folder))
        #expect(!workspace(on: "air").isConfiguredHere(at: folder))
    }
}
