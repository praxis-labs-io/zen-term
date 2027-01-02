// Which tool float shows over the window and which keep running hidden, how one starts, and why one refuses: ported from
// `ToolFloatController.swift`, `ToolFloatLaunch.swift`, `ToolFloat.swift` and `PaneLaunchScript.swift`.

use crate::chrome::{state::Shell, terminals::Foreground};
use zenterm_core::naming::{command_name, is_interactive_shell};
use zenterm_core::notices::{Notice, NoticeVariant};
use zenterm_core::tool_float::{ConfigFloat, FloatPersistence};

/// Where a toggle runs: the added machine of the workspace in front (`None` is this server's), the name the app
/// shows for that machine, and the folder of the pane in focus.
#[derive(Clone, Debug, PartialEq)]
pub struct Place {
    pub machine: Option<String>,
    pub machine_name: String,
    pub cwd: Option<String>,
}

/// A running tool float, shown or hidden.
#[derive(Clone, Debug, PartialEq)]
pub struct Live {
    pub float: ConfigFloat,
    pub pane: i64,
    pub machine: Option<String>,
    pub anchor: Option<String>,
    /// The server terminal it runs in, once its run answers.
    pub address: Option<String>,
}

/// The float over the window, by its pane, and the tab it shows over.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct Shown {
    pub pane: i64,
    pub tab: i64,
}

/// How a new tool float's terminal starts.
#[derive(Clone, Debug, PartialEq)]
pub struct Launch {
    pub id: String,
    /// Empty for a float with no command, which runs the machine's shell.
    pub argv: Vec<String>,
    pub cwd: Option<String>,
    pub machine: Option<String>,
}

/// A float that left the screen: its pane, and the terminal to end when it does not persist.
#[derive(Clone, Debug, PartialEq)]
pub struct Hid {
    pub pane: i64,
    pub ended: Option<Live>,
}

/// What showing a float did.
#[derive(Clone, Debug, PartialEq)]
pub struct Opened {
    pub pane: i64,
    /// Set for a float that needs a new terminal.
    pub launch: Option<Launch>,
    /// The float that showed before, which this one replaces.
    pub hid: Option<Hid>,
    /// An earlier terminal of the same float, which the new one replaces.
    pub replaced: Option<Live>,
}

/// The checks a toggle waits on before it shows: a Git probe of `cwd`, then the lookup of the float's program.
#[derive(Clone, Debug, PartialEq)]
pub struct Probe {
    pub generation: u64,
    pub machine: Option<String>,
    pub cwd: Option<String>,
    pub git: bool,
    /// The float that showed before, which leaves the screen while the checks run.
    pub hid: Option<Hid>,
}

/// What a toggle asks of the window.
#[derive(Clone, Debug, PartialEq)]
pub enum Step {
    /// A toggle whose checks were still running took them back.
    Cancelled,
    Hid(Hid),
    Opened(Box<Opened>),
    Probe(Probe),
}

/// What a Git probe of a float's folder found. `Unknown` is a probe that could not run, and opens the float.
#[derive(Clone, Debug, PartialEq, Eq)]
pub enum Repo {
    Root(String),
    Outside,
    Unknown,
}

/// What a command run with no terminal answered.
#[derive(Clone, Debug, Default, PartialEq, Eq)]
pub struct Ran {
    pub code: i32,
    pub stdout: String,
    pub stderr: String,
}

/// The argv that asks Git for `folder`'s repository, in the C locale so its refusal reads the same everywhere.
pub fn repo_probe(folder: &str) -> Vec<String> {
    [
        "env",
        "LC_ALL=C",
        "git",
        "-C",
        folder,
        "rev-parse",
        "--show-toplevel",
    ]
    .map(String::from)
    .to_vec()
}

/// What `repo_probe`'s answer says, as the Mac's `GitRepo.probe` reads Git: outside only when Git says the folder is
/// not in a repository or is missing, and unknown for any other failure.
pub fn repo(answer: Option<&Ran>) -> Repo {
    let Some(ran) = answer else {
        return Repo::Unknown;
    };
    let root = ran.stdout.trim();
    if ran.code == 0 && root.starts_with('/') {
        return Repo::Root(root.to_string());
    }
    let stderr = &ran.stderr;
    let missing =
        stderr.contains("cannot change to") && stderr.contains("No such file or directory");
    if stderr.contains("not a git repository") || missing {
        Repo::Outside
    } else {
        Repo::Unknown
    }
}

/// What a toggle's checks settled.
#[derive(Clone, Debug, PartialEq)]
pub enum Settled {
    /// Another toggle came after it.
    Stale,
    Opened(Box<Opened>),
    Refused(Notice),
}

#[derive(Clone, Debug, PartialEq)]
struct Pending {
    float: ConfigFloat,
    place: Place,
    cwd: Option<String>,
    generation: u64,
}

/// The window's tool floats: the one shown, every one still running, and a toggle waiting on its checks.
#[derive(Debug, Default)]
pub struct ToolFloats {
    live: Vec<Live>,
    shown: Option<Shown>,
    pending: Option<Pending>,
    generation: u64,
}

impl ToolFloats {
    pub fn shown(&self) -> Option<Shown> {
        self.shown
    }

    /// The running float in `pane`.
    pub fn live(&self, pane: i64) -> Option<&Live> {
        self.live.iter().find(|live| live.pane == pane)
    }

    /// The float shown now.
    pub fn shown_live(&self) -> Option<&Live> {
        self.shown.and_then(|shown| self.live(shown.pane))
    }

    /// Whether the float `id` runs hidden, which its toolbar button marks with a dot.
    pub fn runs_hidden(&self, id: &str) -> bool {
        let shown = self.shown.map(|shown| shown.pane);
        let mut live = self.live.iter();
        live.any(|live| live.float.id == id && Some(live.pane) != shown)
    }

    /// Whether the float `id` shows now.
    pub fn shows(&self, id: &str) -> bool {
        self.shown_live().is_some_and(|live| live.float.id == id)
    }

    /// Every running float.
    pub fn all(&self) -> &[Live] {
        &self.live
    }

    /// Notes the terminal float `pane` runs in.
    pub fn started(&mut self, pane: i64, address: String) -> bool {
        let live = self.live.iter_mut().find(|live| live.pane == pane);
        live.map(|live| live.address = Some(address)).is_some()
    }

    /// Shows or hides `float` over `tab`, as the Mac's `ToolFloatController.toggle` decides. `mint` gives a new pane.
    pub fn toggle(
        &mut self,
        float: &ConfigFloat,
        place: Place,
        tab: i64,
        mint: &mut dyn FnMut() -> i64,
    ) -> Step {
        if self
            .pending
            .as_ref()
            .is_some_and(|p| p.float.id == float.id)
        {
            self.cancel();
            return Step::Cancelled;
        }
        if self.shows(&float.id) {
            return self.hide().map_or(Step::Cancelled, Step::Hid);
        }
        self.cancel();
        let cwd = match place.machine {
            None => float.dir.clone().or_else(|| place.cwd.clone()),
            Some(_) => place.cwd.clone(),
        };
        let resolves = float.requires_git_repo || float.persist == FloatPersistence::Directory;
        let checks = place.machine.is_some() && program(&float.command).is_some();
        if !resolves
            && (!checks
                || self
                    .reusable(float, None, place.machine.as_deref())
                    .is_some())
        {
            return Step::Opened(Box::new(self.open(float, &place, cwd, None, tab, mint)));
        }
        let hid = self.hide();
        self.generation += 1;
        self.pending = Some(Pending {
            float: float.clone(),
            place: place.clone(),
            cwd: cwd.clone(),
            generation: self.generation,
        });
        Step::Probe(Probe {
            generation: self.generation,
            machine: place.machine,
            cwd,
            git: resolves,
            hid,
        })
    }

    /// The lookup a toggle's checks run once its Git probe answers `repo`, or `None` when it needs none: only another
    /// machine's float checks its program, as on the Mac, and a kept float needs no check.
    pub fn lookup(&self, generation: u64, repo: &Repo) -> Option<Vec<String>> {
        let pending = self
            .pending
            .as_ref()
            .filter(|p| p.generation == generation)?;
        let anchor = anchor(&pending.float, pending.cwd.as_deref(), repo);
        let machine = pending.place.machine.as_deref();
        if machine.is_none()
            || self
                .reusable(&pending.float, anchor.as_deref(), machine)
                .is_some()
        {
            return None;
        }
        lookup(&pending.float.command)
    }

    /// Settles the toggle `generation` once its checks answer, opening it over `tab`, the tab in front by then:
    /// `installed` is `None` when the lookup could not run or none ran. A missing program comes before a folder that
    /// is not a Git repository, as `ToolFloatLaunch.outcome`.
    pub fn settle(
        &mut self,
        generation: u64,
        repo: Repo,
        installed: Option<bool>,
        tab: i64,
        mint: &mut dyn FnMut() -> i64,
    ) -> Settled {
        let Some(pending) = self.pending.take_if(|p| p.generation == generation) else {
            return Settled::Stale;
        };
        let Pending {
            float, place, cwd, ..
        } = pending;
        if installed == Some(false)
            && let Some(refusal) = missing_refusal(&float.command, &place.machine_name)
        {
            return Settled::Refused(refusal);
        }
        if float.requires_git_repo && repo == Repo::Outside {
            let pinned = place
                .machine
                .is_none()
                .then_some(float.dir.as_deref())
                .flatten();
            return Settled::Refused(git_refusal(&float.title, pinned));
        }
        let anchor = anchor(&float, cwd.as_deref(), &repo);
        Settled::Opened(Box::new(self.open(&float, &place, cwd, anchor, tab, mint)))
    }

    /// Takes back a toggle whose checks still run.
    pub fn cancel(&mut self) {
        if self.pending.take().is_some() {
            self.generation += 1;
        }
    }

    /// Takes the shown float off the screen. One that does not persist ends.
    pub fn hide(&mut self) -> Option<Hid> {
        let shown = self.shown.take()?;
        let at = self.live.iter().position(|live| live.pane == shown.pane)?;
        let ended = (self.live[at].float.persist == FloatPersistence::Ephemeral)
            .then(|| self.live.remove(at));
        Some(Hid {
            pane: shown.pane,
            ended,
        })
    }

    /// Ends the float in `pane`, shown or hidden, as its header's Close does.
    pub fn end(&mut self, pane: i64) -> Option<Live> {
        if self.shown.is_some_and(|shown| shown.pane == pane) {
            self.shown = None;
        }
        let at = self.live.iter().position(|live| live.pane == pane)?;
        Some(self.live.remove(at))
    }

    /// Drops the floats the config no longer names, as `ToolFloatController.prune` matches them by id, and answers
    /// the running ones to end.
    pub fn prune(&mut self, ids: &[&str]) -> Vec<Live> {
        if self
            .pending
            .as_ref()
            .is_some_and(|p| !ids.contains(&p.float.id.as_str()))
        {
            self.cancel();
        }
        if self
            .shown_live()
            .is_some_and(|live| !ids.contains(&live.float.id.as_str()))
        {
            self.shown = None;
        }
        let (kept, gone) = std::mem::take(&mut self.live)
            .into_iter()
            .partition(|live| ids.contains(&live.float.id.as_str()));
        self.live = kept;
        gone
    }

    fn reusable(
        &self,
        float: &ConfigFloat,
        anchor: Option<&str>,
        machine: Option<&str>,
    ) -> Option<usize> {
        if float.persist == FloatPersistence::Ephemeral {
            return None;
        }
        let at = self
            .live
            .iter()
            .position(|live| live.float.id == float.id)?;
        let live = &self.live[at];
        let same = live.machine.as_deref() == machine
            && live.float.command == float.command
            && live.float.dir == float.dir
            && (float.persist != FloatPersistence::Directory || live.anchor.as_deref() == anchor);
        same.then_some(at)
    }

    fn open(
        &mut self,
        float: &ConfigFloat,
        place: &Place,
        cwd: Option<String>,
        anchor: Option<String>,
        tab: i64,
        mint: &mut dyn FnMut() -> i64,
    ) -> Opened {
        let hid = self.hide();
        let machine = place.machine.clone();
        if let Some(at) = self.reusable(float, anchor.as_deref(), machine.as_deref()) {
            self.live[at].float = float.clone();
            let pane = self.live[at].pane;
            self.shown = Some(Shown { pane, tab });
            return Opened {
                pane,
                launch: None,
                hid,
                replaced: None,
            };
        }
        let at = self.live.iter().position(|live| live.float.id == float.id);
        let replaced = at.map(|at| self.live.remove(at));
        let pane = mint();
        self.live.push(Live {
            float: float.clone(),
            pane,
            machine: machine.clone(),
            anchor,
            address: None,
        });
        self.shown = Some(Shown { pane, tab });
        let argv = login_argv(&|_| float.command.clone());
        Opened {
            pane,
            launch: Some(Launch {
                id: float.id.clone(),
                argv,
                cwd,
                machine,
            }),
            hid,
            replaced,
        }
    }
}

/// The folder a `persist:dir` float is kept for: its repository's root, else its folder.
fn anchor(float: &ConfigFloat, cwd: Option<&str>, repo: &Repo) -> Option<String> {
    if float.persist != FloatPersistence::Directory {
        return None;
    }
    match repo {
        Repo::Root(root) => Some(root.clone()),
        _ => cwd.map(standardized),
    }
}

fn standardized(path: &str) -> String {
    let mut parts: Vec<&str> = vec![];
    for part in path.split('/') {
        match part {
            "" | "." => {}
            ".." => {
                parts.pop();
            }
            part => parts.push(part),
        }
    }
    let joined = parts.join("/");
    if path.starts_with('/') {
        format!("/{joined}")
    } else {
        joined
    }
}

/// The refusal of a `git:true` float outside a repository. `pinned` is its `dir:` on this machine.
pub fn git_refusal(title: &str, pinned: Option<&str>) -> Notice {
    let message = match pinned {
        Some(dir) => format!("This tool float is pinned to {dir}, which isn't a Git repository."),
        None => "This needs a Git repository. Run `git init` here, or open a folder that has one."
            .into(),
    };
    Notice {
        variant: NoticeVariant::Info,
        title: title.into(),
        message,
    }
}

/// The program a command runs, when the shell need not read it: its first word, made of plain characters and not a
/// flag. `None` for a command that sets its own environment, such as `PATH=`, or one the shell expands.
pub fn program(command: &str) -> Option<&str> {
    let word = command.split_whitespace().next()?;
    let plain = |c: char| c.is_ascii_alphanumeric() || "-_./+@%:,".contains(c);
    (word.chars().all(plain) && !word.starts_with('-')).then_some(word)
}

/// The programs a tool float's chip may draw, in the Mac's `ToolFloat.header` order: the one in `front` unless it is
/// a prompt, then the one its command starts, unless a prompt is in front because the command is done.
pub fn chip_programs(front: Option<&Foreground>, command: &str) -> [Option<String>; 2] {
    let argv = front.map_or(&[][..], |front| front.argv.as_slice());
    let prompt = is_interactive_shell(argv);
    let running = (!prompt).then(|| command_name(argv)).flatten();
    let launching = (!prompt).then(|| program(command)).flatten();
    [running, launching.map(str::to_string)]
}

/// The Mac's `ToolFloatLaunch` notice for a command whose program `machine` does not have, `None` for a command whose
/// program the shell must read.
pub fn missing_refusal(command: &str, machine: &str) -> Option<Notice> {
    let program = program(command)?;
    let name = program.rsplit('/').next().unwrap_or(program);
    Some(Notice {
        variant: NoticeVariant::Warning,
        title: format!("{name} Isn't on {machine}"),
        message: format!("Install it on {machine} to use it in this workspace."),
    })
}

// What a shell exits with for a command it cannot find.
const NOT_FOUND: i32 = 127;

/// The lookup to run once `live`'s terminal ended with `exit`: only for this machine's float, whose program nothing
/// checked before it opened, and only for the shell's not-found code, since a program can exit with it too.
pub fn exit_lookup(live: &Live, exit: Option<i32>) -> Option<Vec<String>> {
    (live.machine.is_none() && exit == Some(NOT_FOUND))
        .then(|| lookup(&live.float.command))
        .flatten()
}

/// Whether a lookup's answer says the program is missing; one that could not run says nothing.
pub fn says_missing(answer: Option<&Ran>) -> bool {
    answer.is_some_and(|ran| ran.code != 0)
}

/// The login shell argv that finds a command's program on its machine, as the float's own shell would.
pub fn lookup(command: &str) -> Option<Vec<String>> {
    let program = program(command)?;
    Some(login_argv(&|csh| {
        format!("{} {program}", if csh { "which" } else { "command -v" })
    }))
}

// A shell that rejects sh syntax reads nothing of its own, so /bin/sh runs the script there.
const UNSCRIPTED_SHELLS: &str = "nu|elvish|xonsh|pwsh|ion|rc";

// `loginsh` is what a `.login` tests for a login, and csh expands a line's aliases before the line runs.
const CSH_LOGIN: &str = "set loginsh
if ( -r /etc/csh.cshrc ) source /etc/csh.cshrc
if ( -r /etc/csh.login ) source /etc/csh.login
if ( $?tcsh && -r ~/.tcshrc ) then
source ~/.tcshrc
else if ( -r ~/.cshrc ) then
source ~/.cshrc
endif
if ( -r ~/.login ) source ~/.login
";

/// The argv that runs `script(csh)` in the account's login shell, which `$SHELL` names on the machine it runs on, as
/// `PaneLaunchScript.loginArgv(in: unreportedLoginShell)`: Linux knows no machine's shell before it runs there.
pub fn login_argv(script: &dyn Fn(bool) -> String) -> Vec<String> {
    let quoted = |text: String| format!("'{}'", text.replace('\'', r"'\''"));
    let csh = format!("-f -c {}", quoted(format!("{CSH_LOGIN}{}", script(true))));
    let other = format!("-l -i -c {}", quoted(script(false)));
    let line = format!(
        r#"case "${{SHELL##*/}}" in csh|tcsh) exec "$SHELL" {csh};; fish) exec "$SHELL" {other};; {UNSCRIPTED_SHELLS}) __zen_sh=/bin/sh;; *) __zen_sh=${{SHELL:-/bin/sh}};; esac; exec "$__zen_sh" {other}"#
    );
    vec!["/bin/sh".into(), "-c".into(), line]
}

impl Shell {
    /// Shows or hides the config's float `id` over the tab in front, from the tab's session folder. `None` for an id
    /// the config does not name.
    pub fn toggle_tool(&mut self, id: &str) -> Option<Step> {
        let float = self
            .config
            .floats
            .iter()
            .find(|k| k.float.id == id)?
            .float
            .clone();
        let (space, page) = (self.space(), self.page());
        let place = Place {
            machine: space.machine.as_ref().map(|machine| machine.id.clone()),
            machine_name: self.machine_title(space.machine.as_ref()),
            cwd: Some(
                page.session_folder()
                    .map_or_else(|| space.workspace.folder.clone(), str::to_string),
            ),
        };
        let tab = space.active();
        let step = self
            .tools
            .toggle(&float, place, tab, &mut || self.ids.next());
        if matches!(step, Step::Opened(_) | Step::Probe(_)) {
            self.hide_page_float()
        }
        Some(step)
    }

    /// Settles the toggle `generation` once its checks answer over the tab in front, as the Mac shows it over the
    /// tab in front when its probe answers.
    pub fn settle_tool(&mut self, generation: u64, repo: Repo, installed: Option<bool>) -> Settled {
        let tab = self.space().active();
        let settled = self
            .tools
            .settle(generation, repo, installed, tab, &mut || self.ids.next());
        if matches!(settled, Settled::Opened(_)) {
            self.hide_page_float()
        }
        settled
    }

    /// Takes the tool float off the screen once the tab under it changed or a pane float took its place, as the Mac
    /// hides it for a tab change and a float shown over it.
    pub fn settle_tool_float(&mut self) -> Option<Hid> {
        let shown = self.tools.shown()?;
        let moved = shown.tab != self.space().active() || self.page().floating.is_some();
        moved.then(|| self.tools.hide()).flatten()
    }

    fn hide_page_float(&mut self) {
        let page = self.page_mut();
        if let Some(id) = page.floating {
            page.hide(id)
        }
    }
}

#[cfg(test)]
#[path = "tool_floats_tests.rs"]
mod tests;
