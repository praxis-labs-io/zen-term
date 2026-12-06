import AppKit

// Never ordered in, so it stays off screen and AppKit lays nothing out until the test asks.
@MainActor
public func withBareWindow<Result>(
    size: NSSize = NSSize(width: 800, height: 600), _ body: (NSWindow) async throws -> Result
) async rethrows -> Result {
    let window = NSWindow(
        contentRect: NSRect(origin: .zero, size: size), styleMask: [.borderless], backing: .buffered, defer: false)
    window.isReleasedWhenClosed = false
    defer { window.close() }
    return try await body(window)
}
