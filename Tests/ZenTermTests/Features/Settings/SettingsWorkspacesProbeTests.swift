import AppKit
import Testing
import WorktreeKit
import ZenTermTestSupport

@testable import ZenTerm

@Suite(.leakChecked, .fakeRunner, .scopedAppConfig)
@MainActor
final class SettingsWorkspacesProbeTests {
    private final class HideCountingSection: SettingsSection {
        let landing = SettingsLanding.workspaces
        var footer: ModalActionBar? { nil }
        var onExitToNav: (() -> Void)?
        private(set) var hides = 0

        func makeDetailView() -> NSView { NSView() }
        func detailStops() -> [NSView] { [] }
        func sectionWillHide() { hides += 1 }
    }

    private static let availabilityArgv = ["xcode-select", "-p"]

    private let runner = FakeRunnerScope.current
    private let root = FileManager.default.temporaryDirectory
        .appendingPathComponent("zenterm-workspaces-probe-\(UUID().uuidString)", isDirectory: true)

    init() throws {
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        ConfigLoader.defaultRootOverrideForTesting = root
        GitRepoStatus.resetForTesting()
    }

    isolated deinit {
        GitRepoStatus.resetForTesting()
        try? FileManager.default.removeItem(at: root)
    }

    @Test func deletingAWorkspace_selectsTheNextRow_orThePreviousAtTheEnd() {
        let workspaces = [
            Workspace(title: "Alpha", path: root, tabs: [], env: [:]),
            Workspace(title: "Beta", path: root, tabs: [], env: [:]),
            Workspace(title: "Gamma", path: root, tabs: [], env: [:]),
        ]

        #expect(SettingsWorkspacesSection.nextFocusTitle(afterDeleting: "Beta", from: workspaces) == "Gamma")
        #expect(SettingsWorkspacesSection.nextFocusTitle(afterDeleting: "Gamma", from: workspaces) == "Beta")
        #expect(SettingsWorkspacesSection.nextFocusTitle(afterDeleting: "Missing", from: workspaces) == nil)
    }

    @Test func aRow_buildsWithItsBadgeHidden_whenNothingHasProbedTheFolder() {
        let row = WorkspaceRow(workspace: Workspace(title: "Repo", path: root, tabs: [], env: [:]))

        let badge = row.accessories.compactMap { $0 as? NSImageView }.first
        #expect(badge?.isHidden == true, "nothing has probed the folder yet")
    }

    @Test func hidingTheSection_stopsItsBranchProbe_fromStartingGit() async throws {
        try "[Alpha]\npath = \(root.appendingPathComponent("alpha").path)\n"
            .write(to: root.appendingPathComponent("workspaces"), atomically: true, encoding: .utf8)
        let availability = runner.hold(Self.availabilityArgv)
        defer { availability.release() }
        let section = SettingsWorkspacesSection()
        _ = section.makeDetailView()
        await waitUntil("the probe to wait on the git availability check") { availability.isWaiting }
        let refresh = try #require(section.gitRefreshForTesting)

        section.sectionWillHide()
        availability.release()
        await waitUntil("the cancelled probe to finish") { refresh.isSettledForTesting }

        let gitRuns = runner.ran.filter { $0.argv != Self.availabilityArgv }
        #expect(gitRuns.isEmpty, "a probe of a hidden section ran \(gitRuns.map(\.argv))")
    }

    @Test func hidingTheSection_beforeItsWorkspacesLoad_startsNoProbe() async throws {
        try "[Alpha]\npath = \(root.appendingPathComponent("alpha").path)\n"
            .write(to: root.appendingPathComponent("workspaces"), atomically: true, encoding: .utf8)
        let section = SettingsWorkspacesSection()
        _ = section.makeDetailView()

        section.sectionWillHide()
        var laterLoadLanded = false
        ConfigLoader.loadWorkspaces { _ in laterLoadLanded = true }
        await waitUntil("a load queued after the section's to land") { laterLoadLanded }

        #expect(
            section.gitRefreshForTesting == nil, "a section hidden mid-load probed its workspaces once they landed")
    }

    @Test func dismissingSettings_hidesItsSection() {
        let section = HideCountingSection()
        let overlay = SettingsOverlay(sections: [section], capturer: nil, onClose: {})
        let shown = section.hides

        overlay.animateOut {}

        #expect(section.hides == shown + 1)
    }

    @Test func tearingDownTheWindowUnderSettings_hidesItsSection() {
        let section = HideCountingSection()
        let overlay = SettingsOverlay(sections: [section], capturer: nil, onClose: {})
        let shown = section.hides

        overlay.windowWillTearDown()

        #expect(section.hides == shown + 1)
    }
}
