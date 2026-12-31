import Foundation
import WorktreeKit
import ZenTermCore

struct OnboardingWorkspaceList {
    struct Address: Hashable {
        let machineID: String?
        let path: String

        init(_ folder: URL, on machineID: String? = nil) {
            self.machineID = machineID
            path = folder.standardizedFileURL.path
        }
    }

    struct OpenWorkspace: Equatable {
        let window: Int
        let id: WorkspaceID

        func matches(_ address: Address, at folder: Address, excluding home: Self?) -> Bool {
            address == folder && self != home
        }
    }

    struct Row: Equatable {
        enum State { case open, closed, pending }

        let address: Address
        let name: String
        let machine: String?
        var state: State
        var isCurrent = false
        var openWorkspace: OpenWorkspace?
        var isChosen = false

        init(_ workspace: RunningWorkspace, isCurrent: Bool = false) {
            address = Address(workspace.folder, on: workspace.machineID ?? workspace.machine)
            name = workspace.name
            machine = workspace.machine
            state = workspace.id == nil ? .closed : .open
            openWorkspace = workspace.id.map { OpenWorkspace(window: workspace.window, id: $0) }
            self.isCurrent = isCurrent
        }

        init(folder: URL, name: String, state: State, machine: String? = nil, machineID: String? = nil) {
            address = Address(folder, on: machineID)
            self.name = name
            self.machine = machine
            self.state = state
        }
    }

    struct Session {
        var rows: [Row] = []
        var isReady = true
        var hasWindow = true
    }

    let rows: [Row]
    let isLoading: Bool

    init(session: Session, configured: [Row]?, folders: [URL], readingRemote: Bool = false) {
        var byAddress: [Address: Row] = [:]
        var order: [Address] = []
        for row in session.rows + (configured ?? []) {
            if let prior = byAddress[row.address] {
                if row.isCurrent || (prior.state == .closed && row.state == .open) { byAddress[row.address] = row }
            } else {
                order.append(row.address)
                byAddress[row.address] = row
            }
        }
        var picked: Set<Address> = []
        let pending = folders.filter {
            let address = Address($0)
            return byAddress[address]?.state != .open && picked.insert(address).inserted
        }
        order.removeAll { picked.contains($0) }
        for folder in pending {
            let key = Address(folder)
            let name = byAddress[key]?.name ?? Self.name(of: folder)
            order.append(key)
            byAddress[key] = Row(folder: folder, name: name, state: .pending)
        }
        let chosen = Set(folders.map { Address($0) })
        rows = order.compactMap { address in
            guard var row = byAddress[address] else { return nil }
            row.isChosen = chosen.contains(address)
            return row
        }
        isLoading = !session.isReady || configured == nil || readingRemote
    }

    static func name(of folder: URL) -> String {
        workspaceName(
            facts: WorkspaceFacts(pinned: nil, given: nil, paneFolder: nil, folder: folder.path),
            home: HomeFolder.path)
    }

    func picker() -> OpenWorkspaces {
        guard !rows.isEmpty else { return isLoading ? OpenWorkspaces([], isLoading: true) : .home }
        var opening: Set<WorkspaceID> = []
        var current: WorkspaceID?
        let items = rows.enumerated().map { index, row in
            let id = WorkspaceID(raw: index + 1)
            if row.isCurrent { current = id }
            if row.state != .open { opening.insert(id) }
            return RunningWorkspace(
                window: 0, id: id, name: row.name, folder: URL(fileURLWithPath: row.address.path),
                isWorktree: false, removedWorktreeName: nil, machine: row.machine, machineID: row.address.machineID)
        }
        return OpenWorkspaces(items, current: current, opening: opening, isLoading: isLoading, marksFirstCurrent: false)
    }
}
