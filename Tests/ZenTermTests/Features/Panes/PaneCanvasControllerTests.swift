import AppKit
import ControlProtocol
import LayoutKit
import PaneKit
import ServerKit
import TerminalKit
import Testing
import ZenTermTestSupport

@testable import ZenTerm

@Suite(.leakChecked, .scopedAppConfig)
@MainActor
final class PaneCanvasControllerTests {
    private let controller = PaneCanvasController(makeSurface: { RecordingSurface() })

    init() {
        mount(controller)
    }

    isolated deinit {
        controller.shutdown(by: .agent)
    }

    private func mount(_ controller: PaneCanvasController) {
        controller.canvasView.frame = NSRect(x: 0, y: 0, width: 900, height: 600)
        controller.start()
        controller.canvasView.layoutSubtreeIfNeeded()
    }

    private func layout() { controller.canvasView.layoutSubtreeIfNeeded() }

    // A window holds its size at this priority, so a pane ratio below it gives way instead of resizing the canvas.
    private func holdLikeAWindow(_ controller: PaneCanvasController, _ size: NSSize) {
        controller.canvasView.frame = NSRect(origin: .zero, size: size)
        let held = [
            controller.canvasView.widthAnchor.constraint(equalToConstant: size.width),
            controller.canvasView.heightAnchor.constraint(equalToConstant: size.height),
        ]
        for constraint in held { constraint.priority = .windowSizeStayPut }
        NSLayoutConstraint.activate(held)
        controller.canvasView.layoutSubtreeIfNeeded()
    }

    private func focusedSurface() throws -> RecordingSurface {
        try #require(controller.surface(for: controller.focusedLeafID) as? RecordingSurface)
    }

    private var addresses: [ObjectIdentifier: String] = [:]

    private func address(_ surface: TerminalSurface) -> String? { addresses[ObjectIdentifier(surface)] }

    private static func leaf(_ address: String) -> LayoutDocument.Pane {
        .leaf(LayoutDocument.Terminal(cwd: "/tmp", terminal: address))
    }

    @Test func aSplitMadeElsewhereKeepsTheSurfaceOfThePaneThatStayed() throws {
        let first = try focusedSurface()
        addresses[ObjectIdentifier(first)] = "t1"
        var detached: [TerminalSurface] = []

        controller.apply(
            .split(axis: .vertical, ratio: 0.5, a: Self.leaf("t1"), b: Self.leaf("t2")), address: address,
            detach: { detached += $0 })

        let leaves = controller.orderedLeafIDs
        #expect(leaves.count == 2)
        #expect(controller.surface(for: leaves[0]) === first)
        #expect(!first.terminated)
        #expect(controller.surface(for: leaves[1]).map { $0 !== first } == true)
        #expect(detached.isEmpty)
        let added = try #require(controller.surface(for: leaves[1]))
        _ = added.delegate?.surface(added, reattachedWithLabels: [ServerLabel.name: "review", ServerLabel.parent: "7"])
        #expect(
            controller.paneHandles.first { $0.surface === added }?.record == PaneRecord(name: "review", parent: 7),
            "a pane another writer added takes its name and parent from its terminal's labels")
    }

    @Test func aPaneClosedElsewhereDetachesBeforeItsSurfaceEnds_andThePaneThatStayedKeepsItsSurface() throws {
        let first = try focusedSurface()
        addresses[ObjectIdentifier(first)] = "t1"
        controller.apply(
            .split(axis: .vertical, ratio: 0.5, a: Self.leaf("t1"), b: Self.leaf("t2")), address: address,
            detach: { _ in })
        let second = try #require(controller.surface(for: controller.orderedLeafIDs[1]) as? RecordingSurface)
        addresses[ObjectIdentifier(second)] = "t2"
        var endedBeforeDetach: Bool?

        controller.apply(
            Self.leaf("t2"), address: address,
            detach: { surfaces in
                #expect(surfaces.map(ObjectIdentifier.init) == [ObjectIdentifier(first)])
                endedBeforeDetach = first.terminated
            })

        #expect(endedBeforeDetach == false)
        #expect(controller.orderedLeafIDs.count == 1)
        #expect(controller.surface(for: controller.focusedLeafID) === second)
        #expect(!second.terminated)
    }

    private static func pageLeaf(_ url: String, token: Int, sessionState: Data? = nil) -> LayoutDocument.Pane {
        .leaf(
            LayoutDocument.Terminal(
                cwd: "/tmp", record: LayoutDocument.Record(name: "spec", parent: 3, outlivesParent: false),
                page: LayoutDocument.Page(url: url, token: token, sessionState: sessionState)))
    }

    @Test func aRestoredWebPaneComesBackToItsHistory_aScrollChangesNoLayout_andARefusedStateLoadsItsURL() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("restored-history-\(UUID())")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let first = folder.appendingPathComponent("first.html")
        let second = folder.appendingPathComponent("second.html")
        try Data("<p>first</p>".utf8).write(to: first)
        try Data("<body style=\"height: 5000px\">second</body>".utf8).write(to: second)
        let token = 80_000 + Int.random(in: 0..<10_000)
        let original = PaneCanvasController(
            restoring: Self.pageLeaf(first.absoluteString, token: token), makeSurface: { RecordingSurface() },
            startSurface: { _, _, _, _ in })
        original.pageFolders = nil
        mount(original)
        defer { original.shutdown(by: .agent) }
        let page = try #require(original.pageHandles.first).page
        #expect(await page.settled(within: 10).error == nil)
        page.load(second)
        #expect(await page.settled(within: 10).error == nil)
        var layoutChanges = 0
        original.onLayoutChanged = { layoutChanges += 1 }
        let before = page.sessionState
        _ = try await page.evaluate("scrollTo(0, 1200)", within: 5)
        await waitUntil("WebKit to record the scroll") { page.sessionState != before }
        #expect(layoutChanges == 0, "a scroll changed the layout")

        guard case .leaf(let saved) = original.layout(address: { _ in nil }) else {
            Issue.record("the web pane was not a leaf")
            return
        }
        let state = try #require(saved.page?.sessionState, "the layout stored no session state")
        let restored = PaneCanvasController(
            restoring: Self.pageLeaf(first.absoluteString, token: token + 1, sessionState: state),
            makeSurface: { RecordingSurface() }, startSurface: { _, _, _, _ in })
        restored.pageFolders = nil
        mount(restored)
        defer { restored.shutdown(by: .agent) }
        let back = try #require(restored.pageHandles.first).page
        #expect(await back.settled(within: 10).error == nil)
        #expect(back.url == second, "the restored page lost the page it was on")
        #expect(back.canGoBack, "the restored page lost its back list")

        let refused = PaneCanvasController(
            restoring: Self.pageLeaf(first.absoluteString, token: token + 2, sessionState: Data("stale".utf8)),
            makeSurface: { RecordingSurface() }, startSurface: { _, _, _, _ in })
        refused.pageFolders = nil
        mount(refused)
        defer { refused.shutdown(by: .agent) }
        let loaded = try #require(refused.pageHandles.first).page
        #expect(await loaded.settled(within: 10).error == nil)
        #expect(loaded.url == first, "a refused state did not load the page's URL")
    }

    @Test func aRestoredWebPaneShowsItsPageWithItsTokenAndRecord_andAnotherWritersSplitKeepsIt() throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("restored-page-\(UUID()).html")
        try Data("<p>spec</p>".utf8).write(to: file)
        defer { try? FileManager.default.removeItem(at: file) }
        let token = 70_000 + Int.random(in: 0..<10_000)
        let saved = LayoutDocument.Pane.split(
            axis: .vertical, ratio: 0.4, a: Self.leaf("t1"), b: Self.pageLeaf(file.absoluteString, token: token))
        let restored = PaneCanvasController(
            restoring: saved, makeSurface: { RecordingSurface() }, startSurface: { _, _, _, _ in })
        mount(restored)
        defer { restored.shutdown(by: .agent) }
        let terminal = try #require(restored.surface(for: restored.orderedLeafIDs[0]))
        addresses[ObjectIdentifier(terminal)] = "t1"

        let page = try #require(restored.pageHandles.first, "the web pane came back as a shell")
        #expect(page.token == token)
        #expect(page.record.name == "spec" && page.record.parent == 3)
        let stored = restored.layout(address: address).mapTerminals { terminal in
            var terminal = terminal
            terminal.page?.sessionState = nil
            return terminal
        }
        #expect(stored == saved, "the layout did not store the page as it was restored")

        restored.apply(
            .split(
                axis: .vertical, ratio: 0.4,
                a: .split(axis: .horizontal, ratio: 0.5, a: Self.leaf("t1"), b: Self.leaf("t2")),
                b: Self.pageLeaf("http://localhost:1/elsewhere", token: token)),
            address: address, detach: { _ in })

        #expect(restored.pageHandles.first?.page === page.page, "another writer's split replaced the page")
        #expect(restored.pageHandles.first?.page.url == file, "another writer's URL replaced the one shown here")

        restored.apply(Self.leaf("t1"), address: address, detach: { _ in })

        #expect(restored.pageHandles.isEmpty, "a page another writer closed stayed open")
    }

    @Test func aRestoredWebPaneShowsItsLastImageWithNoWebViewOutOfWindow_andClosingItDeletesTheImage() async throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "restored-images-\(UUID())")
        defer { try? FileManager.default.removeItem(at: folder) }
        let store = PageImageStore(folder: folder)
        let token = 80_000 + Int.random(in: 0..<10_000)
        await store.save(try PageImageStoreTests.image(width: 8, height: 8), scale: 2, for: token)
        let restored = PaneCanvasController(
            restoring: .split(
                axis: .vertical, ratio: 0.4, a: Self.leaf("t1"), b: Self.pageLeaf("http://localhost:1/", token: token)),
            makeSurface: { RecordingSurface() }, startSurface: { _, _, _, _ in })
        restored.pageImages = store
        mount(restored)
        defer { restored.shutdown(by: .agent) }
        let terminal = try #require(restored.surface(for: restored.orderedLeafIDs[0]))
        addresses[ObjectIdentifier(terminal)] = "t1"
        let page = try #require(restored.pageHandles.first).page

        await waitUntil("the page to show its last image") { page.isCovered }
        #expect(!page.hasWebView, "a page in a tab that is not showing made its web view")

        restored.apply(Self.leaf("t1"), address: address, detach: { _ in })

        let file = try #require(await store.file(for: token))
        await waitUntil("the closed page's image to be deleted") { !FileManager.default.fileExists(atPath: file.path) }
    }

    @Test func shuttingDownWithItsLayoutKeepsThePageImage() async throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "retained-images-\(UUID())")
        defer { try? FileManager.default.removeItem(at: folder) }
        let store = PageImageStore(folder: folder)
        let token = 80_000 + Int.random(in: 0..<10_000)
        await store.save(try PageImageStoreTests.image(width: 8, height: 8), scale: 2, for: token)
        let restored = PaneCanvasController(
            restoring: Self.pageLeaf("about:blank", token: token), makeSurface: { RecordingSurface() },
            startSurface: { _, _, _, _ in })
        restored.pageImages = store
        mount(restored)

        restored.shutdown(by: .user, keepingPageImages: true)

        #expect(await store.image(for: token) != nil)
    }

    @Test(arguments: [
        (Direction.left, LayoutDocument.Axis.vertical, true), (.right, .vertical, false), (.up, .horizontal, true),
        (.down, .horizontal, false),
    ])
    func aPageOpensOnTheSideItNames(side: Direction, axis: LayoutDocument.Axis, pageFirst: Bool) throws {
        let anchor = try #require(controller.focusedPaneToken)

        let opened = controller.openPage("", beside: anchor, toward: side, cwd: nil, record: PaneRecord())

        #expect(opened != nil)
        guard case .split(let splitAxis, _, let a, let b) = controller.layout(address: address) else {
            Issue.record("opening a page made no split")
            return
        }
        #expect(splitAxis == axis)
        let first = pageFirst ? a : b
        guard case .leaf(let leaf) = first else {
            Issue.record("the page is not a leaf of the new split")
            return
        }
        #expect(leaf.page != nil, "the page is on the wrong side")
    }

    @Test func aThemeChangeReachesAWebPanesMarkdownTheme() throws {
        let canvas = PaneCanvasController(
            restoring: Self.pageLeaf("about:blank", token: 90_000 + Int.random(in: 0..<10_000)),
            makeSurface: { RecordingSurface() }, startSurface: { _, _, _, _ in })
        canvas.pageFolders = nil
        mount(canvas)
        defer { canvas.shutdown(by: .agent) }
        let page = try #require(canvas.pageHandles.first).page
        #expect(page.markdownTheme == MarkdownPage.theme(), "a new web pane took no Markdown theme")
        var terminal = Theme.zenInk
        terminal.background = TerminalColor(red: 250, green: 248, blue: 240)
        terminal.foreground = TerminalColor(red: 20, green: 20, blue: 30)
        Theme.setCurrentForTesting(AppTheme(terminal: terminal))

        canvas.canvasView.reapplyThemeTree()

        #expect(page.markdownTheme["--zen-background"] == Theme.current.chrome.background.hex)
        #expect(page.markdownTheme == MarkdownPage.theme(), "the theme change never reached the web pane")
    }

    @Test func aBlankPageIsStoredAsAPage_andRestoresBlank() throws {
        let anchor = try #require(controller.focusedPaneToken)
        _ = controller.openPage("", beside: anchor, toward: .right, cwd: nil, record: PaneRecord())
        let saved = controller.layout(address: address)

        let restored = PaneCanvasController(
            restoring: saved, makeSurface: { RecordingSurface() }, startSurface: { _, _, _, _ in })
        mount(restored)
        defer { restored.shutdown(by: .agent) }

        #expect(restored.pageHandles.count == 1, "the blank page came back as a shell")
        #expect(restored.pageHandles.first?.page.url == nil)
    }

    @Test func aSplitTakesItsTerminalsLabelsOnReattach() throws {
        let labeled = PaneCanvasController(makeSurface: { RecordingSurface() }, startSurface: { _, _, _, _ in })
        mount(labeled)
        defer { labeled.shutdown(by: .agent) }
        let program = PaneProgram(command: "claude")

        let first = try #require(labeled.paneHandles.first?.token)
        let token = try #require(labeled.split(token: first, axis: .vertical, command: program, cwd: nil))
        labeled.canvasView.layoutSubtreeIfNeeded()

        let pane = try #require(labeled.paneHandles.first { $0.token == token })
        var loads = 0
        labeled.onSurfaceEvent = { _, event in if case .recordLoaded = event { loads += 1 } }
        let missing = pane.surface.delegate?.surface(pane.surface, reattachedWithLabels: [ServerLabel.name: "lead"])
        #expect(missing == [:])
        #expect(loads == 1, "the Agents list never heard the loaded record")
        labeled.updateRecord(token: token) { $0.labelsPending = true }
        var layoutChanges = 0
        labeled.onLayoutChanged = { layoutChanges += 1 }
        _ = pane.surface.delegate?.surface(pane.surface, reattachedWithLabels: [ServerLabel.name: "lead"])
        _ = pane.surface.delegate?.surface(pane.surface, reattachedWithLabels: [ServerLabel.name: "lead"])
        #expect(layoutChanges == 1, "the layout recorder never heard a migrated record leave, or heard it twice")
        #expect(labeled.paneHandles.first { $0.token == token }?.record == PaneRecord(name: "lead"))
    }

    @Test func commandCompletionRelaysFromPaneToTabOwner() throws {
        var received: TerminalCommandResult?
        controller.onCommandFinished = { received = $1 }
        let surface = try focusedSurface()
        let result = TerminalCommandResult(exitCode: 0, duration: 42)

        surface.delegate?.surface(surface, commandDidFinish: result)

        #expect(received == result)
    }

    @Test func aCanvasNotYetLaidOut_reportsNoRoomAboveTheFloors() {
        let unmounted = PaneCanvasController(makeSurface: { RecordingSurface() })
        defer { unmounted.shutdown(by: .agent) }

        #expect(unmounted.roomAboveFloors == nil)
        #expect(controller.roomAboveFloors == NSSize(width: 900 - PaneFloor.width, height: 600 - PaneFloor.height))
    }

    @Test func split_reusesRetainedHost() throws {
        let first = controller.focusedLeafID
        let original = try #require(controller.hostsForTesting[first], "the first leaf must have a host after start()")

        controller.split(.vertical)
        layout()

        #expect(controller.paneCount == 2)
        #expect(
            controller.hostsForTesting[first] === original, "the retained leaf's host was rebuilt instead of reused")
        let newLeaf = controller.focusedLeafID
        #expect(newLeaf != first, "a split focuses the new leaf")
        #expect(controller.hostsForTesting[newLeaf] != nil)
        #expect(controller.hostsForTesting[newLeaf] !== original)
    }

    @Test func resize_keepsHostIdentity() {
        controller.split(.vertical)
        layout()
        let hostsBefore = controller.hostsForTesting

        controller.resize(.right)
        layout()

        for (id, host) in controller.hostsForTesting {
            #expect(host === hostsBefore[id], "resize must not recreate any host")
        }
    }

    @Test func resize_swapsRatioInPlace_withoutRebuildingContainers() {
        let first = controller.focusedLeafID
        controller.split(.vertical)
        layout()
        let second = controller.focusedLeafID
        let superviewsBefore = controller.hostsForTesting.compactMapValues { $0.superview }

        controller.resize(.right)
        layout()

        for (id, host) in controller.hostsForTesting {
            #expect(host.superview === superviewsBefore[id], "an in-place resize must not rebuild the split containers")
        }
        let expected = 0.54 * 900 - ChromeMetrics.panelGap / 2
        #expect(abs((controller.hostsForTesting[first]?.bounds.width ?? 0) - expected) <= 1)
        #expect(controller.focusedLeafID == second, "resize keeps focus where it was")
    }

    @Test(.reducedMotion) func aRestoredRatioThatBreaksAFloor_rendersFittedToTheFloors() throws {
        let restored = PaneCanvasController(
            restoring: .split(
                axis: .vertical, ratio: 0.05, a: Self.leaf("t1"),
                b: .split(axis: .horizontal, ratio: 0.97, a: Self.leaf("t2"), b: Self.leaf("t3"))),
            makeSurface: { RecordingSurface() })
        defer { restored.shutdown(by: .agent) }
        mount(restored)
        holdLikeAWindow(restored, NSSize(width: 900, height: 600))

        let frames = restored.paneFrames().values
        #expect(frames.count == 3)
        for frame in frames {
            #expect(frame.width >= PaneFloor.width - 0.5 && frame.height >= PaneFloor.height - 0.5)
            #expect(CGRect(x: 0, y: 0, width: 900, height: 600).insetBy(dx: -0.5, dy: -0.5).contains(frame))
        }
    }

    @Test(.reducedMotion) func aDividerLandsWhereItWasPut_whileThePanesNestedBesideItGiveWay() throws {
        func pair(_ n: Int) -> LayoutDocument.Pane {
            .split(axis: .vertical, ratio: 0.7, a: Self.leaf("t\(n)"), b: Self.leaf("t\(n + 1)"))
        }
        let restored = PaneCanvasController(
            restoring: .split(
                axis: .vertical, ratio: 0.32, a: Self.leaf("t1"),
                b: .split(
                    axis: .horizontal, ratio: 0.25, a: pair(2),
                    b: .split(
                        axis: .horizontal, ratio: 0.33, a: pair(4),
                        b: .split(axis: .horizontal, ratio: 0.5, a: pair(6), b: pair(8))))),
            makeSurface: { RecordingSurface() })
        defer { restored.shutdown(by: .agent) }
        mount(restored)
        holdLikeAWindow(restored, NSSize(width: 1600, height: 1200))
        let left = try #require(restored.paneFrames().first { $0.value.minX == 0 }?.key)

        #expect(restored.resize(token: left, axis: .vertical, to: .points(732)))
        restored.canvasView.layoutSubtreeIfNeeded()

        #expect(abs((restored.paneFrames()[left]?.width ?? 0) - 732) <= 1)
        for frame in restored.paneFrames().values { #expect(frame.width >= PaneFloor.width - 0.5) }
    }

    @Test(.reducedMotion) func paneFrames_twoPanesSideBySide_fillTheCanvasWithTheGapBetween() throws {
        let a = try #require(controller.focusedPaneToken)
        controller.split(.vertical)
        layout()
        let b = try #require(controller.focusedPaneToken)

        let frames = controller.paneFrames()
        let left = try #require(frames[a])
        let right = try #require(frames[b])

        #expect(abs(left.width + ChromeMetrics.panelGap + right.width - 900) <= 0.5)
        #expect(abs(right.minX - (left.width + ChromeMetrics.panelGap)) <= 0.5)
        #expect(left.minX == 0 && left.minY == 0 && left.height == 600 && right.height == 600)
    }

    @Test(.reducedMotion) func paneFrames_nested_lieInsideTheCanvasWithTopLeftOrigin() throws {
        let a = try #require(controller.focusedPaneToken)
        controller.split(.vertical)
        let b = try #require(controller.focusedPaneToken)
        controller.split(.horizontal)
        layout()
        let c = try #require(controller.focusedPaneToken)

        let frames = controller.paneFrames()
        let canvas = CGRect(x: 0, y: 0, width: 900, height: 600)

        #expect(Set(frames.keys) == [a, b, c])
        for frame in frames.values { #expect(canvas.contains(frame)) }
        for (x, y) in [(a, b), (a, c), (b, c)] {
            #expect(try !#require(frames[x]).intersects(try #require(frames[y])))
        }
        #expect(try #require(frames[b]).minY == 0, "the pane split from above keeps the top of the canvas")
        #expect(try #require(frames[c]).minY > 0)
    }

    @Test(.reducedMotion) func paneFrames_inFocusMode_holdOnlyTheZoomedPane_atTheWholeCanvas() throws {
        controller.split(.vertical)
        layout()
        let zoomed = try #require(controller.focusedPaneToken)
        controller.zoomFocusedLeaf()
        layout()

        #expect(controller.paneFrames() == [zoomed: CGRect(x: 0, y: 0, width: 900, height: 600)])
    }

    private func width(_ token: Int) -> CGFloat { controller.paneFrames()[token]?.width ?? -1 }

    private func widen() {
        controller.canvasView.frame = NSRect(x: 0, y: 0, width: 2000, height: 1200)
        layout()
    }

    @Test(.reducedMotion) func resizeToFraction_twoPanes_bringsEitherSideWithinAPointOfIt() throws {
        widen()
        let a = try #require(controller.focusedPaneToken)
        controller.split(.vertical)
        layout()
        let b = try #require(controller.focusedPaneToken)

        #expect(controller.resize(token: b, axis: .vertical, to: .fraction(0.25)))
        #expect(abs(width(b) - 500) <= 1)
        #expect(controller.resize(token: a, axis: .vertical, to: .fraction(0.3)))
        #expect(abs(width(a) - 600) <= 1)
    }

    @Test(.reducedMotion) func resizeToFraction_threePanes_bringsTheOuterAndAnInnerPaneWithinAPoint() throws {
        widen()
        let a = try #require(controller.focusedPaneToken)
        controller.split(.vertical)
        controller.split(.vertical)
        layout()
        let c = try #require(controller.focusedPaneToken)

        #expect(controller.resize(token: a, axis: .vertical, to: .fraction(0.3)))
        #expect(controller.resize(token: c, axis: .vertical, to: .fraction(0.25)))

        #expect(abs(width(a) - 600) <= 1, "sizing the inner pane leaves the outer divider where it was")
        #expect(abs(width(c) - 500) <= 1)
    }

    @Test(.reducedMotion) func resizeToPoints_aPageJustOpened_comesWithinAPointOfIt() throws {
        widen()
        let anchor = try #require(controller.focusedPaneToken)
        let page = try #require(controller.openPage("", beside: anchor, toward: .right, cwd: nil, record: PaneRecord()))

        #expect(controller.resize(token: page, axis: .vertical, to: .points(440)))

        #expect(abs(width(page) - 440) <= 1)
    }

    @Test(.reducedMotion) func resizeToPoints_pastTheCanvas_stopsAtTheOtherPanesMinimum() throws {
        widen()
        let a = try #require(controller.focusedPaneToken)
        controller.split(.vertical)
        layout()
        let b = try #require(controller.focusedPaneToken)

        #expect(controller.resize(token: b, axis: .vertical, to: .points(5000)))

        #expect(abs(width(a) - PaneFloor.width) <= 1)
    }

    @Test(.reducedMotion) func resizeToPoints_keepsBothPanesInTheSiblingSplitAtTheirMinimum() throws {
        widen()
        let a = try #require(controller.focusedPaneToken)
        controller.split(.vertical)
        let b = try #require(controller.focusedPaneToken)
        controller.split(.vertical)
        let c = try #require(controller.focusedPaneToken)
        layout()

        #expect(controller.resize(token: a, axis: .vertical, to: .points(5000)))

        #expect(abs(width(b) - PaneFloor.width) <= 1)
        #expect(abs(width(c) - PaneFloor.width) <= 1)
    }

    @Test(.reducedMotion) func resizeToFraction_pastTheMinimum_stopsAtIt_andLeavesFocusUnannounced() throws {
        let a = try #require(controller.focusedPaneToken)
        controller.split(.vertical)
        layout()
        let focused = controller.focusedLeafID
        var focusMoves = 0
        controller.onFocusChanged = { focusMoves += 1 }

        #expect(controller.resize(token: a, axis: .vertical, to: .fraction(0.05)))

        #expect(abs(width(a) - PaneFloor.width) <= 1)
        #expect(controller.focusedLeafID == focused)
        #expect(focusMoves == 0)
    }

    @Test(.reducedMotion) func resizeToFraction_withNoSplitOnTheAxis_orInFocusMode_doesNothing() throws {
        let a = try #require(controller.focusedPaneToken)
        #expect(!controller.resize(token: a, axis: .vertical, to: .fraction(0.5)))
        controller.split(.vertical)
        layout()
        #expect(!controller.resize(token: a, axis: .horizontal, to: .fraction(0.5)))
        controller.zoomFocusedLeaf()
        layout()
        #expect(!controller.resize(token: a, axis: .vertical, to: .fraction(0.3)))
    }

    @Test func resize_clampsAtMinExtent() {
        controller.split(.vertical)
        layout()

        for _ in 0..<20 {
            controller.resize(.left)
            layout()
        }

        for host in controller.hostsForTesting.values {
            #expect(host.bounds.width >= PaneFloor.width, "spamming a resize must never push a pane under the floor")
        }
    }

    @Test(.reducedMotion) func theResizeShortcut_stopsAtTheFloorOfANestedPane() {
        holdLikeAWindow(controller, NSSize(width: 2000, height: 1200))
        let first = controller.focusedLeafID
        controller.split(.vertical)
        controller.split(.vertical)
        layout()
        controller.focusLeaf(first)

        for _ in 0..<40 {
            controller.resize(.right)
            layout()
        }

        let canvas = CGRect(x: 0, y: 0, width: 2000, height: 1200).insetBy(dx: -0.5, dy: -0.5)
        for frame in controller.paneFrames().values {
            #expect(frame.width >= PaneFloor.width - 0.5 && canvas.contains(frame))
        }
        let widest = controller.hostsForTesting[first]?.bounds.width ?? 0
        controller.resize(.left)
        layout()
        let stepBack = 0.04 * 2000
        #expect(abs(widest - (controller.hostsForTesting[first]?.bounds.width ?? 0) - stepBack) <= 1)
    }

    @Test(.reducedMotion) func aSplit_refusesWhenEitherNewPaneWouldFallBelowItsFloor() throws {
        controller.split(.vertical)
        layout()
        let token = try #require(controller.focusedPaneToken)

        #expect(!controller.hasRoomToSplit(token: token, axis: .vertical))
        #expect(controller.split(token: token, axis: .vertical, command: nil, cwd: nil) == nil)
        #expect(controller.paneCount == 2)
        #expect(controller.hasRoomToSplit(token: token, axis: .horizontal))
    }

    @Test func zoomUnzoom_preservesHostIdentity() {
        let first = controller.focusedLeafID
        controller.split(.vertical)
        layout()
        let zoomLeaf = controller.focusedLeafID
        let hostsBefore = controller.hostsForTesting

        controller.zoomFocusedLeaf()
        layout()
        #expect(controller.isZoomed)
        let zoomedHost = controller.hostsForTesting[zoomLeaf]
        #expect(zoomedHost === hostsBefore[zoomLeaf], "zoom must reuse the cached host")
        #expect(zoomedHost?.superview === controller.canvasView, "the zoomed host renders full-canvas as the root")

        controller.unzoom()
        layout()
        #expect(!controller.isZoomed)
        #expect(controller.hostsForTesting[first] === hostsBefore[first])
        #expect(controller.hostsForTesting[zoomLeaf] === hostsBefore[zoomLeaf])
    }

    @Test func closeFocused_dropsOnlyThatHost() throws {
        let first = controller.focusedLeafID
        controller.split(.vertical)
        layout()
        let closed = controller.focusedLeafID
        let survivor = try #require(controller.hostsForTesting[first], "the retained leaf must have a host")

        #expect(controller.closeFocused())
        layout()

        #expect(controller.paneCount == 1)
        #expect(controller.hostsForTesting[closed] == nil, "the closed leaf's host must be pruned")
        #expect(controller.hostsForTesting[first] === survivor)
    }

    @Test func closeWhileZoomed_endsZoomAndKeepsSurvivor() throws {
        let first = controller.focusedLeafID
        controller.split(.vertical)
        layout()
        let survivor = try #require(controller.hostsForTesting[first], "the retained leaf must have a host")
        var zoomEnded = false
        controller.onZoomEnded = { zoomEnded = true }

        controller.zoomFocusedLeaf()
        layout()
        #expect(controller.closeFocused())
        layout()

        #expect(zoomEnded, "closing the zoomed leaf must end the zoom")
        #expect(!controller.isZoomed)
        #expect(controller.paneCount == 1)
        #expect(controller.hostsForTesting[first] === survivor)
    }

    @Test func surfaceFailsToStart_firesHook_andRetryReplaysLaunch() async throws {
        let surface = RecordingSurface()
        surface.failOnStart = true
        let failing = PaneCanvasController(makeSurface: { surface })
        defer { failing.shutdown(by: .agent) }
        var failureCount = 0
        var captured: (retry: () -> Void, close: () -> Void)?
        failing.onSurfaceStartFailed = { retry, close in
            failureCount += 1
            captured = (retry, close)
        }
        mount(failing)
        await waitUntil("the dead surface fires the failure hook") { failureCount == 1 }
        await withCheckedContinuation { turn in DispatchQueue.main.async { turn.resume() } }

        #expect(failureCount == 1, "the dead surface fired the failure hook once")
        #expect(surface.startCount == 1, "the pane started once")
        #expect(failing.paneCount == 1, "the dead pane stays put until retry/close answers")
        let actions = try #require(captured, "the failure hook must hand up retry/close actions")

        surface.failOnStart = false
        actions.retry()
        #expect(surface.startCount == 2, "retry replays the stored launch")
        #expect(failureCount == 1, "a successful retry doesn't re-fire the failure hook")
        #expect(failing.paneCount == 1, "the retried pane survives")
    }

    @Test func surfaceFailsToStart_closeActionDropsTheDeadPane() async throws {
        let surface = RecordingSurface()
        surface.failOnStart = true
        let failing = PaneCanvasController(makeSurface: { surface })
        defer { failing.shutdown(by: .agent) }
        var captured: (() -> Void)?
        failing.onSurfaceStartFailed = { _, close in captured = close }
        var lastPaneClosed: TerminalCloser?
        failing.onLastPaneClosed = { lastPaneClosed = $0 }
        mount(failing)
        await waitUntil("the dead surface fires the failure hook") { captured != nil }

        let close = try #require(captured, "the failure hook must hand up a close action")
        close()
        #expect(lastPaneClosed == .user, "closing the only (dead) pane routes through the last-pane path as a person's")
    }

    @Test func aFocusBorderRefreshDoesNotUndoTheUnfocusedRender() throws {
        let surface = try focusedSurface()

        controller.setFocusedSurfaceRendersFocused(false)
        #expect(surface.focusRenders.last == false)

        controller.setPanesFocused(true)

        #expect(surface.focusRenders.last == false, "the mode still holds the keyboard")
    }

    @Test func zoomingTheFocusedLeafAnnouncesNoFocusMove() {
        controller.split(.vertical)
        layout()
        var moves = 0
        controller.onFocusChanged = { moves += 1 }

        controller.zoomFocusedLeaf()
        layout()

        #expect(moves == 0, "a zoom re-focuses the leaf it already held; announcing it ends every mode over that pane")
    }

    @Test func focusComingBackFromADrawerAnnouncesTheMove() {
        controller.setPanesFocused(false)
        var moves = 0
        controller.onFocusChanged = { moves += 1 }

        controller.focusActivePane()

        #expect(moves == 1, "focus returning from a drawer is a real move")
    }

    @Test func aTildeTitle_readsAsTheHomeFolder() throws {
        let surface = try focusedSurface()
        surface.title = "~"

        #expect(controller.title == PathDisplay.homeName)
    }

    @Test func aHostPane_isNeverNamedForTheLocalSsh() throws {
        let surface = try focusedSurface()
        surface.currentDirectory = URL(fileURLWithPath: "/tmp/api", isDirectory: true)
        surface.foreground = .job("sleep", "30")

        #expect(controller.title == "api")
    }

    @Test func aTab_readsWhatThePaneReports_andLeavesAPaneRunNameToTheHeader() throws {
        let token = try #require(controller.focusedPaneToken)
        let surface = try focusedSurface()
        surface.foreground = .job("python3", "30")
        surface.title = "python3 server.py"
        controller.updateRecord(token: token) { $0.name = "server" }

        #expect(controller.title == "python3 server.py")
    }

    @Test func aShellStartedAtThePrompt_readsAsTheFolder() throws {
        let surface = try focusedSurface()
        surface.currentDirectory = URL(fileURLWithPath: "/tmp/api", isDirectory: true)
        surface.foreground = .job("zsh")

        #expect(controller.title == "api")
    }

    @Test func aShellStartedInsideThePanesShell_namesItselfInTheHeader() throws {
        let surface = try focusedSurface()
        surface.foreground = .job("bash")

        controller.refreshHeaders()

        let header = try #require(controller.hostsForTesting[controller.focusedLeafID]?.header)
        #expect(header.nameForTesting == "bash", "a nested shell is not the pane's own, but it still has a name")
    }

    @Test func anEmptyOrShellCommand_namesNoJob() {
        #expect(PaneCanvasController.jobName(fromCommand: "") == nil)
        #expect(PaneCanvasController.jobName(fromCommand: "zsh") == nil)
        #expect(PaneCanvasController.jobName(fromCommand: "sudo") == "sudo")
    }
}
