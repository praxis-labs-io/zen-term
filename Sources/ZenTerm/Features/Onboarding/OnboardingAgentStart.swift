import AgentSetup
import Foundation

struct OnboardingAgentStart: Equatable {
    struct Target: Equatable {
        let folder: URL
        let name: String
        var openWorkspace: OnboardingWorkspaceList.OpenWorkspace?

        static func resolve(
            folders: [URL], in session: OnboardingWorkspaceList.Session, known: [OnboardingWorkspaceList.Row]
        ) -> Self? {
            guard session.isReady else { return nil }
            if let folder = folders.first {
                let address = OnboardingWorkspaceList.Address(folder)
                let matches = known.filter { $0.address == address && $0.machine == nil }
                let row = matches.first(where: \.isCurrent) ?? matches.first { $0.state == .open } ?? matches.first
                return Self(
                    folder: folder, name: row?.name ?? OnboardingWorkspaceList.name(of: folder),
                    openWorkspace: row?.openWorkspace)
            }
            guard
                let row = session.rows.first(where: {
                    $0.isCurrent && $0.state == .open && $0.address.machineID == nil && $0.machine == nil
                })
            else { return nil }
            return Self(
                folder: URL(fileURLWithPath: row.address.path, isDirectory: true), name: row.name,
                openWorkspace: row.openWorkspace)
        }
    }

    let agent: ManagedAgent
    let target: Target

    var program: PaneProgram { PaneProgram(command: agent == .agy ? "zen agy" : agent.rawValue) }

    func open<Place>(
        find: (OnboardingWorkspaceList.Address, OnboardingWorkspaceList.OpenWorkspace?) -> Place?,
        reopen: (OnboardingWorkspaceList.Address) -> Place? = { _ in nil },
        append: (Place, URL, PaneProgram) -> Place?,
        create: (Target, PaneProgram) -> Place
    ) -> Place? {
        let address = OnboardingWorkspaceList.Address(target.folder)
        if let place = find(address, target.openWorkspace) { return append(place, target.folder, program) }
        guard target.openWorkspace == nil else { return nil }
        if let place = reopen(address) { return append(place, target.folder, program) }
        return create(target, program)
    }
}
