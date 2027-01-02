/// Why a page could not animate for a script.
public enum PageAnimationError: Error, Equatable {
    /// The page got no animation frame, in seconds.
    case noFrame(Double)
}
