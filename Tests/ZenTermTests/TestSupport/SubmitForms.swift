import AppKit
import TerminalKit
import WorktreeKit

@testable import ZenTerm

// The modal forms that submit on ⌘⏎, each built empty with its submit counted by the caller.
@MainActor
enum SubmitForms {
    static func reportIssue(onSubmit: @escaping () -> Void = {}) -> ReportIssueOverlay {
        ReportIssueOverlay(
            report: SystemReport(appVersion: "0.3.0", build: "1", osVersion: "15.5", architecture: "arm64"),
            onOpenURL: { _ in
                onSubmit()
                return nil
            }, onExportDiagnostics: {}, onCancel: {})
    }

    static func newWorktree(onSubmit: @escaping () -> Void = {}) -> NewWorktreeOverlay {
        let workspace = Workspace(
            title: "ZenTerm", path: URL(fileURLWithPath: "/tmp/zenterm-fixture"), tabs: [], env: [:], carry: [])
        return NewWorktreeOverlay(
            workspace: workspace,
            options: WorktreeStore.CreateOptions(
                branches: [], defaultBase: "origin/main", currentBranch: "main", holders: [:]),
            onSubmit: { _ in onSubmit() }, onCancel: {}, onDismiss: {})
    }

    static func toolFloat(onSubmit: @escaping () -> Void = {}) -> ToolFloatFormOverlay {
        let existing = ToolFloat(
            id: "scratch-pad", order: 1, title: "Scratch pad", icon: ToolFloatParser.defaultIcon,
            command: "vim", dir: nil, widthFraction: 0.85, heightFraction: 0.85,
            requiresGitRepo: false, persist: .ephemeral, toggle: Chord(command: true, shift: true, key: "l"))
        return ToolFloatFormOverlay(
            editing: existing, existingIDs: [], capturer: nil,
            onSubmit: { _ in
                onSubmit()
                return nil
            }, onCancel: {}, onDismiss: {})
    }

    static func addMachine(onCancel: @escaping () -> Void = {}) -> MachineSetupOverlay {
        MachineSetupOverlay(
            purpose: .add(taken: []) { [] },
            makeSetup: { job in
                MachineSetup(
                    job: job, runner: FakeMachineCLI().runner, logins: MachineLogins(after: { _, _ in }),
                    loginAskpass: { _ in nil })
            },
            onAdded: { _ in }, onCancel: onCancel)
    }

    static func workspace(onSubmit: @escaping () -> Void = {}) -> WorkspaceFormOverlay {
        WorkspaceFormOverlay(
            existingTitles: [],
            onSubmit: { _ in
                onSubmit()
                return nil
            }, onCancel: {}, onDismiss: {})
    }

    static func machine() -> MachineFormOverlay {
        MachineFormOverlay(
            machine: TerminalKit.Machine(
                id: "c1", name: "air", state: .connected, target: "drew@air.local", build: "abc"),
            actions: MachineFormOverlay.Actions(
                change: { _, _ in }, reconnect: { _, _ in }, bundledBuild: { nil },
                setup: MachineSetup.neverRuns),
            lookUp: { _ in nil }, logIn: { _ in }, onDone: { _ in }, onCancel: {}, onDismiss: {})
    }
}
