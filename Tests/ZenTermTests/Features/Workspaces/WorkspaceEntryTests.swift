import Foundation
import TabKit
import Testing
import WorktreeKit
import ZenTermTestSupport

@testable import ZenTerm

@Suite(.leakChecked)
@MainActor
struct WorkspaceEntryTests {
    private let shared = URL(fileURLWithPath: "/tmp/api")

    private func entry(_ title: String, at folder: URL) -> Workspace {
        Workspace(title: title, path: folder, tabs: [], env: [:])
    }

    private func open(_ title: String, renamed name: String? = nil) -> WorkspaceController {
        let workspace = WorkspaceController(
            id: WorkspaceID(raw: 1), isConfigured: true, name: title, folder: shared, firstTab: TabID(1))
        workspace.pinnedName = name
        return workspace
    }

    private func edited(_ workspace: WorkspaceController, in entries: [Workspace]) -> String? {
        entries.entry(at: workspace.folder, titled: workspace.givenName)?.title
    }

    @Test func entriesSharingAFolder_findTheOneThatIsOpen_evenRenamed() {
        let entries = [entry("api", at: shared), entry("api logs", at: shared)]

        #expect(edited(open("api logs"), in: entries) == "api logs")
        #expect(edited(open("api logs", renamed: "api"), in: entries) == "api logs")
        #expect(edited(open("gone"), in: entries) == nil)
    }

    @Test func theOnlyEntryAtAFolder_isFoundUnderATitleTheFileChanged() {
        let entries = [entry("web", at: URL(fileURLWithPath: "/tmp/web")), entry("api v2", at: shared)]

        #expect(edited(open("api"), in: entries) == "api v2")
    }
}
