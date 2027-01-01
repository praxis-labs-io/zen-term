import AppKit

extension PageSurface {
    /// The window the page is drawn or animated in now, nil for a hidden page outside `animating(in:firstFrameLimit:_:)`.
    public var window: NSWindow? { made?.window }

    /// Runs `body` while the page animates, though its view may be in no window. `window` holds a hidden page then,
    /// drawing nothing, and the page returns to its view after. Throws `PageAnimationError.noFrame`, without running
    /// `body`, when the page gets no animation frame within `firstFrameLimit` seconds.
    public func animating<Value>(
        in window: NSWindow, firstFrameLimit: Double = 2, _ body: () async throws -> Value
    ) async throws -> Value {
        _ = webView
        frame.beginAnimating(in: window)
        defer { frame.endAnimating() }
        guard try await reads.drewFrame(within: .seconds(firstFrameLimit)) else {
            throw PageAnimationError.noFrame(firstFrameLimit)
        }
        return try await body()
    }
}
