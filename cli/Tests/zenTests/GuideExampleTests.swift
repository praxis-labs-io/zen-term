import ArgumentParser
import Foundation
import Testing
import ZenTermTestSupport

@testable import zen

@Suite(.leakChecked)
struct GuideExampleTests {
    private static let guides = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        .deletingLastPathComponent().appendingPathComponent("cli/Sources/AgentSetup/Shared/Guides")

    private static func commands(in guide: String) throws -> [String] {
        let text = try String(contentsOf: guides.appendingPathComponent("\(guide).md"), encoding: .utf8)
        var found: [String] = []
        var isShell = false
        for line in text.components(separatedBy: "\n") {
            if line.hasPrefix("```") {
                isShell = line == "```sh"
            } else if isShell {
                found.append(String(line.prefix { $0 != "#" }))
            } else if line.hasPrefix("|") {
                found += line.components(separatedBy: "`").filter { $0.hasPrefix("zen ") }
            }
        }
        return found.filter { $0.hasPrefix("zen ") }
    }

    private static func words(in command: String) -> [String] {
        var words = [""]
        var quote: Character?
        for character in command {
            if character == quote {
                quote = nil
            } else if quote == nil, character == "\"" || character == "'" {
                quote = character
            } else if quote == nil, character == " " {
                words.append("")
            } else {
                words[words.count - 1].append(character)
            }
        }
        return words.filter { !$0.isEmpty }
    }

    @Test(arguments: [("move", 30), ("start", 10)])
    func everyCommandInTheGuideParses(guide: String, atLeast count: Int) throws {
        let commands = try Self.commands(in: guide)

        #expect(commands.count > count)
        for command in commands {
            #expect(throws: Never.self, "\(command)") {
                try Zen.parseAsRoot(Array(Self.words(in: command).dropFirst()))
            }
        }
    }
}
