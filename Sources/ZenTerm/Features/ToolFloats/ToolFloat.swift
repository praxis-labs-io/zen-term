import AppKit
import TabKit
import TerminalKit
import ZenTermCore

nonisolated struct ToolFloat: Equatable, Sendable {
    /// Derived from the title, not the order: titles change only by rename, order changes routinely.
    let id: String
    var order: Int
    let title: String
    let icon: String
    let command: String
    let dir: URL?
    let widthFraction: CGFloat
    let heightFraction: CGFloat
    let requiresGitRepo: Bool

    enum Persistence: String {
        case ephemeral = "none"
        case directory = "dir"
        case window
    }

    /// Not `RawRepresentable` so tab scope stays unparseable from config; only Scratch wants it.
    enum Scope { case window, tab }

    let persist: Persistence
    let toggle: KeyChord
    var showsInToolbar: Bool = true
    var scope: Scope = .window
}

extension ToolFloat {
    /// Its `toggle` is only the default chord; render glyphs from `CommandCatalog.spec(for:)`.
    nonisolated static let scratch = ToolFloat(
        id: "scratch",
        order: 0,
        title: "Scratch",
        icon: "square.fill.on.square",
        command: "",
        dir: nil,
        widthFraction: 0.7,
        heightFraction: 0.6,
        requiresGitRepo: false,
        persist: .window,
        toggle: DefaultShortcuts.map.chords(of: .toggleFloat("scratch"))[0],
        showsInToolbar: true,
        scope: .tab)

    nonisolated static let builtInIDs: Set<String> = [scratch.id]

    // A float id is a slug, so the `/` in `tab/id` can never collide with a user float's id.
    static func registryKey(_ id: String, in tab: TabID?) -> String {
        guard let tab else { return id }
        return "\(tab.raw)/\(id)"
    }

    static func scratchKey(_ tab: TabID) -> String { registryKey(scratch.id, in: tab) }

    nonisolated static func isBuiltIn(_ id: String) -> Bool { builtInIDs.contains(id) }

    static var paneCard: ToolFloat { .scratch }

    static func paneContentSize(in area: NSSize) -> NSSize {
        let inset = 2 * ChromeMetrics.Spacing.s10
        return NSSize(
            width: max(0, area.width * paneCard.widthFraction - inset),
            height: max(0, area.height * paneCard.heightFraction - inset - ModeChrome.headerRoom))
    }
}

enum ToolFloatCatalog {
    static let builtIns: [ToolFloat] = [.scratch]

    static var userDefined: [ToolFloat] { GeneralConfig.current.floats }

    static var all: [ToolFloat] { builtIns + userDefined }

    static func byID(_ id: String) -> ToolFloat? { all.first { $0.id == id } }
}

extension ToolFloat {
    // Another machine's workspace ignores the pin, so only a float run on this Mac names it.
    func gitGuardToast(pinned: Bool) -> ToastContent {
        let message: String
        if pinned, let dir {
            message =
                "This tool float is pinned to \(HomeFolder.abbreviating(dir.path)), "
                + "which isn't a Git repository."
        } else {
            message = "This needs a Git repository. Run `git init` here, or open a folder that has one."
        }
        return ToastContent(variant: .info, title: title, message: message)
    }
}

extension ToolFloat {
    static func hideFailedToast(reason: String) -> ToastContent {
        ToastContent(variant: .warning, title: "Couldn't Hide Tool Float", message: reason)
    }

    var hiddenWhileRunningToast: ToastContent {
        ToastContent(
            variant: .info, title: ToolFloatMenu.Action.hideFromToolbar.title,
            message: "\(title) is still running.\nIts button hides when it ends.")
    }
}

extension PaneHeader.Control {
    // Any other control on a float's header hides the float.
    var isDecidedByWindow: Bool { self == .end || self == .dock || self == .moveToLayout }
}

extension ToolFloat {
    static let toolHeaderControls: [PaneHeader.Control] = [.minimize, .end]

    static func paneHeaderControls(docks: Bool) -> [PaneHeader.Control] {
        docks ? [.dock, .minimize, .end] : toolHeaderControls
    }

    // Scratch hides with its toolbar toggle's glyph, as a drawer does.
    var headerControls: [PaneHeader.Control] {
        if persist == .ephemeral { return [.end] }
        return id == Self.scratch.id ? [.moveToLayout, .hideScratch, .end] : Self.toolHeaderControls
    }

    // The launch shell is in front until it starts the command; a prompt in front means the command is done.
    func launchingProgram(_ surface: TerminalSurface) -> ProcessIcon {
        let front = surface.foreground.flatMap { $0.argv.isEmpty ? nil : $0.argv }
        guard front.map(isInteractiveShell(arguments:)) != true else { return .shell }
        return ProcessIcon.forProgram(AgentRoster.program(of: command))
    }

    // Named by the float, its chip the program in front, else its own icon.
    func header(running: RunningProgram, on surface: TerminalSurface) -> PaneHeader.Content {
        let tool = RunningProgram(
            process: [running.process, launchingProgram(surface)].first { $0 != .shell }
                ?? ProcessIcon.toolFloat(self) ?? .tool,
            name: title)
        guard command.isEmpty else { return PaneHeader.Content(process: tool.process, name: tool.name) }
        return PaneHeader.Content(named: nil, running: tool, on: surface, directory: surface.currentDirectory)
    }
}

extension ToolFloat {
    static func header(
        _ spec: ToolFloat?, surface: TerminalSurface, running: RunningProgram?, pane: PaneHeader.Content?
    ) -> PaneHeader.Content {
        let running = running ?? RunningProgram(in: surface)
        if let spec, spec.id != scratch.id { return spec.header(running: running, on: surface) }
        return pane
            ?? PaneHeader.Content(named: nil, running: running, on: surface, directory: surface.currentDirectory)
    }
}
