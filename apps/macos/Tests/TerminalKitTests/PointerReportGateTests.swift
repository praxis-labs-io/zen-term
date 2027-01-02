import Testing
import ZenTermTestSupport

@testable import TerminalKit

@Suite(.leakChecked)
struct PointerReportGateTests {
    private static let left = 0
    private static let right = 1

    private func gateHoldingThePointer() -> PointerReportGate {
        var gate = PointerReportGate()
        _ = gate.move(overPane: true, buttonsDown: 0)
        return gate
    }

    @Test func anUncoveredPaneReportsThePointer() {
        var gate = PointerReportGate()

        #expect(gate.move(overPane: true, buttonsDown: 0) == .report)
    }

    // The cover arrives under a still pointer, so the next move is the only chance to retire the position.
    @Test func theFirstMoveUnderACoverRetiresThePointerAndLaterMovesReportNothing() {
        var gate = gateHoldingThePointer()

        #expect(gate.move(overPane: false, buttonsDown: 0) == .retire)
        #expect(gate.move(overPane: false, buttonsDown: 0) == nil)
    }

    @Test func aPaneNeverReportedRetiresNothingUnderACover() {
        var gate = PointerReportGate()

        #expect(gate.move(overPane: false, buttonsDown: 0) == nil)
    }

    @Test func reportingResumesWhenTheCoverGoes() {
        var gate = gateHoldingThePointer()
        _ = gate.move(overPane: false, buttonsDown: 0)

        #expect(gate.move(overPane: true, buttonsDown: 0) == .report)
    }

    // A drag routes to the view its press landed on, so it outruns the gate wherever the pointer goes.
    @Test func aDragThisPaneOwnsKeepsReportingOverACover() {
        var gate = gateHoldingThePointer()
        #expect(gate.press(Self.left, overPane: true, buttonsDown: 1) == nil)

        #expect(gate.move(overPane: false, buttonsDown: 1) == .report)
    }

    // Tracking still delivers enter and exit mid-drag, so a drag in the cover must not ride the exemption.
    @Test func aDragAnotherViewOwnsDoesNotReportOverACover() {
        var gate = gateHoldingThePointer()

        #expect(gate.move(overPane: false, buttonsDown: 1) == .retire)
    }

    @Test func aReleaseThisPaneNeverSawCannotStrandTheGateOpen() {
        var gate = gateHoldingThePointer()
        _ = gate.press(Self.left, overPane: true, buttonsDown: 1)

        #expect(gate.move(overPane: false, buttonsDown: 0) == .retire)
    }

    @Test func exitRetiresThePointerOnlyWhenNoButtonIsDown() {
        var gate = gateHoldingThePointer()

        #expect(gate.exit(buttonsDown: 1) == nil)
        #expect(gate.exit(buttonsDown: 0) == .retire)
    }

    // Reactivation synthesizes no `mouseEntered`, so the parked pointer is re-reported by hand.
    @Test func theParkedPointerIsReportedOnlyWhenNothingCoversIt() {
        var gate = PointerReportGate()

        #expect(gate.parked(overPane: true, buttonsDown: 0) == .report)
        #expect(gate.holdsReportedPointer)
    }

    @Test func theParkedPointerIsNotReportedUnderACover() {
        var gate = PointerReportGate()

        #expect(gate.parked(overPane: false, buttonsDown: 0) == nil)
    }

    // A drag that outlived app deactivation leaves a held position, and reactivation under a cover must retire it.
    @Test func theParkedPointerRetiresAHeldPositionUnderACover() {
        var gate = gateHoldingThePointer()

        #expect(gate.parked(overPane: false, buttonsDown: 0) == .retire)
    }

    // A drag whose release this pane never saw still holds a position, and a cover means it is no longer true.
    @Test func theParkedPointerRetiresAPositionHeldFromADragThatEnded() {
        var gate = gateHoldingThePointer()
        _ = gate.press(Self.left, overPane: true, buttonsDown: 1)

        #expect(gate.parked(overPane: false, buttonsDown: 0) == .retire)
    }

    // No drag exemption, and no retire either: a live drag neither reports from outside nor gives up its position.
    @Test func theParkedPointerLeavesALiveDragAlone() {
        var gate = gateHoldingThePointer()
        _ = gate.press(Self.left, overPane: true, buttonsDown: 1)

        #expect(gate.parked(overPane: false, buttonsDown: 1) == nil)
        #expect(gate.holdsReportedPointer)
    }

    // The window check is per window, so a held button must not let every pane in it report.
    @Test func theParkedPointerIsNotReportedUnderACoverWhileAButtonIsHeld() {
        var gate = PointerReportGate()

        #expect(gate.parked(overPane: false, buttonsDown: 1) == nil)
    }

    // A cover leaving under a still pointer fires no event, so the press is the only chance to recover.
    @Test func aPressRecoversThePointerAfterACoverLeaves() {
        var gate = gateHoldingThePointer()
        _ = gate.move(overPane: false, buttonsDown: 0)

        #expect(gate.press(Self.left, overPane: true, buttonsDown: 1) == .report)
    }

    // The press must decide on geometry, not on the drag ownership it is about to take itself.
    @Test func aPressOnACoveredPaneRecoversNothing() {
        var gate = gateHoldingThePointer()
        _ = gate.move(overPane: false, buttonsDown: 0)

        #expect(gate.press(Self.left, overPane: false, buttonsDown: 1) == nil)
        #expect(!gate.holdsReportedPointer)
    }

    // Presses and releases are per button, so the right release must not end the left drag.
    @Test func aReleaseOfOneButtonKeepsTheDragAnotherButtonHolds() {
        var gate = gateHoldingThePointer()
        _ = gate.press(Self.left, overPane: true, buttonsDown: 1)
        _ = gate.press(Self.right, overPane: true, buttonsDown: 3)
        gate.release(Self.right)

        #expect(gate.move(overPane: false, buttonsDown: 1) == .report)
    }

    @Test func aDragEndingAfterTheAppResignedRetiresThePointer() {
        var gate = gateHoldingThePointer()

        #expect(gate.settleSkippedExit(buttonsDown: 1, appIsActive: false) == nil)
        #expect(gate.settleSkippedExit(buttonsDown: 0, appIsActive: true) == nil)
        #expect(gate.settleSkippedExit(buttonsDown: 0, appIsActive: false) == .retire)
    }
}
