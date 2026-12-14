/// A document wider than the viewport that shows it, both widths in CSS pixels.
public struct PageOverflow: Sendable, Equatable {
    public let documentWidth: Int
    public let viewportWidth: Int

    public init(documentWidth: Int, viewportWidth: Int) {
        self.documentWidth = documentWidth
        self.viewportWidth = viewportWidth
    }
}
