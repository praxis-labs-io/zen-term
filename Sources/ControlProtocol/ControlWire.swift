import Foundation

#if canImport(ZenTermCore)
    internal import ZenTermCore
#endif

/// The framing both ends share: one JSON object per `\n`-terminated UTF-8 line.
public enum ControlWire {
    /// The protocol version this build speaks, sent as `v` on every request and response.
    #if canImport(ZenTermCore)
        public static let version = Int(controlWireVersion())
    #else
        public static let version = 1
    #endif

    /// The longest line either end accepts, newline excluded.
    public static let maxLineLength = 64 * 1024

    /// The largest UTF-8 JSON message a page can send to its parent pane.
    public static let maxPageMessageBytes = 16 * 1024

    /// The longest, in seconds, the app takes to answer a command that does not set its own deadline.
    public static let longestReplyWait = 300

    /// The seconds `pane.wait` holds when the request gives no `timeout`, under the 2-minute default of agents' shell tools.
    public static let defaultPaneWait = 90

    /// The most seconds a `pane.wait` may hold.
    public static let longestPaneWait = 600

    /// The lines of its pane's output a wait reports when the program it waited on exits.
    public static let exitLines = 40

    /// Seconds past a held command's own timeout before the app gives up on its answer.
    public static let answerMargin = 5

    /// The most seconds `ssh.askpass` holds for a person to answer ssh.
    public static let longestLoginAnswer = 600

    /// Whether `cmd` can hold its answer past `longestReplyWait`, and so sets its own deadline with `answerWait`.
    public static func setsOwnDeadline(_ cmd: ControlCommand) -> Bool {
        #if canImport(ZenTermCore)
            controlWireSetsOwnDeadline(cmd: cmd.rawValue)
        #else
            cmd == .sshAskpass || cmd == .pageWait
        #endif
    }

    /// The seconds the app takes at most to answer `cmd`: `ssh.askpass` `longestLoginAnswer` and `page.wait`
    /// `longestPaneWait`, each plus `answerMargin`, any other command `longestReplyWait`.
    public static func answerWait(for cmd: ControlCommand) -> Int {
        #if canImport(ZenTermCore)
            Int(controlWireAnswerWait(cmd: cmd.rawValue))
        #else
            switch cmd {
            case .sshAskpass: longestLoginAnswer + answerMargin
            case .pageWait: longestPaneWait + answerMargin
            default: longestReplyWait
            }
        #endif
    }

    /// One encoded line with its trailing newline.
    public static func line(_ value: some Encodable) throws -> Data {
        let encoder = JSONEncoder()
        #if canImport(ZenTermCore)
            let raw = try encoder.encode(value)
            return try controlWireCanonicalLine(json: raw)
        #else
            encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
            var data = try encoder.encode(value)
            data.append(0x0A)
            return data
        #endif
    }
}
