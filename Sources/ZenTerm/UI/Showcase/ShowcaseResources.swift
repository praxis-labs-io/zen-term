import AppKit
import CoreImage

struct ShowcaseResources {
    let regular: CGFont?
    let semibold: CGFont?
    let icon: CGImage?
    let softIcon: CGImage?

    private(set) static var current: Self?

    static func prepare() async {
        guard current == nil else { return }
        let (regular, semibold, icon, softIcon) = await load()
        func font(_ data: Data?) -> CGFont? {
            guard let data, let provider = CGDataProvider(data: data as CFData) else { return nil }
            return CGFont(provider)
        }
        current = Self(regular: font(regular), semibold: font(semibold), icon: icon, softIcon: softIcon)
    }

    @concurrent private static func load() async -> (Data?, Data?, CGImage?, CGImage?) {
        func resource(_ name: String, _ type: String) -> CFURL? {
            ZenTermResources.bundle.url(forResource: name, withExtension: type, subdirectory: "Resources/Showcase")
                as CFURL?
        }
        func font(_ name: String) -> Data? {
            guard let url = resource(name, "ttf") else { return nil }
            return try? Data(contentsOf: url as URL)
        }
        let regular = font("inter-regular")
        let semibold = font("inter-semibold")
        guard let url = resource("app-icon", "png"), let source = CGImageSourceCreateWithURL(url, nil),
            let image = CGImageSourceCreateImageAtIndex(source, 0, nil)
        else {
            return (regular, semibold, nil, nil)
        }
        let input = CIImage(cgImage: image)
        let blur = CGFloat(image.width) * 0.047
        let soft = CIContext().createCGImage(input.applyingGaussianBlur(sigma: blur), from: input.extent)
        return (regular, semibold, image, soft)
    }
}
