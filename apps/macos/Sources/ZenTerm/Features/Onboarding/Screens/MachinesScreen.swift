import AppKit
import TerminalKit

final class MachinesScreen: OnboardingStep {
    let idea = StepIdea(
        icon: "server", title: "Work on any machine",
        text: "Add a Mac or Linux machine over SSH. Its workspaces and agents join your sidebar.",
        shortcut: .nextMachine)
    let adds: MachineAdds
    private var configHosts: [String]?
    // The hosts to offer, less the machines added by the time this visit first knew them.
    private var hosts: [String]?
    private var isServerLate = false
    private weak var list: MachineStepList?
    var onChange: () -> Void = {}
    var onEnterAddress: (MachineAdd?) -> Void = { _ in }

    init(adds: MachineAdds) {
        self.adds = adds
    }

    func mount(_ context: OnboardingStepContext) -> OnboardingStepPiece {
        let list = MachineStepList()
        self.list = list
        hosts = nil
        isServerLate = false
        list.onRemove = { [weak adds] in adds?.removeAttempt($0) }
        list.onAct = { [weak self] in self?.act(on: $0) }
        adds.onChange = { [weak self] in self?.refresh() }
        let reading = Task { [weak self, adds] in
            let found = await adds.hosts()
            guard !Task.isCancelled else { return }
            self?.read(found)
        }
        let wait = context.lifetime.clock.schedule(after: AppDelegate.layoutLoadSeconds) { [weak self] in
            self?.isServerLate = true
            self?.refresh()
        }
        context.lifetime.onCancel { [adds] in
            reading.cancel()
            wait()
            adds.onChange = nil
        }
        list.show(sections())
        adds.resultsSeen()
        let view = StepPieceView(
            scrolling: list,
            note: "ZenTerm asks before installing ZenTerm Server. You can add other machines in Settings → Machines.")
        return OnboardingStepPiece(view: view, focusStops: { [weak list] in list?.rows.flatMap(\.focusStops) ?? [] })
    }

    func sections() -> [MachineStepSection] {
        let machines = adds.machines
        if hosts == nil, let machines, let configHosts {
            let added = Set(machines.map(\.entryID))
            hosts = configHosts.filter { !added.contains(MachineAdd.storedTarget($0)) }
        }
        let isGone = !adds.hasServer || (machines == nil && isServerLate)
        let isPending = machines == nil && !isGone
        let offered = hosts ?? configHosts.flatMap { $0.isEmpty && isPending ? nil : $0 }
        let sections = MachineStepSection.list(machines: machines ?? [], hosts: offered, adds: adds.running)
        guard isGone || isPending else { return sections }
        let reason = isGone ? MachineSetup.ServerGone().localizedDescription : nil
        return sections.map { $0.withoutServer(because: reason) }
    }

    private func read(_ found: [String]) {
        configHosts = found
        hosts = nil
        refresh()
    }

    private func refresh() {
        list?.show(sections())
        adds.resultsSeen()
        onChange()
    }

    private func act(on entry: MachineStepEntry) {
        switch entry.action {
        case .add(let target): adds.add(target)
        case .edit(let draft): onEnterAddress(draft)
        case .enterAddress: onEnterAddress(nil)
        case .copy(let command): NSPasteboard.general.replaceContents(with: command)
        case nil: break
        }
    }
}
