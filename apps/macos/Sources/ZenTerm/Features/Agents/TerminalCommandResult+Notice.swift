import TerminalKit
import ZenTermCore

extension TerminalCommandResult {
    var end: NoticeCommandEnd {
        noticeCommandEnd(exitCode: exitCode.map(Int64.init), seconds: duration)
    }
}
