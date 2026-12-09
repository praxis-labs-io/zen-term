import AppKit
import Testing
import ZenTermTestSupport

@testable import ZenTerm

@MainActor
@Suite(.serialized, .leakChecked)
final class RepoPickerHostRowTests {
    private let git = FakeRunner.install()
    private let originalReduceMotion = Motion.isReduceMotionEnabled
    private let originalConfig = GeneralConfig.current
    private let devbox = SSHHostID(alias: "devbox")
    private let build = SSHHostID(alias: "build")
    private let root = URL(fileURLWithPath: "/zenterm-picker-hosts", isDirectory: true)

    init() {
        Motion.isReduceMotionEnabled = { true }
        GitRepoStatus.resetForTesting()
        var config = GeneralConfig.builtIn
        config.sshHosts = [SSHHostEntry(alias: devbox.alias, name: "Dev Box"), SSHHostEntry(alias: build.alias)]
        GeneralConfig.setCurrentForTesting(config)
    }

    isolated deinit {
        Motion.isReduceMotionEnabled = originalReduceMotion
        for host in [devbox, build] { SSHHostStatusCenter.shared.setReachable(false, host: host) }
        GeneralConfig.setCurrentForTesting(originalConfig)
        MachineCommand.runOverrideForTesting = nil
        GitRepoStatus.resetForTesting()
    }

    private func makePicker(_ titles: [String] = ["Alpha"], currentHost: SSHHostID? = nil) -> RepoPickerOverlay {
        RepoPickerOverlay(
            entries: titles.map {
                Workspace(title: $0, path: root.appendingPathComponent($0.lowercased()), tabs: [], env: [:])
            },
            hosts: GeneralConfig.current.sshHostAliases.map(SSHHostID.init), currentHost: currentHost,
            onChoose: { _, _ in }, onAddWorkspace: {}, onDismiss: {})
    }

    private func descendants(of view: NSView) -> [NSView] {
        view.subviews.flatMap { [$0] + descendants(of: $0) }
    }

    private func type(_ query: String, into picker: RepoPickerOverlay) throws {
        let field = try #require(
            descendants(of: picker).compactMap { $0 as? NSTextField }
                .first { ($0.delegate as? PaletteOverlay) === picker })
        field.stringValue = query
        picker.controlTextDidChange(Notification(name: NSControl.textDidChangeNotification, object: field))
    }

    private func hostRows(of picker: RepoPickerOverlay) -> [WorkspacePickerHostRowView] {
        picker.rowViews.compactMap { $0 as? WorkspacePickerHostRowView }
    }

    @Test func hosts_followTheWorkspaces_inConfigOrder() throws {
        SSHHostStatusCenter.shared.setReachable(true, host: build)
        let picker = makePicker()

        #expect(hostRows(of: picker).map(\.title) == ["Dev Box", "build"])
        #expect(hostRows(of: picker).map(\.detail) == ["", ""], "a host row shows no status word")
        #expect(
            hostRows(of: picker).map { $0.processBadgeForTesting?.process } == [.offlineHost, .unconnectedHost],
            "an offline host's chip is muted")
        let titles = picker.rowViews.compactMap { ($0 as? ListRow)?.title }
        let alpha = try #require(titles.firstIndex(of: "Alpha"))
        let firstHost = try #require(titles.firstIndex(of: "Dev Box"))
        let add = try #require(titles.firstIndex(of: "Add Workspace…"))
        #expect(alpha < firstHost)
        #expect(firstHost < add)
    }

    @Test func aQuery_findsAHostByItsAlias_underItsName() throws {
        let picker = makePicker()

        try type("devbox", into: picker)

        #expect(hostRows(of: picker).map(\.title) == ["Dev Box"])
    }

    @Test func anExactHostAlias_outranksALooserWorkspaceMatch() throws {
        let picker = makePicker(["Builder"])

        try type("build", into: picker)

        let selected = picker.rowViews[picker.selected] as? WorkspacePickerHostRowView
        #expect(selected?.host == build)
    }

    @Test func theHostOnScreen_offersSwitch_notOpen() throws {
        let picker = makePicker(currentHost: devbox)

        try type("Dev Box", into: picker)

        #expect(picker.barHintsForTesting.first?.label == "Switch")
    }

    @Test func theHostOnScreen_readsCurrent() {
        let picker = makePicker(currentHost: devbox)

        #expect(hostRows(of: picker).first?.accessibilityValue() as? String == "Offline, Current")
    }
}
