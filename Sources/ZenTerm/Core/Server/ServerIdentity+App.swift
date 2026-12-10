import Foundation
import ServerKit
import TerminalKit

extension ServerIdentity {
    static var currentExecutable: URL { executable(bundleURL: Bundle.main.bundleURL, executable: build) }

    static var currentSession: String? { session(flavor: SocketFlavor.current) }

    static func current() -> TerminalServer {
        TerminalServer(executable: currentExecutable, session: currentSession)
    }
}
