import CoreGraphics

// WebKit rounds a snapshot's rect out to whole points but sizes its bitmap from the rect it was given, which distorts
// a fractional one, so an element is captured in whole points and cropped to its own pixels.
enum PageElementBox {
    static func viewRect(of box: CGRect, in bounds: CGSize) -> CGRect {
        let whole = CGRect(x: 0, y: 0, width: bounds.width.rounded(.down), height: bounds.height.rounded(.down))
        return box.integral.intersection(whole)
    }

    // `box` and `viewRect` are in points, and the crop in pixels of the image drawn of `viewRect`.
    static func crop(of box: CGRect, in viewRect: CGRect, scale: CGFloat) -> CGRect? {
        func pixel(_ edge: CGFloat) -> CGFloat { (edge * scale + 0.5).rounded(.down) }
        let minX = pixel(box.minX - viewRect.minX)
        let minY = pixel(box.minY - viewRect.minY)
        let maxX = pixel(box.maxX - viewRect.minX)
        let maxY = pixel(box.maxY - viewRect.minY)
        let image = CGRect(x: 0, y: 0, width: pixel(viewRect.width), height: pixel(viewRect.height))
        let crop = CGRect(x: minX, y: minY, width: maxX - minX, height: maxY - minY).intersection(image)
        return crop.isEmpty ? nil : crop
    }
}
