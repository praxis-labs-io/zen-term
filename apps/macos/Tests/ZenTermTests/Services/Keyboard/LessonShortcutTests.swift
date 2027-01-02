import AgentSetup
import Foundation
import Testing
import ZenTermCore
import ZenTermTestSupport

@testable import ZenTerm

@Suite(.leakChecked)
struct LessonShortcutTests {
    private func lesson() throws -> String {
        let guide = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent()
            .appendingPathComponent("cli/Sources/AgentSetup/Shared/Guides/start.md")
        return try String(contentsOf: guide, encoding: .utf8)
    }

    private func names(in lesson: String) -> [(token: String, title: String)] {
        lesson.matches(of: #/(?m)^\| `([a-z_]+)` \| ([A-Z][^|]+) \|$/#).map { (String($0.1), String($0.2)) }
    }

    @Test func everyCommandPaletteNameInTheLessonIsTheAppsOwn() throws {
        let names = names(in: try lesson())

        #expect(!names.isEmpty)
        for (token, title) in names {
            let action = try #require(commandAction(token: token), "\(token)")
            #expect(CommandCatalog.title(for: action) == title)
            #expect(action.surfaces().palette, "\(token)")
        }
    }

    @Test func everyShortcutTheLessonLooksUpIsAnActionWithAPaletteName() throws {
        let lesson = try lesson()
        let named = Set(names(in: lesson).map(\.token)).union([KeyAction.command(.toggleCommandPalette).token()])
        let actions = Set(commandActions(floatIds: []).map { $0.token() })
        let used = Set(lesson.matches(of: #/`([a-z]+(?:_[a-z]+)+)`/#).map { String($0.1) })

        #expect(used.isSuperset(of: named))
        #expect(used.subtracting(named).isEmpty, "\(used.subtracting(named))")
        #expect(used.isSubset(of: actions), "\(used.subtracting(actions))")
    }

    @Test func theLessonNamesNoShortcutOfItsOwn() throws {
        #expect(try lesson().firstMatch(of: #/[⌘⌥⇧⌃]|(?i)\b(?:cmd|command|ctrl|opt|option|shift)\+/#) == nil)
    }
}
