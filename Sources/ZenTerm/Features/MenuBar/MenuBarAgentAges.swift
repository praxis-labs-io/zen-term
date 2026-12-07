import Foundation
import TerminalKit

// When each agent entered its menu group, so each group lists its oldest first.
struct MenuBarAgentAges {
    // A turn that ends while a window is open shows in that window, so only one that ends with none open reads Done.
    private var turnsSeen: [String: UInt64] = [:]
    private var entered: [String: (group: MenuBarContents.Group, since: Date)] = [:]

    mutating func lastWindowClosed(_ records: [String: TerminalStatusRecord]) {
        turnsSeen = records.mapValues(\.turn)
        entered = [:]
    }

    mutating func reports(_ records: [String: TerminalStatusRecord], now: Date, windowOpen: Bool)
        -> [MenuBarContents.Report]
    {
        if windowOpen { turnsSeen = records.mapValues(\.turn) }
        let reports = records.compactMap { address, record -> MenuBarContents.Report? in
            guard let status = record.status,
                let group = MenuBarContents.Group(record, turnSeen: turnsSeen[address])
            else { return nil }
            let since = entered[address].flatMap { $0.group == group ? $0.since : nil } ?? now
            return MenuBarContents.Report(address: address, status: status, group: group, since: since)
        }
        entered = Dictionary(uniqueKeysWithValues: reports.map { ($0.address, ($0.group, $0.since)) })
        return reports
    }
}
