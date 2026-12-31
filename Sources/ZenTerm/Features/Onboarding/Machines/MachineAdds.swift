import TerminalKit

// The adds a person starts during onboarding. The app owns them, so one still running outlives the step and its window.
final class MachineAdds {
    struct Access {
        let machines: () -> [TerminalKit.Machine]?
        let makeSetup: () -> ((MachineSetup.Job) -> MachineSetup)?
        let hosts: () async -> [String]
    }

    struct Session {
        let host: MachineSetups.Host
        let report: (_ notice: MachineAddNotice, _ retry: @escaping () -> Void) -> Bool
    }

    private struct Add {
        let id: String
        let setup: MachineSetup
        let observation: MachineSetup.Observation
        var isSeen = false
        var isListed = false
    }

    private let access: Access
    private let session: Session
    private let setups = MachineSetups()
    private var adds: [Add] = []
    private var isOnboarding = false
    private var hasStopped = false
    var onChange: (() -> Void)?

    init(access: Access, session: Session) {
        self.access = access
        self.session = session
        setups.move(to: session.host)
    }

    var machines: [TerminalKit.Machine]? { access.machines() }
    var hasServer: Bool { access.makeSetup() != nil }
    var running: [MachineSetup] { adds.map(\.setup) }

    var taken: Set<String> {
        Set((machines ?? []).map(\.entryID) + adds.filter(\.setup.isUnderWay).map(\.id))
    }

    func hosts() async -> [String] { await access.hosts() }

    // The list on screen can be older than the machines, so this checks again before it connects.
    func add(_ target: String, name: String? = nil, replacing previous: String? = nil) {
        let id = MachineAdd.storedTarget(target)
        guard !hasStopped, machines != nil, !taken.contains(id), let makeSetup = access.makeSetup() else {
            onChange?()
            return
        }
        if let previous {
            guard let old = adds.first(where: { $0.id == previous }), !old.setup.isUnderWay,
                !taken.contains(previous)
            else { return }
            release(old.setup)
        }
        start(makeSetup(.add(target: target, name: name)), id: id)
    }

    func removeAttempt(_ id: String) {
        guard !hasStopped, let add = adds.first(where: { $0.id == id }),
            !taken.contains(id)
        else { return }
        switch add.setup.state {
        case .idle, .failed:
            release(add.setup)
            onChange?()
        default: break
        }
    }

    func resultsSeen() {
        for index in adds.indices where !adds[index].setup.isUnderWay { adds[index].isSeen = true }
    }

    // The server can list a machine before or after its add ends, so only one it listed and then dropped was removed.
    func machinesChanged() {
        guard let machines else { return }
        let listed = Set(machines.map(\.entryID))
        for index in adds.indices where listed.contains(adds[index].id) { adds[index].isListed = true }
        for add in adds where add.isListed && !listed.contains(add.id) {
            if case .done = add.setup.state { release(add.setup) }
        }
        onChange?()
    }

    func onboardingOpened(in host: MachineSetups.Host) {
        guard !hasStopped else { return }
        isOnboarding = true
        setups.move(to: host)
    }

    func onboardingClosed() {
        guard isOnboarding, !hasStopped else { return }
        isOnboarding = false
        setups.move(to: session.host)
        reportResults()
    }

    func windowIsFree() {
        guard !hasStopped else { return }
        reportResults()
        setups.showNext()
    }

    func stop() {
        hasStopped = true
        setups.move(to: nil)
    }

    // A retry that fails at once as it did before changes no state, so nothing else would report it.
    private func start(_ setup: MachineSetup, id: String) {
        for ended in adds where ended.id == id { release(ended.setup) }
        let observation = setup.observe { [weak self] _ in self?.changed() }
        adds.append(Add(id: id, setup: setup, observation: observation))
        setups.hold(setup)
        setup.start()
        if !setup.isUnderWay { changed() }
    }

    private func changed() {
        onChange?()
        reportResults()
    }

    private func reportResults() {
        guard !isOnboarding, !hasStopped else { return }
        for add in adds where !add.setup.isUnderWay {
            let (setup, id) = (add.setup, add.id)
            if !add.isSeen, let notice = MachineAddNotice(setup) {
                let shown = session.report(notice) { [weak self] in
                    guard let self, !hasStopped, !taken.contains(id) else { return }
                    start(setup, id: id)
                }
                guard shown else { return }
            }
            release(setup)
        }
    }

    private func release(_ setup: MachineSetup) {
        adds.removeAll { $0.setup === setup }
        setups.release(setup)
    }
}

extension MachineSetup {
    // `isRunning` turns true only after the state has said so, which is too late for an observer of that change.
    var isUnderWay: Bool {
        switch state {
        case .running, .asking, .offeringInstall: true
        case .idle, .done, .failed: false
        }
    }
}
