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

    var isLive: Bool { list != nil && away == nil }

    private var shownTheme: String?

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
        while !Task.isCancelled {
            do {
                for try await list in bridge.lists() {
                    KeptBridge.write(bridge)
                    show(list)
                    await readTheme(list.theme, from: bridge)
                }
            } catch BridgeError.refused {
                forget(because: "Your Mac did not accept that code. Scan a new one.")
                return
            } catch {
                guard !Task.isCancelled else { return }
                away = "Your Mac is not answering. Check that it is awake and Tailscale is on."
            }
            try? await Task.sleep(for: .seconds(2))
        }
    }

    func row(_ address: String) -> Row? {
        list?.row(address)
    }

    func disconnect() {
        forget(because: nil)
    }

    private func show(_ list: RunningList) {
        self.list = list
        away = list.serverConnected ? nil : "ZenTerm Server is not running. Open ZenTerm on your Mac to start it."
    }

    private func forget(because why: String?) {
        KeptBridge.write(nil)
        bridge = nil
        list = nil
        away = nil
        refusal = why
    }

    private func readTheme(_ id: String, from bridge: Bridge) async {
        guard id != shownTheme, let theme = try? await bridge.theme() else { return }
        shownTheme = id
        self.theme = theme
    }
}
