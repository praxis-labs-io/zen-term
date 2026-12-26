import AppKit

// Slides the sidebar's list sideways when it shows another machine. The rows are reused, so a picture of the old list leaves.
final class SidebarListSlide {
    struct Picture {
        let image: NSImage
        let shown: NSSize
    }

    private final class Ghost: NSImageView {
        override func hitTest(_ point: NSPoint) -> NSView? { nil }
        override func isAccessibilityElement() -> Bool { false }
    }

    private weak var content: NSView?
    private var ghost: Ghost?

    init(content: NSView) { self.content = content }

    func capture() -> Picture? {
        guard !Motion.isReduceMotionEnabled(), let content, content.window != nil,
            let image = Self.picture(of: content, in: content.visibleRect)
        else { return nil }
        return Picture(image: image, shown: content.layer.map { Motion.shownTranslation(of: $0) } ?? .zero)
    }

    func play(_ picture: Picture, forward: Bool) {
        guard let content, let clip = content.superview else { return }
        ghost?.removeFromSuperview()
        let leaving = Ghost(image: picture.image)
        leaving.imageScaling = .scaleNone
        leaving.imageAlignment = .alignTopLeft
        leaving.frame = clip.bounds
        clip.addSubview(leaving)
        ghost = leaving
        Motion.slideSwap(
            incoming: content, outgoing: leaving,
            offset: CGVector(dx: forward ? clip.bounds.width : -clip.bounds.width, dy: 0), resuming: picture.shown
        ) { [weak self, weak leaving] in
            leaving?.removeFromSuperview()
            if self?.ghost === leaving { self?.ghost = nil }
        }
    }

    static func picture(of view: NSView, in rect: CGRect) -> NSImage? {
        let scale = view.window?.backingScaleFactor ?? 1
        guard !rect.isEmpty, let layer = view.layer, let space = CGColorSpace(name: CGColorSpace.sRGB),
            let context = CGContext(
                data: nil, width: Int(rect.width * scale), height: Int(rect.height * scale), bitsPerComponent: 8,
                bytesPerRow: 0, space: space,
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else { return nil }
        context.scaleBy(x: scale, y: scale)
        if layer.contentsAreFlipped() {
            context.translateBy(x: 0, y: rect.height)
            context.scaleBy(x: 1, y: -1)
        }
        context.translateBy(x: -rect.minX, y: -rect.minY)
        layer.render(in: context)
        return context.makeImage().map { NSImage(cgImage: $0, size: rect.size) }
    }
}
