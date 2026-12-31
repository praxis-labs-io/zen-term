import ControlProtocol
import Foundation
import TerminalKit

// One run of Add Machine, Log In or Update: the step it is on, the question ssh is asking, and how it ended.
@MainActor
final class MachineSetup {
    enum Job: Equatable {
        case add(target: String, name: String?)
        case logIn(machine: String)
        case update(machine: String)
    }

    enum Step: Equatable { case logIn, install, update }

    enum Outcome: Equatable {
        case added(AddedMachine)
        case loggedIn
        case updated
    }

    enum State: Equatable {
        case idle
        case running(Step)
        case asking(MachineLoginQuestion, during: Step)
        // The machine has no server, or one too old, and installing waits on a person's yes.
        case offeringInstall(MachineRefused)
        case done(Outcome)
        case failed(String)

        var needsPerson: Bool {
            switch self {
            case .asking, .offeringInstall: true
            case .idle, .running, .done, .failed: false
            }
        }
    }

    // Listens for as long as its holder keeps it.
    final class Observation {
        fileprivate let changed: (State) -> Void

        fileprivate init(_ changed: @escaping (State) -> Void) { self.changed = changed }
    }

    private struct Observer { weak var observation: Observation? }

    struct Runner {
        var add: (MachineAdd, LoginAskpass?, MachineDeadline) async throws -> AddedMachine
        var change: (MachineChange, _ machine: String, MachineDeadline) async throws -> Void
        // Nil while another add of the target runs.
        var claim: (_ target: String) -> InFlightAdds.Claim?
    }

    struct ServerGone: LocalizedError {
        var errorDescription: String? { "ZenTerm Server isn't running on this Mac." }
    }

    let job: Job
    private(set) var state = State.idle {
        didSet {
            guard state != oldValue else { return }
            for observer in observers { observer.observation?.changed(state) }
        }
    }
    private var observers: [Observer] = []

    private let runner: Runner
    private let logins: MachineLogins
    private let loginAskpass: (MachineAskpass) -> LoginAskpass?
    private var askpass: MachineAskpass?
    private var running: Task<Void, Never>?
    private var deadline: MachineDeadline?
    private var claim: InFlightAdds.Claim?
    private var step = Step.logIn

    init(
        job: Job, runner: Runner, logins: MachineLogins,
        loginAskpass: @escaping (MachineAskpass) -> LoginAskpass? = { MachineLogins.loginAskpass(for: $0) }
    ) {
        self.job = job
        self.runner = runner
        self.logins = logins
        self.loginAskpass = loginAskpass
    }

    isolated deinit {
        if canStop {
            deadline?.cancel()
            claim?.abandon()
        }
        claim?.release()
        running?.cancel()
        askpass.map(logins.end)
    }

    func observe(_ changed: @escaping (State) -> Void) -> Observation {
        let observation = Observation(changed)
        observers.removeAll { $0.observation == nil }
        observers.append(Observer(observation: observation))
        return observation
    }

    var isRunning: Bool { running != nil }

    // A login or an add's connect stops with its ssh; an install or update would leave the machine half-copied.
    var canStop: Bool { running != nil && step == .logIn }

    // The CLI learns the platform only once it installs, and every platform's folder sits in the account's home.
    static func installPrompt(for refused: MachineRefused, target: String) -> ConfirmPrompt {
        let found =
            refused.kind == "hc_missing"
            ? "\(target) has no ZenTerm Server." : "\(target)'s ZenTerm Server is too old to connect to."
        return ConfirmPrompt(
            title: "Install ZenTerm Server",
            body: .message("\(found) Installing copies it into your home folder on \(target) and starts it there."),
            confirmLabel: "Install")
    }

    func start() {
        guard state == .idle || isFailed else { return }
        switch job {
        case .add(let target, let name):
            claim?.release()
            guard let claim = runner.claim(target) else {
                state = .failed("another window is adding it.")
                return
            }
            self.claim = claim
            let add = MachineAdd(target: target, name: name)
            run(.logIn, within: MachineAdd.timeout) { [runner] askpass, deadline in
                .added(try await runner.add(add, askpass, deadline))
            }
        case .logIn(let machine):
            run(.logIn, within: MachineChange.logIn(askpass: nil).timeout) { [runner] askpass, deadline in
                try await runner.change(.logIn(askpass: askpass), machine, deadline)
                return .loggedIn
            }
        case .update(let machine):
            run(.update, within: MachineChange.update.timeout) { [runner] _, deadline in
                try await runner.change(.update, machine, deadline)
                return .updated
            }
        }
    }

    // The ssh master the first login opened is still up, so the rerun asks nothing again.
    func install() {
        guard case .offeringInstall = state else { return }
        if case .logIn(let machine) = job {
            run(.install, within: MachineChange.update.timeout) { [runner] _, deadline in
                try await runner.change(.update, machine, deadline)
                return .updated
            }
            return
        }
        guard case .add(let target, let name) = job else { return }
        let add = MachineAdd(target: target, name: name, installs: true)
        run(.install, within: MachineAdd.timeout) { [runner] askpass, deadline in
            .added(try await runner.add(add, askpass, deadline))
        }
    }

    func answer(_ answer: AskpassAnswer) { askpass?.answer(answer) }

    func trustHostKey() { askpass?.trustHostKey() }

    // ssh may ask again after a refused answer, so the run's askpass ends and the next prompt fails at once.
    func decline() {
        askpass?.decline()
        if running != nil { endAsking() }
    }

    // A stopped add may already be in the server's hands, which finishes it, so the machine it adds is removed.
    func cancel() {
        if running != nil {
            guard canStop else { return }
            deadline?.cancel()
            claim?.abandon()
        }
        claim?.release()
        claim = nil
        running?.cancel()
        running = nil
        endAsking()
        state = .idle
    }

    private var isFailed: Bool {
        if case .failed = state { return true }
        return false
    }

    private func run(
        _ step: Step, within seconds: TimeInterval,
        _ work: @escaping (LoginAskpass?, MachineDeadline) async throws -> Outcome
    ) {
        guard running == nil else { return }
        self.step = step
        state = .running(step)
        let login = askpass ?? beginAsking()
        let carried = loginAskpass(login)
        let deadline = MachineDeadline(unattended: seconds)
        self.deadline = deadline
        running = Task { [weak self] in
            let ended: State
            do {
                ended = .done(try await work(carried, deadline))
            } catch let refused as MachineRefused where refused.needsInstall && step == .logIn {
                ended = .offeringInstall(refused)
            } catch {
                ended = .failed(error.localizedDescription)
            }
            guard let self, !Task.isCancelled else { return }
            self.running = nil
            if case .offeringInstall = ended {
            } else {
                self.endAsking()
                self.claim?.release()
                self.claim = nil
            }
            self.state = ended
        }
    }

    private func beginAsking() -> MachineAskpass {
        let askpass = logins.begin()
        askpass.onQuestionChange = { [weak self] question in
            guard let self, self.running != nil else { return }
            if question == nil { self.deadline?.resume() } else { self.deadline?.pause() }
            self.state = question.map { .asking($0, during: self.step) } ?? .running(self.step)
        }
        self.askpass = askpass
        return askpass
    }

    private func endAsking() {
        askpass.map(logins.end)
        askpass = nil
    }
}
