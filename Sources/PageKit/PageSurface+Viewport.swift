import AppKit

extension PageSurface {
    /// The size the page lays out at whatever its pane's, from the top left. A page larger than its
    /// pane is drawn smaller to fit, and still reports this size. Nil fills the pane.
    public var viewport: NSSize? {
        get { frame.viewport }
        set { frame.viewport = newValue }
    }

    /// Waits until the page reports `viewport`, or its pane's size without one, as its inner size. False after
    /// `seconds`. True at once for a page with no web view or no size yet, or under a failure.
    public func laidOutAtViewport(within seconds: Double) async -> Bool {
        let deadline = ContinuousClock.now + .seconds(seconds)
        while ContinuousClock.now < deadline, !hasEnded {
            let wanted = frame.pageFrame.size
            guard hasWebView, failure == nil, wanted.width > 0, wanted.height > 0 else { return true }
            let inner = try? await reads.innerSize(within: ContinuousClock.now.duration(to: deadline))
            if let inner, abs(inner.width - wanted.width) < 1, abs(inner.height - wanted.height) < 1 { return true }
            try? await Task.sleep(for: .milliseconds(50))
        }
        return false
    }
}
