import XCTest

@testable import ServerKit

final class ServerStatusReportTests: XCTestCase {
    private func status(_ holders: String = "[]") throws -> ServerStatus {
        let json = #"{"version":"1.2.3","pid":41,"uptime_ms":65000,"live":2,"holders":\#(holders),"finished":0}"#
        return try JSONDecoder().decode(ServerStatus.self, from: Data(json.utf8))
    }

    func test_aCoreRunningTheBundledServer_saysSo() throws {
        XCTAssertEqual(
            try status().report(comparison: .success(nil), executable: "/a/zenterm-server"),
            """
            - Server: running, version 1.2.3, core pid 41, up 65 s
            - Core executable: /a/zenterm-server (the bundled server)
            - Live terminals: 2
            - Holders: 0
            """)
    }

    func test_aSkewedCoreNamesTheBundledServer_andADrainingHolderShows() throws {
        let holders =
            #"[{"pid":7,"instance":"a","current":true,"terminals":1},{"pid":9,"instance":"b","current":false,"terminals":1}]"#
        let report = try status(holders).report(
            comparison: .success(.executable(running: nil, bundled: "/b/zenterm-server")), executable: nil)

        XCTAssertEqual(
            report,
            """
            - Server: running, version 1.2.3, core pid 41, up 65 s
            - Core executable: gone or unreadable (not the bundled server at /b/zenterm-server)
            - Live terminals: 2
            - Holders: 2
              - pid 7: current, 1 live terminals
              - pid 9: draining, 1 live terminals
            """)
    }

    func test_aCoreOfAnotherVersion_namesTheBundledVersion() throws {
        let report = try status().report(
            comparison: .success(.version(running: "1.2.3", bundled: "1.3.0")), executable: "/a/zenterm-server")

        XCTAssertTrue(
            report.contains("/a/zenterm-server (not the bundled server, which is version 1.3.0)"), report)
    }

    func test_aCoreThatCouldNotBeCompared_keepsItsStatusLines() throws {
        let failure = ServerError.commandFailed(command: "--version", detail: "it printed no version")
        let report = try status().report(comparison: .failure(failure), executable: "/a/zenterm-server")

        XCTAssertTrue(report.hasPrefix("- Server: running, version 1.2.3, core pid 41, up 65 s\n"), report)
        XCTAssertTrue(report.contains("(not compared with the bundled server: zen-server's --version failed:"), report)
    }

    func test_aServerThatCannotBeAsked_saysWhy() {
        let report = ServerEndpoint(executable: URL(fileURLWithPath: "/usr/bin/false")).statusReport()

        XCTAssertTrue(report.hasPrefix("- Server: not reachable: zen-server's server status --json failed:"), report)
    }
}
