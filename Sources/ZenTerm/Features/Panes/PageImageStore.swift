import CoreGraphics
import Foundation
import ImageIO
import PageKit
import ServerKit
import UniformTypeIdentifiers

// Each web pane's last image, by its token, so a relaunch shows it until the page paints. Per build flavor, since
// two builds mint the same tokens. The PNG's DPI carries its pixels per point.
actor PageImageStore {
    static let shared = PageImageStore(
        folder: FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("ZenTerm/pages/\(SocketFlavor.current)", isDirectory: true))

    private static let pointsPerInch: CGFloat = 72

    let folder: URL
    private var keepsAll = false

    init(folder: URL) {
        self.folder = folder
    }

    func file(for token: Int) -> URL { folder.appendingPathComponent("\(token).png") }

    func image(for token: Int) -> (image: CGImage, scale: CGFloat)? {
        guard let source = CGImageSourceCreateWithURL(file(for: token) as CFURL, nil),
            let image = CGImageSourceCreateImageAtIndex(source, 0, nil)
        else { return nil }
        let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any]
        let dpi = (properties?[kCGImagePropertyDPIWidth] as? NSNumber).map { CGFloat($0.doubleValue) }
        return (image, max(dpi ?? Self.pointsPerInch, Self.pointsPerInch) / Self.pointsPerInch)
    }

    func save(_ image: CGImage, scale: CGFloat, for token: Int) {
        let data = NSMutableData()
        guard let encoder = CGImageDestinationCreateWithData(data, UTType.png.identifier as CFString, 1, nil) else {
            return
        }
        let dpi = Self.pointsPerInch * scale
        CGImageDestinationAddImage(
            encoder, image, [kCGImagePropertyDPIWidth: dpi, kCGImagePropertyDPIHeight: dpi] as CFDictionary)
        guard CGImageDestinationFinalize(encoder) else { return }
        try? FileManager.default.createDirectory(
            at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        try? (data as Data).write(to: file(for: token), options: .atomic)
    }

    // Nonisolated, so the page draws on the main actor and only the encode and write run here.
    nonisolated func keepImage(of page: PageSurface, token: Int) async {
        guard let drawn = await page.drawnImage() else { return }
        await save(drawn.image, scale: drawn.scale, for: token)
    }

    // Quit tears every pane down, and a relaunch needs the images of the panes it restores.
    func keepForRelaunch() { keepsAll = true }

    func discard(_ token: Int) {
        guard !keepsAll else { return }
        try? FileManager.default.removeItem(at: file(for: token))
    }
}
