import Foundation

enum ShellCommandLine {
    static func join(_ words: [String]) -> String {
        words.count == 1 ? words[0] : words.map(Self.shellWord).joined(separator: " ")
    }

    private static let shellSafe = CharacterSet(charactersIn: "-_./=:,+@%")

    private static func shellWord(_ word: String) -> String {
        let plain = word.unicodeScalars.allSatisfy {
            $0.isASCII && (shellSafe.contains($0) || $0.properties.isAlphabetic || ("0"..."9").contains($0))
        }
        guard word.isEmpty || !plain else { return word }
        return "'" + word.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }
}
