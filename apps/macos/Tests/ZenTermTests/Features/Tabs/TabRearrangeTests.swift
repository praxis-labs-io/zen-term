import AppKit
import LayoutKit
import PaneKit
import TerminalKit
import Testing
import ZenTermTestSupport

@testable import ZenTerm

@Suite(.leakChecked, .serialized, .scopedMotion)
@MainActor
final class TabRearrangeTests {
    private let mounted: MountedTab
    private let names = ["a", "b", "c", "d"]

    init() {
        mounted = MountedTab(size: NSSize(width: 2000, height: 1000))
        tab.split(.vertical)
        tab.split(.vertical)
        tab.split(.horizontal)
        mounted.settle()
    }

    isolated deinit {
        mounted.shutdown()
    }

    private var tab: TabController { mounted.tab }

    private func address(_ surface: TerminalSurface) -> String? {
        zip(names, mounted.spawned).first { $1 === surface }?.0
    }

    private func token(_ name: String) throws -> Int {
        try #require(tab.treePane(showing: name, of: address)?.token)
    }

    private func frame(_ name: String) throws -> CGRect {
        let token = try token(name)
        return try #require(tab.tiledFrames.first { $0.token == token }?.frame)
    }

    private var focused: String? {
        tab.focusedSurfaceID.flatMap(tab.surface).flatMap(address)
    }

    private var layout: String { Self.text(tab.layout(address: address).panes) }

    private static func text(_ pane: LayoutDocument.Pane) -> String {
        guard case .split(let axis, _, _, _) = pane else { return pane.terminals.first?.terminal ?? "?" }
        let members = run(pane, on: axis).map(text).joined(separator: " ")
        return axis == .vertical ? "[\(members)]" : "{\(members)}"
    }

    private static func run(_ pane: LayoutDocument.Pane, on axis: LayoutDocument.Axis) -> [LayoutDocument.Pane] {
        guard case .split(axis, _, let a, let b) = pane else { return [pane] }
        return run(a, on: axis) + run(b, on: axis)
    }

    @Test(arguments: [
        ("a", PaneRearrangement.moveRight, "[b a {c d}]"),
        ("b", .moveLeft, "[b a {c d}]"),
        ("c", .moveLeft, "[a b c d]"),
        ("c", .moveDown, "[a b {d c}]"),
        ("d", .moveUp, "[a b {d c}]"),
        ("c", .flipVertical, "[a b {d c}]"),
        ("c", .flipHorizontal, "[{c d} b a]"),
    ])
    func aCommandChangesTheLiveLayout_andTheKeyboardStaysWithThePane(
        from pane: String, _ change: PaneRearrangement, gives expected: String
    ) throws {
        try #require(layout == "[a b {c d}]")
        tab.focusPane(token: try token(pane))
        let tokens = try names.map(token)
        var layoutChanges = 0
        tab.onLayoutChanged = { layoutChanges += 1 }

        tab.rearrange(change)

        #expect(layout == expected)
        #expect(focused == pane)
        #expect(layoutChanges > 0, "the layout document never heard of the change")
        #expect(try names.map(token) == tokens, "a pane restarted")
        #expect(mounted.spawned.count == 4)
        #expect(mounted.toasts.isEmpty)
    }

    @Test func equalizeEvensThePanesOwnRun_andEqualizeAllEvensEveryRun() throws {
        let a = try token("a")
        let c = try token("c")
        _ = tab.resize(token: a, axis: .vertical, to: .points(900))
        _ = tab.resize(token: c, axis: .horizontal, to: .points(600))
        try #require(try frame("a").width > 890)
        try #require(try frame("c").height > 590)

        tab.focusPane(token: c)
        tab.rearrange(.equalize)
        #expect(abs(try frame("c").height - frame("d").height) <= 1)
        #expect(try frame("a").width > 890, "equalize reached past the pane's own run")

        _ = tab.resize(token: c, axis: .horizontal, to: .points(600))
        tab.rearrange(.equalizeAll)
        #expect(abs(try frame("c").height - frame("d").height) <= 1)
        #expect(abs(try frame("a").width - frame("b").width) <= ChromeMetrics.panelGap)
    }

    @Test func aZoomedTabRefusesEveryRearrangementWithAToast() throws {
        tab.focusPane(token: try token("c"))
        tab.toggleZoom()
        mounted.settle()

        for change in PaneRearrangement.allCases {
            tab.rearrange(change)
            #expect(tab.rearrange(change, pane: try token("c")) == .focusMode)
            #expect(tab.isZoomed)
            #expect(layout == "[a b {c d}]")
        }
        let expectedMessages = Set(
            PaneRearrangement.allCases.map { TabController.zoomBlockedToast($0.command)?.message })
        #expect(mounted.toasts.allSatisfy { $0.title == "Focus Mode" })
        #expect(Set(mounted.focusModeToasts.map(\.message)) == expectedMessages)
    }

    @Test func aChangeThatPutsAPaneUnderItsFloorIsRefused_withAToast() throws {
        mounted.resize(to: NSSize(width: 900, height: 1000))
        tab.focusPane(token: try token("c"))

        tab.rearrange(.moveLeft)

        #expect(layout == "[a b {c d}]")
        #expect(mounted.toasts.map(\.title) == ["Move Pane Left"])
        #expect(tab.rearrange(.moveLeft, pane: try token("c")) == .tooSmall)
        #expect(tab.rearrange(.moveRight, pane: try token("a")) == nil)
    }

    @Test func aChangeByToken_leavesFocusAlone_andRefusesAnEdgeAndADrawer() throws {
        tab.focusPane(token: try token("d"))

        #expect(tab.rearrange(.moveRight, pane: try token("a")) == nil)
        #expect(layout == "[b a {c d}]")
        #expect(focused == "d")
        #expect(tab.rearrange(.moveLeft, pane: try token("b")) == .nothingToChange)
        #expect(tab.rearrange(.flipVertical, pane: try token("b")) == .nothingToChange)

        tab.toggleDrawer(.bottom)
        let drawer = try #require(tab.paneHandles.first { $0.drawer == .bottom }?.token)
        #expect(tab.rearrange(.moveUp, pane: drawer) == .drawer)
        tab.rearrange(.moveUp)
        #expect(
            mounted.toasts.map(\.title) == ["Move Pane Up"], "a focused drawer moved a pane the user can't see focused")
        #expect(layout == "[b a {c d}]")
    }

    @Test func aMovedLayoutSurvivesARestart() throws {
        tab.focusPane(token: try token("d"))
        tab.rearrange(.moveLeft)
        let saved = tab.layout(address: address).panes
        try #require(Self.text(saved) == "[a b d c]")
        let stored = try JSONDecoder().decode(LayoutDocument.Pane.self, from: JSONEncoder().encode(saved))

        var restored: [RecordingSurface] = []
        let relaunched = TabController(
            initialCWD: nil, restoring: stored,
            makeSurface: {
                let surface = RecordingSurface()
                restored.append(surface)
                return surface
            },
            startSurface: { _, _, _, _ in })
        defer { relaunched.shutdown(by: .agent) }
        relaunched.start()
        let terminals = stored.terminals.compactMap(\.terminal)
        let shown = relaunched.layout { surface in
            restored.firstIndex { $0 === surface }.map { terminals[$0] }
        }

        #expect(shown.panes == saved)
    }

    private static func dockRefusal(after refusal: FloatDock.Refusal) -> FloatDock.Refusal? {
        switch refusal {
        case .notAgentFloat: .notStarted
        case .notStarted: .focusMode
        case .focusMode: .otherMachine("drews-macbook-pro-16.local")
        case .otherMachine: .noRoom
        case .noRoom: .serverNeedsUpdate(machine: "drews-macbook-pro-16.local")
        case .serverNeedsUpdate: .serverFailed("The request timed out.")
        case .serverFailed: .serverUnconfirmed
        case .serverUnconfirmed: .outlivesParentNow(after: .noRoom)
        case .outlivesParentNow: .closed
        case .closed: nil
        }
    }

    private static func moveRefusal(after refusal: PaneMove.Refusal) -> PaneMove.Refusal? {
        switch refusal {
        case .float: .sameTab
        case .sameTab: .sameDrawer
        case .sameDrawer: .sameScratch
        case .sameScratch: .onlyPane
        case .onlyPane: .otherMachine("drews-macbook-pro-16.local")
        case .otherMachine: .offline("drews-macbook-pro-16.local")
        case .offline: .focusMode
        case .focusMode: .noRoom
        case .noRoom: .notStarted
        case .notStarted: .page
        case .page: .noParent
        case .noParent: .parentClosed
        case .parentClosed: .parentAgentEnded
        case .parentAgentEnded: .otherWindow
        case .otherWindow: .serverNeedsUpdate(machine: "drews-macbook-pro-16.local")
        case .serverNeedsUpdate: .serverFailed("The request timed out.")
        case .serverFailed: .serverUnconfirmed
        case .serverUnconfirmed: .endsWithParentNow(after: .noRoom)
        case .endsWithParentNow: .gone
        case .gone: nil
        }
    }

    @Test func theRefusalToastsFitWithoutWrapping() {
        let docks = sequence(first: FloatDock.Refusal.notAgentFloat, next: Self.dockRefusal(after:))
        let toasts =
            [PaneRearrangeRefusal.tooSmall, .drawer].map {
                TabController.rearrangeRefusedToast($0, .equalizeAll)
            } + PaneRearrangement.allCases.compactMap { TabController.zoomBlockedToast($0.command) }
            + docks.map(\.toast)
            + sequence(first: PaneMove.Refusal.float, next: Self.moveRefusal(after:)).map(\.toast)
        for line in toasts.compactMap(\.message).flatMap({ $0.split(separator: "\n") }) {
            let width = (String(line) as NSString).size(withAttributes: [.font: ToastView.messageFont]).width
            #expect(width <= ToastView.messageMaxWidth, "wraps at \(Int(width))pt: \(line)")
        }
    }
}
