import ControlProtocol
import XCTest

@testable import zen

final class ListTreeTests: XCTestCase {
    func test_aHostWorkspaceShowsItsAddressAndState_inPlaceOfAFolder() {
        let list = ListResult(windows: [
            .init(
                id: "w1", key: true,
                workspaces: [
                    .init(title: "app", folder: "/src/app", configured: true, worktree: nil, active: false, tabs: []),
                    .init(
                        title: "devbox", folder: nil, host: .init(alias: "devbox", state: .connecting),
                        configured: false, worktree: nil, active: true,
                        tabs: [
                            .init(
                                id: "w1.t4", title: "zsh", active: true,
                                panes: [.init(token: 9, drawer: nil, title: "", cwd: nil, busy: false, agent: nil)])
                        ]),
                ])
        ])

        XCTAssertEqual(
            ListTree.text(list),
            """
            w1  key
              app  /src/app  configured
              devbox  ssh:devbox connecting  active
                w1.t4  zsh  active
                  9
            """)
    }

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
            ListTree.text(list, caller: 9),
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
}
