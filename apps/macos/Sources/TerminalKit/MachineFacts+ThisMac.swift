import Foundation
import ServerKit
import ZenTermCore

extension MachineFacts {
    // A server outside ZenTerm.app, a dev build's or a test's, reports no integration, and this app's own is on this Mac.
    static func thisMac(reported: ServerMachineFacts?) -> MachineFacts {
        MachineFacts(
            home: reported?.home ?? NSHomeDirectory(), shell: reported?.shell,
            integration: reported?.integration ?? TerminalKitResources.ghosttyResourcesPath, os: "macos")
    }
}
