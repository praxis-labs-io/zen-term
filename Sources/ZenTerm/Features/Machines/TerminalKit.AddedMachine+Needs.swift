import TerminalKit

extension TerminalKit.AddedMachine {
    // The server prints this line for a machine that stops programs at logout, with the account quoted for sh.
    var lingerCommand: String? {
        guard keepsRunningAfterLogout == false else { return nil }
        let user = lingerUser ?? "<user>"
        let plain = user.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || "_-.".contains($0)) }
        let quoted = plain ? user : "'\(user.replacingOccurrences(of: "'", with: #"'\''"#))'"
        return "sudo loginctl enable-linger -- \(quoted)"
    }

    // macOS asks on that Mac's own screen before a program there reads Desktop, Documents or Downloads.
    var asksBeforeReadingFolders: Bool { os == "macos" }
}
