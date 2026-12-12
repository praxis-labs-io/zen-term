import Foundation

/// The host end of a surface with no pty, held weakly. The `surface…` calls other than `surfaceThemed` and
/// `surfaceTerminated` come on libghostty's IO thread: copy and return, never block or wait on the main thread, or a
/// feed in flight deadlocks the surface.
public protocol ExternalTerminalIO: AnyObject {
    /// Input the user made: keys, pastes, mouse reports.
    func surfaceWrote(_ bytes: Data)
    /// A reply the surface made to one of the program's queries.
    func surfaceAnswered(_ bytes: Data)
    /// The grid's new size, and its cell size in pixels.
    func surfaceResized(columns: Int, rows: Int, cellWidth: Int, cellHeight: Int)
    /// Called on the main thread with the grid the surface's view holds, while it draws a grid of another size.
    func surfaceFits(columns: Int, rows: Int)
    func surfaceFocused(_ focused: Bool)
    /// Called on the main thread when the surface comes on screen or leaves it: a hidden tab, float, drawer or
    /// workspace is off screen.
    func surfaceShown(_ shown: Bool)
    /// Called on the main thread when the user interrupts the program. Calls `done` on the main thread with whether
    /// the interrupt was sent.
    func surfaceInterrupted(_ done: @escaping (Bool) -> Void)
    /// Called on the main thread with the theme the surface starts with, and again with each one it is given.
    func surfaceThemed(_ theme: TerminalTheme)
    /// Called on the main thread once, when the surface is terminated or released, with who closed its pane. No call
    /// follows.
    func surfaceTerminated(by closer: TerminalCloser)
}

extension ExternalTerminalIO {
    public func surfaceShown(_ shown: Bool) {}
    public func surfaceFits(columns: Int, rows: Int) {}
    public func surfaceInterrupted(_ done: @escaping (Bool) -> Void) { done(false) }
}
