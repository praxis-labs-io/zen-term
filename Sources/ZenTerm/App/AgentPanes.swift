import TerminalKit

// What a pane's agent is called and works on, for its header, its tab and its Agents row.
@MainActor
enum AgentPanes {
    static func connect(_ tab: TabController, to coordinator: WindowAttentionCoordinator) {
        tab.running = { [weak coordinator] id, surface in
            coordinator.map { running(id, surface, in: $0) } ?? PaneIdentity.running(in: surface)
        }
        tab.reportedTask = { [weak coordinator] id, surface in
            coordinator.flatMap { reportedTask(id, surface, title: surface.title, in: $0) }
        }
        tab.onProgress = { [weak coordinator] in coordinator?.progressChanged(surface: $0, progress: $1) }
        tab.onProgramStatus = { [weak coordinator] in coordinator?.programStatusChanged(surface: $0, status: $1) }
        tab.onTitle = { [weak coordinator] in coordinator?.titleChanged(surface: $0, title: $1) }
    }

    // An agent by its own name, since some run under a runtime (`gemini` is `node`); anything else by its program.
    static func running(
        _ id: SurfaceID, _ surface: TerminalSurface, in coordinator: WindowAttentionCoordinator
    ) -> PaneIdentity.Running {
        guard let name = coordinator.liveAgent(id)?.name else { return PaneIdentity.running(in: surface) }
        return PaneIdentity.Running(process: ProcessIcon.forAgent(name), name: name, isAgent: true)
    }

    static func task(_ id: SurfaceID, in coordinator: WindowAttentionCoordinator) -> String? {
        let title = coordinator.agentStates.title(of: id)
        guard let agent = coordinator.liveAgent(id) else { return nil }
        return AgentRules.taskTitle(fromPane: title, agentName: agent.name)
            ?? coordinator.terminalSurface(id).flatMap { reportedTask(id, $0, title: title, in: coordinator) }
    }

    private static func reportedTask(
        _ id: SurfaceID, _ surface: TerminalSurface, title: String, in coordinator: WindowAttentionCoordinator
    ) -> String? {
        let states = coordinator.agentStates
        guard let agent = coordinator.liveAgent(id), let status = states.status(of: id) else { return nil }
        let names = [agent.name, status.app, PaneCanvasController.runningProgram(in: surface)]
        return AgentTaskTitle.task(
            in: title, names: names.compactMap { $0 }, directory: surface.currentDirectory,
            command: surface.foreground?.argv ?? [], resting: states.restingTitle(of: id))
    }
}
