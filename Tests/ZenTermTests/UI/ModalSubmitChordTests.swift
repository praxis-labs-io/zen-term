import AppKit
import TerminalKit
import Testing
import ZenTermTestSupport

@testable import ZenTerm

@Suite(.leakChecked)
@MainActor
struct ModalSubmitChordTests {
    private func descendants(of view: NSView) -> [NSView] {
        view.subviews.flatMap { [$0] + descendants(of: $0) }
    }

    private var forms: [(ModalOverlay & NSView, primary: String)] {
        let workspace = Workspace(
            title: "ZenTerm", path: URL(fileURLWithPath: "/tmp/zenterm-fixture"), tabs: [], env: [:], carry: [])
        let tool = ToolFloat(
            id: "scratch-pad", order: 1, title: "Scratch pad", icon: ToolFloatParser.defaultIcon,
            command: "vim", dir: nil, widthFraction: 0.85, heightFraction: 0.85,
            requiresGitRepo: false, persist: .ephemeral, toggle: Chord(command: true, shift: true, key: "l"))
        let machine = TerminalKit.Machine(
            id: "c1", name: "air", state: .connected, target: "drew@air.local", build: "abc")
        return [
            (
                ReportIssueOverlay(
                    report: SystemReport(appVersion: "0.3.0", build: "1", osVersion: "15.5", architecture: "arm64"),
                    onOpenURL: { _ in nil }, onExportDiagnostics: {}, onCancel: {}),
                "Open on GitHub"
            ),
            (
                NewWorktreeOverlay(
                    workspace: workspace,
                    options: WorktreeStore.CreateOptions(
                        branches: [], defaultBase: "origin/main", currentBranch: "main", holders: [:]),
                    onSubmit: { _ in }, onCancel: {}, onDismiss: {}),
                "Create Worktree"
            ),
            (
                ToolFloatFormOverlay(
                    editing: tool, existingIDs: [], capturer: nil, onSubmit: { _ in nil }, onCancel: {},
                    onDismiss: {}),
                "Save"
            ),
            (
                AddSSHHostOverlay(
                    mode: .add(taken: []), removal: nil, onSubmit: { _ in nil }, onCancel: {}, onDismiss: {}),
                "Add"
            ),
            (
                WorkspaceFormOverlay(existingTitles: [], onSubmit: { _ in nil }, onCancel: {}, onDismiss: {}),
                "Add Workspace"
            ),
            (
                MachineFormOverlay(
                    machine: machine,
                    actions: MachineFormOverlay.Actions(
                        change: { _, _ in }, reconnect: { _ in }, bundledBuild: { nil }),
                    lookUp: { _ in nil }, onDone: { _ in }, onCancel: {}, onDismiss: {}),
                "Save"
            ),
        ]
    }

    @Test func everyFormsPrimaryButton_ownsTheSubmitChord() throws {
        for (form, title) in forms {
            let name = "\(type(of: form))"
            let primary = try #require(
                descendants(of: form).compactMap { $0 as? AppButton }.first { $0.title == title }, "\(name)")
            #expect(primary.keyEquivalent == "\r", "\(name)")
            #expect(primary.keyEquivalentModifierMask == .command, "\(name)")
            #expect(form.owns(ModalShell.submitChord), "\(name)")
        }
    }
}
