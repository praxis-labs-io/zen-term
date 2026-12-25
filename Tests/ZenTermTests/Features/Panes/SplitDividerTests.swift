import AppKit
import LayoutKit
import PaneKit
import TerminalKit
import Testing
import ZenTermTestSupport

@testable import ZenTerm

@Suite(.leakChecked, .serialized, .scopedMotion)
@MainActor
final class SplitDividerTests {
    private let originalReduceMotion = Motion.isReduceMotionEnabled
    private let controller = PaneCanvasController(makeSurface: { RecordingSurface() })
    private let root = NSView(frame: NSRect(x: 0, y: 0, width: 900, height: 600))

    init() {
        Motion.isReduceMotionEnabled = { true }
        root.addSubview(controller.canvasView)
        controller.canvasView.frame = root.bounds
        controller.start()
        controller.canvasView.layoutSubtreeIfNeeded()
        controller.split(.vertical)
        controller.canvasView.layoutSubtreeIfNeeded()
    }

    isolated deinit {
        controller.shutdown(by: .agent)
        Motion.isReduceMotionEnabled = originalReduceMotion
    }

    private func dividers(in view: NSView) -> [SplitDivider] {
        view.subviews.flatMap { ($0 as? SplitDivider).map { [$0] } ?? dividers(in: $0) }
    }

    private func verticalDivider() throws -> SplitDivider {
        try #require(dividers(in: controller.canvasView).first { $0.axis == .vertical })
    }

    @Test func divider_isTheHitTargetInThePaneGap() throws {
        let divider = try verticalDivider()
        let center = divider.convert(CGPoint(x: divider.bounds.midX, y: divider.bounds.midY), to: root)

        #expect(root.hitTest(center) === divider, "the divider must sit above the panes it overlaps")
    }

    @Test func divider_doesNotMoveTheWindow() throws {
        #expect(try !verticalDivider().mouseDownCanMoveWindow)
    }

    private func send(_ type: NSEvent.EventType, x: CGFloat, to divider: SplitDivider) throws {
        let event = try #require(
            NSEvent.mouseEvent(
                with: type, location: NSPoint(x: x, y: 300), modifierFlags: [], timestamp: 0, windowNumber: 0,
                context: nil, eventNumber: 0, clickCount: 1, pressure: 1))
        switch type {
        case .leftMouseDown: divider.mouseDown(with: event)
        case .leftMouseDragged: divider.mouseDragged(with: event)
        default: divider.mouseUp(with: event)
        }
    }

    private final class Air {
        private let controller: PaneCanvasController
        private let clock = ManualClock()
        private let workspace = UUID()
        private let tab = UUID()
        private var stored = StoredDocument(json: nil, version: 0)
        private(set) var sync: LayoutSync!

        init(showing controller: PaneCanvasController) async {
            self.controller = controller
            sync = LayoutSync(
                documents: LayoutSync.Documents(
                    read: { machine in machine == nil ? StoredDocument(json: nil, version: 0) : self.stored },
                    write: { machine, json, version in
                        guard machine != nil else { return version + 1 }
                        guard version == self.stored.version else {
                            throw DocumentConflict(name: LayoutDocument.name, machine: machine)
                        }
                        self.stored = StoredDocument(json: json, version: version + 1)
                        return version + 1
                    }),
                restored: [:], clock: clock,
                capture: { machine in
                    LayoutDocument(workspaces: machine == nil ? [] : [self.holding(self.shown)])
                },
                apply: { machine, document in
                    {
                        guard machine != nil, let panes = document.workspaces.first?.tabs.first?.panes else { return }
                        controller.apply(panes, address: self.address, detach: { _ in })
                    }
                },
                keepCopy: { _ in })
            controller.onLayoutChanged = { [weak self] in self?.sync.layoutChanged() }
            await sync.machinesChanged([Machine(id: "id-air", name: "air", state: .connected)])?.value
            await settle()
        }

        private func address(_ surface: TerminalSurface) -> String? {
            controller.orderedLeafIDs.firstIndex { controller.surface(for: $0) === surface }.map { "air/t\($0)" }
        }

        private func holding(_ panes: LayoutDocument.Pane) -> LayoutDocument.Workspace {
            LayoutDocument.Workspace(
                key: workspace, folder: "/air", configured: false, name: nil, pinnedName: nil, worktree: nil,
                tabs: [
                    LayoutDocument.Tab(
                        key: tab, name: nil, panes: panes, drawers: LayoutDocument.Drawers(), floats: [])
                ])
        }

        private var shown: LayoutDocument.Pane { controller.layout(address: address) }
        var shownRatio: Double? { Self.ratio(of: shown) }

        func storedRatio() throws -> Double? {
            let document = try stored.json.map(LayoutDocument.decode)
            return document?.workspaces.first?.tabs.first.flatMap { Self.ratio(of: $0.panes) }
        }

        private static func ratio(of panes: LayoutDocument.Pane) -> Double? {
            if case .split(_, let ratio, _, _) = panes { ratio } else { nil }
        }

        func settle() async {
            for _ in 0..<2 {
                clock.advance(by: LayoutRecorder.settleDelay)
                await sync.pendingWrite?.value
            }
        }

        func changesFolder(roundingRatioBySteps steps: Int) async throws {
            let document = try LayoutDocument.decode(try #require(stored.json))
            guard case .split(let axis, let ratio, let a, let b)? = document.workspaces.first?.tabs.first?.panes else {
                return
            }
            let moved = (0..<steps).reduce(ratio) { ratio, _ in ratio.nextUp }
            let panes = LayoutDocument.Pane.split(axis: axis, ratio: moved, a: a, b: b).mapTerminals {
                LayoutDocument.Terminal(cwd: "/air/moved", terminal: $0.terminal)
            }
            stored = StoredDocument(
                json: try LayoutDocument(workspaces: [holding(panes)], core: document.core).encoded(),
                version: stored.version + 1)
            await sync.documentChanged(
                DocumentChange(name: LayoutDocument.name, machine: "air", version: stored.version))?.value
        }
    }

    @Test(arguments: [0, 2])
    func aDragOnAnotherMachinesPanesHolds_andReachesThatMachine_whenItWritesMeanwhile(steps: Int) async throws {
        let air = await Air(showing: controller)
        let divider = try verticalDivider()
        try send(.leftMouseDown, x: 450, to: divider)
        try send(.leftMouseDragged, x: 540, to: divider)
        try send(.leftMouseUp, x: 540, to: divider)
        await air.settle()
        let first = try #require(try air.storedRatio())
        try #require(abs(first - 540.0 / 900) < 0.001)

        try send(.leftMouseDown, x: 540, to: divider)
        try send(.leftMouseDragged, x: 370, to: divider)
        try await air.changesFolder(roundingRatioBySteps: steps)
        try send(.leftMouseUp, x: 370, to: divider)
        await air.settle()

        #expect(abs(try #require(air.shownRatio) - 370.0 / 900) < 0.001, "the divider snapped back")
        #expect(abs(try #require(try air.storedRatio()) - 370.0 / 900) < 0.001, "the machine never got the resize")
    }

    @Test(arguments: [0, 2])
    func aDragHeldStillOnAnotherMachinesPanesGoesOn_afterThatMachineWrites(steps: Int) async throws {
        let air = await Air(showing: controller)
        let divider = try verticalDivider()
        try send(.leftMouseDown, x: 450, to: divider)
        try send(.leftMouseDragged, x: 540, to: divider)
        await air.settle()

        try await air.changesFolder(roundingRatioBySteps: steps)
        #expect(try verticalDivider() === divider, "the panes were rebuilt under the drag")
        try send(.leftMouseDragged, x: 370, to: divider)
        try send(.leftMouseUp, x: 370, to: divider)
        await air.settle()

        #expect(abs(try #require(air.shownRatio) - 370.0 / 900) < 0.001)
        #expect(abs(try #require(try air.storedRatio()) - 370.0 / 900) < 0.001)
    }
}
