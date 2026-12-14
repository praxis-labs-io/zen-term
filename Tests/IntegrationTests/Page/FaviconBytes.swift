import AppKit
import os

// Icon files built in memory, and a fetch that answers them by URL and records what was asked.
enum FaviconBytes {
    static func png(side: Int = 32, wide: Int? = nil) -> Data {
        let rep = NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: wide ?? side, pixelsHigh: side, bitsPerSample: 8, samplesPerPixel: 4,
            hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        memset(rep.bitmapData, 0xFF, rep.bytesPerRow * rep.pixelsHigh)
        return rep.representation(using: .png, properties: [:])!
    }

    static func ico(sides: [Int] = [16, 32]) -> Data {
        let images = sides.map { png(side: $0) }
        var file = Data([0, 0, 1, 0, UInt8(images.count), 0])
        var offset = 6 + 16 * images.count
        for (side, image) in zip(sides, images) {
            file += Data([UInt8(side), UInt8(side), 0, 0, 1, 0, 32, 0])
            file += littleEndian(image.count) + littleEndian(offset)
            offset += image.count
        }
        return images.reduce(file, +)
    }

    static let svg = Data(
        ##"<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 16 16"><rect width="16" height="16" fill="#f00"/></svg>"##
            .utf8)

    private static func littleEndian(_ value: Int) -> Data {
        withUnsafeBytes(of: UInt32(value).littleEndian) { Data($0) }
    }

    final class Fetch: Sendable {
        private let files: [URL: Data]
        private let asked = OSAllocatedUnfairLock<[URL]>(initialState: [])

        init(_ files: [URL: Data]) { self.files = files }

        var urls: [URL] { asked.withLock { $0 } }

        func callAsFunction(_ url: URL) async -> Data? {
            asked.withLock { $0.append(url) }
            return files[url]
        }
    }
}
