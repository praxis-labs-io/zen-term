import Foundation
import TerminalKit

// Banners an agent that starts waiting while no window is open, and lands a click on its pane once a window shows it.
@MainActor
final class WindowlessAsks {
    struct Banner: Equatable {
        let address: String
        let title: String
        let body: String
    }

    private let post: (Banner) -> Void
    private let clear: (String) -> Void
    private var waiting: Set<String> = []
    private(set) var pendingFocus: String?
    private var focusAsked = Date.distantPast
    // Past this a reopen has restored, so a later landing would pull the person from what they turned to.
    static let focusExpiry: TimeInterval = 30

    init(post: @escaping (Banner) -> Void, clear: @escaping (String) -> Void) {
        self.post = post
        self.clear = clear
    }

    // A wait that began while a window was open already had that window's banner, so closing the window posts nothing.
    func agentsChanged(_ agents: ServerAgents, windowless: Bool, pushes: Bool) {
        let now = agents.waiting
        for address in waiting.subtracting(now).sorted() { clear(address) }
        if windowless, pushes {
            for address in now.subtracting(waiting).sorted() {
                guard let status = agents.records[address]?.status else { continue }
                post(Self.banner(address, status))
            }
        }
        waiting = now
    }

    static func banner(_ address: String, _ status: TerminalProgramStatus) -> Banner {
        Banner(
            address: address,
            title: status.title ?? status.app.map { AgentRules.key(for: $0) ?? $0 } ?? AgentRoster.unnamed,
            body: status.message ?? AgentAsk.words(status) ?? AgentAsk.blockedWords)
    }

    func focus(_ address: String, at now: Date) {
        pendingFocus = address
        focusAsked = now
    }

    func land(at now: Date, _ focusesPane: (String) -> Bool) {
        guard let address = pendingFocus else { return }
        guard now.timeIntervalSince(focusAsked) < Self.focusExpiry else {
            pendingFocus = nil
            return
        }
        guard focusesPane(address) else { return }
        pendingFocus = nil
        clear(address)
    }

    func dropFocus() {
        pendingFocus = nil
    }
}
