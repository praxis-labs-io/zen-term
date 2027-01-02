// The sidebar's sections, one per machine, and what opens a workspace in one.

use super::sidebar::MachineFilter;
use crate::chrome::state::{Machine, Shell};
use crate::features::machines::offline_gate::OfflineAction;
use crate::sync::Reach;
use zenterm_core::layout::Workspace;

// The Mac's `MachineWorkspaces.unknownHome`, for a machine whose server reports no home.
const UNKNOWN_HOME: &str = "/";

/// A machine the server lists.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Listed {
    pub machine: Machine,
    pub reach: Reach,
    /// Its home folder, when its server reports one.
    pub home: Option<String>,
    /// A newer app wrote its layout document, so this app writes none of its workspaces.
    pub newer_layout: bool,
}

/// One machine's part of the sidebar, with its workspaces as indexes into `spaces`.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Section {
    /// `None` is the server this app connects to.
    pub machine: Option<Machine>,
    /// The name it shows, from `Shell::machine_title`.
    pub title: String,
    /// False for a machine that is not connected now, or whose layout a newer app wrote: it opens no workspace.
    pub opens: bool,
    pub reach: Reach,
    pub rows: Vec<usize>,
}

impl Section {
    pub fn name(&self) -> &str {
        &self.title
    }

    pub fn id(&self) -> Option<&str> {
        self.machine.as_ref().map(|machine| machine.id.as_str())
    }

    /// The label of its add button.
    pub fn add_label(&self) -> String {
        match &self.machine {
            Some(_) => format!("New workspace on {}", self.title),
            None => "New workspace".into(),
        }
    }
}

/// Why a workspace did not open or a tool float did not show, in the Mac's words.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Refusal {
    pub title: String,
    pub message: String,
    /// The offline machine's id and the change, when the offline gate refused it, which throttle its notice.
    pub offline: Option<(String, OfflineAction)>,
}

impl Refusal {
    fn newer_layout(machine: &str) -> Self {
        Self {
            title: "Workspace Not Opened".into(),
            message: format!("Update ZenTerm to open workspaces on {machine}."),
            offline: None,
        }
    }

    fn not_connected(machine: &str) -> Self {
        Self {
            title: "Workspace Not Opened".into(),
            message: format!("{machine} isn't connected."),
            offline: None,
        }
    }
}

impl Shell {
    /// The name `machine` shows in the sidebar and the agent picker: its display name, else its server's name.
    /// `None` is the server this app connects to. Messages, addresses and `zen` keep the server's name.
    pub fn machine_title(&self, machine: Option<&Machine>) -> String {
        let id = machine.map(|m| m.id.as_str());
        self.appearances.title(id, machine.map(|m| m.name.as_str()))
    }

    /// One section per machine, each with its workspaces in order.
    pub fn sections(&self) -> Vec<Section> {
        let sections = self.order().sections.into_iter();
        sections
            .map(|section| {
                let id = section.machine.as_deref();
                let listed = id.map(|id| self.machines.iter().find(|l| l.machine.id == id));
                let machine = id.and_then(|id| self.machine(id)).cloned();
                let rows = section.entries.iter().filter_map(|entry| entry.id());
                Section {
                    rows: rows.map(|at| at as usize).collect(),
                    opens: self.refusal(id).is_none(),
                    reach: listed
                        .map_or(Reach::Connected, |l| l.map_or(Reach::Offline, |l| l.reach)),
                    title: self.machine_title(machine.as_ref()),
                    machine,
                }
            })
            .collect()
    }

    fn machine(&self, id: &str) -> Option<&Machine> {
        let listed = self.machines.iter().map(|listed| &listed.machine);
        let named = self.spaces.iter().filter_map(|s| s.machine.as_ref());
        listed.chain(named).find(|machine| machine.id == id)
    }

    /// Takes the server's machines, renames their workspaces' machines, and keeps each machine's workspaces together.
    pub fn list_machines(&mut self, machines: Vec<Listed>) {
        for space in &mut self.spaces {
            let Some(machine) = &mut space.machine else {
                continue;
            };
            if let Some(listed) = machines.iter().find(|l| l.machine.id == machine.id) {
                machine.name = listed.machine.name.clone()
            }
        }
        self.machines = machines;
        self.settle_filter();
    }

    /// The machine New Workspace opens on: the picked machine's, else the active workspace's.
    pub fn new_workspace_machine(&self) -> Option<String> {
        match &self.filter {
            MachineFilter::Local => None,
            MachineFilter::Peer(id) => Some(id.clone()),
            MachineFilter::All => self.space().machine.as_ref().map(|m| m.id.clone()),
        }
    }

    fn refusal(&self, machine: Option<&str>) -> Option<Refusal> {
        let id = machine?;
        let listed = self.machines.iter().find(|l| l.machine.id == id);
        let name = self.machine(id).map_or(id, |m| m.name.as_str());
        match listed {
            Some(listed) if listed.newer_layout => Some(Refusal::newer_layout(name)),
            Some(listed) if listed.reach == Reach::Connected => None,
            _ => Some(Refusal::not_connected(name)),
        }
    }

    /// The home folder of `machine`, `None` being the server this app connects to. `None` for a machine that is
    /// not listed or lists no home.
    pub fn home(&self, machine: Option<&str>) -> Option<String> {
        let Some(id) = machine else {
            return Some(self.folder.clone());
        };
        let listed = self.machines.iter().find(|l| l.machine.id == id)?;
        listed.home.clone()
    }

    /// The folder a new tab in workspace `space` starts in, as the Mac's `WorkspaceController.newTabCWD` with its
    /// default config: a configured workspace's folder, else its machine's home, else its folder while that home
    /// is unknown.
    pub fn new_tab_folder(&self, space: usize) -> String {
        let space = &self.spaces[space];
        if space.workspace.configured {
            return space.workspace.folder.clone();
        }
        self.home(space.machine.as_ref().map(|machine| machine.id.as_str()))
            .unwrap_or_else(|| space.workspace.folder.clone())
    }

    /// Opens a workspace on `machine`, in its home folder, and selects it. `None` is the server this app connects
    /// to. A machine that is not connected, or whose layout a newer app wrote, opens nothing.
    pub fn open_workspace(&mut self, machine: Option<&str>) -> Result<(), Refusal> {
        if let Some(refusal) = self.refusal(machine) {
            return Err(refusal);
        }
        let folder = self.home(machine).unwrap_or_else(|| UNKNOWN_HOME.into());
        let listed = machine.and_then(|id| self.machines.iter().find(|l| l.machine.id == id));
        let owner = listed.map(|listed| listed.machine.clone());
        let workspace = Workspace {
            key: gtk4::glib::uuid_string_random().parse().unwrap(),
            folder,
            configured: false,
            name: None,
            pinned_name: None,
            worktree: None,
            tabs: vec![],
        };
        self.selected = self.add(workspace, owner);
        self.show_selected();
        Ok(())
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::chrome::{state::Effect, terminals::TerminalReports};
    use crate::features::{agents::attention::AttentionTracker, tabs::names::Names};
    use zenterm_core::{
        commands::CommandId as C,
        keymap::KeyAction as Action,
        layout::{LayoutDocument, Worktree},
        panes::PaneRect,
    };

    fn workspace(name: &str) -> Workspace {
        Workspace {
            key: gtk4::glib::uuid_string_random().parse().unwrap(),
            folder: "/work".into(),
            configured: false,
            name: Some(name.into()),
            pinned_name: None,
            worktree: None,
            tabs: vec![],
        }
    }
    fn machine(name: &str) -> Machine {
        Machine {
            id: format!("core-{name}"),
            name: name.into(),
        }
    }
    fn listed(name: &str, connected: bool) -> Listed {
        Listed {
            machine: machine(name),
            reach: if connected {
                Reach::Connected
            } else {
                Reach::Offline
            },
            home: Some(format!("/home/{name}")),
            newer_layout: false,
        }
    }
    fn shell() -> Shell {
        let doc = LayoutDocument {
            core: None,
            workspaces: vec![workspace("notes"), workspace("site")],
        };
        let mut shell = Shell::load(doc, "/work".into());
        let air = vec![workspace("film"), workspace("web")];
        shell.reconcile(Some(machine("air")), air);
        shell
    }
    fn run(shell: &mut Shell, action: Action) -> Effect {
        shell.dispatch(action, PaneRect::new(0., 0., 1200., 900.))
    }
    fn new_workspace(shell: &mut Shell) -> Effect {
        run(shell, Action::Command(C::NewWorkspace))
    }
    fn select(shell: &mut Shell, name: &str) {
        let at = (0..shell.spaces.len()).find(|&i| title(shell, i) == name);
        shell.selected = at.unwrap()
    }
    fn outline(shell: &Shell) -> Vec<(String, Vec<String>)> {
        let sections = shell.sections().into_iter();
        sections
            .map(|section| {
                let rows = section.rows.iter().map(|&i| title(shell, i));
                (section.name().to_string(), rows.collect())
            })
            .collect()
    }
    fn title(shell: &Shell, index: usize) -> String {
        let (reports, attention) = (TerminalReports::default(), AttentionTracker::default());
        Names::new(&reports, &attention).workspace(&shell.spaces[index])
    }
    fn names(rows: &[&str]) -> Vec<String> {
        rows.iter().map(|row| row.to_string()).collect()
    }
    fn tiles(shell: &Shell) -> Vec<String> {
        shell.tiles().into_iter().map(|tile| tile.name).collect()
    }

    #[test]
    fn a_new_workspace_here_joins_this_machines_section_with_its_one_heading() {
        let mut shell = shell();
        select(&mut shell, "notes");
        assert_eq!(new_workspace(&mut shell), Effect::Render);
        assert_eq!(
            outline(&shell),
            [
                ("This Machine".into(), names(&["notes", "site", "work"])),
                ("air".into(), names(&["film", "web"])),
            ]
        );
        let flat: Vec<usize> = shell.sections().into_iter().flat_map(|s| s.rows).collect();
        assert_eq!(flat, shell.visible());
        assert_eq!(title(&shell, shell.selected), "work");
        assert!(shell.space().machine.is_none());
    }

    #[test]
    fn an_added_workspace_is_found_even_when_its_key_is_already_shown() {
        let mut shell = shell();
        let mut copy = workspace("copy");
        copy.key = shell.spaces[0].workspace.key;
        let at = shell.add_workspace(copy);
        assert_eq!(title(&shell, at), "copy");
    }

    #[test]
    fn a_list_that_starts_interleaved_shows_each_machine_once() {
        let mut shell = shell();
        shell.spaces.swap(1, 2);
        select(&mut shell, "site");
        shell.list_machines(vec![listed("air", true)]);
        assert_eq!(
            outline(&shell),
            [
                ("This Machine".into(), names(&["notes", "site"])),
                ("air".into(), names(&["film", "web"])),
            ]
        );
        assert_eq!(title(&shell, shell.selected), "site");
    }

    fn showing(shell: &Shell) -> String {
        title(shell, shell.selected)
    }

    #[test]
    fn stepping_follows_the_sidebar_and_stays_in_the_picked_machine() {
        let mut shell = shell();
        shell.spaces.swap(1, 2);
        select(&mut shell, "notes");
        let mut step = |command| {
            run(&mut shell, Action::Command(command));
            showing(&shell)
        };
        let down: Vec<_> = (0..4).map(|_| step(C::NextWorkspace)).collect();
        assert_eq!(down, ["site", "film", "web", "notes"]);
        assert_eq!(step(C::PrevWorkspace), "web");
        run(&mut shell, Action::SelectMachine(1));
        run(&mut shell, Action::Command(C::NextWorkspace));
        assert_eq!(showing(&shell), "site");
        run(&mut shell, Action::Command(C::NextWorkspace));
        assert_eq!(showing(&shell), "notes");
    }

    #[test]
    fn a_move_takes_the_worktrees_along_keeps_the_selection_and_changes_one_machines_layout() {
        let mut shell = shell();
        let branch = Workspace {
            worktree: Some(Worktree {
                parent_title: "notes".into(),
                parent_folder: "/notes".into(),
                name: "branch".into(),
            }),
            ..workspace("branch")
        };
        shell.spaces[0].workspace.configured = true;
        shell.spaces[0].workspace.folder = "/notes".into();
        shell.add_workspace(branch);
        let air = shell.workspaces_of(Some("core-air"));
        select(&mut shell, "notes");
        assert_eq!(outline(&shell)[0].1, names(&["notes", "branch", "site"]));
        run(&mut shell, Action::Command(C::MoveWorkspaceDown));
        assert_eq!(outline(&shell)[0].1, names(&["site", "notes", "branch"]));
        assert_eq!(showing(&shell), "notes");
        run(&mut shell, Action::Command(C::MoveWorkspaceDown));
        assert_eq!(outline(&shell)[0].1, names(&["site", "notes", "branch"]));
        run(&mut shell, Action::Command(C::MoveWorkspaceUp));
        assert_eq!(outline(&shell)[0].1, names(&["notes", "branch", "site"]));
        assert_eq!(shell.workspaces_of(Some("core-air")), air);
    }

    #[test]
    fn a_closed_workspaces_neighbor_on_its_machine_shows() {
        let mut shell = shell();
        select(&mut shell, "site");
        run(&mut shell, Action::Command(C::CloseWorkspace));
        assert_eq!(showing(&shell), "notes");
        select(&mut shell, "web");
        let film = shell.workspaces_of(Some("core-air")).remove(0);
        let left = shell.reconcile(Some(machine("air")), vec![film]);
        assert_eq!(left.released.len(), 1);
        assert_eq!(showing(&shell), "film");
        shell.forget("core-air");
        assert_eq!(showing(&shell), "notes");
    }

    #[test]
    fn a_new_tab_opens_in_a_configured_workspaces_folder_else_its_machines_home_else_its_folder() {
        let at = |folder: &str, configured: bool, name: &str| Workspace {
            folder: folder.into(),
            configured,
            ..workspace(name)
        };
        let doc = LayoutDocument {
            core: None,
            workspaces: vec![
                at("/srv/notes", false, "notes"),
                at("/srv/site", true, "site"),
            ],
        };
        let mut shell = Shell::load(doc, "/work".into());
        shell.reconcile(Some(machine("air")), vec![at("/srv/film", false, "film")]);
        shell.reconcile(Some(machine("box")), vec![at("/srv/box", false, "crate")]);
        shell.list_machines(vec![listed("air", true)]);
        let mut new_tab_in = |name: &str| {
            select(&mut shell, name);
            assert_eq!(run(&mut shell, Action::Command(C::NewTab)), Effect::Render);
            let page = shell.page();
            page.terminals[&page.focus].cwd.clone()
        };
        assert_eq!(new_tab_in("notes").as_deref(), Some("/work"));
        assert_eq!(new_tab_in("site").as_deref(), Some("/srv/site"));
        assert_eq!(new_tab_in("film").as_deref(), Some("/home/air"));
        assert_eq!(new_tab_in("crate").as_deref(), Some("/srv/box"));
    }

    #[test]
    fn a_new_workspace_opens_on_the_active_workspaces_machine_in_its_home() {
        let mut shell = shell();
        shell.list_machines(vec![listed("air", true)]);
        select(&mut shell, "film");
        assert_eq!(new_workspace(&mut shell), Effect::Render);
        let space = shell.space();
        assert_eq!(space.machine, Some(machine("air")));
        assert_eq!(space.workspace.folder, "/home/air");
        assert_eq!(shell.workspaces_of(Some("core-air")).len(), 3);
        assert_eq!(shell.workspaces_of(None).len(), 2);
    }

    #[test]
    fn a_listed_machine_with_no_workspace_has_a_tile_and_a_section_and_gets_the_first() {
        let mut shell = shell();
        shell.list_machines(vec![listed("air", true), listed("book", true)]);
        assert_eq!(tiles(&shell), ["All", "This Machine", "air", "book"]);
        assert_eq!(outline(&shell)[2], ("book".into(), vec![]));
        select(&mut shell, "notes");
        assert_eq!(run(&mut shell, Action::SelectMachine(3)), Effect::Render);
        assert_eq!(shell.filter, MachineFilter::Peer("core-book".into()));
        assert_eq!(title(&shell, shell.selected), "notes");
        shell.show_selected();
        assert_eq!(run(&mut shell, Action::Command(C::NewTab)), Effect::Render);
        assert_eq!(title(&shell, shell.selected), "notes");
        assert_eq!(shell.space().tabs.order().len(), 2);
        assert_eq!(shell.filter, MachineFilter::Peer("core-book".into()));
        assert_eq!(new_workspace(&mut shell), Effect::Render);
        assert_eq!(shell.space().machine, Some(machine("book")));
        assert_eq!(shell.space().workspace.folder, "/home/book");
        assert_eq!(shell.filter, MachineFilter::Peer("core-book".into()));
        assert_eq!(
            run(&mut shell, Action::Command(C::NextMachine)),
            Effect::Render
        );
        assert_eq!(shell.filter, MachineFilter::All);
    }

    #[test]
    fn a_picked_empty_machine_gives_way_to_a_workspace_shown_elsewhere_and_selects_one_that_arrives()
     {
        let mut shell = shell();
        shell.list_machines(vec![listed("air", true), listed("book", true)]);
        select(&mut shell, "notes");
        run(&mut shell, Action::SelectMachine(3));
        let film = (0..shell.spaces.len()).find(|&i| title(&shell, i) == "film");
        let film = shell.spaces[film.unwrap()].active();
        let pane = shell
            .spaces
            .iter()
            .find_map(|s| s.pages.get(&film))
            .unwrap()
            .focus;
        assert!(shell.reveal(pane));
        assert_eq!(shell.filter, MachineFilter::All);
        run(&mut shell, Action::SelectMachine(3));
        shell.reconcile(Some(machine("book")), vec![workspace("draft")]);
        shell.show_selected();
        assert_eq!(shell.filter, MachineFilter::Peer("core-book".into()));
        assert_eq!(title(&shell, shell.selected), "draft");
    }

    #[test]
    fn an_offline_machine_keeps_its_tile_and_heading_and_refuses_a_new_workspace() {
        let mut shell = shell();
        shell.list_machines(vec![listed("air", true), listed("book", false)]);
        assert_eq!(tiles(&shell), ["All", "This Machine", "air", "book"]);
        let book = &shell.sections()[2];
        assert_eq!((book.name(), book.opens), ("book", false));
        assert_eq!(run(&mut shell, Action::SelectMachine(3)), Effect::Render);
        let before = shell.spaces.len();
        assert_eq!(
            new_workspace(&mut shell),
            Effect::Refused(Refusal {
                title: "Workspace Not Opened".into(),
                message: "book isn't connected.".into(),
                offline: None,
            })
        );
        assert_eq!(shell.spaces.len(), before);
        shell.list_machines(vec![listed("air", true)]);
        assert_eq!(tiles(&shell), ["All", "This Machine", "air"]);
        assert_eq!(shell.filter, MachineFilter::All);
    }

    #[test]
    fn a_machine_whose_layout_is_newer_shows_no_add_button_and_refuses_a_new_workspace() {
        let mut shell = shell();
        let mut book = listed("book", true);
        book.newer_layout = true;
        shell.list_machines(vec![listed("air", true), book]);
        let book = &shell.sections()[2];
        assert_eq!((book.name(), book.opens), ("book", false));
        assert_eq!(run(&mut shell, Action::SelectMachine(3)), Effect::Render);
        let before = shell.spaces.len();
        assert_eq!(
            new_workspace(&mut shell),
            Effect::Refused(Refusal {
                title: "Workspace Not Opened".into(),
                message: "Update ZenTerm to open workspaces on book.".into(),
                offline: None,
            })
        );
        assert_eq!(shell.spaces.len(), before);
    }

    #[test]
    fn a_renamed_machine_shows_its_new_name_on_its_tile_heading_and_add_button() {
        let mut shell = shell();
        shell.list_machines(vec![listed("air", true)]);
        let mut renamed = listed("air", true);
        renamed.machine.name = "book".into();
        shell.list_machines(vec![renamed]);
        assert_eq!(tiles(&shell), ["All", "This Machine", "book"]);
        let air = &shell.sections()[1];
        assert_eq!(air.name(), "book");
        assert_eq!(air.add_label(), "New workspace on book");
        assert_eq!(shell.spaces[2].machine.as_ref().unwrap().name, "book");
    }

    #[test]
    fn a_display_name_shows_on_tiles_headings_and_add_buttons_and_clearing_it_brings_the_default_back()
     {
        let mut shell = shell();
        shell.list_machines(vec![listed("air", true)]);
        shell.appearances.set_name(Some("core-air"), "Air");
        shell.appearances.set_name(None, "Desk");
        assert_eq!(tiles(&shell), ["All", "Desk", "Air"]);
        let sections = shell.sections();
        assert_eq!((sections[0].name(), sections[1].name()), ("Desk", "Air"));
        assert_eq!(sections[1].add_label(), "New workspace on Air");
        assert_eq!(shell.spaces[2].machine.as_ref().unwrap().name, "air");
        shell.appearances.set_name(Some("core-air"), " ");
        shell.appearances.set_name(None, "");
        assert_eq!(tiles(&shell), ["All", "This Machine", "air"]);
    }

    #[test]
    fn a_display_name_survives_a_server_rename_and_shows_while_its_machine_is_offline() {
        let mut shell = shell();
        shell.appearances.set_name(Some("core-air"), "Air");
        shell.appearances.set_name(Some("core-book"), "Book");
        let mut renamed = listed("air", true);
        renamed.machine.name = "omakase-air".into();
        shell.list_machines(vec![renamed, listed("book", false)]);
        assert_eq!(tiles(&shell), ["All", "This Machine", "Air", "Book"]);
        assert_eq!(
            shell.spaces[2].machine.as_ref().unwrap().name,
            "omakase-air"
        );
        assert_eq!(run(&mut shell, Action::SelectMachine(3)), Effect::Render);
        assert_eq!(
            new_workspace(&mut shell),
            Effect::Refused(Refusal {
                title: "Workspace Not Opened".into(),
                message: "book isn't connected.".into(),
                offline: None,
            })
        );
    }
}
