import CoreGraphics
import Foundation
import Testing
import ZenTermTestSupport

@testable import ZenTerm

@Suite(.leakChecked)
struct PageImageStoreTests {
    private let folder = FileManager.default.temporaryDirectory.appending(path: "PageImageStoreTests-\(UUID())")

    static func image(width: Int, height: Int) throws -> CGImage {
        let context = try #require(
            CGContext(
                data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        return try #require(context.makeImage())
    }

    @Test func anImageComesBackAtItsSizeAndScale() async throws {
        let store = PageImageStore(folder: folder)
        defer { try? FileManager.default.removeItem(at: folder) }

        await store.save(try Self.image(width: 60, height: 30), scale: 2, for: 41)
        let kept = try #require(await store.image(for: 41))

        #expect(kept.image.width == 60 && kept.image.height == 30)
        #expect(kept.scale == 2)
        #expect(await store.image(for: 42) == nil)
    }

    @Test func closingAPaneWhileItDrawsLeavesNoImage() async throws {
        let store = PageImageStore(folder: folder)
        defer { try? FileManager.default.removeItem(at: folder) }
        let image = try Self.image(width: 4, height: 4)
        let (started, start) = AsyncStream<Void>.makeStream()
        let (released, release) = AsyncStream<Void>.makeStream()
        let capture = Task {
            await store.keepImage(for: 1) {
                start.finish()
                for await _ in released { return (image, 1) }
                return nil
            }
        }
        for await _ in started {}

        await store.discard(1)
        release.yield(())
        release.finish()
        await capture.value

        #expect(await store.image(for: 1) == nil)
    }

    @Test func discardDeletesOnlyTheRequestedImage() async throws {
        let store = PageImageStore(folder: folder)
        defer { try? FileManager.default.removeItem(at: folder) }
        await store.save(try Self.image(width: 4, height: 4), scale: 1, for: 1)
        await store.save(try Self.image(width: 4, height: 4), scale: 1, for: 2)

        await store.discard(1)

        #expect(await store.image(for: 1) == nil, "a closed pane kept its image")
        #expect(await store.image(for: 2) != nil, "discard deleted another pane's image")
    }
}
