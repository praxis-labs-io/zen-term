import ArgumentParser
import ControlProtocol
import XCTest

@testable import zen

extension String {
    fileprivate var pane: ControlAddress.Pane { ControlAddress.Pane(self) }
}

final class PaneMoveCommandTests: XCTestCase {
    private func move(_ words: String...) throws -> PaneCommands.Move {
        try XCTUnwrap(try Zen.parseAsRoot(["pane", "move"] + words) as? PaneCommands.Move)
    }

    func test_aMoveTakesATab_orANewTabWithAnOptionalWorkspace() throws {
        XCTAssertEqual(try move("31", "--tab", "w1.t3").args, ControlArgs(tab: "w1.t3", pane: 31))
        XCTAssertEqual(
            try move("--pane", "31", "--new-tab", "--focus").args, ControlArgs(focus: true, pane: 31, newTab: true))
        XCTAssertEqual(
            try move("31", "--tab", "w1.t3", "--force").args, ControlArgs(tab: "w1.t3", force: true, pane: 31))
        XCTAssertEqual(
            try move("31", "--new-tab", "--workspace", "api").args,
            ControlArgs(workspace: "api", pane: 31, newTab: true))
        XCTAssertEqual(
            try move("31", "--new-tab", "--workspace", "/code/api").args.workspace, "/code/api")
    }

    func test_aMoveTakesADrawer_ofItsOwnTabOrAnother() throws {
        XCTAssertEqual(try move("31", "--drawer", "bottom").args, ControlArgs(pane: 31, edge: .bottom))
        XCTAssertEqual(
            try move("31", "--tab", "w1.t3", "--drawer", "right").args,
            ControlArgs(tab: "w1.t3", pane: 31, edge: .right))
    }

    func test_aMoveTakesScratch_ofItsOwnTabOrAnother() throws {
        XCTAssertEqual(try move("31", "--scratch").args, ControlArgs(pane: 31, scratch: true))
        XCTAssertEqual(
            try move("31", "--tab", "w1.t3", "--scratch").args, ControlArgs(tab: "w1.t3", pane: 31, scratch: true))
    }

    func test_aMoveTakesExactlyOneWay_andAWorkspaceOnlyWithANewTab() {
        for words in [
            ["31"], ["31", "--dir", "left", "--tab", "w1.t3"], ["31", "--tab", "w1.t3", "--new-tab"],
            ["31", "--dir", "left", "--new-tab"], ["31", "--tab", "w1.t3", "--workspace", "api"],
            ["31", "--dir", "left", "--workspace", "api"], ["--new-tab"],
            ["31", "--dir", "left", "--drawer", "bottom"],
            ["31", "--new-tab", "--drawer", "bottom"], ["31", "--drawer", "left"],
            ["31", "--scratch", "--drawer", "right"], ["31", "--scratch", "--new-tab"],
            ["31", "--scratch", "--dir", "left"],
        ] {
            XCTAssertThrowsError(try Zen.parseAsRoot(["pane", "move"] + words), "\(words)")
        }
    }

    func test_aMoveTakesAPlaceInALayout() throws {
        XCTAssertEqual(
            try move("31", "--beside", "logs", "--side", "left").args,
            ControlArgs(pane: 31, beside: "logs".pane, side: .left))
        XCTAssertEqual(
            try move("31", "--between", "api", "7").args, ControlArgs(pane: 31, between: ["api".pane, 7]))
        XCTAssertEqual(try move("31", "--layout-edge", "down").args, ControlArgs(pane: 31, layoutEdge: .down))
        XCTAssertEqual(
            try move("31", "--tab", "w1.t3", "--layout-edge", "up").args,
            ControlArgs(tab: "w1.t3", pane: 31, layoutEdge: .up))
    }

    func test_aPlaceInALayoutTakesNoOtherWay() {
        for words in [
            ["31", "--beside", "5"], ["31", "--side", "left"], ["31", "--between", "5"],
            ["31", "--between", "5", "6", "7"], ["31", "--beside", "5", "--side", "left", "--dir", "up"],
            ["31", "--beside", "5", "--side", "left", "--tab", "w1.t3"],
            ["31", "--between", "5", "6", "--tab", "w1.t3"], ["31", "--layout-edge", "left", "--new-tab"],
            ["31", "--layout-edge", "left", "--drawer", "right"], ["31", "--layout-edge", "left", "--scratch"],
            ["31", "--layout-edge", "top"],
        ] {
            XCTAssertThrowsError(try Zen.parseAsRoot(["pane", "move"] + words), "\(words)")
        }
    }
}
