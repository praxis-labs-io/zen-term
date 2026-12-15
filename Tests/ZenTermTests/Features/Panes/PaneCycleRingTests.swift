import AppKit
import Testing
import ZenTermTestSupport

@testable import ZenTerm

@Suite(.leakChecked, .serialized, .scopedMotion)
@MainActor
final class PaneCycleRingTests {
    private let mounted = MountedTab()

    isolated deinit {
        mounted.shutdown()
    }

    private func threePanes() {
        mounted.tab.split(.vertical)
        mounted.settle()
        mounted.tab.split(.horizontal)
        mounted.settle()
    }

    private func focused() throws -> ObjectIdentifier {
        ObjectIdentifier(try #require(mounted.focused))
    }

    private func walk(_ delta: Int, _ count: Int) throws -> [ObjectIdentifier] {
        var stops = [try focused()]
        for _ in 0..<count {
            mounted.tab.cyclePane(delta)
            stops.append(try focused())
        }
        return stops
    }

    @Test func nextPaneVisitsEveryPaneAndWrapsToTheStart() throws {
        threePanes()
        #expect(mounted.paneHosts.count == 3, "precondition: two splits make three panes")

        let stops = try walk(1, 3)

        #expect(Set(stops.dropLast()).count == 3, "three panes, three distinct stops: \(stops)")
        #expect(stops.first == stops.last, "the third step has to wrap back to where it started")
    }

    @Test func prevPaneWalksTheSameRingBackwards() throws {
        threePanes()

        let forward = try walk(1, 3)
        let backward = try walk(-1, 3)

        #expect(backward == forward.reversed())
    }

    @Test func anOpenDrawerJoinsTheRing() throws {
        mounted.tab.split(.vertical)
        mounted.settle()
        let panesOnly = Set(try walk(1, 2).dropLast())
        mounted.tab.toggleDrawer(.bottom)
        mounted.settle()

        let withDrawer = Set(try walk(1, 3).dropLast())

        #expect(panesOnly.count == 2)
        #expect(withDrawer.count == 3, "the drawer has to be one of the stops")
        #expect(panesOnly.isSubset(of: withDrawer))
    }

    @Test func onePaneCyclesToItselfAndSaysNothing() throws {
        let before = try focused()

        mounted.tab.cyclePane(1)
        mounted.tab.cyclePane(-1)

        #expect(try focused() == before)
        #expect(mounted.toasts.isEmpty, "a single pane is not a problem to report")
    }

    @Test func theShippedChordsAreTheShiftedBrackets() {
        #expect(KeymapDefaults.map[Chord(command: true, shift: true, key: "[")] == .prevPane)
        #expect(KeymapDefaults.map[Chord(command: true, shift: true, key: "]")] == .nextPane)
        #expect(KeymapDefaults.map[Chord(command: true, key: "[")] == .prevTab, "⌘[ stays tabs")
        #expect(KeymapDefaults.map[Chord(command: true, key: "]")] == .nextTab)
    }

    @Test func neitherRepeatsOnAHeldKey() {
        #expect(!KeyInterceptor.ReservedChord.prevPane.shouldRepeat)
        #expect(!KeyInterceptor.ReservedChord.nextPane.shouldRepeat)
    }
}
