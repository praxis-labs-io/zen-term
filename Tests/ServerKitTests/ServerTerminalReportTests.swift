import AppKit
import ServerTestSupport
import Testing
import ZenTermTestSupport

@testable import ServerKit
@testable import TerminalKit

// What a server terminal reports to its pane in place of a child process: exit, foreground, password prompt.
@MainActor
@Suite(.leakChecked, .serialized, ServedSurfaceSuite.prerequisites, .testServer)
final class ServerTerminalReportTests: ServedSurfaceSuite {
    private static let prompt = """
        printf 'READY\\n'
        while read line; do
          case $line in
            secret) stty -echo ;;
            open) stty echo ;;
            exit*) exit ${line#exit } ;;
            die) kill -9 $$ ;;
          esac
        done
        """

    @Test func theProgramsExitCodeReachesSurfaceDidExit() async throws {
        let spy = ExitSpy()
        let (surface, grid) = try await served(Self.prompt, delegate: spy)
        let ready = await awaitLine(grid) { $0 == "READY" }
        #expect(ready != nil, "\(screen(grid))")

        type("exit 7", into: surface)

        await waitUntil("the program's exit to reach the surface", timeout: Self.serverTimeout) {
            !spy.exits.isEmpty
        }
        #expect(spy.exits == [7])
        #expect(surface.foreground == nil, "an ended terminal still reports a foreground")
    }

    @Test func aProgramASignalEnds_neverReportsExitZero() async throws {
        let spy = ExitSpy()
        let (surface, grid) = try await served(Self.prompt, delegate: spy, restartsWhenLost: false)
        let ready = await awaitLine(grid) { $0 == "READY" }
        #expect(ready != nil, "\(screen(grid))")

        type("die", into: surface)

        await waitUntil("the program's death to reach the surface", timeout: Self.serverTimeout) {
            !spy.exits.isEmpty
        }
        #expect(spy.exits == [nil])
    }

    @Test func theForegroundIsTheTerminalsProgram() async throws {
        let (surface, grid) = try await served(Self.prompt)
        let ready = await awaitLine(grid) { $0 == "READY" }
        #expect(ready != nil, "\(screen(grid))")
        let terminals = try await connection.terminals(labels: ["owner": tag])
        let terminal = try #require(terminals.first)
        let pid = try #require(terminal.pid)

        await waitUntil("the terminal to report the program as its foreground", timeout: Self.serverTimeout) {
            surface.foreground?.pid == pid_t(pid)
        }
    }

    @Test func echoOffTurnsSecureInputOn_andEchoOnTurnsItOff() async throws {
        let (surface, grid) = try await served(Self.prompt)
        let ready = await awaitLine(grid) { $0 == "READY" }
        #expect(ready != nil, "\(screen(grid))")
        await waitUntil("the terminal to report its foreground", timeout: Self.serverTimeout) {
            surface.foreground != nil
        }
        #expect(!surface.wantsSecureInput, "echo on read as a password prompt")

        type("secret", into: surface)
        await waitUntil("echo off to turn secure input on", timeout: Self.serverTimeout) {
            surface.wantsSecureInput
        }

        type("open", into: surface)
        await waitUntil("echo on to turn secure input off", timeout: Self.serverTimeout) {
            !surface.wantsSecureInput
        }
    }

    private func type(_ line: String, into surface: GhosttySurface) {
        surface.paste(line)
        surface.submit()
    }
}

private final class ExitSpy: TerminalSurfaceDelegate {
    var exits: [Int32?] = []

    func surfaceDidExit(_ s: TerminalSurface, code: Int32?) {
        exits.append(code)
    }
}
