import Foundation
import ServerKit

/// What a terminal's launch takes from the machine it runs on, as that machine's server reports it.
public struct MachineFacts: Equatable, Sendable {
    /// Its home folder.
    public var home: String?
    /// Its own login shell's argv.
    public var shell: [String]?
    /// The folder holding ghostty's `shell-integration/`. Nil runs its shells plain, with no prompt marks.
    public var integration: String?

    public init(home: String?, shell: [String]?, integration: String?) {
        self.home = home
        self.shell = shell
        self.integration = integration
    }

    // A server outside ZenTerm.app, a dev build's or a test's, reports no integration, and this app's own is on this Mac.
    static func thisMac(reported: ServerMachineFacts?) -> MachineFacts {
        MachineFacts(
            home: reported?.home ?? NSHomeDirectory(), shell: reported?.shell,
            integration: reported?.integration ?? TerminalKitResources.ghosttyResourcesPath)
    }
}
