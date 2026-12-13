import TerminalKit

// How a tab starts a surface it made: at once, or on ZenTerm Server with the pane's own labels added.
typealias SurfaceStart = (TerminalSurface, SurfaceID, TerminalSurfaceConfig, [String: String]) -> Void

let startSurfaceNow: SurfaceStart = { surface, _, config, _ in surface.start(config) }

// The float's id labels its server terminal, so a relaunch tells a tool float from a pane.
typealias ToolFloatStart = (String, TerminalSurface, SurfaceID, TerminalSurfaceConfig, Bool) -> Void
