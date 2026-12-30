// One layout document per machine: what each server holds, what the app shows of it, and the merged write of the app's edits.

use std::collections::{HashMap, HashSet};
use zenterm_core::layout::{
    DOCUMENT_NAME, LayoutDocument, LayoutUnreadableError, ServerIds, WRITE_RETRIES, Workspace,
    merge_layouts,
};

/// A machine by its server's permanent id. `None` is the server this app connects to.
pub type Machine = Option<String>;

/// A layout document as its server holds it.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Stored {
    /// `None` when the server has no document.
    pub json: Option<Vec<u8>>,
    pub version: u64,
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub enum WriteError {
    /// Another writer moved the document past the version the write named.
    Conflict,
    Failed(String),
}

/// The servers' layout documents. Each call blocks until its server answers.
pub trait Documents {
    fn read(&self, machine: Option<&str>) -> Result<Stored, String>;
    /// Replaces the document if it is still at `version`, and answers the new version.
    fn write(&self, machine: Option<&str>, json: &[u8], version: u64) -> Result<u64, WriteError>;
}

/// Why a machine's document was not read or written.
#[derive(Clone, Debug, PartialEq, Eq)]
pub enum Refusal {
    /// A newer app wrote the document, and a write from this one would erase what that app added.
    NewerSchema(i64),
    Unreadable(String),
    /// Other writers kept moving the document under every retry.
    Conflict,
    Failed(String),
}

/// Whether an added machine's server can be reached now, from the state the server reports.
#[derive(Clone, Copy, Debug, Default, PartialEq, Eq)]
pub enum Reach {
    Connected,
    Connecting,
    /// Unreachable, waiting on a login or an update, or a state this app does not know.
    #[default]
    Offline,
}

impl Reach {
    /// Reads the server's `state` word. An unknown word is offline, as the Mac reads it.
    pub fn of(state: &str) -> Self {
        match state {
            "connected" => Self::Connected,
            "connecting" => Self::Connecting,
            _ => Self::Offline,
        }
    }
}

/// An added machine, as the server lists it.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Peer {
    pub id: String,
    pub name: String,
    pub reach: Reach,
    /// Its home folder, when its server reports one.
    pub home: Option<String>,
}

/// What the app should now show of one machine's document, in this server's terminal addresses.
#[derive(Clone, Debug, PartialEq)]
pub struct Shown {
    pub machine: Machine,
    pub name: Option<String>,
    /// `None` hides the machine's workspaces: it is removed, or holds a document this app cannot read.
    pub workspaces: Option<Vec<Workspace>>,
    /// The last edit of this machine's workspaces already merged in. The app drops a `Shown` older than its own.
    pub after_edit: u64,
}

fn empty() -> LayoutDocument {
    LayoutDocument {
        workspaces: vec![],
        core: None,
    }
}

fn plain(document: &LayoutDocument) -> LayoutDocument {
    document.mapping_terminals(document.core.clone(), |terminal| {
        let mut copy = terminal.clone();
        copy.pane = None;
        copy
    })
}

struct Slot {
    version: Option<u64>,
    stored: Option<LayoutDocument>,
    // The app's last capture, so a later merge reads only what changed since as the app's.
    base: LayoutDocument,
    // Read or written since the app started, so what the stored copy lacks is gone from the server.
    current: bool,
}

impl Slot {
    fn new() -> Self {
        Self {
            version: None,
            stored: None,
            base: empty(),
            current: false,
        }
    }

    fn absorb(&mut self, read: Stored) -> Result<(), Refusal> {
        if self.version.is_some_and(|held| read.version < held) {
            return Ok(());
        }
        let decoded = match &read.json {
            Some(json) => LayoutDocument::decode(json).map(Some),
            None => Ok(None),
        };
        match decoded {
            Ok(layout) => {
                self.stored = layout.as_ref().map(plain);
                self.version = Some(read.version);
                self.current = true;
                Ok(())
            }
            Err(error) => {
                self.stored = None;
                self.version = None;
                self.current = false;
                Err(match error {
                    LayoutUnreadableError::Newer { schema } => Refusal::NewerSchema(schema),
                    other => Refusal::Unreadable(other.to_string()),
                })
            }
        }
    }

    fn reread(&mut self, docs: &impl Documents, machine: Option<&str>) -> Result<(), Refusal> {
        self.version = None;
        self.absorb(docs.read(machine).map_err(Refusal::Failed)?)
    }

    fn save(
        &mut self,
        capture: &LayoutDocument,
        docs: &impl Documents,
        machine: Option<&str>,
    ) -> Result<(), Refusal> {
        if self.version.is_none() || !self.current {
            self.reread(docs, machine)?;
        }
        for attempt in 0..=WRITE_RETRIES {
            let document = match &self.stored {
                Some(stored) if *stored != self.base => merge_layouts(&self.base, capture, stored),
                _ => capture.clone(),
            };
            if self.stored.as_ref() == Some(&document) {
                self.base = capture.clone();
                return Ok(());
            }
            let json = document
                .encode()
                .map_err(|error| Refusal::Failed(error.to_string()))?;
            match docs.write(machine, &json, self.version.unwrap_or(0)) {
                Ok(version) => {
                    self.version = Some(version);
                    self.stored = Some(document);
                    self.base = capture.clone();
                    return Ok(());
                }
                Err(WriteError::Conflict) if attempt < WRITE_RETRIES => {
                    self.reread(docs, machine)?
                }
                Err(WriteError::Conflict) => {
                    self.version = None;
                    return Err(Refusal::Conflict);
                }
                Err(WriteError::Failed(error)) => return Err(Refusal::Failed(error)),
            }
        }
        Err(Refusal::Conflict)
    }
}

/// One slot per machine, each writing only that machine's workspaces to that machine's document.
pub struct LayoutSync<D> {
    docs: D,
    // This server's id, which another machine's document names this server's terminals by.
    core: Option<String>,
    peers: Vec<Peer>,
    slots: HashMap<Machine, Slot>,
    // What the app shows of each machine. A machine it shows nothing of has no entry.
    shown: HashMap<Machine, Vec<Workspace>>,
    edits: HashMap<Machine, u64>,
    // Edits not written yet, which nothing read from the server may replace in the app.
    pending: HashMap<Machine, Vec<Workspace>>,
    // Machines whose last read failed.
    behind: HashSet<Machine>,
    // Machines whose document a newer app wrote, which this app neither shows nor writes.
    newer: HashSet<Machine>,
}

impl<D: Documents> LayoutSync<D> {
    /// Without `core` no other machine's document can name this server's terminals, so only this server's syncs.
    pub fn new(docs: D, core: Option<String>) -> Self {
        Self {
            docs,
            core,
            peers: vec![],
            slots: HashMap::from([(None, Slot::new())]),
            shown: HashMap::new(),
            edits: HashMap::new(),
            pending: HashMap::new(),
            behind: HashSet::new(),
            newer: HashSet::new(),
        }
    }

    fn ids(&self) -> ServerIds {
        ServerIds {
            core: self.core.clone(),
            by_name: self
                .peers
                .iter()
                .map(|peer| (peer.name.clone(), peer.id.clone()))
                .collect(),
        }
    }

    fn peer(&self, machine: &Machine) -> Option<&Peer> {
        let id = machine.as_deref()?;
        self.peers.iter().find(|peer| peer.id == id)
    }

    fn name(&self, machine: &Machine) -> Option<String> {
        self.peer(machine).map(|peer| peer.name.clone())
    }

    fn reachable(&self, machine: &Machine) -> bool {
        machine.is_none()
            || self
                .peer(machine)
                .is_some_and(|peer| peer.reach == Reach::Connected)
    }

    fn order(&self) -> Vec<Machine> {
        let peers = self.peers.iter().map(|peer| Some(peer.id.clone()));
        std::iter::once(None).chain(peers).collect()
    }

    fn to_stored(&self, machine: &Machine, workspaces: Vec<Workspace>) -> LayoutDocument {
        let slot = &self.slots[machine];
        let held = slot.stored.as_ref().unwrap_or(&slot.base);
        let document = LayoutDocument {
            workspaces,
            core: None,
        };
        plain(&document).stored(
            self.name(machine).as_deref(),
            held.core.clone(),
            &self.ids(),
        )
    }

    // A workspace two documents hold shows once: this server's wins, then each machine in the server's order. A
    // machine that went away keeps what it showed, as the Mac keeps an offline machine's workspaces.
    fn visible(&self) -> HashMap<Machine, Vec<Workspace>> {
        let ids = self.ids();
        let mut taken = HashSet::new();
        let mut visible = HashMap::new();
        for machine in self.order() {
            let slot = &self.slots[&machine];
            if !slot.current {
                let kept = self.shown.get(&machine).filter(|_| machine.is_none());
                taken.extend(kept.into_iter().flatten().map(|workspace| workspace.key));
                continue;
            }
            if !self.reachable(&machine) {
                if let Some(kept) = self.shown.get(&machine) {
                    let kept = kept.iter().filter(|workspace| taken.insert(workspace.key));
                    visible.insert(machine, kept.cloned().collect());
                }
                continue;
            }
            let seen = slot.stored.as_ref().map(|document| {
                document
                    .seen(self.name(&machine).as_deref(), &ids)
                    .workspaces
            });
            let mut seen = seen.unwrap_or_default();
            seen.retain(|workspace| taken.insert(workspace.key));
            visible.insert(machine, seen);
        }
        visible
    }

    /// What changed in what the app should show since the last call, this server's first.
    pub fn settle(&mut self) -> Vec<Shown> {
        let mut visible = self.visible();
        let mut changes = vec![];
        for machine in self.order() {
            let after_edit = self.edits.get(&machine).copied().unwrap_or(0);
            let name = self.name(&machine);
            match visible.remove(&machine) {
                Some(_) if self.pending.contains_key(&machine) => (),
                Some(workspaces) if self.shown.get(&machine) == Some(&workspaces) => (),
                Some(workspaces) => {
                    self.shown.insert(machine.clone(), workspaces.clone());
                    changes.push(Shown {
                        machine,
                        name,
                        workspaces: Some(workspaces),
                        after_edit,
                    });
                }
                None if machine.is_some() && self.shown.remove(&machine).is_some() => {
                    changes.push(Shown {
                        machine,
                        name,
                        workspaces: None,
                        after_edit,
                    });
                }
                None => (),
            }
        }
        let mut removed: Vec<Machine> = self.shown.keys().cloned().collect();
        removed.retain(|machine| !self.slots.contains_key(machine));
        removed.sort();
        for machine in removed {
            self.shown.remove(&machine);
            changes.push(Shown {
                machine,
                name: None,
                workspaces: None,
                after_edit: u64::MAX,
            });
        }
        changes
    }

    /// Takes the app's capture of one machine's workspaces and writes it merged onto that machine's document.
    pub fn edited(&mut self, machine: &Machine, workspaces: Vec<Workspace>, edit: u64) {
        if !self.slots.contains_key(machine) {
            return;
        }
        let document = LayoutDocument {
            workspaces,
            core: None,
        };
        let workspaces = plain(&document).workspaces;
        self.edits.insert(machine.clone(), edit);
        if self.shown.contains_key(machine) || machine.is_none() {
            self.shown.insert(machine.clone(), workspaces.clone());
        }
        self.pending.insert(machine.clone(), workspaces);
        self.write(machine);
    }

    /// The app now shows this of the machine, so only what changes after it is the app's edit.
    pub fn showing(&mut self, machine: &Machine, workspaces: Vec<Workspace>) {
        if self.slots.contains_key(machine) {
            let base = self.to_stored(machine, workspaces);
            self.slots.get_mut(machine).unwrap().base = base;
        }
    }

    fn write(&mut self, machine: &Machine) {
        let Some(workspaces) = self.pending.get(machine).cloned() else {
            return;
        };
        if !self.reachable(machine) {
            return;
        }
        let capture = self.to_stored(machine, workspaces);
        let slot = self.slots.get_mut(machine).unwrap();
        match slot.save(&capture, &self.docs, machine.as_deref()) {
            Ok(()) => {
                self.newer.remove(machine);
                self.pending.remove(machine);
            }
            Err(refusal @ Refusal::NewerSchema(_)) => {
                eprintln!(
                    "Layout of {} left as it is: {refusal:?}",
                    self.label(machine)
                );
                self.newer.insert(machine.clone());
                self.pending.remove(machine);
            }
            Err(refusal @ (Refusal::Failed(_) | Refusal::Conflict)) => {
                eprintln!("Layout of {} not written: {refusal:?}", self.label(machine))
            }
            Err(refusal) => {
                eprintln!(
                    "Layout of {} left as it is: {refusal:?}",
                    self.label(machine)
                );
                self.pending.remove(machine);
            }
        }
    }

    fn label(&self, machine: &Machine) -> String {
        self.name(machine)
            .or_else(|| machine.clone())
            .unwrap_or_else(|| "this machine".to_string())
    }

    /// Rereads one machine's document, then writes an edit that waited on it.
    pub fn refresh(&mut self, machine: &Machine) {
        let read = self.docs.read(machine.as_deref());
        self.absorb(machine, read)
    }

    /// Takes a read of one machine's document made elsewhere, then writes an edit that waited on it.
    pub fn absorb(&mut self, machine: &Machine, read: Result<Stored, String>) {
        let Some(slot) = self.slots.get_mut(machine) else {
            return;
        };
        match read
            .map_err(Refusal::Failed)
            .and_then(|read| slot.absorb(read))
        {
            Ok(()) => {
                self.behind.remove(machine);
                self.newer.remove(machine);
            }
            Err(refusal @ Refusal::Failed(_)) => {
                eprintln!("Layout of {} not read: {refusal:?}", self.label(machine));
                self.behind.insert(machine.clone());
            }
            Err(refusal) => {
                eprintln!("Layout of {} not shown: {refusal:?}", self.label(machine));
                self.behind.remove(machine);
                if matches!(refusal, Refusal::NewerSchema(_)) {
                    self.newer.insert(machine.clone());
                } else {
                    self.newer.remove(machine);
                }
            }
        }
        self.write(machine);
    }

    /// The machine to reread for a `doc` event, or `None` for another document, an unknown machine, or the echo of
    /// this app's own write.
    pub fn changed(&self, document: &str, machine: Option<&str>, version: u64) -> Option<Machine> {
        if document != DOCUMENT_NAME {
            return None;
        }
        let machine = match machine {
            Some(name) => Some(self.peers.iter().find(|peer| peer.name == name)?.id.clone()),
            None => None,
        };
        let slot = self.slots.get(&machine)?;
        slot.version
            .is_none_or(|held| version > held)
            .then_some(machine)
    }

    /// Takes the server's machines, and answers the ones to reread because they just connected.
    pub fn machines_changed(&mut self, peers: Vec<Peer>) -> Vec<Machine> {
        if self.core.is_none() {
            return vec![];
        }
        let was_connected = |id: &str| {
            let mut before = self.peers.iter();
            before.any(|peer| peer.id == id && peer.reach == Reach::Connected)
        };
        let arrived: Vec<Machine> = peers
            .iter()
            .filter(|peer| peer.reach == Reach::Connected && !was_connected(&peer.id))
            .map(|peer| Some(peer.id.clone()))
            .collect();
        let listed = |machine: &Machine| match machine {
            Some(id) => peers.iter().any(|peer| peer.id == *id),
            None => true,
        };
        self.slots.retain(|machine, _| listed(machine));
        self.pending.retain(|machine, _| listed(machine));
        self.edits.retain(|machine, _| listed(machine));
        self.behind.retain(listed);
        self.newer.retain(listed);
        for peer in &peers {
            self.slots
                .entry(Some(peer.id.clone()))
                .or_insert_with(Slot::new);
        }
        self.peers = peers;
        arrived
    }

    /// The machines the server lists, in its order.
    pub fn peers(&self) -> &[Peer] {
        &self.peers
    }

    /// Whether a newer app wrote the document of the machine `id`, so this app writes none of its workspaces.
    pub fn holds_newer_layout(&self, id: &str) -> bool {
        self.newer.contains(&Some(id.to_string()))
    }

    /// Takes one machine's `machine` event, and answers it when it just connected. An event that names no home
    /// keeps the one known.
    pub fn machine_changed(
        &mut self,
        id: &str,
        name: &str,
        state: &str,
        home: Option<&str>,
    ) -> Vec<Machine> {
        let mut peers = self.peers.clone();
        peers.retain(|peer| peer.id != id);
        if state != "removed" {
            let at = self.peers.iter().position(|peer| peer.id == id);
            let known = at.and_then(|at| self.peers[at].home.clone());
            let peer = Peer {
                id: id.to_string(),
                name: name.to_string(),
                reach: Reach::of(state),
                home: home.map(str::to_string).or(known),
            };
            peers.insert(at.unwrap_or(peers.len()), peer);
        }
        self.machines_changed(peers)
    }

    /// Every machine whose document can be read now.
    pub fn reachable_machines(&self) -> Vec<Machine> {
        let mut machines = self.order();
        machines.retain(|machine| self.reachable(machine));
        machines
    }

    /// The reachable machines with a failed read or an unwritten edit, to reread.
    pub fn stale(&self) -> Vec<Machine> {
        let mut machines = self.reachable_machines();
        machines
            .retain(|machine| self.behind.contains(machine) || self.pending.contains_key(machine));
        machines
    }
}

#[cfg(test)]
#[path = "sync_tests.rs"]
pub(crate) mod tests;
