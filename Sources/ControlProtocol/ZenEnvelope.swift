import Foundation

/// The `<zen>` wrapper that tells an agent a paste came from another pane, not from its user.
public enum ZenEnvelope {
    /// `text` wrapped as a message from pane `sender`, named `name` when it has one.
    public static func wrap(_ text: String, from sender: Int, named name: String?, includeReply: Bool = true) -> String
    {
        let from = name.flatMap { $0.isEmpty ? nil : "\(sender) \(escaped($0))" } ?? "\(sender)"
        let reply = includeReply ? " reply=\"zen pane send --pane \(sender) --enter\"" : ""
        return "<zen from=\"\(from)\"\(reply)>\(text)</zen>"
    }

    /// Whether `text` holds a tag of its own, which could close the wrapper early and pass the rest off as the user's
    /// words.
    public static func carriesTag(_ text: String) -> Bool {
        text.range(of: "<zen", options: .caseInsensitive) != nil
            || text.range(of: "</zen", options: .caseInsensitive) != nil
    }

    /// `name` with the characters that would end an attribute or a tag escaped.
    public static func escaped(_ name: String) -> String {
        name.replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "\"", with: "&quot;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
    }
}
