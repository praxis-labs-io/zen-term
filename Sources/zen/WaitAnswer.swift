import ArgumentParser
import ControlProtocol

// A wait prints its answer whatever it was, and its exit code says whether the thing waited on went as hoped.
enum WaitAnswer {
    static let prettyHelp: ArgumentHelp = "With --wait, print the answer as zen wait --pretty does."

    static func print(_ result: WaitResult, pretty: Bool) throws {
        Swift.print(try pretty ? WaitSummary.text(result) : JSONOutput.text(result))
        let code = exitCode(for: result)
        if code != 0 { throw ZenFailure.answered(code) }
    }

    static func seconds(_ asked: Int) -> Int { min(asked, ControlWire.longestPaneWait) }

    // A longer timeout holds the longest wait instead of refusing it, and the answer says so.
    static func capping(_ result: WaitResult, asked: Int) -> WaitResult {
        asked > ControlWire.longestPaneWait ? result.capped(at: ControlWire.longestPaneWait) : result
    }

    static func exitCode(for result: WaitResult) -> Int32 {
        switch result.reason {
        case .timeout: return ZenFailure.timeoutCode
        case .message: return ZenFailure.messageCode
        case .closed: return ZenFailure.programFailedCode
        case .url: return 0
        case .stopped, .exited, .output, .noChildren:
            let exits =
                result.children?.filter { !$0.closedByAgent }.map { ($0.reason, $0.exitCode) }
                ?? [(result.reason, result.exitCode)]
            return exits.contains(where: failed) ? ZenFailure.programFailedCode : 0
        }
    }

    private static func failed(_ reason: WaitReason?, _ exitCode: Int?) -> Bool {
        reason == .exited && exitCode != 0
    }
}
