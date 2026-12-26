// The right-click menu a machine's heading and its tile share.
struct MachineMenu {
    enum Action: Equatable {
        case start(MachineAction)
        case newWorkspace
        case edit

        // The menu is titled with the machine's name, so its items leave it out.
        var title: String {
            switch self {
            case .start(.reconnect): "Reconnect"
            case .start(.logIn): "Log In"
            case .start(.update): "Update"
            case .newWorkspace: "New Workspace"
            case .edit: "Edit Machine…"
            }
        }
    }

    let title: String
    let items: [[RowMenu.Item]]

    init(_ head: SidebarSectionItem, listsThisMac: Bool, run: @escaping (Action) -> Void) {
        title = head.displayTitle
        items = Self.actions(for: head, listsThisMac: listsThisMac).map { group in
            group.map { action in RowMenu.Item(title: action.title, shortcut: nil) { run(action) } }
        }
    }

    // Settings lists this Mac only beside machine tiles, and another machine only once the server does.
    static func actions(for head: SidebarSectionItem, listsThisMac: Bool) -> [[Action]] {
        let isListed = head.machine == nil ? listsThisMac : head.state != nil
        let starts = head.action.map { [Action.start($0)] } ?? []
        return [starts + (head.addsWorkspace ? [.newWorkspace] : []), isListed ? [.edit] : []].filter { !$0.isEmpty }
    }
}
