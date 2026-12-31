import AgentSetup
import AppKit

final class ReadyScreen: OnboardingStep {
    var idea: StepIdea { StepIdea(icon: "circle-check", title: "You're ready", text: text) }
    var onText: (String) -> Void = { _ in }
    var onStart: (OnboardingWorkspaceSetup.Launch, @escaping () -> Void) -> Void = { _, _ in }
    var onConnect: () -> Void = {}

    private let setup: OnboardingWorkspaceSetup
    private let read: (ManagedAgent, @escaping AgentOptIn.Setup.Completion) -> Void
    private let probe: OnboardingReadyAgents.Probe
    private var preparedProbe: OnboardingReadyAgents.Probe?
    private let agents = OnboardingReadyAgents()
    private weak var view: OnboardingReadyView?
    private var shown: OnboardingAgentStart.Target?
    private var problem: String?

    init(
        setup: OnboardingWorkspaceSetup = OnboardingWorkspaceSetup(),
        read: @escaping (ManagedAgent, @escaping AgentOptIn.Setup.Completion) -> Void = { _, done in
            done(.success(.notInstalled))
        },
        probe: @escaping OnboardingReadyAgents.Probe = { $0(.found([])) }
    ) {
        self.setup = setup
        self.read = read
        self.probe = probe
        agents.onChange = { [weak self] in self?.render() }
    }

    func mount(_ context: OnboardingStepContext) -> OnboardingStepPiece {
        let view = OnboardingReadyView(
            start: { [weak self, weak visit = context.lifetime] in
                guard let visit, !visit.isCancelled else { return }
                self?.activate(during: visit)
            },
            learn: { [weak self, weak visit = context.lifetime] in
                guard let visit, !visit.isCancelled else { return }
                self?.learn()
            })
        self.view = view
        context.lifetime.onCancel { [weak self] in self?.unmount() }
        render()
        refreshAgents()
        return OnboardingStepPiece(view: view, focusStops: { [weak view] in view?.focusStops ?? [] })
    }

    private func unmount() {
        agents.cancel()
        view = nil
        onText = { _ in }
        problem = nil
    }

    // Start the shell check on Agents, but read connection state after Continue applies the choices.
    func prepareAgents() {
        var result: OnboardingReadyAgents.ProbeResult?
        var waiting: ((OnboardingReadyAgents.ProbeResult) -> Void)?
        preparedProbe = { done in
            if let result { done(result) } else { waiting = done }
        }
        probe { checked in
            result = checked
            waiting?(checked)
            waiting = nil
        }
    }

    func cancelStart() { agents.cancelConfirmation() }

    func refreshAgents() {
        guard view != nil, !agents.isChecking, !setup.isFinishing else { return }
        let check = preparedProbe ?? probe
        preparedProbe = nil
        agents.refresh(read: read, probe: check)
    }

    func render() {
        guard let view else { return }
        shown = setup.agentTarget
        let waiting = !setup.isReady && agents.agent != nil
        let status =
            waiting
            ? "Loading workspaces…"
            : agents.agent == nil && agents.isChecking
                ? "Checking for installed agents…" : nil
        view.render(
            agent: waiting ? nil : agents.agent, isConnected: agents.isConnected, target: shown,
            enabled: !agents.isChecking && !setup.isFinishing, retry: agents.probeFailed, problem: problem ?? status)
        onText(text)
    }

    private var text: String {
        agents.agent == nil
            ? "Open your workspace and get started."
            : "Learn by doing in a new workspace, or start with your own projects."
    }

    private func activate(during visit: ShowcaseLifetime) {
        guard !agents.isChecking, !setup.isFinishing else { return }
        problem = nil
        if agents.probeFailed { return refreshAgents() }
        guard let agent = agents.agent, setup.isReady else { return }
        guard let shown else {
            return FolderPanel.choose(in: view?.window, from: ShellLaunch.defaultCWD) {
                [weak self, weak visit] folders in
                guard let visit, !visit.isCancelled else { return }
                self?.setup.add(folders, includingOpen: true)
            }
        }
        let request = OnboardingAgentStart(agent: agent, target: shown)
        agents.refresh(read: read, probe: probe) { [weak self] current in
            guard let self else { return }
            guard current == agent else { return }
            onStart(.agent(request)) { [weak self] in
                self?.problem = "The folder changed or is no longer available. Check the project before starting."
                self?.render()
            }
        }
    }

    private func learn() {
        guard !agents.isChecking, !setup.isFinishing, !agents.probeFailed, let agent = agents.agent else { return }
        guard agents.isConnected else { return onConnect() }
        guard setup.isReady else { return }
        problem = nil
        agents.refresh(read: read, probe: probe) { [weak self] current in
            guard let self, current == agent, agents.isConnected else { return }
            onStart(.lesson(OnboardingLesson(agent: agent))) { [weak self] in
                self?.problem = "The lesson didn't start. Try again."
                self?.render()
            }
        }
    }
}
