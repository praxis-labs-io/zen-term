import AppKit
internal import GhosttyKit

// libghostty's userdata for a surface. It outlives a free put off behind a feed, and reads nil once the surface is gone.
final class GhosttySurfaceHandle {
    weak var surface: GhosttySurface?

    init(_ surface: GhosttySurface) {
        self.surface = surface
    }

    static func surface(from userdata: UnsafeMutableRawPointer?) -> GhosttySurface? {
        guard let userdata else { return nil }
        return Unmanaged<GhosttySurfaceHandle>.fromOpaque(userdata).takeUnretainedValue().surface
    }

    // libghostty draws into the host view and calls back through this handle until the free, so both live until then.
    func free(_ surfacePtr: ghostty_surface_t, drawingInto hostView: NSView, after io: GhosttyExternalIO?) {
        let free = { [self] in
            withExtendedLifetime((self, hostView)) { ghostty_surface_free(surfacePtr) }
            ShellSessionReaper.shared.reapOrphans()
        }
        guard let io else { return free() }
        io.detach(then: free)
    }
}
