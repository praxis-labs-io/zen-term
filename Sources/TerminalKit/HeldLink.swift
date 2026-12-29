import Foundation

/// A link a program printed (OSC 8) that the surface did not open, because its target needs the person's say.
public enum HeldLink: Equatable, Sendable {
    /// A scheme other than `http`, `https` or `mailto`, or a file on this Mac that runs no code. Opens in the app
    /// registered for it.
    case needsConfirmation(URL)
    /// A file on another machine that runs no code. Opens as `wantsToOpenRemoteFile` opens it.
    case remoteFileNeedsConfirmation(RemoteFileLink)
    /// Never opened. `target` is the link as `TerminalLinkText.revealed` shows it.
    case refused(target: String, reason: Refusal)

    public enum Refusal: Error, Equatable, Sendable {
        /// The target could run code: an app, a script, an installer or an executable file.
        case runsCode
        /// The text holds control, zero-width or direction-changing characters, so what shows is not what opens.
        case hiddenCharacters
        /// A local file or folder that is not there.
        case missing
        /// Not a link that names one thing to open, such as `https:` without a host or a `file:` on another host.
        case malformed
    }
}
