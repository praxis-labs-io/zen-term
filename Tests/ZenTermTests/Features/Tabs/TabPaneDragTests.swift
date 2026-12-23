import AppKit
import LayoutKit
import PaneKit
import TerminalKit
import Testing
import ZenTermTestSupport

@testable import ZenTerm

// The spec's worked example, 2000 by 1000: a row of a, b and a column that holds c over d.
@Suite(.leakChecked, .serialized, .scopedMotion)
@MainActor
final class TabPaneDragTests {
    private let mounted: MountedTab
    private let names = ["a", "b", "c", "d"]

    init() {
        mounted = MountedTab(size: NSSize(width: 2000, height: 1000))
        tab.split(.vertical)
        tab.split(.vertical)
        tab.split(.horizontal)
        mounted.settle()
        tab.onPaneDrop = { [weak tab = mounted.tab] in tab?.place(pane: $0, at: $1, focusing: true) }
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

    // A point given from the canvas's top left, as the root view's window would report it.
    private func pointer(_ x: CGFloat, _ y: CGFloat) -> NSPoint {
        let gutter = ChromeMetrics.windowGutter
        return mounted.root.convert(NSPoint(x: gutter + x, y: mounted.root.bounds.height - gutter - y), to: nil)
    }

    private func drag(_ pane: String, to x: CGFloat, _ y: CGFloat) throws -> PaneDropOverlay.Shown {
        let token = try token(pane)
        tab.dragPane(token, .began, at: pointer(10, 10))
        tab.dragPane(token, .moved, at: pointer(x, y))
        return try #require(tab.paneDrag?.shown)
    }

    private func drop(_ pane: String, at x: CGFloat, _ y: CGFloat) throws {
        tab.dragPane(try token(pane), .ended, at: pointer(x, y))
        mounted.settle()
    }

    @Test(arguments: [
        ("a", 1700.0, 60.0, "[b {a c d}]"),
        ("a", 1700.0, 900.0, "[b {c d a}]"),
        ("d", 100.0, 500.0, "[d a b c]"),
        ("d", 500.0, 950.0, "[{a d} b c]"),
        ("a", 1490.0, 300.0, "[b a {c d}]"),
        ("a", 1700.0, 500.0, "[b {c a d}]"),
        ("c", 5.0, 500.0, "[c a b d]"),
        ("a", 1000.0, 960.0, "{[b {c d}] a}"),
    ])
    func aDropPutsThePaneInTheSlotUnderThePointer_whereThePreviewShowedIt(
        _ pane: String, x: Double, y: Double, gives expected: String
    ) throws {
        try #require(layout == "[a b {c d}]")
        let tokens = try names.map(token)

        let shown = try drag(pane, to: x, y)
        guard case .preview(let preview, nil) = shown else {
            Issue.record("no preview at \(x), \(y): \(shown)")
            return
        }
        #expect(layout == "[a b {c d}]", "a pane moved before the drop")
        try drop(pane, at: x, y)

        #expect(layout == expected)
        let taken = try frame(pane)
        let offsets = [
            taken.minX - preview.minX, taken.minY - preview.minY, taken.width - preview.width,
            taken.height - preview.height,
        ]
        #expect(offsets.allSatisfy { abs($0) <= 1 }, "the preview showed \(preview) and the pane took \(taken)")
        #expect(focused == pane)
        #expect(try names.map(token) == tokens, "a pane restarted")
        #expect(mounted.spawned.count == 4)
        #expect(tab.paneDrag == nil)
    }

    @Test func aDropOnTheMiddleOfAPaneSwapsTheTwo_andEveryFrameStays() throws {
        let before = try names.map(frame)
        let tokens = try names.map(token)
        let target = try frame("d")

        guard case .preview(let preview, let label?) = try drag("a", to: target.midX, target.midY) else {
            Issue.record("the middle of d showed no labeled preview")
            return
        }
        #expect(preview == target)
        #expect(label.hasPrefix("Swaps With "))
        try drop("a", at: target.midX, target.midY)

        #expect(layout == "[d b {c a}]")
        #expect(try ["d", "b", "c", "a"].map(frame) == before)
        #expect(focused == "a")
        #expect(try names.map(token) == tokens, "a pane restarted")
        #expect(mounted.spawned.count == 4)
    }

    @Test func aTargetWithNoRoomShowsNoPreview_andADropThereChangesNothing() throws {
        mounted.resize(to: NSSize(width: 1100, height: 1000))
        try #require(layout == "[a b {c d}]")

        let shown = try drag("c", to: 5, 500)
        guard case .refused = shown else {
            Issue.record("a fourth column fits no pane at its floor, and the drag showed \(shown)")
            return
        }
        try drop("c", at: 5, 500)
        #expect(layout == "[a b {c d}]")
    }

    @Test func aCancelledDragLeavesTheLayoutUnchanged() throws {
        let before = try names.map(frame)
        _ = try drag("a", to: 1900, 100)
        tab.paneDrag?.cancel()
        try drop("a", at: 1900, 100)
        #expect(layout == "[a b {c d}]")
        #expect(try names.map(frame) == before)
    }

    @Test func aTabInFocusModeRefusesTheDragWithAToast() throws {
        let a = try token("a")
        tab.focusPane(token: a)
        tab.toggleZoom()
        tab.dragPane(a, .began, at: pointer(10, 10))
        #expect(tab.paneDrag == nil)
        #expect(mounted.focusModeToasts.count == 1)
    }
}
