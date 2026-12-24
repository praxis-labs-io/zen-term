import AppKit

final class BrandIcon {
    private typealias Beat = Motion.Brand
    let layer = CALayer()
    private let sharp = CALayer()
    private var light: (soft: BrandTile, sharp: BrandTile)?
    private var resolved = false
    private let facet = CALayer()
    private let sheen = CAGradientLayer()
    private let flare = CAShapeLayer()

    init() {
        layer.contents = ShowcaseResources.current?.softIcon?.tile
        sharp.contents = ShowcaseResources.current?.icon?.tile
        layer.addSublayer(sharp)
        layer.addSublayer(facet)
        facet.masksToBounds = true
        facet.borderWidth = ChromeMetrics.Border.width
        sheen.startPoint = CGPoint(x: -0.1, y: 0.21)
        sheen.endPoint = CGPoint(x: 1.1, y: 0.79)
        sheen.locations = [0.32, 0.42, 0.48, 0.49, 0.52, 0.56, 0.64]
        facet.addSublayer(sheen)
        layer.addSublayer(flare)
        let path = CGMutablePath()
        path.move(to: CGPoint(x: 0, y: -50))
        for (x, y) in [
            (4, -11), (11, -4), (50, 0), (11, 4), (4, 11), (0, 50), (-4, 11), (-11, 4), (-50, 0), (-11, -4), (-4, -11),
        ] {
            path.addLine(to: CGPoint(x: x, y: y))
        }
        path.closeSubpath()
        flare.path = path
    }

    func tint(_ chrome: ChromeTheme) {
        func accent(_ alpha: CGFloat) -> CGColor { chrome.tint(chrome.accent, alpha: alpha).cgColor }
        let highlight = chrome.background.isDark ? chrome.foreground : chrome.background
        func shine(_ alpha: CGFloat) -> CGColor { chrome.tint(highlight, alpha: alpha).cgColor }
        facet.borderColor = accent(0.17)
        flare.fillColor = shine(1)
        sheen.colors = [accent(0), accent(0.1), shine(0.36), shine(0.58), shine(0), accent(0.12), accent(0)]
        if chrome.background.isDark {
            guard let light else { return }
            facet.isHidden = false
            facet.addSublayer(sheen)
            light.soft.face.removeFromSuperlayer()
            light.sharp.face.removeFromSuperlayer()
            self.light = nil
            layer.contents = resolved ? nil : ShowcaseResources.current?.softIcon?.tile
            sharp.contents = ShowcaseResources.current?.icon?.tile
        } else {
            if light == nil {
                let soft = BrandTile(ShowcaseResources.current?.softIcon)
                let clear = BrandTile(ShowcaseResources.current?.icon)
                layer.contents = nil
                sharp.contents = nil
                layer.insertSublayer(soft.face, below: sharp)
                sharp.addSublayer(clear.face)
                // Clip the sweep with the artwork itself. The rounded facet's corners are not the tile's contour.
                facet.isHidden = true
                clear.face.addSublayer(sheen)
                soft.face.isHidden = resolved
                soft.fit(layer.bounds)
                clear.fit(layer.bounds)
                light = (soft, clear)
            }
            light?.soft.tint(chrome)
            light?.sharp.tint(chrome)
        }
    }

    func draw(_ beat: Motion.Brand, icon: CGRect) {
        let width = icon.width
        layer.bounds = CGRect(origin: .zero, size: icon.size)
        sharp.frame = layer.bounds
        let resolve = beat.progress(1.58, 1.23 * 0.56, curve: .resolve)
        let settle = beat.progress(1.58 + 1.23 * 0.56, 1.23 * 0.44, curve: .settle)
        func key(_ a: Double, _ b: Double, _ c: Double) -> Double {
            // Start at the drawn mark's pose. The trace and the emerging icon share this projection.
            Beat.mix(c, Beat.mix(Beat.mix(a, b, resolve), c, settle), resolve)
        }
        layer.opacity = Float(resolve)
        sharp.opacity = Float(resolve)
        resolved = resolve == 1
        if resolved { layer.contents = nil }
        if let light {
            light.soft.face.isHidden = resolved
            light.soft.fit(layer.bounds)
            light.sharp.fit(layer.bounds)
        }
        layer.position = CGPoint(x: icon.midX, y: icon.midY + key(14, -2, 0))
        let scale = key(0.78, 1.024, 1)
        var tilt = CATransform3DIdentity
        tilt.m34 = -1 / 850
        tilt = CATransform3DRotate(tilt, key(20, -2, 0) * .pi / 180, 1, 0, 0)
        tilt = CATransform3DRotate(tilt, key(-15, 2, 0) * .pi / 180, 0, 1, 0)
        tilt = CATransform3DRotate(tilt, key(-3, 0, 0) * .pi / 180, 0, 0, 1)
        tilt.m13 = 0
        tilt.m23 = 0
        layer.transform = CATransform3DScale(tilt, scale, scale, 1)
        facet.frame = layer.bounds.insetBy(dx: width * 0.099, dy: width * 0.099)
        facet.cornerRadius = facet.bounds.width / 4
        let sweep = beat.progress(2.22, 1.45, curve: .glimmer)
        sheen.isHidden = sweep == 0 || sweep == 1
        let outset = -facet.bounds.width * 0.6
        let field = (light == nil ? facet.bounds : facet.frame).insetBy(dx: outset, dy: outset)
        sheen.frame = field.offsetBy(dx: field.width * Beat.mix(-0.61, 0.61, sweep), dy: 0)
        let flash = beat.progress(2.58, 0.8)
        let size = Beat.three(flash, 0.38, 0.1, 1, 0.06) * width * 0.0022
        flare.position = CGPoint(x: width * 0.84, y: width * 0.17)
        flare.opacity = Float(Beat.three(flash, 0.38, 0, 1, 0))
        let angle = Beat.three(flash, 0.38, -24, 0, 23) * .pi / 180
        flare.setAffineTransform(CGAffineTransform(rotationAngle: angle).scaledBy(x: size, y: size))
    }
}
