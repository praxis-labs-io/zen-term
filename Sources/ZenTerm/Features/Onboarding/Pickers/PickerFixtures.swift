import Foundation
import ZenTermCore

// The app's own pickers over sample rows. Every action they can take reports what it names and does nothing else.
enum PickerFixtures {
    static func picker(
        _ example: PickerExample, report: @escaping (String) -> Void, onCancel: @escaping () -> Void
    ) -> PaletteOverlay {
        switch example {
        case .workspaces: workspaces(report: report, onCancel: onCancel)
        case .agents: agents(report: report, onCancel: onCancel)
        case .commands: commands(report: report, onCancel: onCancel)
        }
    }

    private static func running(
        _ id: Int, _ name: String, branch: String, on machine: String? = nil, isWorktree: Bool = false
    ) -> RunningWorkspace {
        RunningWorkspace(
            window: 0, id: WorkspaceID(raw: id), name: name,
            folder: URL(fileURLWithPath: "/Examples/\(branch)", isDirectory: true),
            isWorktree: isWorktree, removedWorktreeName: nil, originName: branch, machine: machine)
    }

    private static func workspaces(
        report: @escaping (String) -> Void, onCancel: @escaping () -> Void
    ) -> PaletteOverlay {
        let open = [
            running(1, "Pulse", branch: "main"),
            running(2, "Pulse", branch: "incident-history", isWorktree: true),
            running(3, "Pulse", branch: "outage-alerts", isWorktree: true),
            running(4, "Docs", branch: "release-notes"),
            running(5, "Pulse API", branch: "alerts", on: "build-box"),
            running(6, "Pulse API", branch: "retry-backoff", on: "build-box", isWorktree: true),
            running(7, "Infrastructure", branch: "staging", on: "build-box"),
            running(8, "Website", branch: "pricing-page", on: "build-box"),
        ]
        return RepoPickerOverlay(
            entries: [], open: open, current: open[0].id, readsGit: false,
            onChoose: { workspace, _ in report("Open \(workspace.title)") },
            onSwitch: { id in
                guard let workspace = open.first(where: { $0.id == id }) else { return }
                report("Switch to \(WorkspacePickerList.title(of: workspace, branch: nil))")
            },
            onAddWorkspace: { report("Add Workspace") },
            onNewWorkspace: { name in report(name.map { "New Workspace “\($0)”" } ?? "New Workspace") },
            onOpenOnMachine: { _, _ in report("New Workspace") },
            presentsSample: true, onDismiss: onCancel)
    }

    private static func agents(report: @escaping (String) -> Void, onCancel: @escaping () -> Void) -> PaletteOverlay {
        let here = SidebarAgentItem.Place(name: MachineWorkspaces.title(of: nil), order: 0)
        let remote = SidebarAgentItem.Place(name: "build-box", order: 1, machine: "build-box")
        func agent(
            _ id: Int, _ summary: String, _ state: AttentionTone, _ name: String, at place: SidebarAgentItem.Place,
            role: SidebarAgentItem.Role = .agent
        ) -> SidebarAgentItem {
            SidebarAgentItem(
                id: SurfaceID(raw: id), state: state, summary: summary, detail: "", message: nil, role: role,
                level: role == .agent ? 0 : 1, process: ProcessIcon.forAgent(name), place: place)
        }
        let items = [
            agent(1, "Build the status page", .working, "claude", at: here),
            agent(2, "Test outage alerts", .working, "claude", at: here, role: .helper),
            agent(3, "Check the chart on a narrow screen", .done, "pi", at: here, role: .helper),
            agent(4, "Deploy to staging", .blocked, "claude", at: here),
            agent(5, "Draft the release notes", .done, "pi", at: here),
            agent(6, "Review the pricing copy", .idle, "antigravity", at: here),
            agent(7, "Write the API spec", .done, "claude", at: remote),
            agent(8, "Add retry backoff", .working, "pi", at: remote),
            agent(9, "Run the API tests", .working, "pi", at: remote, role: .helper),
            agent(10, "Rotate the staging token", .blocked, "antigravity", at: remote),
        ]
        return AgentPickerOverlay(
            items: items,
            onFocus: { id in
                guard let item = items.first(where: { $0.id == id }) else { return }
                report("Focus \(item.summary)")
            },
            onClose: { _ in }, presentsSample: true, onDismiss: onCancel)
    }

    private static func commands(
        report: @escaping (String) -> Void, onCancel: @escaping () -> Void
    ) -> PaletteOverlay {
        let chords: [KeyAction] = [
            .command(.toggleWorkspacePicker), .command(.toggleAgentPicker), .command(.nextWaitingAgent),
            .command(.createWorktree),
            .command(.splitVertical), .command(.splitHorizontal), .command(.toggleFocusMode), .command(.movePaneTo),
            .command(.newTab), .command(.toggleRightDrawer),
            .command(.newPageTab),
            .command(.openSettings), .command(.keepAwake),
        ]
        let listed = { chords.map { CommandCatalog.spec(for: $0) } }
        return CommandPaletteOverlay(
            commands: listed,
            onRun: { action in
                guard let command = listed().first(where: { $0.action == action }) else { return }
                report("Run \(command.title)")
            },
            presentsSample: true, onDismiss: onCancel)
    }
}
