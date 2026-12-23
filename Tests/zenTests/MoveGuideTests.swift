import ArgumentParser
import Foundation
import Testing
import ZenTermTestSupport

@testable import zen

@Suite(.leakChecked)
struct MoveGuideTests {
    private static let guide = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        .appendingPathComponent("Sources/AgentSetup/Shared/Guides/move.md")

    // The commands of the `sh` blocks, and the ones the verb table quotes.
    private static func commands() throws -> [String] {
        var found: [String] = []
        var isShell = false
        for line in try String(contentsOf: guide, encoding: .utf8).components(separatedBy: "\n") {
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

    @Test func everyCommandInTheMoveGuideParses() throws {
        let commands = try Self.commands()

        #expect(commands.count > 30)
        for command in commands {
            let words = command.split(separator: " ").dropFirst().map(String.init)
            #expect(throws: Never.self, "\(command)") { try Zen.parseAsRoot(words) }
        }
    }
}
