import AppKit

final class WorkspacePickerUnreadRowView: SelectableRowView {
    init(name: String, read: WorkspacePickerWorktrees.Read) {
        super.init(Self.content(name: name, read: read))
        show(read, name: name)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    func show(_ read: WorkspacePickerWorktrees.Read, name: String) {
        var reason: String?
        if case .failed(let failure) = read { reason = failure }
        if tooltip?.label != reason {
            tooltip?.hide(from: self)
            tooltip = reason.map { TooltipHost(label: $0, style: .paragraph) }
        }
        setAccessibilityHelp(reason)
        render(Self.content(name: name, read: read))
    }

    private static func content(name: String, read: WorkspacePickerWorktrees.Read) -> Content {
        guard case .failed = read else {
            return Content(
                title: "Reading worktrees for \(name)…", leading: .spinner, ink: .muted, nesting: .indented)
        }
        return Content(
            title: "Couldn't read worktrees for \(name)", leading: .process(.unreadableWorktrees), ink: .muted,
            nesting: .indented)
    }
}
