import CoreGraphics
import TabKit

// Where a dragged pane, tab or workspace lands in the tab bar and the nav. Every frame and point is measured from one
// view's top left.
struct NavDropPlan {
    enum Item: Equatable {
        // `opensTabHere` is false for a pane whose new tab in its own workspace would hold what its tab does.
        case pane(in: WorkspaceID, opensTabHere: Bool)
        case tab(TabID, in: WorkspaceID)
        // A closed workspace goes by the first worktree under its heading row, and is no worktree itself.
        case workspace(WorkspaceID, isWorktree: Bool)
    }

    enum Arrival { case takes, full, inFocusMode, isHere }

    struct Chip {
        let id: TabID
        let frame: CGRect
    }

    struct Bar {
        let workspace: WorkspaceID
        let shownTab: TabID?
        let machine: String?
        let frame: CGRect
        let chips: [Chip]
    }

    struct Row {
        let id: WorkspaceID
        let machine: String?
        let frame: CGRect
        // A closed workspace's row over the worktrees it heads: part of the block, and no target.
        var isHeading = false
    }

    enum Place: Equatable {
        case tab(TabID)
        case workspace(WorkspaceID)
    }

    enum Drop: Equatable {
        case into(Place)
        case step(Int)
    }

    enum Shown: Equatable {
        case nothing
        case takes(CGRect)
        case refused(CGRect)
        case line(CGRect)
    }

    struct Answer: Equatable {
        var shows = Shown.nothing
        var drop: Drop?
        // What shows once a pane or a tab rests here. A dragged workspace changes nothing on screen.
        var holds: Place?
    }

    let item: Item
    let machine: String?
    let bar: Bar
    // The whole sidebar, over the panes while it is undocked, and the part its rows show in.
    let sidebar: CGRect
    let nav: CGRect
    let rows: [Row]
    // What a dragged workspace reorders among, top first.
    let peers: [[WorkspaceID]]
    let arrival: (TabID) -> Arrival

    // Whether a pane slot under the point is out of reach.
    func coversPanes(at point: CGPoint) -> Bool { bar.frame.contains(point) || sidebar.contains(point) }

    func answer(at point: CGPoint) -> Answer {
        if bar.frame.contains(point) { return barAnswer(at: point.x) }
        guard nav.contains(point) else { return Answer() }
        if case .workspace(let id, let isWorktree) = item {
            return reorder(id, isWorktree: isWorktree, at: point.y)
        }
        return rows.first { !$0.isHeading && $0.frame.contains(point) }.map(rowAnswer) ?? Answer()
    }

    private func barAnswer(at x: CGFloat) -> Answer {
        switch item {
        case .workspace: return Answer()
        case .tab(let id, _):
            guard let from = bar.chips.firstIndex(where: { $0.id == id }) else { return Answer() }
            let spans = bar.chips.map { $0.frame.minX...$0.frame.maxX }
            let to = ReorderSlot.index(moving: from, to: x, among: spans)
            guard to != from else { return Answer() }
            let gap = ChromeMetrics.Spacing.s4 / 2
            let edge = to > from ? spans[to].upperBound + gap : spans[to].lowerBound - gap
            let chip = bar.chips[to].frame
            let line = CGRect(
                x: min(max(edge, bar.frame.minX), bar.frame.maxX) - InsertionLine.thickness / 2, y: chip.minY,
                width: InsertionLine.thickness, height: chip.height)
            return Answer(shows: .line(line), drop: .step(to - from))
        case .pane(let home, let opensTabHere):
            if let chip = bar.chips.first(where: { ($0.frame.minX...$0.frame.maxX).contains(x) }) {
                return chipAnswer(chip)
            }
            guard let last = bar.chips.last?.frame, x > last.maxX, bar.machine == machine,
                opensTabHere || bar.workspace != home
            else { return Answer() }
            let start = last.maxX + ChromeMetrics.Spacing.s4
            let slot = CGRect(
                x: start, y: last.minY, width: min(TabChip.minWidth, max(bar.frame.maxX - start, 0)),
                height: last.height)
            return Answer(shows: .takes(slot), drop: .into(.workspace(bar.workspace)))
        }
    }

    private func chipAnswer(_ chip: Chip) -> Answer {
        guard bar.machine == machine else { return Answer(shows: .refused(chip.frame)) }
        let holds = chip.id == bar.shownTab ? nil : Place.tab(chip.id)
        switch arrival(chip.id) {
        case .takes: return Answer(shows: .takes(chip.frame), drop: .into(.tab(chip.id)), holds: holds)
        case .full: return Answer(shows: .refused(chip.frame), holds: holds)
        case .inFocusMode: return Answer(shows: .refused(chip.frame))
        case .isHere: return Answer(holds: holds)
        }
    }

    private func rowAnswer(_ row: Row) -> Answer {
        guard row.machine == machine else { return Answer(shows: .refused(row.frame)) }
        let takes = Answer(shows: .takes(row.frame), drop: .into(.workspace(row.id)))
        var answer: Answer
        switch item {
        case .workspace: return Answer()
        case .tab(_, let home): answer = home == row.id ? Answer() : takes
        case .pane(let home, let opensTabHere):
            answer = home == row.id && !opensTabHere ? Answer(shows: .refused(row.frame)) : takes
        }
        if row.id != bar.workspace { answer.holds = .workspace(row.id) }
        return answer
    }

    // Nothing outside the peers, which is outside the machine's section or the worktree's block. A folded section
    // hides peers, so nothing reorders there.
    private func reorder(_ id: WorkspaceID, isWorktree: Bool, at y: CGFloat) -> Answer {
        let blocks = peers.compactMap { peer in
            rows.filter { peer.contains($0.id) && !(isWorktree && $0.isHeading) }.map(\.frame)
                .reduce(nil) { (whole: CGRect?, row) in whole?.union(row) ?? row }
        }
        guard blocks.count == peers.count, let from = peers.firstIndex(where: { $0.contains(id) }),
            let first = blocks.first, let last = blocks.last,
            (first.minY - Self.reach...last.maxY + Self.reach).contains(y)
        else { return Answer() }
        let to = ReorderSlot.index(moving: from, to: y, among: blocks.map { $0.minY...$0.maxY })
        guard to != from else { return Answer() }
        let edge = to > from ? blocks[to].maxY : blocks[to].minY
        let line = CGRect(
            x: blocks[to].minX, y: edge - InsertionLine.thickness / 2, width: blocks[to].width,
            height: InsertionLine.thickness)
        return Answer(shows: .line(line), drop: .step(to - from))
    }

    private static let reach = ChromeMetrics.Spacing.s8
}
