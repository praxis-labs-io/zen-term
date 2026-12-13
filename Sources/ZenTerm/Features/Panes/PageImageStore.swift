import CoreGraphics
import Foundation
import ImageIO
import ServerKit
import UniformTypeIdentifiers

// Each web pane's last image, by its token, so a relaunch shows it until the page paints. Per build flavor, since
// two builds mint the same tokens. The PNG's DPI carries its pixels per point.
actor PageImageStore {
    static let persistent = PageImageStore(
        folder: FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("ZenTerm/pages/\(SocketFlavor.current)", isDirectory: true))

    @MainActor static var shared = persistent

    private static let pointsPerInch: CGFloat = 72

    private let folder: URL?
    private var captures: [Int: UUID] = [:]

    init(folder: URL?) {
        self.folder = folder
    }

    func file(for token: Int) -> URL? { folder?.appendingPathComponent("\(token).png") }

    func image(for token: Int) -> (image: CGImage, scale: CGFloat)? {
        guard let file = file(for: token), let source = CGImageSourceCreateWithURL(file as CFURL, nil),
            let image = CGImageSourceCreateImageAtIndex(source, 0, nil)
        else { return nil }
        let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any]
        let dpi = (properties?[kCGImagePropertyDPIWidth] as? NSNumber).map { CGFloat($0.doubleValue) }
        return (image, max(dpi ?? Self.pointsPerInch, Self.pointsPerInch) / Self.pointsPerInch)
    }

    func save(_ image: CGImage, scale: CGFloat, for token: Int) {
        guard let folder, let file = file(for: token) else { return }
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
        try? (data as Data).write(to: file, options: .atomic)
    }

    func keepImage(
        for token: Int, drawing draw: @MainActor @Sendable () async -> (image: CGImage, scale: CGFloat)?
    ) async {
        guard folder != nil else { return }
        let capture = UUID()
        captures[token] = capture
        let drawn = await draw()
        guard captures[token] == capture else { return }
        captures[token] = nil
        guard let drawn else { return }
        save(drawn.image, scale: drawn.scale, for: token)
    }

    func discard(_ token: Int) {
        captures[token] = nil
        guard let file = file(for: token) else { return }
        try? FileManager.default.removeItem(at: file)
    }
}
