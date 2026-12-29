import AppKit

extension PageSurface {
    private static let firstFrameSeconds = 2.0

    /// The window the page is drawn or animated in now, nil for a hidden page outside `animating(in:_:)`.
    public var window: NSWindow? { made?.window }

    /// Runs `body` while the page animates, though its view may be in no window. `window` holds a hidden page then,
    /// drawing nothing, and the page returns to its view after. Throws `PageAnimationError.noFrame`, without running
    /// `body`, when the page gets no animation frame.
    public func animating<Value>(in window: NSWindow, _ body: () async throws -> Value) async throws -> Value {
        _ = webView
        frame.beginAnimating(in: window)
        defer { frame.endAnimating() }
        guard try await reads.drewFrame(within: .seconds(Self.firstFrameSeconds)) else {
            throw PageAnimationError.noFrame(Self.firstFrameSeconds)
        }
        return try await body()
    }
}
