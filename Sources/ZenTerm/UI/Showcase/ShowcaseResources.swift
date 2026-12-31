import AppKit
import CoreImage

struct ShowcaseResources {
    let regular: CGFont?
    let semibold: CGFont?
    struct Artwork: Sendable {
        let tile: CGImage
        let mark: CGImage?
    }

    let icon: Artwork?
    let softIcon: Artwork?
    let clearance: BrandForge.Clearance
    let glass: GlassStage.Pipeline?

    private(set) static var current: Self?

    static func prepare() async {
        guard current == nil else { return }
        async let clearance = BrandForge.Clearance.prepare(
            scale: ChromeMetrics.Brand.markScale, width: ChromeMetrics.Brand.markWidth)
        async let glass = pipeline()
        let (regular, semibold, icon, softIcon) = await load(
            scale: ChromeMetrics.Brand.markScale, width: ChromeMetrics.Brand.markWidth)
        func font(_ data: Data?) -> CGFont? {
            guard let data, let provider = CGDataProvider(data: data as CFData) else { return nil }
            return CGFont(provider)
        }
        current = await Self(
            regular: font(regular), semibold: font(semibold), icon: icon, softIcon: softIcon, clearance: clearance,
            glass: glass)
    }

    nonisolated private static func resource(_ name: String, _ type: String) -> URL? {
        ZenTermResources.bundle.url(forResource: name, withExtension: type, subdirectory: "Resources/Showcase")
    }

    @concurrent private static func pipeline() async -> GlassStage.Pipeline? {
        guard let url = resource("glass", "metal"), let source = try? String(contentsOf: url, encoding: .utf8) else {
            return nil
        }
        return GlassStage.Pipeline(source: source)
    }

    @concurrent private static func load(
        scale: CGFloat, width: CGFloat
    ) async -> (Data?, Data?, Artwork?, Artwork?) {
        func font(_ name: String) -> Data? {
            guard let url = resource(name, "ttf") else { return nil }
            return try? Data(contentsOf: url)
        }
        let regular = font("inter-regular")
        let semibold = font("inter-semibold")
        guard let url = resource("app-icon", "png"), let source = CGImageSourceCreateWithURL(url as CFURL, nil),
            let image = CGImageSourceCreateImageAtIndex(source, 0, nil)
        else {
            return (regular, semibold, nil, nil)
        }
        let renderer = CIContext()
        func soft(_ source: CGImage) -> CGImage? {
            let input = CIImage(cgImage: source)
            let blur = CGFloat(source.width) * 0.047
            return renderer.createCGImage(input.applyingGaussianBlur(sigma: blur), from: input.extent)
        }
        let mark = markMask(scale: scale, width: width)
        let sharp = Artwork(tile: image, mark: mark)
        let blurred = soft(image).map { Artwork(tile: $0, mark: mark.flatMap(soft)) }
        return (regular, semibold, sharp, blurred)
    }

    // The forge draws down from the top of its 512-unit canvas. Match the production stroke, not its glow.
    nonisolated private static func markMask(scale: CGFloat, width: CGFloat) -> CGImage? {
        guard
            let context = CGContext(
                data: nil, width: 512, height: 512, bitsPerComponent: 8, bytesPerRow: 0,
                space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else { return nil }
        context.translateBy(x: 0, y: 512)
        context.scaleBy(x: 1, y: -1)
        context.setLineCap(.round)
        context.setLineJoin(.round)
        context.setLineWidth(width)
        for path in BrandForge.mark(scale: scale) {
            context.addPath(path)
            context.strokePath()
        }
        return context.makeImage()
    }
}
