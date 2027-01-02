import Foundation
import TerminalKit
import Testing
import ZenTermTestSupport

@testable import ZenTerm

// Which program a pane names from the foreground its terminal reports, on whichever machine it runs.
@Suite(.leakChecked)
@MainActor
struct RunningProgramTests {
    @Test func aJobInTheForegroundReadsAsItsProgram() {
        let surface = RecordingSurface()
        surface.foreground = .job("sleep", "30")

        #expect(surface.programInFront == "sleep")
    }

    @Test func theTerminalsOwnShellReadsAsNoProgram() {
        let surface = RecordingSurface()
        surface.foreground = .shell

        #expect(surface.programInFront == nil)
    }

    @Test func aProgramWhoseArgumentsAreHidden_readsAsItsName() {
        let surface = RecordingSurface()
        surface.foreground = ForegroundProgram(pid: 99_999, name: "sudo")

        #expect(surface.programInFront == "sudo")
    }

    @Test func noForegroundReadsAsNoProgram() {
        #expect(RecordingSurface().programInFront == nil)
    }
}
