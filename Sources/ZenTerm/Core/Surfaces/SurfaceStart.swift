import TerminalKit

// How a tab starts a surface it made: at once, or attached to a terminal on ZenTerm Server.
typealias SurfaceStart = (TerminalSurface, SurfaceID, TerminalSurfaceConfig) -> Void

let startSurfaceNow: SurfaceStart = { surface, _, config in surface.start(config) }

// The float's id labels its server terminal, so a relaunch tells a tool float from a pane.
typealias ToolFloatStart = (String, TerminalSurface, SurfaceID, TerminalSurfaceConfig) -> Void
