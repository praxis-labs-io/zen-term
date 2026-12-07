import AppKit
import TerminalKit
import XCTest
import ZenTermTestSupport

@testable import ZenTerm

@MainActor
final class WindowControllerThemeTreeTests: WindowTestCase {
    private var originalTheme: AppTheme!
    private var originalConfig: GeneralConfig!
    private var originalOverride: (() -> TerminalSurface)?
    private var tempRoots: [URL] = []
    private var controller: WindowController?

    override func setUp() {
        super.setUp()
        originalTheme = Theme.current
        originalConfig = GeneralConfig.current
        originalOverride = TerminalSurfaceFactory.makeOverride
        GeneralConfig.setCurrentForTesting(.builtIn)
        TerminalSurfaceFactory.makeOverride = { RecordingSurface() }
    }

    override func tearDownWithError() throws {
        controller?.windowWillClose(Notification(name: NSWindow.willCloseNotification))
        controller = nil
        TerminalSurfaceFactory.makeOverride = originalOverride
        Theme.setCurrentForTesting(originalTheme)
        GeneralConfig.setCurrentForTesting(originalConfig)
        for dir in tempRoots { try? FileManager.default.removeItem(at: dir) }
        tempRoots = []
        try super.tearDownWithError()
    }

    private final class CountingProbe: NSView, ThemeReapplying {
        var count = 0
        func reapplyTheme() { count += 1 }
    }

    private final class RebuildingParent: NSView, ThemeReapplying {
        var child = CountingProbe()
        var retired: [CountingProbe] = []
        override init(frame: NSRect) {
            super.init(frame: frame)
            addSubview(child)
        }
        required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }
        func reapplyTheme() {
            retired.append(child)
            child.removeFromSuperview()
            child = CountingProbe()
            addSubview(child)
        }
    }

    private func makeAlternateTheme() throws -> AppTheme {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("zenterm-themetree-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        tempRoots.append(dir)
        try """
        background = #010101
        foreground = #fefefe
        palette = 1=#ff0000
        palette = 5=#00ff00
        palette = \(AccentSlot.themeDefault.ansiIndex)=#00ffff
        """.write(to: dir.appendingPathComponent("theme"), atomically: true, encoding: .utf8)
        return ConfigLoader.loadAppTheme(configRoot: dir, general: .builtIn)
    }

    private func descendants(of view: NSView) -> [NSView] {
        view.subviews.flatMap { [$0] + descendants(of: $0) }
    }

    private func makeController() -> WindowController {
        let controller = WindowController(
            contentRect: NSRect(x: 0, y: 0, width: 900, height: 600), initialCWD: nil)
        self.controller = controller
        controller.mountAndStart()
        return controller
    }

    private func post(_ change: ConfigChange?) {
        let info = change.map { [ConfigChange.userInfoKey: $0] }
        NotificationCenter.default.post(name: .configDidChange, object: nil, userInfo: info)
        let drained = expectation(description: "main queue drained")
        OperationQueue.main.addOperation { drained.fulfill() }
        wait(for: [drained], timeout: 5)
    }

    private func fill(_ button: AppButton) -> CGColor? { button.layer?.backgroundColor }

    func test_themeChange_recolorsAHiddenArrangedButton() throws {
        let controller = makeController()
        let hidden = AppButton(title: "Hidden", variant: .primary)
        let outer = NSStackView(views: [hidden])
        hidden.isHidden = true
        controller.window.contentView!.addSubview(outer)
        controller.window.contentView!.layoutSubtreeIfNeeded()
        XCTAssertTrue(outer.subviews.contains(hidden), "premise: a hidden arranged view stays a subview")
        let hiddenBefore = fill(hidden)

        Theme.setCurrentForTesting(try makeAlternateTheme())
        post(.theme)

        XCTAssertNotEqual(hiddenBefore, fill(hidden), "a hidden arranged button kept the old theme")
    }

    func test_walk_skipsAChildItsParentRebuiltAndCallsASiblingOnce() {
        let root = NSView()
        let parent = RebuildingParent(frame: .zero)
        let sibling = CountingProbe()
        root.addSubview(parent)
        root.addSubview(sibling)
        let firstChild = parent.child

        root.reapplyThemeTree()

        XCTAssertEqual(firstChild.count, 0, "the walk recolored a view its parent had already replaced")
        XCTAssertEqual(parent.child.count, 0, "the walk recolored a view built after the walk began")
        XCTAssertEqual(sibling.count, 1)
    }

    func test_allChange_walksEachSubtreeOnce() throws {
        let controller = makeController()
        let root = controller.window.contentView!
        let hostProbe = CountingProbe()
        let dockProbe = CountingProbe()
        let rootProbe = CountingProbe()
        let host = try XCTUnwrap(descendants(of: root).compactMap { $0 as? PanelHostView }.first)
        let dock = try XCTUnwrap(descendants(of: root).compactMap { $0 as? ToggleDock }.first)
        host.addSubview(hostProbe)
        dock.addSubview(dockProbe)
        root.addSubview(rootProbe)

        post(nil)

        XCTAssertEqual(rootProbe.count, 1)
        XCTAssertEqual(hostProbe.count, 1, "an untagged reload walked the pane host again")
        XCTAssertEqual(dockProbe.count, 1, "an untagged reload walked the dock again")
    }

    func test_keymapChange_recolorsNothing() throws {
        let controller = makeController()
        let root = controller.window.contentView!
        controller.handle(.toggleBottomDrawer)
        controller.handle(.toggleCommandPalette)
        let drawer = try XCTUnwrap(
            descendants(of: root).compactMap { $0 as? PanelHostView }
                .first { $0.header?.controlsForTesting.contains(.splitHorizontal) == false },
            "premise: the drawer is mounted")
        let palette = try XCTUnwrap(descendants(of: root).compactMap { $0 as? CommandPaletteOverlay }.first)
        let rootProbe = CountingProbe()
        let drawerProbe = CountingProbe()
        let paletteProbe = CountingProbe()
        root.addSubview(rootProbe)
        drawer.addSubview(drawerProbe)
        palette.addSubview(paletteProbe)

        let rebound = Chord(command: true, shift: true, option: true, control: true, key: "j")
        var config = GeneralConfig.current
        config.rebind(.toggleZoom, to: rebound)
        GeneralConfig.setCurrentForTesting(config)
        Theme.setCurrentForTesting(try makeAlternateTheme())
        post(.keymap)

        XCTAssertEqual(rootProbe.count, 0, "a keymap change walked the window")
        XCTAssertEqual(drawerProbe.count, 0, "a keymap change walked the drawer host")
        XCTAssertEqual(paletteProbe.count, 0, "a keymap change walked the open palette")
    }

    func test_terminalBehaviorChange_recolorsNothing() throws {
        let controller = makeController()
        let root = controller.window.contentView!
        controller.handle(.toggleToolFloat(ToolFloat.scratch.id))
        let host = try XCTUnwrap(descendants(of: root).compactMap { $0 as? PanelHostView }.first)
        let float = try XCTUnwrap(controller.floatsForTesting.shownOverlayForTesting)
        let rootProbe = CountingProbe()
        let hostProbe = CountingProbe()
        let floatProbe = CountingProbe()
        root.addSubview(rootProbe)
        host.addSubview(hostProbe)
        float.addSubview(floatProbe)
        let fillBefore = host.paintedBackgroundForTesting.fill

        var config = GeneralConfig.current
        config.backgroundAlpha = 0.5
        GeneralConfig.setCurrentForTesting(config)
        Theme.setCurrentForTesting(try makeAlternateTheme())
        post(.terminalBehavior)

        XCTAssertNotEqual(
            fillBefore, host.paintedBackgroundForTesting.fill, "the behavior change never reached the pane host")
        XCTAssertEqual(rootProbe.count, 0, "a behavior change walked the window")
        XCTAssertEqual(hostProbe.count, 0, "a behavior change walked the pane host")
        XCTAssertEqual(floatProbe.count, 0, "a behavior change walked the open float")
    }

    func test_floatsChange_recolorsNothing() throws {
        let controller = makeController()
        let root = controller.window.contentView!
        controller.handle(.toggleCommandPalette)
        let palette = try XCTUnwrap(descendants(of: root).compactMap { $0 as? CommandPaletteOverlay }.first)
        let dock = try XCTUnwrap(descendants(of: root).compactMap { $0 as? ToggleDock }.first)
        let rootProbe = CountingProbe()
        let paletteProbe = CountingProbe()
        let dockProbe = CountingProbe()
        root.addSubview(rootProbe)
        palette.addSubview(paletteProbe)
        dock.addSubview(dockProbe)

        var config = GeneralConfig.current
        config.floats = [
            ToolFloat(
                id: "notes", order: 0, title: "Notes", icon: ToolFloatParser.defaultIcon,
                command: "ls", dir: nil, widthFraction: 0.85, heightFraction: 0.85,
                requiresGitRepo: false, persist: .ephemeral,
                toggle: Chord(command: true, shift: true, key: "n"))
        ]
        GeneralConfig.setCurrentForTesting(config)
        Theme.setCurrentForTesting(try makeAlternateTheme())
        post(.floats)

        let titles = descendants(of: palette).compactMap { ($0 as? NSTextField)?.stringValue }
        XCTAssertTrue(titles.contains("Notes"), "the new float never reached the open palette")
        XCTAssertEqual(rootProbe.count, 0, "a floats change walked the window")
        XCTAssertEqual(paletteProbe.count, 0, "a floats change walked the open palette")
        XCTAssertEqual(dockProbe.count, 0, "a floats change walked the dock")
    }
}
