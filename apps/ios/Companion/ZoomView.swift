import UIKit

/// Fits its content, and zooms it with a pinch or a double tap. It is UIKit's scroll view, because SwiftUI's own has no zoom.
final class ZoomView<Content: UIView>: UIScrollView, UIScrollViewDelegate {
    let content: Content
    /// The content's own size. A new one fits it again.
    var size = CGSize.zero { didSet { if size != oldValue { setNeedsLayout() } } }
    /// How far a double tap zooms the content, which is as wide as the second value when it fits.
    var closeUp: (Content, CGFloat) -> CGFloat = { _, _ in 2.5 }

    private let zoomed: (Content, CGFloat) -> Void
    private var fitted = (size: CGSize.zero, bounds: CGSize.zero)

    init(content: Content, zoomed: @escaping (Content, CGFloat) -> Void = { _, _ in }) {
        self.content = content
        self.zoomed = zoomed
        super.init(frame: .zero)
        addSubview(content)
        delegate = self
        maximumZoomScale = 5
        contentInsetAdjustmentBehavior = .never
        showsVerticalScrollIndicator = false
        showsHorizontalScrollIndicator = false
        let doubleTap = UITapGestureRecognizer(target: self, action: #selector(toggleZoom))
        doubleTap.numberOfTapsRequired = 2
        addGestureRecognizer(doubleTap)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override func layoutSubviews() {
        super.layoutSubviews()
        if fitted != (size, bounds.size), size.width > 0, size.height > 0 {
            fitted = (size, bounds.size)
            zoomScale = 1
            let scale = min(bounds.width / size.width, bounds.height / size.height)
            content.frame.size = CGSize(width: size.width * scale, height: size.height * scale)
            contentSize = content.frame.size
            zoomed(content, 1)
        }
        content.center = CGPoint(
            x: max(bounds.width, contentSize.width) / 2, y: max(bounds.height, contentSize.height) / 2)
    }

    func viewForZooming(in scrollView: UIScrollView) -> UIView? { content }

    func scrollViewDidEndZooming(_ scrollView: UIScrollView, with view: UIView?, atScale scale: CGFloat) {
        zoomed(content, scale)
    }

    @objc private func toggleZoom(_ tap: UITapGestureRecognizer) {
        guard zoomScale == 1 else { return setZoomScale(1, animated: true) }
        let place = tap.location(in: content)
        let scale = closeUp(content, content.bounds.width)
        let side = CGSize(width: bounds.width / scale, height: bounds.height / scale)
        zoom(
            to: CGRect(
                x: place.x - side.width / 2, y: place.y - side.height / 2, width: side.width, height: side.height),
            animated: true)
    }
}
