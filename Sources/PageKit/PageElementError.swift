import CoreGraphics

/// Why no image was made of the element a selector names.
public enum PageElementError: Error, Equatable {
    case invalidSelector
    case noMatch
    case noSize
    /// The element is larger than the page's viewport, both in CSS pixels.
    case tooLarge(element: CGSize, viewport: CGSize)
    /// The element stays outside the viewport however the page scrolls.
    case unreachable
    /// The element was somewhere else once the image was drawn.
    case moved
}
