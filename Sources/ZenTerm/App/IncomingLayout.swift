import Foundation
import LayoutKit
import TerminalKit

// Another writer's workspaces on one machine, shown live. What it moved is handed over before anything compares, so the
// comparison makes only what is new and ends only what is gone.
@MainActor
struct IncomingLayout {
    let workspaces: [LayoutDocument.Workspace]
    let machine: String?
    var opening: [LayoutRestore.RestoredWorkspace] = []
    var gaining: [UUID: LayoutRestore.RestoredWorkspace] = [:]
    let address: (TerminalSurface) -> String?
    let detach: ([TerminalSurface]) -> Void

    // Every window places what it takes before any closes what it lost, so a window never closes before another holds
    // its last tab.
    func apply(to windows: [WindowController], openingIn target: WindowController?) {
        let relocation = LayoutRelocation(
            from: windows.map { $0.layout(address: address) { $0.machineID == machine } }, to: workspaces,
            opening: windows.firstIndex { $0 === target })
        for window in windows { window.controlCoordinator.appliesElsewhere = true }
        defer { for window in windows { window.controlCoordinator.appliesElsewhere = false } }
        let changes = windows.map {
            WindowLayoutChange(owner: $0, layout: self, relocation: relocation)
        }
        for change in changes { change.release() }
        let tokens = changes.reduce(into: [:]) { $0.merge($1.tokensLetGo) { first, _ in first } }
        for change in changes { change.place(opening: change.owner === target ? opening : [], naming: tokens) }
        for change in changes { change.close() }
        let named = Set(workspaces.flatMap(\.tabs).compactMap(\.scratch?.terminal))
        for (tab, terminal) in changes.flatMap(\.scratchesLetGo) where !named.contains(terminal.address) {
            _ = windows.first { $0.adoptScratch(terminal, forTab: tab) }
        }
    }
}
