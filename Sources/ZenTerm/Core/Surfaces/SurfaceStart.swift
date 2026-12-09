import TerminalKit

// How a tab starts a surface it made: at once, or attached to a terminal on ZenTerm Server.
typealias SurfaceStart = (TerminalSurface, SurfaceID, TerminalSurfaceConfig) -> Void

let startSurfaceNow: SurfaceStart = { surface, _, config in surface.start(config) }
