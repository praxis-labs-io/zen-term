import XCTest

@testable import TerminalKit

final class LocalForegroundTests: XCTestCase {
    private func processes(session: pid_t, parent: pid_t, leader: String) -> LocalForeground.Processes {
        LocalForeground.Processes(
            session: { _ in session }, parent: { _ in parent }, command: { $0 == session ? leader : nil })
    }

    func test_aGroupThatLeadsItsSessionIsTheShell() {
        XCTAssertTrue(LocalForeground.isShell(40, in: processes(session: 40, parent: 1, leader: "zsh")))
    }

    func test_theChildOfALoginThatLeadsTheSessionIsTheShell() {
        XCTAssertTrue(LocalForeground.isShell(41, in: processes(session: 40, parent: 40, leader: "login")))
    }

    func test_aJobOfAShellThatLeadsItsSessionIsNotTheShell() {
        XCTAssertFalse(LocalForeground.isShell(41, in: processes(session: 40, parent: 40, leader: "zsh")))
    }

    func test_aGrandchildOfTheLeaderIsNotTheShell() {
        XCTAssertFalse(LocalForeground.isShell(42, in: processes(session: 40, parent: 41, leader: "login")))
    }

    func test_aGroupWithNoSessionIsNotTheShell() {
        XCTAssertFalse(LocalForeground.isShell(42, in: processes(session: -1, parent: 41, leader: "login")))
    }

    func test_theSystemReadsAProcesssParentCommandArgumentsAndFolder() throws {
        XCTAssertEqual(LocalForeground.system.parent(getpid()), getppid())
        let read = LocalForeground.read(group: getpid(), passwordInput: false)
        XCTAssertFalse(read.name.isEmpty)
        XCTAssertTrue(ProcessInfo.processInfo.processName.hasPrefix(read.name), read.name)
        XCTAssertEqual(read.argv, CommandLine.arguments)
        XCTAssertEqual(
            read.cwd?.standardizedFileURL.path,
            URL(fileURLWithPath: FileManager.default.currentDirectoryPath).standardizedFileURL.path)
    }
}
