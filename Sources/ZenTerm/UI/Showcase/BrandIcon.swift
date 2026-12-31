import AppKit

final class BrandIcon {
    private typealias Beat = Motion.Brand
    let layer = CALayer()
    private let sharp = CALayer()
    private var light: (soft: BrandTile, sharp: BrandTile)?
    private var resolved = false
    private let facet = CALayer()

    init() {
        layer.contents = ShowcaseResources.current?.softIcon?.tile
        sharp.contents = ShowcaseResources.current?.icon?.tile
        layer.addSublayer(sharp)
        layer.addSublayer(facet)
        facet.masksToBounds = true
        facet.borderWidth = ChromeMetrics.Border.width
    }

    func tint(_ chrome: ChromeTheme) {
        let contrast = ShowcaseGradient(chrome).contrast
        facet.borderColor = chrome.tint(chrome.accent, alpha: 0.17 * contrast).cgColor
        if chrome.background.isDark {
            guard let light else { return }
            facet.isHidden = false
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
                facet.isHidden = true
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
        let shown = beat.progress(Beat.Enter.icon, 0.32)
        let landed = beat.sprung(Beat.Enter.icon, over: 0.6, damping: 0.8, thrown: 0.3)
        layer.opacity = Float(shown)
        sharp.opacity = Float(shown)
        resolved = shown == 1
        if resolved { layer.contents = nil }
        if let light {
            light.soft.face.isHidden = resolved
            light.soft.fit(layer.bounds)
            light.sharp.fit(layer.bounds)
        }
        layer.position = CGPoint(x: icon.midX, y: icon.midY + 10 * (1 - landed))
        var pose = CATransform3DIdentity
        pose.m34 = -1 / 850
        pose = CATransform3DRotate(pose, 14 * (1 - landed) * .pi / 180, 1, 0, 0)
        pose.m23 = 0
        let scale = Beat.mix(0.84, 1, landed)
        layer.transform = CATransform3DScale(pose, scale, scale, 1)
        facet.frame = layer.bounds.insetBy(dx: width * 0.099, dy: width * 0.099)
        facet.cornerRadius = facet.bounds.width / 4
    }
}
