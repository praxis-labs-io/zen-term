import AppKit
import Testing
import ZenTermCore
import ZenTermTestSupport

@testable import ZenTerm

@Suite(.leakChecked, .scopedAppConfig)
@MainActor
final class ToolFloatHeaderTests {
    private let root = NSView(frame: NSRect(x: 0, y: 0, width: 1200, height: 700))
    private var spawned: [RecordingSurface] = []
    private var cards: [SurfaceFloatOverlay] = []
    private var windowControls: [PaneHeader.Control] = []
    private var floats: ToolFloatController!

    init() {
        floats = ToolFloatController(
            presentOverlay: { [weak self] card in
                guard let self else { return }
                card.frame = root.bounds
                root.addSubview(card)
                cards.append(card)
            },
            sessionCWD: { nil }, yieldFocus: {}, restoreFocus: {},
            makeSurface: { [weak self] in
                let surface = RecordingSurface()
                self?.spawned.append(surface)
                return surface
            },
            probeRepo: {
                $2(.notARepo)
                return .init()
            })
        floats.onHeaderControl = { [weak self] in self?.windowControls.append($0) }
    }

    isolated deinit {
        floats.shutdown(by: .agent)
    }

    private func probe(command: String = "true", icon: String = "hammer", persist: ToolFloat.Persistence = .window)
        -> ToolFloat
    {
        ToolFloat(
            id: "probe", order: 1, title: "Probe", icon: icon, command: command, dir: nil,
            widthFraction: 0.6, heightFraction: 0.6, requiresGitRepo: false, persist: persist,
            toggle: KeyChord(command: true, control: true, key: "p"))
    }

    private func open(_ spec: ToolFloat) throws -> (header: PaneHeader?, surface: RecordingSurface) {
        floats.toggle(spec)
        let card = try #require(cards.last)
        return (card.shownHeaderForTesting, try #require(spawned.last))
    }

    private func press(_ control: PaneHeader.Control, on header: PaneHeader?) throws {
        try #require(header?.buttonForTesting(control), "no \(control) on this header").onClick()
    }

    @Test func scratchsHideButton_hidesIt_andKeepsItsProgram() throws {
        let (header, surface) = try open(.scratch)

        try press(.hideScratch, on: header)

        #expect(!floats.isOpen)
        #expect(!surface.terminated, "hiding keeps the program running")
    }

    @Test(arguments: [ToolFloat.scratch.id, "probe"])
    func aClickOnTheHeaderOrTheCardAroundIt_leavesTheFloatOpen(id: String) throws {
        let (header, _) = try open(id == "probe" ? probe() : .scratch)

        try sendClick(to: try #require(header))
        try sendClick(to: try #require(cards.last?.cardView))

        #expect(floats.isOpen)
    }

    @Test func aKeptToolFloatsMinimize_hidesIt_andKeepsItsProgram() throws {
        let (header, surface) = try open(probe())
        #expect(header?.controlsForTesting == [.minimize, .end])

        try press(.minimize, on: header)

        #expect(!floats.isOpen)
        #expect(!surface.terminated, "minimize hides; the program keeps running")
    }

    @Test func scratchsHeader_namesTheProgramInFront_likeAnyPane() throws {
        let (header, surface) = try open(.scratch)

        surface.foreground = .job("nvim", "30")
        floats.refreshHeader()

        #expect(header?.processForTesting == ProcessIcon.forProgram("nvim"))
        #expect(header?.nameForTesting == "nvim")
    }

    @Test func scratchShowsItsFolder_theMomentItsShellReportsOne() throws {
        let (header, surface) = try open(.scratch)
        #expect(header?.pathForTesting == nil, "premise: the shell has not reported a folder yet")
        let folder = FileManager.default.temporaryDirectory

        surface.currentDirectory = folder
        surface.delegate?.surface(surface, cwdDidChange: folder)

        #expect(header?.nameForTesting == "shell", "named like any pane")
        #expect(header?.pathForTesting == HomeFolder.abbreviating(folder.path), "without waiting for a poll")
    }

    @Test func aKeptFloatsClose_asksToEndIt_andEndingItEndsItsProgram() throws {
        let (header, surface) = try open(.scratch)

        try press(.end, on: header)
        #expect(windowControls == [.end], "close hands the decision to the window")
        floats.endActive()

        #expect(!floats.isOpen)
        #expect(surface.terminated)
        floats.toggle(.scratch)
        #expect(spawned.count == 2, "reopening starts a fresh program")
    }

    @Test func aFloatPaneThatCanDock_leadsWithDock_andTheWindowDecidesBoth() {
        #expect(ToolFloat.paneHeaderControls(docks: true) == [.dock, .minimize, .end])
        #expect(ToolFloat.paneHeaderControls(docks: false) == [.minimize, .end])
        #expect(ToolFloat.scratch.headerControls == [.moveToLayout, .hideScratch, .end])
        #expect(!ToolFloat.paneHeaderControls(docks: true).contains(.moveToLayout))
        #expect(probe().headerControls == [.minimize, .end], "a tool float never docks")

        #expect(PaneHeader.Control.dock.isDecidedByWindow, "the float stays open until the dock lands")
        #expect(PaneHeader.Control.end.isDecidedByWindow)
        #expect(!PaneHeader.Control.minimize.isDecidedByWindow)
    }

    @Test func theDockButton_isNamedByItsCommand_andReadsItsShortcutFromTheKeymap() {
        #expect(PaneHeader.Control.dock.label == "Dock Float")
        #expect(PaneHeader.Control.dock.shortcut == CommandCatalog.spec(for: .command(.dockFloat)).shortcut)
    }

    @Test func onlyAToolFloatsMenu_offersEdit_andItNamesThatFloat() throws {
        var edited: [String] = []
        floats.onEdit = { edited.append($0) }
        func leads(_ spec: ToolFloat) throws -> [String] {
            _ = try open(spec)
            for item in floats.headerMenuLead.joined() { item.run() }
            return floats.headerMenuLead.joined().map(\.title)
        }

        #expect(try leads(.scratch).isEmpty)
        #expect(try leads(probe()) == ["Edit Tool Float…"])
        #expect(edited == ["probe"])
    }

    @Test func scratchsMoveButton_leavesTheMoveToTheWindow_andKeepsScratchShowing() throws {
        let (header, _) = try open(.scratch)

        try press(.moveToLayout, on: header)

        #expect(windowControls == [.moveToLayout])
        #expect(floats.isOpen, "a refused move leaves Scratch as it was")
    }

    @Test func theMoveToLayoutButton_namesTheMove_andReadsItsShortcutFromTheKeymap() {
        AppConfig.state.general = GeneralConfigParser.parse(
            "keybind = move_pane_to_layout=cmd+alt+s", fallback: .builtIn)

        #expect(PaneHeader.Control.moveToLayout.label == "Move Pane to Tab Layout")
        let shortcut = PaneHeader.Control.moveToLayout.shortcut
        #expect(shortcut?.isEmpty == false, "premise: the rebind took")
        #expect(shortcut == CommandCatalog.spec(for: .command(.movePaneToLayout)).shortcut)
    }

    @Test func aFloatThatEndsOnDismiss_offersOnlyClose() throws {
        let (header, _) = try open(probe(persist: .ephemeral))

        #expect(header?.controlsForTesting == [.end], "minimize would end it too, so it is not offered")
        #expect(header?.nameForTesting == "Probe", "a tool float is named by its float")
        #expect(header?.pathForTesting == nil, "and its folder is not worth showing")
    }

    @Test func aToolFloatsHeader_leadsWithItsProgramsIcon() throws {
        let (header, surface) = try open(probe())

        surface.foreground = .job("lazygit", "30")
        floats.refreshHeader()

        #expect(header?.processForTesting.name == "Git")
        #expect(header?.nameForTesting == "Probe", "still named by its float")
    }

    @Test func aToolFloatsHeader_keepsItsOwnIcon_forAProgramWithNone() throws {
        let spec = probe()
        let (header, surface) = try open(spec)
        let tinted = try #require(ProcessIcon.toolFloat(spec))
        #expect(header?.processForTesting == tinted, "before its program starts")

        surface.foreground = .job("zt-unlisted-tool", "30")
        floats.refreshHeader()

        #expect(header?.processForTesting == tinted)
    }

    @Test func aToolFloatsHeader_wearsAPickedBrandMark_inItsBrandsChip() throws {
        let (header, _) = try open(probe(icon: "linear"))

        #expect(header?.processForTesting.look == ProcessIcon.forProgram("linear").look)
        #expect(header?.processForTesting.name == "Probe")
    }
}
