import AppKit
import WorktreeKit

// The branch fills in later: reading `HEAD` is filesystem I/O and can't run on the main thread.
final class WorkspacePickerRowView: SelectableRowView {
    enum Style {
        case workspace
        case openChild
        case closedChild
        case ghost

        var ink: ChromeTheme.InkLevel {
            switch self {
            case .workspace, .openChild: return .normal
            case .closedChild: return .muted
            case .ghost: return .faint
            }
        }

        var isChild: Bool { self == .openChild || self == .closedChild }

        func icon(isOpen: Bool) -> ProcessIcon {
            switch (isChild, isOpen) {
            case (true, true): return .workspaceWorktree
            case (true, false): return .closedWorktree
            case (false, true): return .workspace
            case (false, false): return .closedWorkspace
            }
        }
    }

    let workspace: Workspace?
    let worktree: Worktree?
    let running: RunningWorkspace?
    let style: Style
    let label: String
    let state: WorkspacePickerList.State?
    private let statusPath: URL?
    private let churnLabel: NSTextField
    private var shownStatus: GitStatus?
    private(set) var statusRendersForTesting = 0

    private struct GitStatus: Equatable {
        var head: String?
        var churn = GitChurn()
        var removed: String?
    }

    static func churnText(_ churn: GitChurn) -> NSAttributedString {
        let chrome = Theme.current.chrome
        func token(_ text: String, _ tone: ConfirmCardList.Tone) -> NSAttributedString {
            NSAttributedString(
                string: text,
                attributes: [.foregroundColor: ConfirmCardList.color(tone, chrome), .font: StatusTokens.font])
        }
        var groups: [NSAttributedString] = []
        if churn.ahead > 0 { groups.append(token("⇡\(churn.ahead)", .role(\.info))) }
        if churn.behind > 0 { groups.append(token("⇣\(churn.behind)", .role(\.destructive))) }
        groups += GitStatusCategory.tokens(counting: churn.count(of:)).map {
            token($0.text, $0.category.tone)
        }
        return StatusTokens.joined(groups)
    }

    static let typeRail = "Worktree"

    convenience init(workspace: Workspace) {
        self.init(
            workspace: workspace, worktree: nil, running: nil, label: workspace.title,
            statusPath: workspace.path, style: .workspace, state: nil)
    }

    // Another machine's folder has no git status here.
    convenience init(machineWorkspace workspace: Workspace, state: WorkspacePickerList.State?) {
        self.init(
            workspace: workspace, worktree: nil, running: nil, label: workspace.title, statusPath: nil,
            style: .workspace, state: state)
    }

    convenience init(machineOpen running: RunningWorkspace, state: WorkspacePickerList.State?) {
        self.init(
            workspace: nil, worktree: nil, running: running, label: running.name, statusPath: nil, style: .workspace,
            state: state)
    }

    convenience init(worktree: Worktree, parent: Workspace, state: WorkspacePickerList.State? = nil) {
        self.init(
            workspace: parent, worktree: worktree, running: nil, label: Self.typeRail,
            statusPath: worktree.path, style: state == nil ? .closedChild : .openChild, state: state)
    }

    convenience init(open: RunningWorkspace, state: WorkspacePickerList.State?) {
        self.init(
            workspace: nil, worktree: nil, running: open,
            label: open.isWorktree ? open.pinnedName ?? Self.typeRail : open.name, statusPath: open.folder,
            style: open.isWorktree ? .openChild : .workspace, state: state)
    }

    convenience init(ghost: RunningWorkspace) {
        self.init(
            workspace: nil, worktree: nil, running: ghost, label: ghost.name, statusPath: nil,
            style: .ghost, state: nil)
    }

    private init(
        workspace: Workspace?, worktree: Worktree?, running: RunningWorkspace?, label: String,
        statusPath: URL?, style: Style, state: WorkspacePickerList.State?
    ) {
        self.workspace = workspace
        self.worktree = worktree
        self.running = running
        self.style = style
        self.label = label
        self.state = state
        self.statusPath = statusPath
        let churn = NSTextField(labelWithString: "")
        churn.alignment = .right
        churn.lineBreakMode = .byClipping
        churn.maximumNumberOfLines = 1
        churn.setContentHuggingPriority(.required, for: .horizontal)
        churn.setContentCompressionResistancePriority(.defaultHigh + 1, for: .horizontal)
        churnLabel = churn
        super.init(
            Content(
                title: label, titleSuffix: state?.rawValue, leading: .process(style.icon(isOpen: state != nil)),
                ink: style.ink,
                nesting: style.isChild ? .indented : .none),
            accessories: { [churn, $0] })
        applyGitStatus()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    static func headDescription(_ head: String, _ worktree: Worktree?) -> String {
        guard let worktree else { return "on branch \(head)" }
        return worktree.branch == nil
            ? "worktree with a detached head at \(head)" : "worktree on branch \(head)"
    }

    func applyGitStatus() {
        guard let statusPath else { return }
        let status =
            running?.removedWorktreeName.map { GitStatus(removed: $0) }
            ?? GitStatus(
                head: worktree.map(\.name) ?? GitRepoStatus.branch(statusPath, on: .thisMac),
                churn: GitRepoStatus.churn(statusPath, on: .thisMac) ?? GitChurn())
        guard status != shownStatus else { return }
        shownStatus = status
        statusRendersForTesting += 1
        if let removed = status.removed {
            return applyRemoved(removed)
        }
        detail = status.head ?? ""
        detailLabel.setAccessibilityLabel(status.head.map { Self.headDescription($0, worktree) })
        announce()
        churnLabel.attributedStringValue = Self.churnText(status.churn)
    }

    private func applyRemoved(_ name: String) {
        detail = "\(name) \(WorktreeOrigin.removedDetail)"
        detailLabel.setAccessibilityLabel("worktree \(name), \(WorktreeOrigin.removedDetail)")
        announce()
        churnLabel.attributedStringValue = NSAttributedString()
    }

    private func announce() {
        let parts = [detailLabel.accessibilityLabel(), state?.rawValue].compactMap { $0 }
        setAccessibilityValue(parts.isEmpty ? nil : parts.joined(separator: ", "))
    }
}
