import AgentSetup

// Which agents the person chose to connect, held apart from any view so Back keeps it.
final class AgentOptIn {
    struct Setup {
        typealias Completion = (Result<AgentSetupState, AgentSetupError>) -> Void
        let read: (ManagedAgent, @escaping Completion) -> Void
        let connect: (_ agent: ManagedAgent, _ resuming: Bool, @escaping Completion) -> Void

        static func live(offers: AgentSetupOffer) -> Setup {
            Setup(
                read: { AgentCodeSetup.refresh($0, completion: $1) },
                connect: { agent, resuming, completion in
                    offers.dismissPrompt(for: agent)
                    AgentCodeSetup.refresh(
                        agent, applying: .installIfMissing(resuming: resuming), completion: completion)
                })
        }
    }

    enum Status: Equatable {
        case checking, available
        case unreadable(String)
        case failed(String)
        case existing(AgentSetupState)
    }

    struct FinalAction: Equatable {
        static let exitTitle = "Start Using ZenTerm"
        static let connectTitle = "Connect and Start Using ZenTerm"
        let title: String
        var isEnabled = true
        var offersExit = false
    }

    private let setup: Setup
    private var statuses: [ManagedAgent: Status] = [:]
    private var staged: Set<ManagedAgent> = []
    private var connecting: [ManagedAgent] = []
    private var attempted: Set<ManagedAgent> = []
    private var interrupted: Set<ManagedAgent> = []
    private var visit = 0
    private var onChange: (() -> Void)?

    init(setup: Setup) {
        self.setup = setup
    }

    func status(of agent: ManagedAgent) -> Status { statuses[agent] ?? .checking }
    func isConnecting(_ agent: ManagedAgent) -> Bool { connecting.contains(agent) }
    func isSelected(_ agent: ManagedAgent) -> Bool { staged.contains(agent) && canSelect(agent) }
    func metConflict(_ agent: ManagedAgent) -> Bool {
        guard attempted.contains(agent), case .existing(let state) = status(of: agent) else { return false }
        return state != .current
    }
    var isApplying: Bool { !connecting.isEmpty }

    var finalAction: FinalAction {
        if isApplying { return FinalAction(title: "Connecting…", isEnabled: false) }
        let selected = selected
        guard !selected.isEmpty else { return FinalAction(title: FinalAction.exitTitle) }
        let failures = selected.filter(hasFailed).count
        if failures == 0 { return FinalAction(title: FinalAction.connectTitle) }
        return FinalAction(title: failures == selected.count ? "Try Again" : "Connect", offersExit: true)
    }

    func begin(onChange: @escaping () -> Void) {
        visit += 1
        self.onChange = onChange
        attempted = []
        let visit = visit
        for agent in ManagedAgent.allCases {
            setup.read(agent) { [weak self] result in
                guard let self, visit == self.visit, !attempted.contains(agent) else { return }
                read(agent, result)
                onChange()
            }
        }
    }

    func end() {
        visit += 1
        connecting = []
        onChange = nil
    }

    func select(_ agent: ManagedAgent, _ isOn: Bool) {
        guard !isApplying, canSelect(agent) else { return }
        if isOn {
            staged.insert(agent)
        } else {
            staged.remove(agent)
            statuses[agent] = .available
        }
        onChange?()
    }

    func handle(_ action: OnboardingNavigation.Action, navigate: @escaping (OnboardingNavigation.Action) -> Void) {
        guard !isApplying else { return }
        switch action {
        case .advance where !selected.isEmpty:
            connecting = selected
            attempted.formUnion(connecting)
            onChange?()
            connectNext(visit: visit, allCurrent: true) { navigate(.advance) }
        case .skip:
            if finalAction.offersExit { navigate(.advance) }
        case .advance, .back, .dismiss:
            navigate(action)
        }
    }

    private var selected: [ManagedAgent] { ManagedAgent.allCases.filter(isSelected) }

    private func canSelect(_ agent: ManagedAgent) -> Bool { status(of: agent) == .available || hasFailed(agent) }

    private func hasFailed(_ agent: ManagedAgent) -> Bool {
        if case .failed = status(of: agent) { true } else { false }
    }

    private func read(_ agent: ManagedAgent, _ result: Result<AgentSetupState, AgentSetupError>) {
        let isConnectedElsewhere = !staged.contains(agent) && result == .success(.current)
        if interrupted.contains(agent), Self.couldBeInterrupted(result), !isConnectedElsewhere { return }
        interrupted.remove(agent)
        switch result {
        case .success(let state): settle(agent, state)
        case .failure(let error): statuses[agent] = .unreadable(error.message)
        }
    }

    // An install that stopped partway can read as any of these, so only the next attempt can settle it.
    private static func couldBeInterrupted(_ result: Result<AgentSetupState, AgentSetupError>) -> Bool {
        switch result {
        case .success(.notInstalled), .success(.edited), .success(.current), .failure: true
        case .success: false
        }
    }

    private func settle(_ agent: ManagedAgent, _ state: AgentSetupState) {
        if state == .notInstalled {
            statuses[agent] = .available
        } else {
            staged.remove(agent)
            statuses[agent] = .existing(state)
        }
    }

    private func connectNext(visit: Int, allCurrent: Bool, finish: @escaping () -> Void) {
        guard let agent = connecting.first else {
            if allCurrent { finish() }
            return
        }
        setup.connect(agent, interrupted.contains(agent)) { [weak self] result in
            guard let self, visit == self.visit else { return }
            connecting.removeFirst()
            switch result {
            case .success(let state):
                interrupted.remove(agent)
                settle(agent, state)
            case .failure(let error):
                interrupted.insert(agent)
                statuses[agent] = .failed(error.message)
            }
            onChange?()
            connectNext(visit: visit, allCurrent: allCurrent && result == .success(.current), finish: finish)
        }
    }
}
