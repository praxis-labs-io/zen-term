import Foundation
import Testing
import ZenTermTestSupport

@testable import ZenTerm

// Which program a pane names from the foreground group its terminal reports, however that terminal runs.
@MainActor
struct RunningProgramTests {
    @Test func aJobInTheForegroundReadsAsItsProgram() throws {
        let job = Process()
        job.executableURL = URL(fileURLWithPath: "/bin/sleep")
        job.arguments = ["30"]
        try job.run()
        defer { job.terminate() }
        let surface = RecordingSurface()
        surface.foregroundProcessGroupID = job.processIdentifier

        #expect(PaneCanvasController.runningProgram(in: surface) == "sleep")
    }

    @Test func aShellLeadingItsSessionReadsAsNoProgram() {
        let surface = RecordingSurface()
        surface.foregroundProcessGroupID = getsid(0)

        #expect(PaneCanvasController.runningProgram(in: surface) == nil)
    }

    @Test func noForegroundReadsAsNoProgram() {
        #expect(PaneCanvasController.runningProgram(in: RecordingSurface()) == nil)
    }
}
