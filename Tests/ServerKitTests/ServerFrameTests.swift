import XCTest

@testable import ServerKit

final class ServerFrameTests: XCTestCase {
    func test_aFrameEncodesItsHeaderLittleEndianAndDecodesBack() throws {
        let frame = ServerFrame(channel: 0x0102_0304, kind: .resize, payload: Data([9, 8]))
        let bytes = frame.encoded
        XCTAssertEqual(Array(bytes), [4, 3, 2, 1, 3, 2, 0, 0, 0, 9, 8])
        let decoded = try XCTUnwrap(try ServerFrame.decode(bytes, at: 0))
        XCTAssertEqual(decoded.frame, frame)
        XCTAssertEqual(decoded.end, bytes.count)
    }

    func test_aFrameNotYetArrivedDecodesToNothing() throws {
        let bytes = ServerFrame(channel: 7, kind: .data, payload: Data("hello".utf8)).encoded
        XCTAssertNil(try ServerFrame.decode(bytes.prefix(4), at: 0))
        XCTAssertNil(try ServerFrame.decode(bytes.dropLast(), at: 0))
    }

    func test_framesBackToBackDecodeInOrderFromAnOffset() throws {
        let first = ServerFrame(channel: 1, kind: .data, payload: Data("a".utf8))
        let second = ServerFrame.credit(1, bytes: 300)
        let bytes = first.encoded + second.encoded
        let one = try XCTUnwrap(try ServerFrame.decode(bytes, at: 0))
        let two = try XCTUnwrap(try ServerFrame.decode(bytes, at: one.end))
        XCTAssertEqual(two.frame, second)
        XCTAssertEqual(Array(two.frame.payload), [44, 1, 0, 0])
    }

    func test_aFrameLongerThanTheProtocolAllowsIsRefused() {
        var header = Data([1, 0, 0, 0, 0])
        header.append(contentsOf: withUnsafeBytes(of: UInt32(16 << 20 + 1).littleEndian) { Array($0) })
        XCTAssertThrowsError(try ServerFrame.decode(header, at: 0))
    }

    func test_resizeCarriesColumnsThenRows() {
        XCTAssertEqual(Array(ServerFrame.resize(2, columns: 100, rows: 30).payload), [100, 0, 30, 0])
    }
}
