import Foundation
import ServerKit
import TerminalKit

// When each agent entered its menu group, so each group lists its oldest first.
struct MenuBarAgentAges {
    // A turn that ends while a window is open shows in that window, so only one that ends with none open reads Done.
    private var turnsSeen: [String: UInt64] = [:]
    private var entered: [String: (group: MenuBarContents.Group, since: Date)] = [:]
    // The server lists no terminal of an offline machine, so this keeps what it last said of each.
    private var hasParent: [String: Bool] = [:]

    mutating func lastWindowClosed(_ records: [String: TerminalStatusRecord]) {
        turnsSeen = records.mapValues(\.turn)
        entered = [:]
    }

    mutating func reports(
        _ records: [String: TerminalStatusRecord], live: [LiveTerminal] = [], now: Date, windowOpen: Bool
    ) -> [MenuBarContents.Report] {
        if windowOpen { turnsSeen = records.mapValues(\.turn) }
        for terminal in live { hasParent[terminal.address] = terminal.labels[ServerLabel.parent] != nil }
        hasParent = hasParent.filter { records[$0.key] != nil }
        let reports = records.compactMap { address, record -> MenuBarContents.Report? in
            guard let status = record.status,
                let group = MenuBarContents.Group(
                    record, turnSeen: turnsSeen[address], hasParent: hasParent[address] ?? true)
            else { return nil }
            let since = entered[address].flatMap { $0.group == group ? $0.since : nil } ?? now
            return MenuBarContents.Report(address: address, status: status, group: group, since: since)
        }
        entered = Dictionary(uniqueKeysWithValues: reports.map { ($0.address, ($0.group, $0.since)) })
        return reports
    }
}
