import Foundation

struct StandardError: TextOutputStream {
    mutating func write(_ string: String) {
        FileHandle.standardError.write(Data(string.utf8))
    }
}

extension StandardError {
    // `--focus` with no app opens the pane unshown, which is no failure.
    static func noteUnshown() {
        var standardError = StandardError()
        print("zen: ZenTerm is not running on this Mac, so nothing was focused.", to: &standardError)
    }
}
