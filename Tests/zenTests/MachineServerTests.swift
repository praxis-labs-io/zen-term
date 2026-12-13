import ControlProtocol
import ServerKit
import XCTest

@testable import zen

final class MachineServerTests: XCTestCase {
    private var root: URL!

    override func setUpWithError() throws {
        try super.setUpWithError()
        root = FileManager.default.temporaryDirectory.appendingPathComponent("zt-machine-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: root)
        try super.tearDownWithError()
    }

    private func makeApp(named name: String, id: String) throws -> URL {
        let contents = root.appendingPathComponent("\(name).app/Contents")
        let macOS = contents.appendingPathComponent("MacOS")
        try FileManager.default.createDirectory(at: macOS, withIntermediateDirectories: true)
        try (["CFBundleIdentifier": id] as NSDictionary).write(to: contents.appendingPathComponent("Info.plist"))
        let zen = macOS.appendingPathComponent("zen")
        FileManager.default.createFile(atPath: zen.path, contents: Data())
        return zen
    }

    func test_insideAPane_itReachesThePanesSession_asThePanesTerminal() throws {
        let zen = try makeApp(named: "ZenTerm", id: "com.drucial.ZenTerm")

        let server = MachineServer.resolve(environment: ["HC_SESSION": "z1191", "HC_TERMINAL_ID": "t7"], zen: zen)

        XCTAssertEqual(server.endpoint.session, "z1191")
        XCTAssertEqual(server.caller, "t7")
    }

    func test_outsideAPane_theInstalledAppsZenReachesTheDefaultSession_throughItsBundledServer() throws {
        let zen = try makeApp(named: "ZenTerm", id: "com.drucial.ZenTerm")

        let server = MachineServer.resolve(environment: [:], zen: zen)

        XCTAssertNil(server.endpoint.session)
        XCTAssertNil(server.caller)
        XCTAssertEqual(
            server.endpoint.executable.resolvingSymlinksInPath().path,
            root.appendingPathComponent(
                "ZenTerm.app/Contents/Library/LoginItems/ZenTerm Server.app/Contents/MacOS/zenterm-server"
            ).resolvingSymlinksInPath().path)
    }

    func test_outsideAPane_theDevAppsZenReachesTheDevAppsSession() throws {
        let zen = try makeApp(named: "ZenTerm Dev", id: "com.drucial.ZenTerm.dev")

        XCTAssertEqual(MachineServer.resolve(environment: [:], zen: zen).endpoint.session, "dev-app")
    }

    func test_outsideAPane_aBuildsZenReachesTheSessionItsZenTermReaches() throws {
        let products = root.appendingPathComponent("wt/.build/arm64-apple-macosx/debug")
        let zen = products.appendingPathComponent("zen")
        let app = products.appendingPathComponent("ZenTerm")

        let server = MachineServer.resolve(environment: ["HC_SESSION": ""], zen: zen)

        let flavor = SocketFlavor.name(bundleURL: products, bundleIdentifier: nil, executable: app)
        XCTAssertEqual(server.endpoint.session, ServerIdentity.session(flavor: flavor))
        XCTAssertEqual(
            server.endpoint.executable.path,
            ServerIdentity.executable(bundleURL: products, executable: app).path)
    }

    func test_onLinux_zenReachesTheServerInstalledBesideIt_inThePanesSessionOrTheDefault() throws {
        let bin = root.appendingPathComponent(".local/bin")
        try FileManager.default.createDirectory(at: bin, withIntermediateDirectories: true)
        let zen = bin.appendingPathComponent("zen")

        let outside = MachineServer.installed(beside: zen, environment: ["HC_SESSION": ""])
        XCTAssertNil(outside.endpoint.session)
        XCTAssertNil(outside.caller)
        XCTAssertEqual(
            outside.endpoint.executable.resolvingSymlinksInPath().path,
            bin.appendingPathComponent("zenterm-server").resolvingSymlinksInPath().path)

        let inside = MachineServer.installed(
            beside: zen, environment: ["HC_SESSION": "dev-app", "HC_TERMINAL_ID": "t3"])
        XCTAssertEqual(inside.endpoint.session, "dev-app")
        XCTAssertEqual(inside.caller, "t3")
    }

    func test_theAppsDefaultSession_overridesTheShellsOwn_soTheJoinReachesTheAppsServer() {
        let served = MachineServer.serving(ViewResult.Server(executable: "/Apps/ZenTerm.app/server", session: nil))

        XCTAssertNil(served.endpoint.session)
        XCTAssertEqual(served.endpoint.environment[MachineServer.sessionKey], "", "an empty session is the default")
        XCTAssertNil(served.caller)

        let dev = MachineServer.serving(ViewResult.Server(executable: "/Apps/Dev.app/server", session: "dev-app"))
        XCTAssertEqual(dev.endpoint.session, "dev-app")
        XCTAssertEqual(dev.endpoint.environment[MachineServer.sessionKey], "dev-app")
    }
}
