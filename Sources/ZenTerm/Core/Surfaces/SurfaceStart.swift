import TerminalKit

// How a tab starts a surface it made: at once, or attached to a terminal on ZenTerm Server that also carries the
// pane's own labels.
typealias SurfaceStart = (TerminalSurface, SurfaceID, TerminalSurfaceConfig, [String: String]) -> Void

let startSurfaceNow: SurfaceStart = { surface, _, config, _ in surface.start(config) }
