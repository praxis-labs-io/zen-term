import SwiftUI

/// What the app knows: which bridge it uses, and the list and theme that bridge last sent.
@MainActor @Observable
final class Companion {
    private(set) var bridge = KeptBridge.read()
    private(set) var list: RunningList?
    private(set) var theme = Theme.zenInk
    /// Why the list on screen may be old, or nothing while it is live.
    private(set) var away: String?
    private(set) var refusal: String?
    /// The messages that came back after their screens were left, oldest first.
    private(set) var returned: [ReturnedMessage] = []

    var isLive: Bool { list != nil && away == nil }

    private var shownTheme: String?
    private var leaving: Task<Void, Never>?
    /// Those `open`, and those that hold something a person wrote.
    @ObservationIgnored private var terminals: [String: OpenTerminal] = [:]
    /// The addresses of the open screens. The last one is in sight.
    @ObservationIgnored var open: [String] = [] {
        didSet { terminals = terminals.filter { open.contains($0.key) || $0.value.holdsMessage } }
    }

    func connect(with code: String) {
        guard let bridge = Bridge(code: code) else {
            refusal = "That is not a ZenTerm code."
            return
        }
        refusal = nil
        self.bridge = bridge
    }

    /// Reads the list until the task is cancelled, and connects again when the line drops.
    func follow() async {
        guard let bridge else { return }
        await leaving?.value
        while !Task.isCancelled {
            do {
                for try await list in bridge.lists() {
                    guard self.bridge == bridge else { return }
                    KeptBridge.write(bridge)
                    show(list)
                    await readTheme(list.theme, from: bridge)
                }
            } catch {
                guard !Task.isCancelled else { return }
                away = Self.why(error)
            }
            try? await Task.sleep(for: .seconds(2))
        }
    }

    func row(_ address: String) -> Row? {
        list?.row(address)
    }

    /// The terminal at an address, with what was written to it and not sent when its screen was left.
    func terminal(_ address: String) -> OpenTerminal {
        if let terminal = terminals[address] { return terminal }
        let terminal = OpenTerminal(address: address)
        terminals[address] = terminal
        return terminal
    }

    /// Keeps the news of a message that came back out of sight. One to a bridge that was let go has no screen to come back to,
    /// so the news holds its text and counts its pictures.
    func cameBack(to terminal: OpenTerminal, named name: String, because why: String) {
        let isKept = terminals[terminal.address] === terminal
        guard !isKept || terminal.address != open.last else { return }
        let pictures = terminal.draft.pictures.count
        let counted = pictures == 0 ? "" : "It had \(pictures == 1 ? "a picture" : "\(pictures) pictures")."
        let words = [why, terminal.draft.text, counted].filter { !$0.isEmpty }.joined(separator: "\n\n")
        let message = ReturnedMessage(address: isKept ? terminal.address : nil, name: name, why: isKept ? why : words)
        if !returned.contains(message) { returned.append(message) }
    }

    func toldOfReturned() {
        if !returned.isEmpty { returned.removeFirst() }
    }

    /// Lets the bridge go, then tells it that this phone wants no more alerts. The next bridge is followed once that one
    /// knows, or does not answer.
    func disconnect(from alerts: Alerts) {
        guard let old = bridge else { return }
        KeptBridge.write(nil)
        bridge = nil
        list = nil
        away = nil
        returned = []
        open = []
        terminals = [:]
        leaving = Task { await alerts.end(on: old) }
    }

    private func show(_ list: RunningList) {
        self.list = list
        away = list.serverConnected ? nil : "ZenTerm Server is not running. Open ZenTerm on your Mac to start it."
    }

    private static func why(_ error: any Error) -> String {
        switch error as? BridgeError {
        case .unproven:
            "What answers at your Mac does not show that it is ZenTerm's bridge. If the bridge is running there, it needs an update."
        case .anotherBridge:
            "What answers at your Mac is not the bridge this phone connected to. If its token was replaced, scan a new code."
        default: "Your Mac is not answering. Check that it is awake and Tailscale is on."
        }
    }

    private func readTheme(_ id: String, from bridge: Bridge) async {
        guard id != shownTheme, let theme = try? await bridge.theme() else { return }
        shownTheme = id
        self.theme = theme
    }
}

struct ReturnedMessage: Equatable {
    /// Where it can be read and sent again, when its bridge is still connected.
    let address: String?
    let name: String
    let why: String
}
