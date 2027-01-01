import AgentSetup
import ArgumentParser
import Foundation
import ServerKit
import WorktreeKit

struct PageCommands: ParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "page",
        abstract: "Start a page to fill in and show the user, and list the ones this workspace keeps.",
        subcommands: [New.self, List.self])

    struct New: AsyncParsableCommand {
        static let configuration = CommandConfiguration(
            abstract: "Copy a page template into a new folder, and print the page and the recipe to read.",
            discussion: """
                Templates:
                \(templates)

                A template is a starting point. Change the copy to what the user describes: its sections, columns, \
                layout, states and wording. The command opens nothing. Fill the page in, then open it with \
                `zen pane open`.

                Run `zen page list` first, and update the page for the same work when there is one. A name, such as \
                `release`, keeps the page in ~/.zenterm with this workspace's others, where every worktree of the repo \
                finds it and no build or cleanup deletes it. A path, such as ./release or /tmp/release, writes it \
                there instead.
                """)

        static let templates = PageTemplate.allCases
            .map { "  " + $0.rawValue.padding(toLength: 10, withPad: " ", startingAt: 0) + $0.summary }
            .joined(separator: "\n")

        @Argument(help: "The template to copy: \(PageTemplate.allCases.map(\.rawValue).joined(separator: ", ")).")
        var template: String

        @Argument(help: "A name for the page this workspace keeps, or the path of a folder to create. It must be new.")
        var name: String

        func run() async throws {
            let current = FileManager.default.currentDirectoryPath
            let lines = try await WorktreeGit.run {
                try lines(in: current, pagesFolder: { try PageCommands.store(holding: current).claimPagesFolder() }) {
                    (template, folder, isKept) throws(PageTemplateError) in
                    try template.copy(to: folder, isPrivate: isKept)
                }
            }
            for line in lines { print(line) }
        }

        func lines(
            in current: String, pagesFolder: () throws -> URL,
            copy: (PageTemplate, URL, _ isKept: Bool) throws(PageTemplateError) -> Void
        ) throws -> [String] {
            guard let template = PageTemplate(rawValue: template) else {
                throw ZenFailure(
                    exitCode: ZenFailure.usageCode,
                    message: "No page template is named \(self.template). Templates:\n\(Self.templates)")
            }
            let isKept = !name.isEmpty && !name.contains("/") && !CommandPath.looksLikePath(name)
            let target =
                isKept
                ? try pagesFolder().appendingPathComponent(name, isDirectory: true)
                : URL(fileURLWithPath: CommandPath.absolute(name, in: current), isDirectory: true)
            do {
                try copy(template, target, isKept)
            } catch .folderExists(let path) where isKept {
                throw ZenFailure.app(
                    "This workspace already keeps a page named \(name), at \(path). Update that page if it is for the "
                        + "same work. Otherwise choose another name.")
            } catch {
                throw ZenFailure.app(error.message)
            }
            return [
                target.appendingPathComponent("index.html").path,
                "Read \(target.appendingPathComponent("RECIPE.md").path) before you edit the page.",
            ]
        }
    }

    struct List: AsyncParsableCommand {
        static let configuration = CommandConfiguration(
            abstract: "Print the pages this workspace keeps as JSON. Every worktree of a repo shares them.")

        func run() async throws {
            let current = FileManager.default.currentDirectoryPath
            let pages = try await WorktreeGit.run { try PageCommands.store(holding: current).pages() }
            print(try JSONOutput.text(["pages": pages]))
        }
    }

    private static func store(holding folder: String) throws -> WorkspaceStore {
        let home = FileManager.default.homeDirectoryForCurrentUser
        let config = ConfigFolder.url(environment: ProcessInfo.processInfo.environment, home: home)
        let owner = try WorkspaceStore.owner(
            of: URL(fileURLWithPath: folder, isDirectory: true), among: WorkspacesParser.load(from: config))
        return WorkspaceStore(owner: owner, home: home)
    }
}
