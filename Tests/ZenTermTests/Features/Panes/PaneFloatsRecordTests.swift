import TerminalKit
import Testing
import ZenTermTestSupport

@testable import ZenTerm

@Suite(.leakChecked)
@MainActor
struct PaneFloatsRecordTests {
    @Test func aRunFloatStartsWithItsRecordsLabels_andTakesItsTerminalsLabelsOnReattach() throws {
        var started: [[String: String]] = []
        let labeled = PaneFloats(
            env: [:], backingScale: nil, makeSurface: { RecordingSurface() },
            startSurface: { _, _, _, labels in started.append(labels) })
        defer { labeled.shutdown() }
        var program = PaneProgram(command: "claude")
        program.record = PaneRecord(name: "review", parent: 7)

        _ = labeled.open(running: program, cwd: nil, size: nil)

        #expect(started == [[ServerLabel.name: "review", ServerLabel.parent: "7"]])
        let surface = try #require(labeled.surfaces.first)
        surface.delegate?.surface(
            surface, terminalLabelsDidLoad: [ServerLabel.name: "lead", ServerLabel.outlivesParent: "true"])
        #expect(labeled.handles.first?.record == PaneRecord(name: "lead", outlivesParent: true))
    }
}
