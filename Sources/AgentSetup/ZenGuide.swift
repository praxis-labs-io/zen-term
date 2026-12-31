import Foundation

/// What `zen guide` prints: how to do one kind of work with zen, the skill, or how to set an agent up.
public enum ZenGuide: String, CaseIterable, Sendable {
    case run, helpers, pages, show, machines, awake, layout, move, learn, skill, harness

    static let resourceFolder = "Shared"

    public var summary: String {
        switch self {
        case .run: "start a server, a build, tests or any long command, and wait on it"
        case .helpers: "start, wait on, answer and close helper agents, and send text to a pane"
        case .pages: "open and read web pages, or have the user sign in or confirm in one"
        case .show: "make and show a tracker, a spec, designs, a preview or a choice between options"
        case .machines: "run something on another machine"
        case .awake: "keep the Mac awake for long work"
        case .layout: "address, close and resize panes, tabs, workspaces and worktrees"
        case .move: "move or rearrange panes, tabs or workspaces"
        case .learn: "teach the user ZenTerm in a lesson, one action at a time"
        case .skill: "the zen skill itself, as a SKILL.md to install"
        case .harness: "set zen up in an agent that zen setup doesn't cover"
        }
    }

    private var files: [String] {
        switch self {
        case .skill: ["SKILL.md"]
        case .run, .helpers: ["Guides/\(rawValue).md", "Guides/waiting.md"]
        default: ["Guides/\(rawValue).md"]
        }
    }

    /// The guide's Markdown, nil when no bundled copy is beside `executable`.
    public func text(beside executable: URL? = Bundle.main.executableURL) -> String? {
        for (bundle, _) in BundledAgentFiles.bundles(beside: executable) {
            let folder = bundle.appendingPathComponent(Self.resourceFolder)
            let texts = try? files.map { try String(contentsOf: folder.appendingPathComponent($0), encoding: .utf8) }
            if let texts { return texts.joined(separator: "\n") }
        }
        return nil
    }
}
