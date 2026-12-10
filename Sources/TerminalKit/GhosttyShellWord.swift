import Foundation

enum GhosttyShellWord {
    // Double quotes: libghostty's shell detector strips only those, and a single quote breaks integration.
    static func quote(_ word: String) -> String {
        var escaped = ""
        for character in word {
            if character == "\\" || character == "\"" || character == "$" || character == "`" {
                escaped.append("\\")
            }
            escaped.append(character)
        }
        return "\"" + escaped + "\""
    }
}
