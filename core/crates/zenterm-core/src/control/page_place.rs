// Where page.open may put a page: the arguments each place takes, and when a page may take a drawer's or Scratch's pane.

use super::{ControlArgs, ControlError, ControlErrorCode as Code};

/// A place that holds one pane: a tab's drawer, or its Scratch.
#[cfg_attr(feature = "ffi", derive(uniffi::Enum))]
#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash)]
pub enum PageContainer {
    BottomDrawer,
    RightDrawer,
    Scratch,
}

impl PageContainer {
    /// How copy names the place, as the Mac's `SinglePaneContainer.name` does.
    pub const fn name(self) -> &'static str {
        match self {
            Self::BottomDrawer => "the bottom drawer",
            Self::RightDrawer => "the right drawer",
            Self::Scratch => "Scratch",
        }
    }

    const fn flag(self) -> &'static str {
        match self {
            Self::Scratch => "--scratch",
            Self::BottomDrawer | Self::RightDrawer => "--drawer",
        }
    }
}

/// What a caller and a drawer or Scratch hold when page.open would put a page there.
#[cfg_attr(feature = "ffi", derive(uniffi::Record))]
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct PageReplacementFacts {
    pub container: PageContainer,
    /// The pane the place holds.
    pub held: i64,
    /// Whether that pane is a page.
    pub holds_page: bool,
    /// The pane that opened the page held there.
    pub opener: Option<i64>,
    /// The calling pane, none outside a pane.
    pub caller: Option<i64>,
    /// Whether the call came from another machine's terminal.
    pub caller_is_remote: bool,
    /// Whether the request named a pane of the tab.
    pub names_pane: bool,
    /// Whether the caller's own page reach refuses closing the page held there.
    pub reach_refuses: bool,
    /// Whether the place is in the caller's own tab.
    pub in_callers_tab: bool,
    pub force: bool,
    /// Whether closing the held pane stops a program, so it gives way only with `force`.
    pub needs_force: bool,
}

/// Why a page may not take a drawer's or Scratch's pane.
#[cfg_attr(feature = "ffi", derive(uniffi::Enum))]
#[derive(Debug, Clone, PartialEq, Eq)]
pub enum PagePlaceRefusal {
    /// Refused with the code's wire name and the message.
    Refused { code: String, message: String },
    /// The held pane runs a program, so the app refuses in its words for closing the place.
    ProgramRuns,
}

/// Why page.open may not put a page in `facts.container`, or none when the page takes the place of its pane.
#[cfg_attr(feature = "ffi", uniffi::export)]
pub fn page_replacement_refusal(facts: PageReplacementFacts) -> Option<PagePlaceRefusal> {
    let name = facts.container.name();
    let refused = |code: Code, message: String| {
        Some(PagePlaceRefusal::Refused {
            code: code.wire_name().to_string(),
            message,
        })
    };
    if facts.caller.is_none() && !facts.names_pane {
        return refused(
            Code::BadRequest,
            format!(
                "A page in {name} would replace what it holds. Name a pane of the tab with --pane: outside a pane, \
                 zen has no tab of its own."
            ),
        );
    }
    if !facts.holds_page && Some(facts.held) == facts.caller {
        return refused(
            Code::Refused,
            match facts.container {
                PageContainer::Scratch => {
                    "This pane is in Scratch, so a page there would end it. Open the page in a drawer.".to_string()
                }
                _ => format!(
                    "This pane is {name}, so a page there would end it. Open the page in the other drawer."
                ),
            },
        );
    }
    if facts.caller_is_remote && (!facts.holds_page || facts.opener != facts.caller) {
        return refused(
            Code::Refused,
            format!(
                "From another machine, a page replaces only a page its pane opened, and {name} holds another pane."
            ),
        );
    }
    if facts.holds_page && facts.reach_refuses {
        if !facts.in_callers_tab {
            return refused(
                Code::NotFound,
                "No page answers to that address.".to_string(),
            );
        }
        return refused(
            Code::Refused,
            format!(
                "A page this pane can't replace holds {name}. Open yours with --tab in place of {}.",
                facts.container.flag()
            ),
        );
    }
    (!facts.force && !facts.holds_page && facts.needs_force)
        .then_some(PagePlaceRefusal::ProgramRuns)
}

/// Why page.open's arguments name no one place, checked before it looks for one.
pub fn page_open_refusal(args: &ControlArgs) -> Option<ControlError> {
    let refused = |message: &str| Some(ControlError::new(Code::BadRequest, message));
    if args
        .address
        .as_deref()
        .is_none_or(|address| address.trim().is_empty())
    {
        return refused("page.open needs an address.");
    }
    let float = args.float == Some(true);
    let new_tab = args.new_tab == Some(true);
    let scratch = args.scratch == Some(true);
    let sized = args.width.is_some() || args.height.is_some();
    if float && args.wait_for.is_some() {
        return refused("A page float waits for its URL with page.wait.");
    }
    if float && args.outlive_parent == Some(true) {
        return refused(
            "page.open takes float without outlive_parent: a page float closes with its tab and parent.",
        );
    }
    if float && (args.dir.is_some() || new_tab || sized) {
        return refused(
            "page.open takes float without dir, new_tab, width or height: a float covers its tab at the float's size.",
        );
    }
    if args.drawer.is_some() && (args.dir.is_some() || new_tab || float || sized) {
        return refused(
            "page.open takes drawer without dir, new_tab, float, width or height: a drawer keeps its edge's size.",
        );
    }
    if scratch && (args.dir.is_some() || new_tab || args.drawer.is_some() || float || sized) {
        return refused(
            "page.open takes scratch without dir, new_tab, drawer, float, width or height: Scratch keeps its own size.",
        );
    }
    if args.viewport.is_some()
        && (args.dir.is_some() || args.drawer.is_some() || scratch || float || sized)
    {
        return refused(
            "page.open takes viewport without dir, drawer, scratch, float, width or height: the page keeps its own size.",
        );
    }
    None
}

/// [`page_open_refusal`] for a request's arguments as JSON, answering the code's wire name and the message.
#[cfg_attr(feature = "ffi", uniffi::export)]
pub fn page_open_args_refusal(args_json: Vec<u8>) -> Option<PagePlaceRefusal> {
    let args: ControlArgs = match serde_json::from_slice(&args_json) {
        Ok(args) => args,
        Err(error) => {
            return Some(PagePlaceRefusal::Refused {
                code: Code::BadRequest.wire_name().to_string(),
                message: error.to_string(),
            });
        }
    };
    page_open_refusal(&args).map(|error| PagePlaceRefusal::Refused {
        code: error.code.wire_name().to_string(),
        message: error.message,
    })
}
