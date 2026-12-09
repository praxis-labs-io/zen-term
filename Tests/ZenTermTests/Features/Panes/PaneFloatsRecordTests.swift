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
        let missing = surface.delegate?.surface(
            surface, reattachedWithLabels: [ServerLabel.name: "lead", ServerLabel.outlivesParent: "true"])
        #expect(missing == [:])
        #expect(labeled.handles.first?.record == PaneRecord(name: "lead", outlivesParent: true))
    }

    @Test func anOlderAppsRecord_staysInTheLayoutWhileItsMachineIsOffline_andLabelsItsTerminalWhenItConnects() throws {
        let floats = PaneFloats(
            env: [:], backingScale: nil, makeSurface: { RecordingSurface() }, startSurface: { _, _, _, _ in })
        defer { floats.shutdown() }
        let token = floats.open(running: nil, cwd: nil, size: nil)
        let legacy = try #require(
            LayoutDocument.Record(PaneRecord(name: "review", parent: 7, outlivesParent: true, labelsPending: true)))
        floats.updateRecord(token: token) { legacy.apply(to: &$0) }

        let saved = try #require(floats.handles.first.flatMap { LayoutDocument.Record($0.record) })
        #expect(saved == legacy, "a save before the machine connected dropped the record")

        let surface = try #require(floats.surfaces.first)
        let unlabeled = [ServerLabel.pane: "\(token)"]
        let missing = surface.delegate?.surface(surface, reattachedWithLabels: unlabeled)
        #expect(missing == legacy.labels)
        #expect(floats.handles.first.flatMap { LayoutDocument.Record($0.record) } != nil)
        let again = surface.delegate?.surface(
            surface, reattachedWithLabels: unlabeled.merging(legacy.labels) { $1 })
        #expect(again == [:], "a second run wrote the labels again")
        #expect(floats.handles.first.flatMap { LayoutDocument.Record($0.record) } == nil)
        #expect(floats.handles.first?.record == PaneRecord(name: "review", parent: 7, outlivesParent: true))
    }

    @Test func anOlderAppsRecord_neverWritesOverLabelsAnotherMacSet() throws {
        var record = PaneRecord(name: "review", parent: 7, labelsPending: true)

        let missing = record.load([ServerLabel.name: "lead"])

        #expect(missing == [:])
        #expect(record == PaneRecord(name: "lead"))
        var current = PaneRecord(name: "review", parent: 7)
        #expect(current.load([ServerLabel.pane: "3"]) == [:], "a record this app wrote relabeled its terminal")
    }
}
