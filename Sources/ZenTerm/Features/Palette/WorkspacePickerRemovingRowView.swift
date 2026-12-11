import AppKit
import WorktreeKit

final class WorkspacePickerRemovingRowView: SelectableRowView {
    let name: String

    init(worktree: Worktree) {
        name = worktree.name
        super.init(Content(title: "Removing \(name)…", leading: .spinner, ink: .faint, nesting: .indented))
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }
}
