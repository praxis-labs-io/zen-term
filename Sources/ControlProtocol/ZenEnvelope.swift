import Foundation

internal import ZenTermCore

/// The `<zen>` wrapper that tells an agent a paste came from another pane, not from its user.
public enum ZenEnvelope {
    /// `text` wrapped as a message from pane `sender`, named `name` when it has one.
    public static func wrap(_ text: String, from sender: Int, named name: String?, includeReply: Bool = true) -> String
    {
        zenEnvelopeWrap(text: text, sender: Int64(sender), named: name, includeReply: includeReply)
    }

    /// Whether `text` holds a tag of its own, which could close the wrapper early and pass the rest off as the user's
    /// words.
    public static func carriesTag(_ text: String) -> Bool {
        zenEnvelopeCarriesTag(text: text)
    }

    /// `name` with the characters that would end an attribute or a tag escaped.
    public static func escaped(_ name: String) -> String {
        zenEnvelopeEscaped(name: name)
    }
}
