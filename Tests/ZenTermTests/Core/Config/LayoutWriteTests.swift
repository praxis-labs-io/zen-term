import CoreGraphics
import XCTest
import ZenTermCore
import ZenTermTestSupport

@testable import ZenTerm

final class LayoutWriteTests: XCTestCase {
    func test_scalarWrite_thenReset_roundTripsThroughLoader() throws {
        let dir = try makeTempDir()
        try ConfigWriter.apply(
            scalars: [
                "backdrop-alpha": LayoutFormat.number(0.9), "reduce-motion": "on",
            ], configRoot: dir)
        var loaded = ConfigLoader.loadConfig(configRoot: dir).general
        XCTAssertEqual(loaded.backdropAlpha, 0.9, accuracy: 0.0001)
        XCTAssertEqual(loaded.reduceMotion, .on)

        try ConfigWriter.apply(removals: ["backdrop-alpha", "reduce-motion"], configRoot: dir)
        loaded = ConfigLoader.loadConfig(configRoot: dir).general
        XCTAssertEqual(loaded.backdropAlpha, GeneralConfig.builtIn.backdropAlpha, accuracy: 0.0001)
        XCTAssertEqual(loaded.reduceMotion, GeneralConfig.builtIn.reduceMotion)
    }
}
