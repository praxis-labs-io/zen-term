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

    func test_aMoveTakesTheParentsFloat() throws {
        XCTAssertEqual(
            try move("31", "--float", "--focus").args, ControlArgs(focus: true, pane: 31, float: true))
    }

    func test_aMoveToAFloatOutwaitsTheServerCallTheAppMakesFirst() throws {
        let client = ControlClient(path: "/nowhere", caller: nil)
        XCTAssertEqual(
            try move("31", "--float").waiting(client).replyTimeout, time_t(ControlWire.longestReplyWait + 5))
        XCTAssertEqual(try move("31", "--new-tab").waiting(client).replyTimeout, client.replyTimeout)
    }

    func test_aMoveTakesExactlyOneWay_andAWorkspaceOnlyWithANewTab() {
        for words in [
            ["31"], ["31", "--dir", "left", "--tab", "w1.t3"], ["31", "--tab", "w1.t3", "--new-tab"],
            ["31", "--dir", "left", "--new-tab"], ["31", "--tab", "w1.t3", "--workspace", "api"],
            ["31", "--dir", "left", "--workspace", "api"], ["--new-tab"],
            ["31", "--dir", "left", "--drawer", "bottom"],
            ["31", "--new-tab", "--drawer", "bottom"], ["31", "--drawer", "left"],
            ["31", "--scratch", "--drawer", "right"], ["31", "--scratch", "--new-tab"],
            ["31", "--scratch", "--dir", "left"], ["31", "--float", "--scratch"],
            ["31", "--float", "--tab", "w1.t3"],
        ] {
            XCTAssertThrowsError(try Zen.parseAsRoot(["pane", "move"] + words), "\(words)")
        }
    }

    func test_aMoveTakesAPlaceInALayout() throws {
        let halves: [(String, PaneSide)] = [
            ("--left-of", .left), ("--right-of", .right), ("--above", .up), ("--below", .down),
        ]
        for (flag, side) in halves {
            XCTAssertEqual(try move("31", flag, "logs").args, ControlArgs(pane: 31, beside: "logs".pane, side: side))
        }
        XCTAssertEqual(
            try move("31", "--between", "api", "7").args, ControlArgs(pane: 31, between: ["api".pane, 7]))
        XCTAssertEqual(try move("31", "--swap", "logs").args, ControlArgs(pane: 31, swap: "logs".pane))
        XCTAssertEqual(try move("31", "--edge", "down").args, ControlArgs(pane: 31, layoutEdge: .down))
        XCTAssertEqual(
            try move("31", "--tab", "w1.t3", "--edge", "up").args,
            ControlArgs(tab: "w1.t3", pane: 31, layoutEdge: .up))
    }

    func test_aPlaceInALayoutTakesNoOtherWay() {
        for words in [
            ["31", "--left-of"], ["31", "--between", "5"], ["31", "--between", "5", "6", "7"],
            ["31", "--left-of", "5", "--right-of", "6"], ["31", "--above", "5", "--below", "5"],
            ["31", "--left-of", "5", "--dir", "up"], ["31", "--right-of", "5", "--tab", "w1.t3"],
            ["31", "--above", "5", "--edge", "up"], ["31", "--between", "5", "6", "--tab", "w1.t3"],
            ["31", "--swap", "5", "--dir", "up"], ["31", "--swap", "5", "--tab", "w1.t3"],
            ["31", "--edge", "left", "--new-tab"], ["31", "--edge", "left", "--drawer", "right"],
            ["31", "--edge", "left", "--scratch"], ["31", "--edge", "top"],
        ] {
            XCTAssertThrowsError(try Zen.parseAsRoot(["pane", "move"] + words), "\(words)")
        }
    }
}
