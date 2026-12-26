import Foundation
import LayoutKit
import WorktreeKit
import XCTest
import ZenTermTestSupport

@testable import ZenTerm

final class LayoutViewMemoryTests: XCTestCase {
    private var defaults: UserDefaults!

    override func setUpWithError() throws {
        try super.setUpWithError()
        defaults = try TemporaryDefaults.make()
    }

    override func tearDownWithError() throws {
        defaults = nil
        try super.tearDownWithError()
    }

    private func schemaOne(_ workspace: UUID) throws -> Data {
        try JSONEncoder().encode([
            LayoutViewMemory.SchemaOne.Window(
                frame: nil, sidebarDocked: true, activeWorkspace: workspace,
                workspaces: [
                    LayoutViewMemory.SchemaOne.Workspace(
                        key: workspace, activeTab: 0,
                        tabs: [
                            LayoutViewMemory.SchemaOne.Tab(
                                focusedPane: 0, bottomDrawerOpen: true, rightDrawerOpen: false)
                        ])
                ])
        ])
    }

    func test_schemaOneViewStateAnOlderAppWroteLast_readsByPosition_untilTheFirstRememberReplacesIt() throws {
        let workspace = UUID()
        let memory = LayoutViewMemory(defaults: defaults)
        memory.remember([LayoutViewMemory.Window(frame: nil, sidebarDocked: true, activeWorkspace: nil, workspaces: [])]
        )
        defaults.set(try schemaOne(workspace), forKey: LayoutViewMemory.schemaOneKey)

        guard case .byPosition(let windows) = memory.saved else { return XCTFail("schema 1 view state was not read") }
        XCTAssertEqual(windows.first?.workspaces.first?.key, workspace)

        let keyed = [LayoutViewMemory.Window(frame: nil, sidebarDocked: false, activeWorkspace: nil, workspaces: [])]
        memory.remember(keyed)

        XCTAssertNil(
            defaults.data(forKey: LayoutViewMemory.schemaOneKey), "schema 1 view state outlived its conversion")
        guard case .keyed(let remembered) = memory.saved else { return XCTFail("the keyed view state was not read") }
        XCTAssertEqual(remembered, keyed)
    }

    func test_eachMachineScopeSurvivesARelaunch_andViewStateSavedWithoutOneStillReads() throws {
        let scopes: [SidebarMachineScope?] = [.all, .machine(nil), .machine("id-air"), nil]
        let windows = scopes.map {
            LayoutViewMemory.Window(
                frame: nil, sidebarDocked: true, machineScope: $0, activeWorkspace: nil, workspaces: [])
        }
        LayoutViewMemory(defaults: defaults).remember(windows)

        guard case .keyed(let remembered) = LayoutViewMemory(defaults: defaults).saved else {
            return XCTFail("the keyed view state was not read")
        }
        XCTAssertEqual(remembered, windows)

        defaults.set(Data(#"[{"sidebarDocked":true,"workspaces":[]}]"#.utf8), forKey: LayoutViewMemory.key)
        guard case .keyed(let older) = LayoutViewMemory(defaults: defaults).saved else {
            return XCTFail("the older view state was not read")
        }
        XCTAssertEqual(older.map(\.machineScope), [nil])
    }

    func test_schemaOneViewStateConvertsAgainstTheDocument_droppingWorkspacesAndTabsItNoLongerHolds() throws {
        let kept = LayoutDocument.Tab(
            key: UUID(), name: nil,
            panes: .split(
                axis: .vertical, ratio: 0.5, a: .leaf(LayoutDocument.Terminal(cwd: "/", terminal: "t1")),
                b: .leaf(LayoutDocument.Terminal(cwd: "/", terminal: "t2"))),
            drawers: .init(bottom: nil, right: nil), floats: [])
        let workspace = LayoutDocument.Workspace(
            key: UUID(), folder: "/", configured: false, name: nil, pinnedName: nil, worktree: nil, tabs: [kept])
        let gone = UUID()
        let windows = [
            LayoutViewMemory.SchemaOne.Window(
                frame: nil, sidebarDocked: true, activeWorkspace: workspace.key,
                workspaces: [
                    LayoutViewMemory.SchemaOne.Workspace(key: gone, activeTab: 0, tabs: []),
                    LayoutViewMemory.SchemaOne.Workspace(
                        key: workspace.key, activeTab: 3,
                        tabs: [
                            LayoutViewMemory.SchemaOne.Tab(
                                focusedPane: 1, bottomDrawerOpen: false, rightDrawerOpen: true),
                            LayoutViewMemory.SchemaOne.Tab(
                                focusedPane: 0, bottomDrawerOpen: false, rightDrawerOpen: false),
                        ]),
                ])
        ]

        let converted = LayoutViewMemory.Saved.byPosition(windows).windows(
            in: LayoutDocument(workspaces: [workspace]))

        XCTAssertEqual(
            converted.first?.workspaces,
            [
                LayoutViewMemory.Workspace(
                    key: workspace.key, activeTab: nil,
                    tabs: [
                        LayoutViewMemory.Tab(
                            key: kept.key, focusedPane: "t2", bottomDrawerOpen: false, rightDrawerOpen: true)
                    ])
            ])
    }
}
