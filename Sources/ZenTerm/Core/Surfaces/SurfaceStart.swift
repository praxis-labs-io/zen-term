import TerminalKit

// How a tab starts a surface it made: at once, or on ZenTerm Server with the pane's own labels added.
typealias SurfaceStart = (TerminalSurface, SurfaceID, TerminalSurfaceConfig, [String: String]) -> Void

let startSurfaceNow: SurfaceStart = { surface, _, config, _ in surface.start(config) }
