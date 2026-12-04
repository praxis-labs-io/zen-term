import Foundation

/// The host end of a surface with no pty, held weakly. `surfaceWrote` and `surfaceResized` are called on libghostty's
/// IO thread: copy and return, never block or wait on the main thread, or a feed in flight deadlocks the surface.
public protocol ExternalTerminalIO: AnyObject {
    func surfaceWrote(_ bytes: Data)
    func surfaceResized(columns: Int, rows: Int)
    /// Called on the main thread once, when the surface is terminated or released. No call follows.
    func surfaceTerminated()
}
