import AppKit

// The image a restored page shows until it paints: drawn from the top left at its own size, and never a click target.
final class PageCoverView: NSImageView {
    init(_ image: CGImage, scale: CGFloat) {
        super.init(frame: .zero)
        let size = NSSize(width: CGFloat(image.width) / scale, height: CGFloat(image.height) / scale)
        self.image = NSImage(cgImage: image, size: size)
        imageScaling = .scaleNone
        imageAlignment = .alignTopLeft
        imageFrameStyle = .none
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }
}
