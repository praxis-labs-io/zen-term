import Foundation
import ServerKit
import TerminalKit

extension ServerIdentity {
    static func current() -> TerminalServer {
        TerminalServer(
            executable: executable(bundleURL: Bundle.main.bundleURL, executable: build),
            session: session(flavor: SocketFlavor.current))
    }
}
