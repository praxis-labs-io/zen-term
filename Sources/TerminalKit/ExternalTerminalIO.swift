import Foundation

/// The host end of a surface with no pty, held weakly. Called on libghostty's IO thread: copy and return,
/// never block or wait on the main thread, or a feed in flight deadlocks the surface.
public protocol ExternalTerminalIO: AnyObject {
    func surfaceWrote(_ bytes: Data)
    func surfaceResized(columns: Int, rows: Int)
}
