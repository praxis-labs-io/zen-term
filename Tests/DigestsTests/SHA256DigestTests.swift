import CryptoKit
import XCTest

@testable import Digests

final class SHA256DigestTests: XCTestCase {
    func test_matchesTheFIPSVectors() {
        let vectors = [
            ("", "e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855"),
            ("abc", "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad"),
            (
                "abcdbcdecdefdefgefghfghighijhijkijkljklmklmnlmnomnopnopq",
                "248d6a61d20638b8e5c026930c3e6039a33ce45964ff2167f6ecedd419db06c1"
            ),
            (
                "abcdefghbcdefghicdefghijdefghijkefghijklfghijklmghijklmnhijklmnoijklmnopjklmnopqklmnopqrlmnopqrs"
                    + "mnopqrstnopqrstu",
                "cf5b16a778af8380036ce59e7b0492370b249b11e8f07a51afac45037afee9d1"
            ),
        ]
        for (message, digest) in vectors {
            XCTAssertEqual(SHA256Digest(Data(message.utf8)).hex(), digest, message)
        }
        XCTAssertEqual(
            SHA256Digest(Data(repeating: UInt8(ascii: "a"), count: 1_000_000)).hex(),
            "cdc76e5c9914fb9281a1c7e284d73e67f1809a48a497200e046d39ccc7112cd0")
    }

    func test_matchesCryptoKitAcrossEveryPaddingBoundary() {
        var generator = SystemRandomNumberGenerator()
        for length in 0...300 {
            let data = Data((0..<length).map { _ in UInt8.random(in: .min ... .max, using: &generator) })
            XCTAssertEqual(SHA256Digest(data).bytes, Array(SHA256.hash(data: data)), "length \(length)")
        }
    }

    func test_hexPrefixKeepsTheFirstBytes() {
        XCTAssertEqual(SHA256Digest(Data("abc".utf8)).hex(prefix: 4), "ba7816bf")
    }
}
