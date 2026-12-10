import XCTest

@testable import ServerKit

final class ServerIdentityTests: XCTestCase {
    private let worktree = URL(fileURLWithPath: "/Users/nobody/wt")

    private func flavor(bundle: String, id: String?, executable: String) -> String {
        SocketFlavor.name(
            bundleURL: URL(fileURLWithPath: bundle), bundleIdentifier: id,
            executable: URL(fileURLWithPath: executable))
    }

    func test_theReleaseAppReachesTheDefaultSession_andEveryDevBuildItsOwn() {
        let release = ServerIdentity.session(
            flavor: flavor(
                bundle: "/Applications/ZenTerm.app", id: "com.drucial.ZenTerm",
                executable: "/Applications/ZenTerm.app/Contents/MacOS/ZenTerm"))
        let devApp = ServerIdentity.session(
            flavor: flavor(
                bundle: "/Applications/ZenTerm Dev.app", id: "com.drucial.ZenTerm.dev",
                executable: "/Applications/ZenTerm Dev.app/Contents/MacOS/ZenTerm"))
        let build = ServerIdentity.session(
            flavor: flavor(
                bundle: "/Users/nobody/wt/.build/debug", id: nil, executable: "/Users/nobody/wt/.build/debug/ZenTerm"))
        let otherBuild = ServerIdentity.session(
            flavor: flavor(
                bundle: "/Users/nobody/wt2/.build/debug", id: nil, executable: "/Users/nobody/wt2/.build/debug/ZenTerm")
        )

        XCTAssertNil(release)
        XCTAssertEqual(devApp, "dev-app")
        XCTAssertNotNil(build)
        XCTAssertNotNil(otherBuild)
        XCTAssertNotEqual(build, otherBuild)
    }

    func test_anAppRunsItsBundledServer() {
        let app = URL(fileURLWithPath: "/Applications/ZenTerm Dev.app")
        XCTAssertEqual(
            ServerIdentity.executable(bundleURL: app, executable: app.appendingPathComponent("Contents/MacOS/ZenTerm"))
                .path,
            "/Applications/ZenTerm Dev.app/Contents/Library/LoginItems/ZenTerm Server.app/Contents/MacOS/zenterm-server"
        )
    }

    func test_aBareBuildRunsItsWorktreesServer_inEitherSwiftPMLayout() {
        for layout in [".build/arm64-apple-macosx/debug/ZenTerm", ".build/out/Products/Debug/ZenTerm"] {
            let binary = worktree.appendingPathComponent(layout)
            XCTAssertEqual(
                ServerIdentity.executable(bundleURL: binary.deletingLastPathComponent(), executable: binary).path,
                "/Users/nobody/wt/Server/zenterm-server", layout)
        }
    }

    func test_onlyABareBuildHasAWorktree_soNoAppEndsItsSessionOnQuit() {
        let app = URL(fileURLWithPath: "/Users/nobody/wt/.build/ZenTerm Dev.app")
        XCTAssertNil(
            ServerIdentity.worktree(bundleURL: app, executable: app.appendingPathComponent("Contents/MacOS/ZenTerm")))
        let binary = worktree.appendingPathComponent(".build/arm64-apple-macosx/debug/ZenTerm")
        XCTAssertEqual(
            ServerIdentity.worktree(bundleURL: binary.deletingLastPathComponent(), executable: binary)?.path,
            worktree.path)
    }

    func test_theInstalledAppsStateIsTheDefaultSessionsFolder_andXDGStateHomeMovesEverySession() {
        XCTAssertEqual(
            ServerIdentity.stateFolder(of: nil, environment: ["HOME": "/Users/nobody"]).path,
            "/Users/nobody/.local/state/zenterm-server/default")
        XCTAssertEqual(
            ServerIdentity.stateFolder(
                of: "dev-app", environment: ["HOME": "/Users/nobody", "XDG_STATE_HOME": "/tmp/state"]
            ).path,
            "/tmp/state/zenterm-server/dev-app")
    }
}
