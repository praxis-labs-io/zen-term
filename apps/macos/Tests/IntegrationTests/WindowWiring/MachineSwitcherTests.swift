import AppKit
import ServerKit
import TerminalKit
import XCTest
import ZenTermCore
import ZenTermTestSupport

@testable import ZenTerm

@MainActor
final class MachineSwitcherTests: WindowTestCase {
    private var originalOverride: (() -> TerminalSurface)?
    private var controller: WindowController?
    private var spawned: [RecordingSurface] = []
    private var root = FileManager.default.temporaryDirectory

    override func setUpWithError() throws {
        try super.setUpWithError()
        originalOverride = TerminalSurfaceFactory.makeOverride
        TerminalSurfaceFactory.makeOverride = { [weak self] in
            let surface = RecordingSurface()
            self?.spawned.append(surface)
            return surface
        }
        root = FileManager.default.temporaryDirectory
            .appendingPathComponent("zenterm-machine-switcher-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        controller?.windowWillClose(Notification(name: NSWindow.willCloseNotification))
        controller.map { AttentionCenter.shared.forget(windowID: $0.windowID) }
        controller = nil
        spawned = []
        TerminalSurfaceFactory.makeOverride = originalOverride
        try? FileManager.default.removeItem(at: root)
        try super.tearDownWithError()
    }

    private func makeWindow() -> WindowController {
        let c = WindowController(
            contentRect: NSRect(x: 0, y: 0, width: 900, height: 600), initialCWD: root)
        c.mountAndStart()
        controller = c
        return c
    }

    private static func desk(_ state: Machine.State) -> Machine {
        Machine(id: "desk", name: "desk", state: state, facts: MachineFacts(home: "/tmp", shell: nil, integration: nil))
    }

    private var machine = desk(.connected)

    private func start() -> WindowController {
        let c = makeWindow()
        c.listMachines = { [weak self] in self.map { [$0.machine] } ?? [] }
        c.machinesChanged()
        drainMainQueue()
        return c
    }

    private func press(_ chord: KeyAction, _ c: WindowController) {
        c.handle(chord)
        drainMainQueue()
    }

    private func report(_ state: Machine.State, to c: WindowController) {
        machine = Self.desk(state)
        c.machinesChanged()
        drainMainQueue()
    }

    func test_pickingAMachine_showsItsLastWorkspace_orItsEmptyState() throws {
        let c = start()
        let home = c.activeWorkspace.id
        let keys = KeyInterceptor()
        c.keyModeHost = keys
        press(.command(.toggleScrollMode), c)
        XCTAssertNotNil(keys.modeHandler)

        press(.selectMachine(2), c)
        XCTAssertTrue(c.machines.isOnEmptyMachine)
        XCTAssertNil(keys.modeHandler, "scroll mode ends with the terminal it was reading")
        XCTAssertEqual((c.window.firstResponder as? AppButton)?.title, "New Workspace")

        c.window.sendEvent(try TypedKey.returnKey.event(in: c.window))
        drainMainQueue()
        XCTAssertFalse(c.machines.isOnEmptyMachine)
        let first = c.activeWorkspace.id
        XCTAssertEqual(c.activeWorkspace.machineID, "desk")
        press(.command(.newWorkspace), c)
        press(.command(.prevWorkspace), c)
        XCTAssertEqual(c.activeWorkspace.id, first)

        press(.selectMachine(1), c)
        XCTAssertEqual(c.activeWorkspace.id, home)
        press(.selectMachine(2), c)
        XCTAssertEqual(c.activeWorkspace.id, first)

        for workspace in c.workspaces where workspace.machineID == "desk" { c.removeWorkspace(workspace.id, by: .user) }
        drainMainQueue()
        XCTAssertTrue(c.machines.isOnEmptyMachine)
        XCTAssertEqual(c.activeWorkspace.machineID, "desk")

        for chord: KeyAction in [.command(.newTab), .command(.newWorkspace)] {
            press(chord, c)
            XCTAssertFalse(c.machines.isOnEmptyMachine)
            XCTAssertEqual(c.activeWorkspace.machineID, "desk")
            c.removeWorkspace(c.activeWorkspace.id, by: .user)
            drainMainQueue()
            XCTAssertTrue(c.machines.isOnEmptyMachine)
        }

        let arrived = c.mintTabID()
        c.appendWorkspace(
            WorkspaceController(
                id: c.mintWorkspaceID(), isConfigured: false, name: "elsewhere", folder: root, firstTab: arrived,
                machineID: "desk"))
        c.renderTabBar()
        drainMainQueue()
        XCTAssertEqual(c.activeWorkspace.name, "elsewhere")
    }

    func test_anEmptyMachine_actsOnNoOtherMachine_andIsNotSaved() throws {
        let c = start()
        let home = c.activeWorkspace
        press(.selectMachine(2), c)
        let started = spawned.count

        for chord: KeyAction in [
            .command(.splitVertical), .command(.toggleBottomDrawer), .command(.closePane), .command(.closeWorkspace),
            .command(.closeTab),
        ] {
            press(chord, c)
        }
        XCTAssertEqual(spawned.count, started)
        XCTAssertEqual(c.workspaces.map(\.id), [home.id])
        XCTAssertTrue(CommandCatalog.commands(for: c).allSatisfy { $0.chord?.worksOnEmptyMachine ?? true })
        if !c.sidebar.isDocked { press(.command(.toggleSidebar), c) }
        press(.command(.navLeft), c)
        XCTAssertTrue(c.sidebar.hasFocus)
        press(.command(.navRight), c)
        XCTAssertEqual((c.window.firstResponder as? AppButton)?.title, "New Workspace")

        c.sidebar.beginRename(home.id, placeholder: "") { _ in }
        c.renderTabBar()
        drainMainQueue()
        XCTAssertTrue(c.machines.isOnEmptyMachine, "a rename on another machine leaves the empty one showing")

        press(.command(.toggleCommandPalette), c)
        XCTAssertEqual(c.modal?.kind, .commandPalette)
        press(.command(.splitVertical), c)
        XCTAssertEqual(c.modal?.kind, .commandPalette, "a command with nothing to act on leaves the card open")
        press(.command(.toggleCommandPalette), c)
        XCTAssertNil(c.modal)

        let saved = c.layoutView { _ in nil }
        XCTAssertEqual(saved.workspaces.map(\.key), [home.key])
        XCTAssertEqual(saved.activeWorkspace, home.key)
        XCTAssertEqual(saved.machineScope, .all)

        report(.unreachable, to: c)
        XCTAssertEqual(c.activeWorkspace.id, home.id)
        report(.connected, to: c)
        XCTAssertEqual(c.activeWorkspace.id, home.id)
        XCTAssertEqual(c.sidebar.shownScope, .all)

        press(.selectMachine(2), c)
        XCTAssertTrue(c.machines.isOnEmptyMachine)
        let float = ToolFloat(
            id: "probe", order: 1, title: "Probe", icon: "hammer", command: "", dir: nil, widthFraction: 0.6,
            heightFraction: 0.6, requiresGitRepo: false, persist: .window,
            toggle: KeyChord(command: true, control: true, key: "9"))
        c.floats.toggle(float)
        press(.command(.closePane), c)
        XCTAssertFalse(c.floats.isOpen)
        c.floats.toggle(float)
        let link = try XCTUnwrap(URL(string: "https://page.invalid"))
        OpenPages.open(link, on: nil, clickedIn: try XCTUnwrap(c.floats.shownSurface), of: c)
        drainMainQueue()
        XCTAssertEqual(c.activeWorkspace.id, home.id, "a float's link opens on the machine its program runs on")
        XCTAssertEqual(home.tabIDs.count, 2)
        press(.selectMachine(2), c)
        XCTAssertTrue(c.machines.isOnEmptyMachine)

        let config = AppConfig.state.general
        defer { AppConfig.state.general = config }
        AppConfig.state.general.machineTiles = false
        NotificationCenter.default.post(
            name: .configDidChange, object: nil, userInfo: [ConfigChange.userInfoKey: ConfigChange.chromeLayout])
        drainMainQueue()
        XCTAssertEqual(c.activeWorkspace.id, home.id, "turning the tiles off leaves no empty machine showing")
    }
}
