import Foundation

/// Text for zen-server to paste into a terminal, as `terminal.send` takes it.
public struct TerminalSendRequest: Sendable, Equatable {
    public var text: String
    /// Press Enter after the paste.
    public var enter: Bool
    /// Type into a program blocked on its person.
    public var force = false
    /// While a person holds the prompt, answer `queued` at once and type it once they send or clear their draft.
    public var queue = false
    /// With `queue`, the key that sets the person's draft aside once the draft wait has passed, as `ctrl+s`.
    public var setAside: String?
    /// Then wait up to this many seconds for the turn the send started.
    public var waitSeconds: Int?
    /// The terminal that sends it, as this server calls it.
    public var caller: String?

    public init(text: String, enter: Bool) {
        self.text = text
        self.enter = enter
    }

    func params(to address: String) -> [String: Any] {
        var params: [String: Any] = [
            "terminal": address, "text": text, "enter": enter, "force": force, "queue": queue,
        ]
        params["set_aside"] = setAside
        params["caller"] = caller
        if let waitSeconds {
            params["wait"] = true
            params["timeout"] = Double(waitSeconds)
        }
        return params
    }
}
