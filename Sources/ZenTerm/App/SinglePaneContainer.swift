import TabKit

// A place that holds one pane: a drawer of a tab, or its Scratch when `drawer` is nil.
struct SinglePaneContainer: Hashable {
    let tab: TabID
    let drawer: DrawerEdge?

    var isScratch: Bool { drawer == nil }
    var name: String { drawer.map(CloseWarning.drawerName) ?? "Scratch" }
}
