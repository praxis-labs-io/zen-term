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
    let state: WorkspacePickerList.State?
    private let statusPath: URL?
    // A parent kept in a search only for its worktree reads quieter than the rows the query matched.
    var isContext = false {
        didSet { if isContext != oldValue { renderTitle() } }
    }
    var fold: WorkspacePickerList.Fold? {
        didSet { if fold != oldValue { showFold() } }
    }
    var read: WorkspacePickerWorktrees.Read? {
        didSet { if read != oldValue { showRead() } }
    }
    var onToggleFold: () -> Void = {}
    private let churnLabel: NSTextField
    private let readMark = NSStackView()
    private let foldSlot = FoldSlot()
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

    // Another machine's folder is never read with this Mac's git.
    static func branch(of running: RunningWorkspace) -> String? {
        running.machine == nil ? GitRepoStatus.branch(running.folder, on: .thisMac) : nil
    }

    convenience init(workspace: Workspace) {
        self.init(
            workspace: workspace, worktree: nil, running: nil, title: workspace.title,
            statusPath: workspace.path, style: .workspace, state: nil)
    }

    convenience init(machineWorkspace workspace: Workspace) {
        self.init(
            workspace: workspace, worktree: nil, running: nil, title: workspace.title, statusPath: nil,
            style: .workspace, state: nil)
    }

    convenience init(worktree: Worktree, parent: Workspace, state: WorkspacePickerList.State? = nil) {
        self.init(
            workspace: parent, worktree: worktree, running: nil, title: worktree.name,
            statusPath: worktree.path, style: state == nil ? .closedChild : .openChild, state: state)
    }

    convenience init(open: RunningWorkspace, state: WorkspacePickerList.State?) {
        self.init(
            workspace: nil, worktree: nil, running: open,
            title: WorkspacePickerList.title(of: open, branch: Self.branch(of: open)),
            statusPath: open.machine == nil ? open.folder : nil,
            style: open.isWorktree ? .openChild : .workspace, state: state)
    }

    convenience init(ghost: RunningWorkspace) {
        self.init(
            workspace: nil, worktree: nil, running: ghost, title: ghost.name, statusPath: nil,
            style: .ghost, state: nil)
    }

    private init(
        workspace: Workspace?, worktree: Worktree?, running: RunningWorkspace?, title: String,
        statusPath: URL?, style: Style, state: WorkspacePickerList.State?
    ) {
        self.workspace = workspace
        self.worktree = worktree
        self.running = running
        self.style = style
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
                title: title, titleSuffix: state == .current ? state?.rawValue : nil,
                leading: .process(style.icon(isOpen: state != nil)),
                ink: style.ink,
                nesting: style.isChild ? .indented : .none),
            titleAccessory: foldSlot,
            accessories: { [readMark] in [readMark, churn, $0] })
        readMark.setHuggingPriority(.required, for: .horizontal)
        readMark.isHidden = true
        showsTitleAccessory = false
        foldSlot.button.onTap = { [weak self] in self?.onToggleFold() }
        applyGitStatus()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    // An open worktree's head may be a branch or a short head, so it is named without saying which.
    static func headDescription(_ head: String, _ worktree: Worktree?, isWorktree: Bool) -> String {
        guard isWorktree else { return "on branch \(head)" }
        guard let worktree else { return "worktree at \(head)" }
        return worktree.branch == nil ? "worktree with a detached head at \(head)" : "worktree on branch \(head)"
    }

    private func renderTitle() {
        var shown = content
        if let running, running.id != nil {
            shown.title = WorkspacePickerList.title(of: running, branch: Self.branch(of: running))
        }
        shown.ink = isContext && style.ink == .normal ? .muted : style.ink
        render(shown)
    }

    func applyGitStatus() {
        let status = currentStatus
        guard status != shownStatus else { return }
        shownStatus = status
        statusRendersForTesting += 1
        renderTitle()
        detail = detailText(status)
        announce(status)
        churnLabel.attributedStringValue = status.removed == nil ? Self.churnText(status.churn) : NSAttributedString()
    }

    private var currentStatus: GitStatus {
        if let removed = running?.removedWorktreeName { return GitStatus(removed: removed) }
        let branch = statusPath.flatMap { GitRepoStatus.branch($0, on: .thisMac) }
        return GitStatus(
            head: worktree?.name ?? branch ?? running?.originName,
            churn: statusPath.flatMap { GitRepoStatus.churn($0, on: .thisMac) } ?? GitChurn())
    }

    // A worktree's title is its branch, so the branch shows at the right only beside a name the user gave it.
    private func detailText(_ status: GitStatus) -> String {
        if let removed = status.removed {
            return running?.pinnedName == nil
                ? WorktreeOrigin.removedDetail : "\(removed) \(WorktreeOrigin.removedDetail)"
        }
        return style.isChild && running?.pinnedName == nil ? "" : status.head ?? ""
    }

    private func showFold() {
        foldSlot.button.isHidden = fold == nil
        if let fold {
            foldSlot.button.arrow = fold.isUnfolded ? .unfolded : .folded
            foldSlot.button.setAccessibilityLabel(fold.actionTitle)
        }
        placeFoldSlot()
        announce(shownStatus ?? currentStatus)
    }

    private func showRead() {
        let isLoading = read == .loading
        foldSlot.spinner.isHidden = !isLoading
        foldSlot.spinner.isSpinning = isLoading
        let failed = read != nil && !isLoading
        readMark.setViews(failed ? [IconBadge(process: .unreadableWorktrees, size: .small)] : [], in: .center)
        readMark.isHidden = !failed
        placeFoldSlot()
        announce(shownStatus ?? currentStatus)
    }

    private func placeFoldSlot() {
        showsTitleAccessory = fold != nil || read == .loading
    }

    private func announce(_ status: GitStatus) {
        let git =
            status.removed.map { "worktree \($0), \(WorktreeOrigin.removedDetail)" }
            ?? status.head.map { Self.headDescription($0, worktree, isWorktree: style.isChild) }
        let reading = read.map { $0 == .loading ? "Reading worktrees" : "Couldn't read worktrees" }
        let folding = fold.map { $0.isUnfolded ? "unfolded" : "folded" }
        let parts = [git, state?.rawValue, reading, folding].compactMap { $0 }
        setAccessibilityValue(parts.isEmpty ? nil : parts.joined(separator: ", "))
    }

    // The chevron and the first-load spinner share one square, as tall as the chevron's click target.
    private final class FoldSlot: NSView {
        let button = AppButton(variant: .quietLink, arrow: .folded)
        let spinner = Spinner()

        override var firstBaselineOffsetFromTop: CGFloat { button.firstBaselineOffsetFromTop }

        init() {
            super.init(frame: .zero)
            translatesAutoresizingMaskIntoConstraints = false
            button.isHidden = true
            spinner.isHidden = true
            addSubview(button)
            addSubview(spinner)
            let side = ChromeMetrics.Height.control
            NSLayoutConstraint.activate([
                widthAnchor.constraint(equalToConstant: side), heightAnchor.constraint(equalToConstant: side),
                button.widthAnchor.constraint(equalTo: widthAnchor),
                button.centerXAnchor.constraint(equalTo: centerXAnchor),
                button.centerYAnchor.constraint(equalTo: centerYAnchor),
                spinner.centerXAnchor.constraint(equalTo: centerXAnchor),
                spinner.centerYAnchor.constraint(equalTo: centerYAnchor),
            ])
        }

        required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }
    }
}
