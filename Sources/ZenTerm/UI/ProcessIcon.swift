import AppKit
import ControlProtocol
import TerminalKit
import WorktreeKit

// The chip a pane's program shows, in its brand's colors or the theme's; a palette group's, in its purpose tint.
struct ProcessIcon: Equatable {
    enum Look: Equatable {
        case brand(fill: TerminalColor, glyph: TerminalColor)
        case artwork(fill: TerminalColor)
        // The one look whose image arrives at runtime: a site's favicon, compared by identity.
        case favicon(NSImage)
        case neutral
        case muted
        case faint
        case purpose(Purpose)
        // A terminal mode while it runs, in the accent like the Workspaces tint.
        case accent
        // The one look that may draw an SF Symbol: a tool float's own icon picker name.
        case catalog
        // A pane whose terminal will not survive a relaunch, or is out of reach.
        case warning

        func hue(beside accent: AccentSlot) -> AccentSlot? {
            switch self {
            case .purpose(let purpose): return purpose.hue(beside: accent)
            case .accent: return Purpose.workspace.hue(beside: accent)
            default: return nil
            }
        }
    }

    enum Purpose: Equatable {
        case workspace, tab, pane, window

        func hue(beside accent: AccentSlot) -> AccentSlot? {
            switch self {
            case .workspace: return [.black, .white].contains(accent.family) ? nil : accent
            case .tab: return accent.family == .cyan ? .magenta : .cyan
            case .pane: return accent.family == .yellow ? .green : .yellow
            case .window: return accent.family == .blue ? .magenta : .blue
            }
        }
    }

    let name: String
    let mark: String
    let look: Look
    // A mark drawn with its own margin, or wider than tall, reads the wrong size in the shared glyph box.
    let scale: CGFloat
    // A process kind's color in the solid style; nil keeps it neutral there. Tool and Build share hammer.
    var hue: AccentSlot?

    var image: NSImage? {
        switch look {
        case .artwork: return BrandMark.artwork(mark)
        case .favicon(let image): return image
        case .catalog: return IconCatalog.image(mark, weight: .regular)
        case .purpose: return BrandMark.image(mark) ?? IconCatalog.image(mark, weight: .regular)
        case .brand, .neutral, .muted, .faint, .accent, .warning: return BrandMark.image(mark)
        }
    }

    // A kind steps aside for the accent as a purpose tint does, so it never reads as the accent's group.
    func solidHue(beside accent: AccentSlot) -> AccentSlot? {
        guard look == .neutral, let hue else { return look.hue(beside: accent) }
        return hue.family == accent.family ? nil : hue
    }

    // A mode's chip in a pane header while the mode runs; in the palette it stays neutral like its group.
    var active: ProcessIcon { ProcessIcon(name: name, mark: mark, look: .accent, scale: scale, hue: hue) }

    // A muted chip on a row whose title is faint steps down with it.
    var faded: ProcessIcon {
        look == .muted ? ProcessIcon(name: name, mark: mark, look: .faint, scale: scale, hue: hue) : self
    }

    static let shell = neutral("Shell", "terminal")
    static let unknownAgent = kind("Agent", "bot", .magenta)
    static let worktree = neutral("Worktree", "git-branch")

    static let workspace = purpose("Workspace", "folder", .workspace)
    static let closedWorkspace = muted("Workspace", "folder")
    static let closedWorktree = muted("Worktree", "git-branch")
    static let workspaceWorktree = purpose("Worktree", "git-branch", .workspace)
    static let newWorkspace = purpose("New Workspace", "plus", .workspace)
    static let addWorkspace = purpose("Add Workspace", "folder-plus", .workspace)
    static let host = purpose("Host", "server", .workspace)
    static let tab = purpose("Tab", "panel-top", .tab)
    static let pane = purpose("Pane", "columns-2", .pane)
    static let window = purpose("Window", "app-window", .window)

    // A place a pane can move to: its own SF Symbol in the pane tint.
    static func place(_ name: String, symbol: String) -> ProcessIcon {
        ProcessIcon(name: name, mark: symbol, look: .purpose(.pane), scale: 1)
    }

    static let terminal = neutral("Terminal", "terminal")
    static let web = kind("Web", "globe", .blue)
    static let find = neutral("Find", "search")
    static let scrollMode = neutral("Scroll Mode", "arrow-up-down")
    static let tool = neutral("Tool", "hammer")
    static let app = neutral("App", "settings")
    static let disconnected = warning("Disconnected", "unlink-2")
    static let reconnecting = warning("Reconnecting", "rotate-cw")
    static let waiting = warning("Waiting", "hourglass")
    static let notConnected = warning("Not Connected", "server-off")
    static let missingFile = warning("Missing File", "file-x")
    static let missingFolder = warning("Missing Folder", "folder-x")
    static let unreadableWorktrees = warning("Couldn't Read Worktrees", "git-branch")

    // A page showing a file takes its kind's chip, whatever favicon it declares; a site takes its favicon, else the globe.
    static func forPage(file: URL?, contentType: String?, favicon: NSImage? = nil) -> ProcessIcon {
        guard let file else {
            return favicon.map { ProcessIcon(name: web.name, mark: web.mark, look: .favicon($0), scale: brandScale) }
                ?? web
        }
        switch PageFileKind.of(file, contentType: contentType) {
        case .markdown: return brand("Markdown", "markdown", 0x000000, 0xFFFFFF)
        case .html: return brand("HTML", "html5", 0xE34F26, 0xFFFFFF)
        case .json: return brand("JSON", "json", 0x000000, 0xFFFFFF)
        case .image: return kind("Image", "image", .blue)
        case .video: return kind("Video", "film", .blue)
        case .document: return kind("Document", "file-text", .blue)
        }
    }

    static func sizedBy(_ owner: TerminalSizeOwner) -> ProcessIcon {
        switch owner {
        case .machine(let name): neutral("Sized by \(name)", "server")
        case .anotherMachine: neutral("Sized by Another Mac", "server")
        case .anotherWindow: neutral("Sized by Another Window", "server")
        }
    }

    // Nil for an icon name nothing draws, such as a typo in config, so the row falls back to its group's chip.
    static func toolFloat(_ float: ToolFloat) -> ProcessIcon? {
        if let brand = brandChip(picked: float.icon) {
            return ProcessIcon(name: float.title, mark: brand.mark, look: brand.look, scale: brand.scale)
        }
        let icon = ProcessIcon(name: float.title, mark: float.icon, look: .catalog, scale: 1)
        return icon.image == nil ? nil : icon
    }

    private static func brandChip(picked mark: String) -> ProcessIcon? {
        guard IconCatalog.brands.contains(mark) else { return nil }
        return byMark[pickerArtwork[mark] ?? mark]
    }

    // The picker offers Gemini as a one-color mark; its chip draws the mark in Gemini's own colors.
    private static let pickerArtwork: [String: String] = ["gemini": "gemini-color"]

    private static func purpose(_ name: String, _ mark: String, _ purpose: Purpose) -> ProcessIcon {
        ProcessIcon(name: name, mark: mark, look: .purpose(purpose), scale: lucideScale)
    }

    static func forProgram(_ program: String?) -> ProcessIcon {
        guard let program = program?.lowercased(), !program.isEmpty else { return shell }
        return byProgram[program] ?? byProgram[ProcessArguments.withoutVersion(program)] ?? shell
    }

    static func forCommand(_ arguments: [String]) -> ProcessIcon {
        guard let program = arguments.first.flatMap(ProcessArguments.programName(from:)) else { return shell }
        if let script = ProcessArguments.scriptName(in: arguments), let icon = byProgram[script.lowercased()] {
            return icon
        }
        return forProgram(program)
    }

    static func running(in surface: TerminalSurface) -> ProcessIcon {
        surface.foreground.flatMap { $0.argv.isEmpty ? nil : forCommand($0.argv) } ?? shell
    }

    // An agent names itself in words (`Claude Code`), so any one of them can be its program.
    static func forAgent(_ name: String) -> ProcessIcon {
        let words = Set(name.lowercased().split { !$0.isLetter }.map(String.init))
        return agents.first { !words.isDisjoint(with: $0.names) }?.icon ?? unknownAgent
    }

    // Lucide draws inside a margin the brand marks lack, so its glyphs take a slightly larger box.
    private static let lucideScale: CGFloat = 1.05
    // A brand mark fills its box edge to edge, so it sits a touch inside it to keep air around it in the chip.
    private static let brandScale: CGFloat = 0.9

    private static func neutral(_ name: String, _ mark: String) -> ProcessIcon {
        ProcessIcon(name: name, mark: mark, look: .neutral, scale: lucideScale)
    }

    private static func kind(_ name: String, _ mark: String, _ hue: AccentSlot) -> ProcessIcon {
        ProcessIcon(name: name, mark: mark, look: .neutral, scale: lucideScale, hue: hue)
    }

    private static func warning(_ name: String, _ mark: String) -> ProcessIcon {
        ProcessIcon(name: name, mark: mark, look: .warning, scale: lucideScale)
    }

    private static func muted(_ name: String, _ mark: String) -> ProcessIcon {
        ProcessIcon(name: name, mark: mark, look: .muted, scale: lucideScale)
    }

    private static func brand(_ name: String, _ mark: String, _ fill: UInt32, _ glyph: UInt32, scale: CGFloat = 1)
        -> ProcessIcon
    {
        ProcessIcon(name: name, mark: mark, look: .brand(fill: rgb(fill), glyph: rgb(glyph)), scale: scale * brandScale)
    }

    private static func artwork(_ name: String, _ mark: String, _ fill: UInt32) -> ProcessIcon {
        ProcessIcon(name: name, mark: mark, look: .artwork(fill: rgb(fill)), scale: brandScale)
    }

    private static func rgb(_ hex: UInt32) -> TerminalColor {
        TerminalColor(red: UInt8(hex >> 16 & 0xFF), green: UInt8(hex >> 8 & 0xFF), blue: UInt8(hex & 0xFF))
    }

    private static let agents: [(names: [String], icon: ProcessIcon)] = [
        (["claude"], brand("Claude Code", "claude", 0xD97757, 0xFFFFFF)),
        (["codex"], brand("Codex", "openai", 0xFFFFFF, 0x0D0D0D)),
        (["agy", "antigravity"], brand("Antigravity", "antigravity", 0x0F1117, 0xFFFFFF)),
        (["gemini"], artwork("Gemini", "gemini-color", 0xFFFFFF)),
        (["cursor-agent", "cursor"], brand("Cursor", "cursor", 0x000000, 0xFFFFFF)),
        (["grok"], brand("Grok", "grok", 0x000000, 0xFFFFFF)),
        (["copilot"], brand("Copilot", "copilot", 0x0D1117, 0xFFFFFF)),
        (["opencode"], brand("OpenCode", "opencode", 0x0A0A0A, 0xF1ECEC, scale: 0.9)),
        (["pi"], artwork("Pi", "pi-agent", 0x141414)),
        (["ollama"], brand("Ollama", "ollama", 0xFFFFFF, 0x000000)),
    ]

    // Brand colors are the one place the chrome names a color: they belong to the brand, never the theme.
    private static let programs: [(names: [String], icon: ProcessIcon)] = [
        (["nvim"], brand("Neovim", "neovim", 0x57A143, 0xFFFFFF)),
        (["vim", "vi", "view"], brand("Vim", "vim", 0x019733, 0xFFFFFF)),
        (["emacs", "emacsclient"], brand("Emacs", "emacs", 0x7F5AB6, 0xFFFFFF)),
        (["hx", "helix"], brand("Helix", "helix", 0x281733, 0xFFFFFF)),
        (["git", "lazygit", "tig", "gitui"], brand("Git", "git", 0xF05032, 0xFFFFFF)),
        (["gh"], brand("GitHub", "github", 0x181717, 0xFFFFFF)),
        (["docker", "docker-compose", "lazydocker"], brand("Docker", "docker", 0x2496ED, 0xFFFFFF)),
        (["podman"], brand("Podman", "podman", 0x892CA0, 0xFFFFFF)),
        (["kubectl", "k9s", "kubectx", "minikube"], brand("Kubernetes", "kubernetes", 0x326CE5, 0xFFFFFF)),
        (["terraform"], brand("Terraform", "terraform", 0x844FBA, 0xFFFFFF)),
        (["psql", "pgcli", "postgres"], brand("PostgreSQL", "postgres", 0x4169E1, 0xFFFFFF)),
        (["mysql", "mycli"], brand("MySQL", "mysql", 0x00546B, 0xFFFFFF)),
        (["sqlite3", "litecli"], brand("SQLite", "sqlite", 0x003B57, 0xFFFFFF)),
        (["redis-cli", "redis-server"], brand("Redis", "redis", 0xFF4438, 0xFFFFFF)),
        (["python", "ipython", "bpython"], brand("Python", "python", 0x3776AB, 0xFFD43B)),
        (["node"], brand("Node.js", "nodedotjs", 0x5FA04E, 0xFFFFFF)),
        (["npm", "npx"], brand("npm", "npm", 0xCB3837, 0xFFFFFF)),
        (["pnpm", "pnpx"], brand("pnpm", "pnpm", 0x222222, 0xF69220, scale: 0.9)),
        (["yarn"], brand("Yarn", "yarn", 0x2C8EBF, 0xFFFFFF)),
        (["bun", "bunx"], brand("Bun", "bun", 0xFBF0DF, 0x14151A)),
        (["deno"], brand("Deno", "deno", 0x000000, 0xFFFFFF)),
        (["cargo", "rustc", "rustup"], brand("Rust", "rust", 0xB7410E, 0xFFFFFF)),
        (["go"], brand("Go", "go", 0x00ADD8, 0xFFFFFF, scale: 1.25)),
        (["ruby", "irb", "bundle", "rails", "rake"], brand("Ruby", "ruby", 0xCC342D, 0xFFFFFF)),
        (["swift", "swiftc"], brand("Swift", "swift", 0xF05138, 0xFFFFFF)),
        (["brew"], brand("Homebrew", "homebrew", 0xFBB040, 0x2E2A24)),
        (["tmux"], brand("tmux", "tmux", 0x1BB91F, 0xFFFFFF)),
        (["htop"], brand("htop", "htop", 0x111111, 0x6EE07A)),
        (["linear"], brand("Linear", "linear", 0x222326, 0xF7F8F8)),
        (["spotify_player", "spt"], brand("Spotify", "spotify", 0x121212, 0x1ED760)),
        (["slack"], brand("Slack", "slack", 0x4A154B, 0xFFFFFF)),
        (["zsh", "bash", "sh", "fish", "nu", "dash", "ksh", "tcsh", "csh", "elvish", "xonsh", "pwsh"], shell),
        (["aider", "amp", "goose", "crush", "llm", "aichat", "mods", "qwen"], unknownAgent),
        (["ssh", "mosh", "et", "autossh"], kind("Remote", "server", .blue)),
        (["sleep", "wait", "watch"], kind("Timer", "hourglass", .yellow)),
        (["make", "cmake", "ninja", "xcodebuild", "gradle", "mvn", "bazel"], kind("Build", "hammer", .yellow)),
        (
            ["pip", "pip3", "pipx", "uv", "poetry", "apt", "apt-get", "gem", "conda"],
            kind("Package", "package", .yellow)
        ),
        (["pytest", "jest", "vitest", "mocha"], kind("Tests", "flask-conical", .green)),
        (["yazi", "lf", "ranger", "nnn", "broot", "mc"], kind("Files", "folder", .blue)),
        (["fzf", "rg", "fd", "grep", "ag"], kind("Search", "search", .cyan)),
        (["less", "more", "man", "bat", "glow"], kind("Reader", "file-text", .cyan)),
        (["tail", "journalctl", "lnav"], kind("Logs", "scroll-text", .yellow)),
        (["top", "btop", "btm", "glances", "iotop"], kind("Monitor", "gauge", .green)),
        (["curl", "wget", "http", "https", "xh"], kind("HTTP", "send", .blue)),
        (["zellij", "screen"], kind("Multiplexer", "columns-2", .magenta)),
        (["gpg", "pass", "age", "op"], kind("Secrets", "key-round", .magenta)),
        (["usql", "duckdb"], kind("Database", "database", .cyan)),
        (["nano", "micro", "kak", "pico"], kind("Editor", "text-cursor-input", .green)),
    ]

    private static let byProgram: [String: ProcessIcon] = Dictionary(
        (agents + programs).flatMap { entry in entry.names.map { ($0, entry.icon) } },
        uniquingKeysWith: { first, _ in first })

    private static let byMark: [String: ProcessIcon] = Dictionary(
        (agents.map(\.icon) + programs.map(\.icon)).map { ($0.mark, $0) }, uniquingKeysWith: { first, _ in first })

    static var allForTesting: [ProcessIcon] {
        [shell, unknownAgent, worktree, web] + agents.map(\.icon) + programs.map(\.icon)
            + ["md", "html", "json", "png", "mp4", "pdf"].map {
                forPage(file: URL(fileURLWithPath: "/page.\($0)"), contentType: nil)
            }
    }

    static var programNamesForTesting: [String] { (agents + programs).flatMap(\.names) }
}
