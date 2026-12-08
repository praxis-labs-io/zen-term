import Foundation
import TerminalKit
import Testing
import ZenTermTestSupport

@testable import ZenTerm

@Suite(.leakChecked)
struct MenuBarAgentAgesTests {
    @Test func eachReportedStateLandsInTheSidebarsGroup() {
        var ages = MenuBarAgentAges()
        let reports = ages.reports(
            [
                "t1": record(.blocked(.question)), "t2": record(.failed), "t3": record(.working), "t4": record(.done),
                "t5": record(.idle), "t6": TerminalStatusRecord(status: nil, turn: 3),
            ], now: Date(), windowOpen: false)

        #expect(
            Dictionary(uniqueKeysWithValues: reports.map { ($0.address, $0.group) }) == [
                "t1": .waiting, "t2": .waiting, "t3": .working, "t4": .done,
            ])
    }

    @Test func anIdleAgentIsDoneOnlyOnceATurnEndsAfterTheLastWindowClosed() {
        var ages = MenuBarAgentAges()
        ages.lastWindowClosed(["t1": record(.working, turn: 4)])

        #expect(ages.reports(["t1": record(.idle, turn: 4)], now: Date(), windowOpen: false).isEmpty)
        #expect(ages.reports(["t1": record(.idle, turn: 5)], now: Date(), windowOpen: false).map(\.group) == [.done])
    }

    @Test func aTurnThatEndsWithAWindowOpenIsNotDone_andOneThatEndsAfterItClosesIs() {
        var ages = MenuBarAgentAges()

        #expect(ages.reports(["t1": record(.idle, turn: 3)], now: Date(), windowOpen: true).isEmpty)
        ages.lastWindowClosed(["t1": record(.idle, turn: 3)])
        #expect(ages.reports(["t1": record(.idle, turn: 4)], now: Date(), windowOpen: false).map(\.group) == [.done])
    }

    @Test func anAgentKeepsItsAgeWithinAGroupAndRestartsItOnAMove() {
        var ages = MenuBarAgentAges()
        let start = Date(timeIntervalSince1970: 10)
        _ = ages.reports(["t1": record(.working)], now: start, windowOpen: false)

        let stayed = ages.reports(["t1": record(.working)], now: start.addingTimeInterval(5), windowOpen: false)
        let moved = ages.reports(["t1": record(.blocked(nil))], now: start.addingTimeInterval(9), windowOpen: false)

        #expect(stayed.map(\.since) == [start])
        #expect(moved.map(\.since) == [start.addingTimeInterval(9)])
    }

    private func record(_ state: TerminalProgramStatus.State, turn: UInt64 = 0) -> TerminalStatusRecord {
        TerminalStatusRecord(status: TerminalProgramStatus(state: state), turn: turn)
    }
}
