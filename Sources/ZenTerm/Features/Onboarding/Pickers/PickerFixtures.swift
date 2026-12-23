import Foundation

// The app's own pickers over sample rows. Every action they can take reports what it names and does nothing else.
enum PickerFixtures {
    static func picker(
        _ example: PickerExample, report: @escaping (String) -> Void, onCancel: @escaping () -> Void
    ) -> PaletteOverlay {
        let picker =
            switch example {
            case .workspaces: workspaces(report: report, onCancel: onCancel)
            case .agents: agents(report: report, onCancel: onCancel)
            case .commands: commands(report: report, onCancel: onCancel)
            }
        picker.presentsSample = true
        return picker
    }

    private static let running: [(id: WorkspaceID, name: String, machine: String?)] = [
        (WorkspaceID(raw: 1), "Pulse", nil),
        (WorkspaceID(raw: 2), "Docs", nil),
        (WorkspaceID(raw: 3), "Pulse API", "build-box"),
        (WorkspaceID(raw: 4), "Infrastructure", "build-box"),
    ]

    private static func workspaces(
        report: @escaping (String) -> Void, onCancel: @escaping () -> Void
    ) -> PaletteOverlay {
        let open = running.map {
            RunningWorkspace(
                window: 0, id: $0.id, name: $0.name, folder: URL(fileURLWithPath: "/Examples/\($0.name)"),
                isWorktree: false, removedWorktreeName: nil, machine: $0.machine)
        }
        return RepoPickerOverlay(
            entries: [], open: open, current: running[0].id, readsGit: false,
            onChoose: { workspace, _ in report("Open \(workspace.title)") },
            onSwitch: { id in
                guard let workspace = running.first(where: { $0.id == id }) else { return }
                report("Switch to \(workspace.name)")
            },
            onAddWorkspace: { report("Add Workspace") },
            onNewWorkspace: { name in report(name.map { "New Workspace “\($0)”" } ?? "New Workspace") },
            onOpenOnMachine: { _, _ in report("New Workspace") },
            onDismiss: onCancel)
    }

    private static func agents(report: @escaping (String) -> Void, onCancel: @escaping () -> Void) -> PaletteOverlay {
        let here = SidebarAgentItem.Place(name: MachineWorkspaces.title(of: nil), order: 0)
        let remote = SidebarAgentItem.Place(name: "build-box", order: 1, machine: "build-box")
        func agent(
            _ id: Int, _ summary: String, _ state: AttentionTone, at place: SidebarAgentItem.Place,
            role: SidebarAgentItem.Role = .agent
        ) -> SidebarAgentItem {
            SidebarAgentItem(
                id: SurfaceID(raw: id), state: state, summary: summary, detail: "", message: nil, role: role,
                level: role == .agent ? 0 : 1, process: ProcessIcon.forAgent("claude"), place: place)
        }
        let items = [
            agent(1, "Build the status page", .working, at: here),
            agent(2, "Test outage alerts", .working, at: here, role: .helper),
            agent(3, "Deploy to staging", .blocked, at: here),
            agent(4, "Write the API spec", .done, at: remote),
        ]
        return AgentPickerOverlay(
            items: items,
            onFocus: { id in
                guard let item = items.first(where: { $0.id == id }) else { return }
                report("Focus \(item.summary)")
            },
            onClose: { _ in }, onDismiss: onCancel)
    }

    private static func commands(
        report: @escaping (String) -> Void, onCancel: @escaping () -> Void
    ) -> PaletteOverlay {
        let chords: [ReservedChord] = [.keepAwake, .openSettings, .newPage(.newTab), .toggleAgentPicker]
        let listed = { chords.map { CommandCatalog.spec(for: $0) } }
        return CommandPaletteOverlay(
            commands: listed,
            onRun: { action in
                guard let command = listed().first(where: { $0.action == action }) else { return }
                report("Run \(command.title)")
            },
            onDismiss: onCancel)
    }
}
