import ControlProtocol
import XCTest

@testable import zen

final class ListTreeTests: XCTestCase {
    func test_aWorkspaceOnAnotherMachine_namesTheMachineAfterItsFolder() {
        let list = ListResult(windows: [
            .init(
                id: "w1", key: true,
                workspaces: [
                    .init(
                        title: "site", folder: "/home/deploy/site", machine: "air", configured: false, worktree: nil,
                        active: true, tabs: [])
                ])
        ])

        XCTAssertEqual(ListTree.text(list), "w1  key\n  site  /home/deploy/site  on air  active")
    }

    func test_anUntitledTabSkipsItsTitle_likeAnUntitledPane() {
        let list = ListResult(windows: [
            .init(
                id: "w1", key: false,
                workspaces: [
                    .init(
                        title: "app", folder: "/src/app", configured: false, worktree: nil, active: true,
                        tabs: [
                            .init(
                                id: "w1.t4", title: "", active: true,
                                panes: [
                                    .init(token: 9, drawer: nil, title: "", cwd: "/src/app", busy: false, agent: nil)
                                ])
                        ])
                ])
        ])

        XCTAssertEqual(
            ListTree.text(list),
            """
            w1
              app  /src/app  active
                w1.t4  active
                  9  /src/app
            """)
    }

    func test_aPageOfAFile_namesTheFileAfterItsURL() {
        let list = ListResult(windows: [
            .init(
                id: "w1", key: true,
                workspaces: [
                    .init(
                        title: "app", folder: "/src/app", configured: false, worktree: nil, active: true,
                        tabs: [
                            .init(
                                id: "w1.t4", title: "", active: true,
                                panes: [
                                    .init(
                                        token: 9, drawer: nil, title: "Spec", cwd: nil, busy: false, agent: nil,
                                        kind: "page", url: "http://127.0.0.1:4555/tok/spec.md",
                                        file: "/src/app/spec.md")
                                ])
                        ])
                ])
        ])

        XCTAssertEqual(
            ListTree.text(list).split(separator: "\n").last,
            "      9  page  Spec  http://127.0.0.1:4555/tok/spec.md  /src/app/spec.md")
    }

    func test_aFloatPaneIsMarkedAsOne() {
        let list = ListResult(windows: [
            .init(
                id: "w1", key: true,
                workspaces: [
                    .init(
                        title: "app", folder: "/src/app", configured: false, worktree: nil, active: true,
                        tabs: [
                            .init(
                                id: "w1.t4", title: "", active: true,
                                panes: [
                                    .init(token: 9, drawer: nil, title: "", cwd: nil, busy: false, agent: nil),
                                    .init(
                                        token: 12, drawer: nil, float: true, title: "npm test", cwd: nil, busy: true,
                                        agent: nil),
                                ])
                        ])
                ])
        ])

        XCTAssertEqual(
            ListTree.text(list),
            """
            w1  key
              app  /src/app  active
                w1.t4  active
                  9
                  12  float  npm test  busy
            """)
    }

    func test_aNamedPaneShowsItsName_andTheCallersPaneIsMarkedYou() {
        let list = ListResult(windows: [
            .init(
                id: "w1", key: true,
                workspaces: [
                    .init(
                        title: "app", folder: "/src/app", configured: false, worktree: nil, active: true,
                        tabs: [
                            .init(
                                id: "w1.t4", title: "", active: true,
                                panes: [
                                    .init(token: 9, drawer: nil, title: "", cwd: nil, busy: false, agent: nil),
                                    .init(
                                        token: 12, drawer: nil, float: true, title: "swift test", cwd: nil,
                                        busy: true, agent: nil, name: "tests"),
                                ])
                        ])
                ])
        ])

        XCTAssertEqual(
            ListTree.text(list, caller: "9"),
            """
            w1  key
              app  /src/app  active
                w1.t4  active
                  9  you
                  12  float  named tests  swift test  busy
            """)
    }

    func test_noPaneIsMarkedYou_withoutACaller() {
        let list = ListResult(windows: [
            .init(
                id: "w1", key: false,
                workspaces: [
                    .init(
                        title: "app", folder: "/src/app", configured: false, worktree: nil, active: true,
                        tabs: [
                            .init(
                                id: "w1.t4", title: "", active: true,
                                panes: [
                                    .init(
                                        token: 9, drawer: nil, title: "", cwd: nil, busy: false, agent: nil,
                                        name: "lead")
                                ])
                        ])
                ])
        ])

        XCTAssertEqual(
            ListTree.text(list, caller: nil),
            """
            w1
              app  /src/app  active
                w1.t4  active
                  9  named lead
            """)
    }

    func test_withNoApp_theWorkspacesStartTheTree_andAddressComesBeforeToken() {
        let list = ListResult(windows: [
            .init(
                id: nil, key: nil,
                workspaces: [
                    .init(
                        title: "app", folder: "/src/app", configured: false, worktree: nil, active: nil,
                        tabs: [
                            .init(
                                id: "6F1C", title: "zsh", active: nil,
                                panes: [
                                    .init(
                                        token: 9, address: "t4", drawer: nil, title: "", cwd: nil, busy: false,
                                        agent: nil)
                                ])
                        ])
                ])
        ])

        XCTAssertEqual(
            ListTree.text(list, caller: "t4"),
            """
            app  /src/app
              6F1C  zsh
                t4  you
            """)
    }

    func test_aDrawnPanePrintsItsSize_andADrawerSaysItIsMeasuredInTheWindow() {
        let list = ListResult(windows: [
            .init(
                id: "w1", key: true,
                workspaces: [
                    .init(
                        title: "app", folder: "/src/app", configured: false, worktree: nil, active: true,
                        tabs: [
                            .init(
                                id: "w1.t4", title: "", active: true,
                                panes: [
                                    .init(
                                        token: 9, drawer: nil, title: "zsh", cwd: nil, busy: false, agent: nil,
                                        bounds: .init(x: 1522, y: 0, width: 549.6, height: 1180)),
                                    .init(
                                        token: 10, drawer: .right, title: "", cwd: nil, busy: false, agent: nil,
                                        bounds: .init(x: 1600, y: 16, width: 400, height: 1180), boundsIn: .window),
                                ], size: .init(width: 2072, height: 1180))
                        ])
                ])
        ])

        XCTAssertEqual(
            ListTree.text(list),
            """
            w1  key
              app  /src/app  active
                w1.t4  active
                  9  zsh  550×1180
                  10  right drawer  400×1180  in window
            """)
    }

    func test_aLineBreakInAFieldNeverStartsALine() {
        let page = ListResult.Pane(
            token: 9, drawer: nil, title: "Spec", cwd: nil, busy: false, agent: nil, kind: "page",
            file: "/src/a\nb.md")

        XCTAssertEqual(ListTree.text(page), "9  page  Spec  /src/a b.md")
    }
}
