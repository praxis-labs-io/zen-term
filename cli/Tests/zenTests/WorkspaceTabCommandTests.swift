import ArgumentParser
import ControlProtocol
import XCTest

@testable import zen

final class WorkspaceTabCommandTests: XCTestCase {
    func test_aWorkspaceIsAFolderOnlyWhenItLooksLikeOne() {
        XCTAssertEqual(CommandPath.workspace("./app", in: "/src"), "/src/app")
        XCTAssertEqual(CommandPath.workspace("../app", in: "/src/zen"), "/src/app")
        XCTAssertEqual(CommandPath.workspace("/src/app/", in: "/x"), "/src/app")
        XCTAssertEqual(CommandPath.workspace("~", in: "/x"), NSHomeDirectory())
        XCTAssertEqual(CommandPath.workspace("zen-term: feat/x", in: "/src"), "zen-term: feat/x")
        XCTAssertEqual(CommandPath.workspace("ssh:devbox", in: "/src"), "ssh:devbox")
    }

    func test_aFolderArgumentMustExist() async throws {
        let tmp = FileManager.default.temporaryDirectory.standardizedFileURL.path
        XCTAssertEqual(try CommandPath.folder(".", in: tmp), tmp)
        XCTAssertThrowsError(try CommandPath.folder("missing-\(UUID().uuidString)", in: tmp))
        let code = await Zen.exitCode(running: [
            "tab", "new", "--socket", Zen.unreachableSocket, "--cwd", "nowhere-\(UUID().uuidString)",
        ])
        XCTAssertEqual(code, 2)
    }

    func test_theSubcommandsParseTheirArguments() throws {
        let tabNew = try XCTUnwrap(
            try Zen.parseAsRoot(["tab", "new", "--cmd", "npm run dev", "--focus", "--socket", "/a.sock"])
                as? TabCommands.New)
        XCTAssertEqual(tabNew.cmd, "npm run dev")
        XCTAssertTrue(tabNew.focus)
        XCTAssertEqual(tabNew.connection.socket, "/a.sock")

        let close = try XCTUnwrap(try Zen.parseAsRoot(["tab", "close", "w1.t3", "--force"]) as? TabCommands.Close)
        XCTAssertEqual(close.tab, "w1.t3")
        XCTAssertTrue(close.force)

        let rename = try XCTUnwrap(try Zen.parseAsRoot(["tab", "rename", ""]) as? TabCommands.Rename)
        XCTAssertEqual(rename.title, "")

        let open = try XCTUnwrap(try Zen.parseAsRoot(["workspace", "open", "alpha"]) as? WorkspaceCommands.Open)
        XCTAssertEqual(open.workspace, "alpha")
        XCTAssertFalse(open.focus)
    }

    func test_workspaceRenameAndNewTakeATitle() throws {
        let rename = try XCTUnwrap(
            try Zen.parseAsRoot(["workspace", "rename", "api", "--workspace", "alpha"]) as? WorkspaceCommands.Rename)
        XCTAssertEqual(rename.title, "api")
        XCTAssertEqual(rename.workspace, "alpha")

        let clear = try XCTUnwrap(try Zen.parseAsRoot(["workspace", "rename", ""]) as? WorkspaceCommands.Rename)
        XCTAssertEqual(clear.title, "")
        XCTAssertNil(clear.workspace)

        let new = try XCTUnwrap(
            try Zen.parseAsRoot(["workspace", "new", "--title", "scratch"]) as? WorkspaceCommands.New)
        XCTAssertEqual(new.title, "scratch")
    }

    func test_workspaceMoveTakesADirection_andStepsUpBelowZero() throws {
        let up = try XCTUnwrap(
            try Zen.parseAsRoot(["workspace", "move", "alpha", "--dir", "up"]) as? WorkspaceCommands.Move)
        XCTAssertEqual(up.workspace, "alpha")
        XCTAssertEqual(up.step, -1)

        let down = try XCTUnwrap(
            try Zen.parseAsRoot(["workspace", "move", "--dir", "down", "--by", "2"]) as? WorkspaceCommands.Move)
        XCTAssertNil(down.workspace)
        XCTAssertEqual(down.step, 2)

        XCTAssertThrowsError(try Zen.parseAsRoot(["workspace", "move", "alpha"]))
        XCTAssertThrowsError(try Zen.parseAsRoot(["workspace", "move", "--dir", "up", "--by", "0"]))
    }

    func test_tabMoveTakesOneOfADirectionAndAWorkspace() throws {
        let left = try XCTUnwrap(
            try Zen.parseAsRoot(["tab", "move", "w1.t3", "--dir", "left", "--by", "2"]) as? TabCommands.Move)
        XCTAssertEqual(left.tab, "w1.t3")
        XCTAssertEqual(left.step, -2)
        XCTAssertFalse(left.focus)

        let across = try XCTUnwrap(
            try Zen.parseAsRoot(["tab", "move", "--workspace", "api", "--focus"]) as? TabCommands.Move)
        XCTAssertNil(across.step)
        XCTAssertEqual(across.workspace, "api")
        XCTAssertTrue(across.focus)

        XCTAssertThrowsError(try Zen.parseAsRoot(["tab", "move"]))
        XCTAssertThrowsError(try Zen.parseAsRoot(["tab", "move", "--dir", "left", "--workspace", "api"]))
        XCTAssertThrowsError(try Zen.parseAsRoot(["tab", "move", "--workspace", "api", "--by", "2"]))
        XCTAssertThrowsError(try Zen.parseAsRoot(["tab", "move", "--dir", "left", "--by", "0"]))
    }

    func test_theSocketBeforeANestedSubcommandIsUsed() throws {
        let select = try XCTUnwrap(
            try Zen.parseAsRoot(["--socket", "/a.sock", "tab", "select"]) as? TabCommands.Select)
        XCTAssertEqual(select.connection.socket, "/a.sock")
    }

    func test_aRefusalNamesWhatItWouldStopAndTheWayPast() {
        let refusal = ControlError(
            .refused, "Closing tab w1.t3 would stop npm run dev.",
            details: .init(
                panes: [.init(token: 31, drawer: nil, title: "npm run dev", cwd: "/app", busy: true, agent: nil)],
                floats: ["Scratch"], closesWindow: false))

        XCTAssertEqual(
            ControlClient.describe(refusal),
            """
            Closing tab w1.t3 would stop npm run dev. (refused)
              31  npm run dev  /app
              Scratch float
            Pass --force to go ahead.
            """)
        XCTAssertEqual(ControlClient.describe(ControlError(.notFound, "No tab.")), "No tab. (not_found)")
    }
}
