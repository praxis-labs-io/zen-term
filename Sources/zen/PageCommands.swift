import AgentSetup
import ArgumentParser
import Foundation

struct PageCommands: ParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "page", abstract: "Start a page to fill in and show the user.", subcommands: [New.self])

    struct New: ParsableCommand {
        static let configuration = CommandConfiguration(
            abstract: "Copy a page template into a new folder, and print the page and the recipe to read.",
            discussion: """
                Templates:
                \(templates)

                A template is a starting point. Change the copy to what the user describes: its sections, columns, \
                layout, states and wording. The command opens nothing. Fill the page in, then open it with \
                `zen pane open`. Use a folder git ignores, or a temporary one.
                """)

        static let templates = PageTemplate.allCases
            .map { "  " + $0.rawValue.padding(toLength: 10, withPad: " ", startingAt: 0) + $0.summary }
            .joined(separator: "\n")

        @Argument(help: "The template to copy: \(PageTemplate.allCases.map(\.rawValue).joined(separator: ", ")).")
        var template: String

        @Argument(help: "The folder to create. It must not exist.")
        var folder: String

        func run() throws {
            let lines = try lines { (template, folder) throws(PageTemplateError) in try template.copy(to: folder) }
            for line in lines { print(line) }
        }

        func lines(
            in current: String = FileManager.default.currentDirectoryPath,
            copy: (PageTemplate, URL) throws(PageTemplateError) -> Void
        ) throws(ZenFailure) -> [String] {
            guard let template = PageTemplate(rawValue: template) else {
                throw ZenFailure(
                    exitCode: ZenFailure.usageCode,
                    message: "No page template is named \(self.template). Templates:\n\(Self.templates)")
            }
            let expanded = (folder as NSString).expandingTildeInPath
            let target = URL(fileURLWithPath: expanded, relativeTo: URL(fileURLWithPath: current, isDirectory: true))
                .standardizedFileURL
            do {
                try copy(template, target)
            } catch {
                throw .app(error.message)
            }
            return [
                target.appendingPathComponent("index.html").path,
                "Read \(target.appendingPathComponent("RECIPE.md").path) before you edit the page.",
            ]
        }
    }
}
