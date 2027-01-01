import TerminalKit
import ZenTermCore

// What a pane's agent is called and works on, for its header, its tab and its Agents row.
@MainActor
enum AgentPanes {
    static func connect(_ tab: TabController, to coordinator: WindowAttentionCoordinator) {
        tab.running = { [weak coordinator] id, surface in
            RunningProgram(in: surface, agent: coordinator?.liveAgent(id)?.name)
        }
        tab.reportedAgent = { [weak coordinator] id in coordinator.flatMap { reportedAgent(id, in: $0) } }
        tab.onProgress = { [weak coordinator] in coordinator?.progressChanged(surface: $0, progress: $1) }
        tab.onProgramStatus = { [weak coordinator] in coordinator?.programStatusChanged(surface: $0, status: $1) }
        tab.onTitle = { [weak coordinator] in coordinator?.titleChanged(surface: $0, title: $1) }
    }

    static func connect(_ floats: ToolFloatController, to coordinator: WindowAttentionCoordinator) {
        floats.onProgress = { [weak coordinator] in coordinator?.progressChanged(surface: $0, progress: $1) }
        floats.onProgramStatus = { [weak coordinator] in coordinator?.programStatusChanged(surface: $0, status: $1) }
        floats.onTitle = { [weak coordinator] in coordinator?.titleChanged(surface: $0, title: $1) }
    }

    static func running(
        _ id: SurfaceID, _ surface: TerminalSurface, in coordinator: WindowAttentionCoordinator
    ) -> RunningProgram {
        RunningProgram(in: surface, agent: coordinator.liveAgent(id)?.name)
    }

    static func task(_ id: SurfaceID, in coordinator: WindowAttentionCoordinator) -> String? {
        let title = coordinator.agentStates.title(of: id)
        guard let agent = coordinator.liveAgent(id) else { return nil }
        return AgentRules.taskTitle(fromPane: title, agentName: agent.name)
            ?? coordinator.terminalSurface(id).flatMap { surface in
                reportedTask(
                    facts: TerminalFacts(
                        title: title, directory: surface.currentDirectory, foreground: surface.foreground,
                        agent: reportedAgent(id, in: coordinator)),
                    home: HomeFolder.path)
            }
    }

    private static func reportedAgent(_ id: SurfaceID, in coordinator: WindowAttentionCoordinator) -> AgentFacts? {
        let states = coordinator.agentStates
        guard let agent = coordinator.liveAgent(id), let status = states.status(of: id) else { return nil }
        return AgentFacts(
            names: [agent.name, status.app].compactMap { $0 }, restingTitle: states.restingTitle(of: id))
    }
}
