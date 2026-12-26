// The right-click menu of a tool float's toolbar button.
@MainActor
enum ToolFloatMenu {
    enum Action {
        case edit, hideFromToolbar, close

        var title: String {
            switch self {
            case .edit: "Edit Tool Float…"
            case .hideFromToolbar: "Hide from Toolbar"
            case .close: PaneHeader.Control.end.label
            }
        }
    }

    // A running float hidden from the toolbar still has a button, which has nothing left to hide.
    static func groups(
        of float: ToolFloat, isRunning: Bool, run: @escaping (Action) -> Void
    ) -> [[RowMenu.Item]] {
        let setup: [Action] = float.showsInToolbar ? [.edit, .hideFromToolbar] : [.edit]
        return [setup, isRunning ? [.close] : []].map { group in
            group.map { action in RowMenu.Item(title: action.title, shortcut: nil) { run(action) } }
        }
    }
}
