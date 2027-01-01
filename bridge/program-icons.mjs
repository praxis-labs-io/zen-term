const SHELL = { mark: "terminal" };
const AGENT = { mark: "bot" };
const PLACES = [{ mark: "folder" }, { mark: "git-branch" }];
const INTERPRETERS = new Set(["python", "node", "ruby", "perl", "bash", "sh", "zsh", "dash", "fish", "ksh", "tcsh", "csh"]);

// ZenTerm's own table, from ProcessIcon.swift. A test holds the two together.
const PROGRAMS = [
  [["claude"], { mark: "claude", fill: "#d97757", glyph: "#ffffff" }],
  [["codex"], { mark: "openai", fill: "#ffffff", glyph: "#0d0d0d" }],
  [["agy", "antigravity"], { mark: "antigravity", fill: "#0f1117", glyph: "#ffffff" }],
  [["gemini"], { mark: "gemini-color", fill: "#ffffff" }],
  [["cursor-agent", "cursor"], { mark: "cursor", fill: "#000000", glyph: "#ffffff" }],
  [["grok"], { mark: "grok", fill: "#000000", glyph: "#ffffff" }],
  [["copilot"], { mark: "copilot", fill: "#0d1117", glyph: "#ffffff" }],
  [["opencode"], { mark: "opencode", fill: "#0a0a0a", glyph: "#f1ecec" }],
  [["pi"], { mark: "pi-agent", fill: "#141414" }],
  [["ollama"], { mark: "ollama", fill: "#ffffff", glyph: "#000000" }],
  [["nvim"], { mark: "neovim", fill: "#57a143", glyph: "#ffffff" }],
  [["vim", "vi", "view"], { mark: "vim", fill: "#019733", glyph: "#ffffff" }],
  [["emacs", "emacsclient"], { mark: "emacs", fill: "#7f5ab6", glyph: "#ffffff" }],
  [["hx", "helix"], { mark: "helix", fill: "#281733", glyph: "#ffffff" }],
  [["git", "lazygit", "tig", "gitui"], { mark: "git", fill: "#f05032", glyph: "#ffffff" }],
  [["gh"], { mark: "github", fill: "#181717", glyph: "#ffffff" }],
  [["docker", "docker-compose", "lazydocker"], { mark: "docker", fill: "#2496ed", glyph: "#ffffff" }],
  [["podman"], { mark: "podman", fill: "#892ca0", glyph: "#ffffff" }],
  [["kubectl", "k9s", "kubectx", "minikube"], { mark: "kubernetes", fill: "#326ce5", glyph: "#ffffff" }],
  [["terraform"], { mark: "terraform", fill: "#844fba", glyph: "#ffffff" }],
  [["psql", "pgcli", "postgres"], { mark: "postgres", fill: "#4169e1", glyph: "#ffffff" }],
  [["mysql", "mycli"], { mark: "mysql", fill: "#00546b", glyph: "#ffffff" }],
  [["sqlite3", "litecli"], { mark: "sqlite", fill: "#003b57", glyph: "#ffffff" }],
  [["redis-cli", "redis-server"], { mark: "redis", fill: "#ff4438", glyph: "#ffffff" }],
  [["python", "ipython", "bpython"], { mark: "python", fill: "#3776ab", glyph: "#ffd43b" }],
  [["node"], { mark: "nodedotjs", fill: "#5fa04e", glyph: "#ffffff" }],
  [["npm", "npx"], { mark: "npm", fill: "#cb3837", glyph: "#ffffff" }],
  [["pnpm", "pnpx"], { mark: "pnpm", fill: "#222222", glyph: "#f69220" }],
  [["yarn"], { mark: "yarn", fill: "#2c8ebf", glyph: "#ffffff" }],
  [["bun", "bunx"], { mark: "bun", fill: "#fbf0df", glyph: "#14151a" }],
  [["deno"], { mark: "deno", fill: "#000000", glyph: "#ffffff" }],
  [["cargo", "rustc", "rustup"], { mark: "rust", fill: "#b7410e", glyph: "#ffffff" }],
  [["go"], { mark: "go", fill: "#00add8", glyph: "#ffffff" }],
  [["ruby", "irb", "bundle", "rails", "rake"], { mark: "ruby", fill: "#cc342d", glyph: "#ffffff" }],
  [["swift", "swiftc"], { mark: "swift", fill: "#f05138", glyph: "#ffffff" }],
  [["brew"], { mark: "homebrew", fill: "#fbb040", glyph: "#2e2a24" }],
  [["tmux"], { mark: "tmux", fill: "#1bb91f", glyph: "#ffffff" }],
  [["htop"], { mark: "htop", fill: "#111111", glyph: "#6ee07a" }],
  [["linear"], { mark: "linear", fill: "#222326", glyph: "#f7f8f8" }],
  [["spotify_player", "spt"], { mark: "spotify", fill: "#121212", glyph: "#1ed760" }],
  [["slack"], { mark: "slack", fill: "#4a154b", glyph: "#ffffff" }],
  [["zsh", "bash", "sh", "fish", "nu", "dash", "ksh", "tcsh", "csh", "elvish", "xonsh", "pwsh"], { mark: "terminal" }],
  [["aider", "amp", "goose", "crush", "llm", "aichat", "mods", "qwen"], { mark: "bot" }],
  [["ssh", "mosh", "et", "autossh"], { mark: "server" }],
  [["sleep", "wait", "watch"], { mark: "hourglass" }],
  [["make", "cmake", "ninja", "xcodebuild", "gradle", "mvn", "bazel"], { mark: "hammer" }],
  [["pip", "pip3", "pipx", "uv", "poetry", "apt", "apt-get", "gem", "conda"], { mark: "package" }],
  [["pytest", "jest", "vitest", "mocha"], { mark: "flask-conical" }],
  [["yazi", "lf", "ranger", "nnn", "broot", "mc"], { mark: "folder" }],
  [["fzf", "rg", "fd", "grep", "ag"], { mark: "search" }],
  [["less", "more", "man", "bat", "glow"], { mark: "file-text" }],
  [["tail", "journalctl", "lnav"], { mark: "scroll-text" }],
  [["top", "btop", "btm", "glances", "iotop"], { mark: "gauge" }],
  [["curl", "wget", "http", "https", "xh"], { mark: "send" }],
  [["zellij", "screen"], { mark: "columns-2" }],
  [["gpg", "pass", "age", "op"], { mark: "key-round" }],
  [["usql", "duckdb"], { mark: "database" }],
  [["nano", "micro", "kak", "pico"], { mark: "text-cursor-input" }],
];
const BY_NAME = new Map(PROGRAMS.flatMap(([names, icon]) => names.map((name) => [name, icon])).reverse());

/** The icons an app needs, by the name of ZenTerm's SVG file: those `programIcon` answers, and a workspace's. */
export const ICON_MARKS = new Set([SHELL, AGENT, ...PLACES, ...BY_NAME.values()].map(({ mark }) => mark));

/**
 * The icon ZenTerm shows for a terminal: a `mark`, with its brand's `fill` and `glyph` colors when it has them. A mark with
 * a fill and no glyph keeps its own colors. `app` is the name an agent reports.
 */
export function programIcon({ app, argv = [], name }) {
  if (app) return app.toLowerCase().split(/[^a-z]+/).map((word) => BY_NAME.get(word)).find(Boolean) ?? AGENT;
  return [scriptIn(argv), lastPart(argv[0]), name].map(named).find(Boolean) ?? SHELL;
}

function named(program) {
  const name = program?.toLowerCase() ?? "";
  return BY_NAME.get(name) ?? BY_NAME.get(withoutVersion(name));
}

function scriptIn([program, ...rest]) {
  if (!INTERPRETERS.has(withoutVersion(lastPart(program).toLowerCase()))) return "";
  return lastPart(rest.find((argument) => argument && !argument.startsWith("-")));
}

function withoutVersion(name) {
  return name.replace(/[\d.]+$/, "");
}

function lastPart(path = "") {
  return path.split("/").at(-1).replace(/^-/, "");
}
