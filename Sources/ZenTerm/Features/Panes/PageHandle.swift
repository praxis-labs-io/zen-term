import PageKit

// A web pane as the control socket finds it: its token, its page, the name and parent `zen` gave it, and whether it
// is a float a person is acting on.
struct PageHandle {
    let token: Int
    let page: PageSurface
    let record: PaneRecord
    var isFloat = false
}

// A web pane a tab opens with: what it loads, and the name and parent `zen` gave it.
struct PageLaunch {
    let address: String
    let record: PaneRecord
}
