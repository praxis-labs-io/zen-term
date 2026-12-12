import LayoutKit
import ServerKit
import TerminalKit
import Testing
import ZenTermTestSupport

@testable import ZenTerm

@Suite(.leakChecked)
@MainActor
struct PaneFloatsRecordTests {
    @Test func aFloatTakesItsTerminalsLabelsOnReattach() throws {
        let labeled = PaneFloats(
            env: [:], backingScale: nil, makeSurface: { RecordingSurface() }, startSurface: { _, _, _, _ in })
        defer { labeled.shutdown(by: .agent) }

        _ = labeled.open(running: PaneProgram(command: "claude"), cwd: nil, size: nil)

        let surface = try #require(labeled.surfaces.first)
        var loads = 0
        labeled.onRecordLoaded = { _, _ in loads += 1 }
        let missing = surface.delegate?.surface(
            surface, reattachedWithLabels: [ServerLabel.name: "lead", ServerLabel.outlivesParent: "true"])
        #expect(missing == [:])
        #expect(labeled.handles.first?.record == PaneRecord(name: "lead", outlivesParent: true))
        #expect(loads == 1, "the Agents list never heard the loaded record")
    }

    @Test func anOlderAppsRecord_staysInTheLayoutWhileItsMachineIsOffline_andLabelsItsTerminalWhenItConnects() throws {
        let floats = PaneFloats(
            env: [:], backingScale: nil, makeSurface: { RecordingSurface() }, startSurface: { _, _, _, _ in })
        defer { floats.shutdown(by: .agent) }
        let token = floats.open(running: nil, cwd: nil, size: nil)
        let legacy = try #require(
            LayoutDocument.Record(PaneRecord(name: "review", parent: 7, outlivesParent: true, labelsPending: true)))
        floats.updateRecord(token: token) { legacy.apply(to: &$0) }
        let labels = [ServerLabel.name: "review", ServerLabel.parent: "7", ServerLabel.outlivesParent: "true"]

        let saved = try #require(floats.handles.first.flatMap { LayoutDocument.Record($0.record) })
        #expect(saved == legacy, "a save before the machine connected dropped the record")

        let surface = try #require(floats.surfaces.first)
        var layoutChanges: [Bool] = []
        floats.onRecordLoaded = { _, changed in layoutChanges.append(changed) }
        let unlabeled = [ServerLabel.pane: "\(token)"]
        let missing = surface.delegate?.surface(surface, reattachedWithLabels: unlabeled)
        #expect(missing == labels)
        #expect(floats.handles.first.flatMap { LayoutDocument.Record($0.record) } != nil)
        let again = surface.delegate?.surface(
            surface, reattachedWithLabels: unlabeled.merging(labels) { $1 })
        #expect(again == [:], "a second run wrote the labels again")
        #expect(floats.handles.first.flatMap { LayoutDocument.Record($0.record) } == nil)
        #expect(floats.handles.first?.record == PaneRecord(name: "review", parent: 7, outlivesParent: true))
        _ = surface.delegate?.surface(surface, reattachedWithLabels: unlabeled.merging(labels) { $1 })
        #expect(layoutChanges == [false, true, false], "the layout recorder heard a load that changed nothing saved")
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
