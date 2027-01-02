import Foundation
import ServerKit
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

    @Test func anAgentThatLeftACommandRunningIsDoneFromThen_unlessAnotherAgentStartedIt() {
        var ages = MenuBarAgentAges()
        let start = Date(timeIntervalSince1970: 10)
        let live = [
            LiveTerminal(address: "air/t1", cwd: "/tmp", labels: [:]),
            LiveTerminal(address: "air/t2", cwd: "/tmp", labels: [ServerLabel.parent: "t1"]),
        ]
        let left = TerminalStatusRecord(
            status: TerminalProgramStatus(state: .working, app: "claude-code", message: "1 shell still running"),
            turn: 0)
        let records = ["air/t1": left, "air/t2": left]
        _ = ages.reports(
            ["air/t1": record(.working), "air/t2": record(.working)], live: live, now: start, windowOpen: false)

        let answered = ages.reports(records, live: live, now: start.addingTimeInterval(5), windowOpen: false)
        let offline = ages.reports(records, now: start.addingTimeInterval(9), windowOpen: false)
        var unlisted = MenuBarAgentAges()
        let neverListed = unlisted.reports(records, now: start, windowOpen: false).map(\.group)

        for reports in [answered, offline] {
            let byAddress = Dictionary(uniqueKeysWithValues: reports.map { ($0.address, $0) })
            #expect(byAddress["air/t1"]?.group == .done)
            #expect(byAddress["air/t1"]?.since == start.addingTimeInterval(5))
            #expect(byAddress["air/t2"]?.group == .working)
            #expect(byAddress["air/t2"]?.since == start)
        }
        #expect(neverListed == [.working, .working], "what started it is not known")
    }

    private func record(_ state: TerminalProgramStatus.State, turn: UInt64 = 0) -> TerminalStatusRecord {
        TerminalStatusRecord(status: TerminalProgramStatus(state: state), turn: turn)
    }
}
