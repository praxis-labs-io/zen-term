import AppKit
import TerminalKit
import Testing

// A suite's live surfaces in one window that is never ordered in, terminated and closed with the suite.
@MainActor
open class SurfaceHostSuite {
    public static let surfaceFrame = NSRect(x: 0, y: 0, width: 780, height: 560)

    public private(set) var surfaces: [TerminalSurface] = []
    private let windowSize: NSSize
    private var openedWindow: NSWindow?

    public init(windowSize: NSSize = NSSize(width: 800, height: 600)) {
        self.windowSize = windowSize
        _ = NSApplication.shared
    }

    isolated deinit {
        for surface in surfaces {
            surface.view.removeFromSuperview()
            surface.terminate(by: .agent)
        }
        openedWindow?.close()
    }

    public var window: NSWindow {
        if let openedWindow { return openedWindow }
        let window = NSWindow(
            contentRect: NSRect(origin: NSPoint(x: 100, y: 100), size: windowSize), styleMask: [.titled],
            backing: .buffered,
            defer: false)
        window.isReleasedWhenClosed = false
        openedWindow = window
        return window
    }

    @discardableResult
    public func mount<Surface: TerminalSurface>(_ surface: Surface, frame: NSRect = surfaceFrame) -> Surface {
        hold(surface)
        surface.view.frame = frame
        window.contentView?.addSubview(surface.view)
        return surface
    }

    @discardableResult
    public func hold<Surface: TerminalSurface>(_ surface: Surface) -> Surface {
        if !surfaces.contains(where: { $0 === surface }) { surfaces.append(surface) }
        return surface
    }

    // A failed expectation that names a live surface reflects it, and its null AppKit cursor in a test process crashes the run.
    public func requireStarted(_ surface: TerminalSurface, sourceLocation: SourceLocation = #_sourceLocation) throws {
        let started = surface.isStarted
        try #require(started, "the surface did not start", sourceLocation: sourceLocation)
    }

    public func dispose(_ surface: TerminalSurface) {
        surface.view.removeFromSuperview()
        surface.terminate(by: .agent)
        surfaces.removeAll { $0 === surface }
    }
}
